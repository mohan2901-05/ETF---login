import 'dart:typed_data';

enum LoanDocument { kfs, agreement }

class LoanDocuments {
  const LoanDocuments({
    required this.version,
    required this.kfsSha256,
    required this.agreementSha256,
    required this.aprPercent,
    required this.verificationComplete,
  });

  final String version;
  final String kfsSha256;
  final String agreementSha256;
  final num aprPercent;
  final bool verificationComplete;

  factory LoanDocuments.fromJson(Map<String, dynamic> data) => LoanDocuments(
    version: data['version'] as String,
    kfsSha256: data['kfsSha256'] as String,
    agreementSha256: data['agreementSha256'] as String,
    aprPercent: data['aprPercent'] as num,
    verificationComplete: data['verificationComplete'] as bool,
  );
}

class LoanApplication {
  const LoanApplication({
    required this.reference,
    required this.quoteId,
    required this.principalPaise,
    required this.months,
    required this.submittedAt,
  });

  final String reference;
  final String quoteId;
  final int principalPaise;
  final int months;
  final DateTime submittedAt;

  factory LoanApplication.fromJson(Map<String, dynamic> data) {
    if (data['status'] != 'submitted') {
      throw const FormatException('Unexpected application status.');
    }
    return LoanApplication(
      reference: data['reference'] as String,
      quoteId: data['quoteId'] as String,
      principalPaise: data['principalPaise'] as int,
      months: data['months'] as int,
      submittedAt: DateTime.parse(data['submittedAt'] as String),
    );
  }
}

abstract interface class LoanAcceptanceService {
  Future<LoanDocuments> documents(String token, String quote);
  Future<Uint8List> download(String token, String quote, LoanDocument type);
  Future<LoanApplication> submit(
    String token,
    String quote,
    String key,
    LoanDocuments documents,
  );
  Future<LoanApplication?> latest(String token);
}

class LoanAcceptanceConflict implements Exception {
  const LoanAcceptanceConflict();
}
