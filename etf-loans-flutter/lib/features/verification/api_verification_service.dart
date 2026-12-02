import 'dart:math';

import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/core/network/network_service.dart';
import 'package:etf_loans/features/verification/additional_verification_models.dart';
import 'package:etf_loans/features/verification/additional_verification_service.dart';
import 'package:etf_loans/features/verification/camera_capture.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/features/verification/verification_service.dart';

class ApiVerificationService
    implements
        LoanVerificationService,
        AdditionalVerificationService,
        SavedVerificationAddress {
  ApiVerificationService(this._network);

  final NetworkService _network;
  final _pendingKeys = <(String, VerificationKind), String>{};
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  @override
  Future<Map<VerificationKind, VerificationCheck>> loadChecklist({
    required String accessToken,
    required String offerReference,
  }) async {
    final data = _data(
      await _network.get(
        _path(offerReference),
        authToken: accessToken,
        requireFresh: true,
      ),
    );
    return {
      for (final kind in VerificationKind.values) kind: _check(data[kind.name]),
    };
  }

  static VerificationCheck _check(Object? data) {
    if (data case {
      'status': final String status,
      'canStart': final bool canStart,
      'evidence': final String evidence,
    }) {
      return VerificationCheck(
        VerificationStatus.values.byName(status),
        canStart: canStart,
        evidence: evidence,
        maskedReference: data['maskedReference'] as String?,
      );
    }
    throw const FormatException('Invalid verification checklist.');
  }

  @override
  Future<FaceVerificationSession> openFaceSession({
    required String accessToken,
    required String offerReference,
    required bool consent,
  }) async {
    if (!consent) throw VerificationIssue.unavailable;
    final checks = await loadChecklist(
      accessToken: accessToken,
      offerReference: offerReference,
    );
    final face = checks[VerificationKind.face];
    final scope = (offerReference, VerificationKind.face);
    if (face?.evidence != 'synthetic' ||
        !(face?.canStart == true || _pendingKeys.containsKey(scope))) {
      throw VerificationIssue.unavailable;
    }
    return CameraFaceSession.open((isClosed) async {
      var result = await _start(
        accessToken,
        offerReference,
        VerificationKind.face,
      );
      if (isClosed()) throw VerificationIssue.unavailable;
      if (result.status == VerificationStatus.pending && result.id != null) {
        final id = result.id!;
        result = _result(
          await _network.post(
            '${_path(offerReference)}/face/attempts/$id/complete',
            authToken: accessToken,
          ),
        );
        _pendingKeys.remove(scope);
      }
      return FaceVerificationResult(
        status: result.status,
        canRetry: result.canRetry,
        synthetic: true,
      );
    });
  }

  @override
  Future<AadhaarResult> startAadhaar({
    required String accessToken,
    required String offerReference,
    required bool consent,
  }) async {
    if (!consent) throw VerificationIssue.unavailable;
    return _aadhaar(
      await _start(accessToken, offerReference, VerificationKind.aadhaar),
    );
  }

  @override
  Future<AadhaarResult> readAadhaarResult({
    required String accessToken,
    required String offerReference,
  }) async => _aadhaar(
    _result(
      await _network.get(
        '${_path(offerReference)}/aadhaar',
        authToken: accessToken,
        requireFresh: true,
      ),
    ),
  );

  static AadhaarResult _aadhaar(_Attempt result) => AadhaarResult(
    result.status,
    lastFourDigits: result.suffix,
    canRetry: result.canRetry,
    synthetic: true,
  );

  @override
  Future<AddressDetails?> loadAddress({
    required String accessToken,
    required String offerReference,
  }) async {
    final response = await _network.get(
      '${_path(offerReference)}/address',
      authToken: accessToken,
      requireFresh: true,
    );
    if (response['statusCode'] == 204) return null;
    final data = _data(response);
    return AddressDetails(
      fields: {
        for (final field in AddressField.values)
          field: data[field.name] as String? ?? '',
      },
      housing: HousingType.values.byName(data['housing'] as String),
    );
  }

  @override
  Future<void> submitAddress({
    required String accessToken,
    required String offerReference,
    required AddressDetails details,
  }) async {
    _expect(
      await _network.put(
        '${_path(offerReference)}/address',
        authToken: accessToken,
        body: {
          for (final field in AddressField.values)
            field.name: details.fields[field],
          'housing': details.housing.name,
        },
      ),
      204,
    );
  }

  @override
  Future<void> submitBankAccount({
    required String accessToken,
    required String offerReference,
    required BankAccountDetails details,
  }) async {
    if (!details.isDemoFixture || !details.consent)
      throw VerificationIssue.fixtureRequired;
    final result = await _start(
      accessToken,
      offerReference,
      VerificationKind.bank,
    );
    if (result.status == VerificationStatus.failed) {
      throw result.canRetry
          ? VerificationIssue.checkFailed
          : VerificationIssue.retryLimited;
    }
  }

  Future<_Attempt> _start(
    String token,
    String offer,
    VerificationKind kind,
  ) async {
    final scope = (offer, kind);
    final key = _pendingKeys.putIfAbsent(scope, _newKey);
    try {
      final result = _result(
        await _network.post(
          '${_path(offer)}/${kind.name}/attempts',
          authToken: token,
          idempotencyKey: key,
          body: {
            'consentVersion': 1,
            if (kind == VerificationKind.bank) 'fixture': 'demo-bank-v1',
          },
        ),
      );
      if (result.status != VerificationStatus.pending)
        _pendingKeys.remove(scope);
      return result;
    } on VerificationIssue {
      _pendingKeys.remove(scope);
      rethrow;
    }
  }

  static _Attempt _result(Map<String, dynamic> response) {
    final data = _data(response);
    final id = data['id'] as String?;
    if (id != null && !_uuid.hasMatch(id))
      throw const FormatException('Invalid verification attempt.');
    return _Attempt(
      id,
      VerificationStatus.values.byName(data['status'] as String),
      data['canRetry'] as bool,
      data['lastFourDigits'] as String?,
    );
  }

  static Map<String, dynamic> _data(Map<String, dynamic> response) {
    _expect(response, 200);
    return response['data'] as Map<String, dynamic>;
  }

  static void _expect(Map<String, dynamic> response, int expected) {
    final status = response['statusCode'];
    if (status == expected) return;
    throw switch (status) {
      401 => InvalidSessionException(),
      404 || 410 => VerificationIssue.expired,
      429 => VerificationIssue.retryLimited,
      _ => VerificationIssue.unavailable,
    };
  }

  static String _path(String offer) {
    if (!_uuid.hasMatch(offer))
      throw const FormatException('Invalid offer reference.');
    return '/api/borrower/loans/offers/$offer/verification';
  }

  static String _newKey() {
    final random = Random.secure();
    final hex = List.generate(
      32,
      (_) => random.nextInt(16).toRadixString(16),
    ).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

class _Attempt {
  const _Attempt(this.id, this.status, this.canRetry, this.suffix);

  final String? id;
  final VerificationStatus status;
  final bool canRetry;
  final String? suffix;
}
