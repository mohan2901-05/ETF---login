import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/core/network/network_service.dart';
import 'package:etf_loans/features/authentication/models/borrower_inbox_entry.dart';
import 'package:etf_loans/features/loan_application/loan_amount_format.dart';
import 'package:etf_loans/features/loan_application/loan_quote_service.dart';

enum SyntheticPaymentStatus { succeeded, failed, pending }

String newBorrowerRequestId() {
  final key = newLoanQuoteKey();
  return '${key.substring(0, 8)}-${key.substring(8, 12)}-'
      '${key.substring(12, 16)}-${key.substring(16, 20)}-${key.substring(20)}';
}

class SyntheticPayment {
  SyntheticPayment.fromJson(Map<String, dynamic> data)
    : id = data['id'] as String,
      status = SyntheticPaymentStatus.values.byName(data['status'] as String),
      amountPaise = data['amountPaise'] as int,
      principalPaise = data['principalPaise'] as int,
      interestPaise = data['interestPaise'] as int,
      number = data['number'] as int,
      closedLoan = data['closedLoan'] == true;

  final String id;
  final SyntheticPaymentStatus status;
  final int amountPaise;
  final int principalPaise;
  final int interestPaise;
  final int number;
  final bool closedLoan;
}

class BorrowerPaymentConflict implements Exception {
  const BorrowerPaymentConflict(this.message);
  final String message;
}

class ApiBorrowerPayments {
  const ApiBorrowerPayments(this._network);

  final NetworkService _network;
  static const _borrower = '/api/borrower';
  static const _deletion = '$_borrower/account/deletion-requests';

  String _payments(String loan) =>
      '$_borrower/loans/servicing/${Uri.encodeComponent(loan)}/payments';

  Future<SyntheticPayment> start(
    String token,
    String loan,
    int number,
    String key,
    SyntheticPaymentStatus scenario,
  ) async => SyntheticPayment.fromJson(
    _data(
      await _network.post(
        _payments(loan),
        authToken: token,
        idempotencyKey: key,
        body: {'installmentNumber': number, 'scenario': scenario.name},
      ),
    ),
  );

  Future<SyntheticPayment> payment(
    String token,
    String loan,
    String id,
  ) async => SyntheticPayment.fromJson(
    _data(
      await _network.get(
        '${_payments(loan)}/${Uri.encodeComponent(id)}',
        authToken: token,
        requireFresh: true,
      ),
    ),
  );

  Future<List<BorrowerInboxEntry>> notifications(String token) async =>
      (_data<List<dynamic>>(
        await _network.get(
          '$_borrower/notifications?includePushEvents=true',
          authToken: token,
          requireFresh: true,
        ),
      )).cast<Map<String, dynamic>>().map(_entry).toList();

  Future<void> markRead(String token, String id) async {
    _data<Map<String, dynamic>>(
      await _network.put(
        '$_borrower/notifications/${Uri.encodeComponent(id)}/read',
        authToken: token,
      ),
    );
  }

  Future<String?> activeDeletion(String token) async {
    final rows = _data<List<dynamic>>(
      await _network.get(_deletion, authToken: token, requireFresh: true),
    );
    return rows.isEmpty
        ? null
        : (rows.single as Map<String, dynamic>)['id'] as String;
  }

  Future<String?> requestDeletion(
    String token,
    String id,
    String confirmation,
  ) async {
    final request = _data<Map<String, dynamic>>(
      await _network.post(
        _deletion,
        authToken: token,
        idempotencyKey: id,
        body: {'confirmation': confirmation},
      ),
    );
    return request['cancelledAt'] == null ? request['id'] as String : null;
  }

  Future<void> cancelDeletion(String token, String id) async {
    _data<Map<String, dynamic>>(
      await _network.put(
        '$_deletion/${Uri.encodeComponent(id)}/cancel',
        authToken: token,
      ),
    );
  }

  static T _data<T>(Map<String, dynamic> response) {
    switch (response['statusCode']) {
      case 200:
        return response['data'] as T;
      case 401:
        throw InvalidSessionException();
      case 503:
        throw ServiceUnavailableException();
      case 409:
        throw BorrowerPaymentConflict(
          response['error'] as String? ?? 'Refresh and try again.',
        );
      default:
        throw const FormatException(
          'The borrower service could not complete this request.',
        );
    }
  }

  static BorrowerInboxEntry _entry(Map<String, dynamic> data) {
    final limit = data['approvedLimitPaise'] as int?;
    final (kind, title, message) = switch (data['kind']) {
      'eligibility_ready' => (
        BorrowerNoticeKind.eligibility,
        'Your loan limit is ready',
        limit == null
            ? 'Your synthetic eligibility result is available.'
            : 'Your synthetic eligibility result showed a limit of ${formatLoanAmount(limit)}.',
      ),
      'payment_succeeded' => (
        BorrowerNoticeKind.paymentSucceeded,
        'EMI paid',
        'Your synthetic payment settled the installment.',
      ),
      'payment_failed' => (
        BorrowerNoticeKind.paymentFailed,
        'Payment failed',
        'You can retry the unpaid EMI from Loans.',
      ),
      'payment_pending' => (
        BorrowerNoticeKind.paymentPending,
        'Payment submitted',
        'Check Loans for the latest synthetic payment status.',
      ),
      'loan_closed' => (
        BorrowerNoticeKind.loanClosed,
        'Loan closed',
        'All installments on your synthetic loan are paid.',
      ),
      'loan_submitted' => (
        BorrowerNoticeKind.loanStatus,
        'Loan application submitted',
        'Open Loans to check your application status.',
      ),
      'loan_cancelled' => (
        BorrowerNoticeKind.loanStatus,
        'Loan application cancelled',
        'Open Loans for the latest application details.',
      ),
      'loan_disbursed' => (
        BorrowerNoticeKind.loanStatus,
        'Loan disbursed',
        'Open Loans to review your repayment schedule.',
      ),
      'emi_reminder' => (
        BorrowerNoticeKind.emiReminder,
        'EMI reminder',
        'Open Loans to check your upcoming installment.',
      ),
      _ => (
        BorrowerNoticeKind.loanStatus,
        'Account update',
        'Open Loans to check your account.',
      ),
    };
    return BorrowerInboxEntry(
      id: data['id'] as String,
      kind: kind,
      title: title,
      message: message,
      createdAt: DateTime.parse(data['createdAt'] as String),
      readAt: DateTime.tryParse(data['readAt'] as String? ?? ''),
    );
  }
}
