import 'dart:typed_data';

import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/core/network/network_service.dart';
import 'package:etf_loans/features/loan_application/loan_quote.dart';
import 'package:etf_loans/features/loan_application/loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_acceptance.dart';
import 'package:etf_loans/features/loan_application/loan_servicing.dart';

class ApiLoanQuoteService
    implements
        PersistedLoanQuoteService,
        LoanAcceptanceService,
        LoanServicingService {
  const ApiLoanQuoteService(this._network);
  final NetworkService _network;
  static const _path = '/api/borrower/loans';
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  @override
  Future<ServicingOverview> loadServicing(String token) async =>
      ServicingOverview.fromJson(await _loadServicingData(token, ''));

  @override
  Future<ServicedLoan> loadLoan(String token, String id) async =>
      ServicedLoan.fromJson(await _loadServicingData(token, '/${_id(id)}'));

  Future<Map<String, dynamic>> _loadServicingData(
    String token,
    String suffix,
  ) async {
    final response = await _network.get(
      '$_path/servicing$suffix',
      authToken: token,
      requireFresh: true,
    );
    if (response['statusCode'] == 503) throw ServiceUnavailableException();
    return _data(response);
  }

  @override
  Future<List<LoanAmountOption>> loadOptions({
    required String accessToken,
    required String offerReference,
  }) async {
    final data = _data(
      await _network.get(
        '$_path/offers/${_id(offerReference)}/options',
        authToken: accessToken,
        requireFresh: true,
      ),
    );
    return [
      for (final option in data['options'] as List)
        LoanAmountOption(
          amountPaise: option['amountPaise'] as int,
          plans: [
            for (final plan in option['plans'] as List)
              LoanPlan(
                months: plan['months'] as int,
                emiPaise: plan['emiPaise'] as int,
                affordabilityNote: plan['affordabilityNote'] as String?,
                monthlyFlatRatePercent: plan['monthlyFlatRatePercent'] as int?,
                totalInterestPaise: plan['totalInterestPaise'] as int?,
                totalRepaymentPaise: plan['totalRepaymentPaise'] as int?,
                finalEmiPaise: plan['finalEmiPaise'] as int?,
              ),
          ],
        ),
    ];
  }

  @override
  Future<LoanQuote> requestQuote({
    required String accessToken,
    required String offerReference,
    required int amountPaise,
    required int months,
    String? idempotencyKey,
  }) async {
    final data = _data(
      await _network.post(
        '$_path/offers/${_id(offerReference)}/quotes',
        authToken: accessToken,
        idempotencyKey: idempotencyKey ?? newLoanQuoteKey(),
        body: {'amountPaise': amountPaise, 'months': months},
      ),
    );
    if (data['offerReference'] != offerReference ||
        data['principalPaise'] != amountPaise ||
        data['months'] != months) {
      throw const FormatException('Unexpected loan quotation.');
    }
    return _quote(data);
  }

  @override
  Future<LoanQuote> getQuote({
    required String accessToken,
    required String id,
  }) async {
    final data = _data(
      await _network.get(
        '$_path/quotes/${_id(id)}',
        authToken: accessToken,
        requireFresh: true,
      ),
    );
    if (data['id'] != id)
      throw const FormatException('Unexpected loan quote ID.');
    return _quote(data);
  }

  static String _id(String id) {
    if (!_uuid.hasMatch(id)) throw const LoanQuoteStale();
    return id;
  }

  @override
  Future<LoanDocuments> documents(String token, String quote) async =>
      LoanDocuments.fromJson(
        _data(
          await _network.post(
            '$_path/quotes/${_id(quote)}/documents',
            authToken: token,
          ),
        ),
      );

  @override
  Future<Uint8List> download(
    String token,
    String quote,
    LoanDocument type,
  ) async {
    final response = await _network.getPdf(
      '$_path/quotes/${_id(quote)}/documents/${type.name}',
      token,
    );
    if (response.statusCode != 200) _data({'statusCode': response.statusCode});
    final bytes = response.bodyBytes;
    if (response.headers['content-type']?.split(';').first !=
            'application/pdf' ||
        bytes.length < 5 ||
        String.fromCharCodes(bytes.take(5)) != '%PDF-') {
      throw const FormatException('Unexpected document format.');
    }
    return bytes;
  }

  @override
  Future<LoanApplication> submit(
    String token,
    String quote,
    String key,
    LoanDocuments documents,
  ) async {
    final response = await _network.post(
      '$_path/quotes/${_id(quote)}/applications',
      authToken: token,
      idempotencyKey: key,
      body: {
        'accepted': true,
        'version': documents.version,
        'kfsSha256': documents.kfsSha256,
        'agreementSha256': documents.agreementSha256,
      },
    );
    if (response['statusCode'] == 409) throw const LoanAcceptanceConflict();
    return LoanApplication.fromJson(_data(response));
  }

  @override
  Future<LoanApplication?> latest(String token) async {
    final response = await _network.get(
      '$_path/applications/latest',
      authToken: token,
      requireFresh: true,
    );
    if (response['statusCode'] == 204) return null;
    return LoanApplication.fromJson(_data(response));
  }

  static Map<String, dynamic> _data(Map<String, dynamic> response) {
    switch (response['statusCode']) {
      case 200:
        return response['data'] as Map<String, dynamic>;
      case 401:
        throw InvalidSessionException();
      case 404:
      case 410:
        throw const LoanQuoteStale();
      case 422:
        throw const LoanQuoteRejected();
      case 503:
        throw const LoanQuoteUnavailable();
      default:
        throw const FormatException('Loan quotation request failed.');
    }
  }

  static LoanQuote _quote(Map<String, dynamic> data) => LoanQuote(
    id: _id(data['id'] as String),
    principalPaise: data['principalPaise'] as int,
    months: data['months'] as int,
    totalRepaymentPaise: data['totalRepaymentPaise'] as int,
    interestPaise: data['interestPaise'] as int,
    netProceedsPaise: data['netProceedsPaise'] as int,
    regularEmiPaise: data['regularEmiPaise'] as int,
    finalEmiPaise: data['finalEmiPaise'] as int,
    apr: 'Unavailable for synthetic pricing',
    interestRate: "${data['monthlyFlatRatePercent'] as int}% per month, flat",
    expiresAt: DateTime.parse(data['expiresAt'] as String),
    firstDueDate: DateTime.parse(data['firstDueDate'] as String),
    charges: [
      for (final charge in data['charges'] as List)
        (
          label: charge['label'] as String,
          amountPaise: charge['amountPaise'] as int,
        ),
    ],
    schedule: [
      for (final item in data['schedule'] as List)
        LoanInstallment(
          number: item['number'] as int,
          dueDate: DateTime.parse(item['dueDate'] as String),
          amountPaise: item['amountPaise'] as int,
          principalPaise: item['principalPaise'] as int,
          interestPaise: item['interestPaise'] as int,
        ),
    ],
  );
}
