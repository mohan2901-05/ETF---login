import 'package:etf_loans/features/loan_application/loan_acceptance.dart';
import 'package:etf_loans/features/loan_application/loan_quote.dart';

enum LoanActivityStatus { submitted, active, cancelled, closed }

enum SandboxDisbursementStatus {
  pending('Sandbox disbursement pending'),
  successful('Sandbox disbursement successful'),
  failed('Sandbox disbursement failed'),
  reversed('Sandbox disbursement reversed');

  const SandboxDisbursementStatus(this.label);
  final String label;

  static SandboxDisbursementStatus? fromJson(Object? value) =>
      values.where((status) => status.name == value).firstOrNull;
}

class LoanActivity {
  LoanActivity.fromJson(Map<String, dynamic> json)
    : status = LoanActivityStatus.values.byName(json['status'] as String),
      loanId = json['loanId'] as String?,
      sandboxDisbursement = SandboxDisbursementStatus.fromJson(
        json['sandboxDisbursementStatus'],
      ),
      cancelledAt = DateTime.tryParse(json['cancelledAt'] as String? ?? ''),
      application = LoanApplication(
        reference: json['applicationId'] as String,
        quoteId: json['quoteId'] as String,
        principalPaise: json['principalPaise'] as int,
        months: json['months'] as int,
        submittedAt: DateTime.parse(json['submittedAt'] as String),
      );

  final LoanActivityStatus status;
  final SandboxDisbursementStatus? sandboxDisbursement;
  final String? loanId;
  final DateTime? cancelledAt;
  final LoanApplication application;
}

class ServicingOverview {
  ServicingOverview.fromJson(Map<String, dynamic> json)
    : approvedLimitPaise = json['approvedLimitPaise'] as int?,
      availablePaise = json['availablePaise'] as int?,
      reservedPaise = json['reservedPaise'] as int,
      outstandingPrincipalPaise = json['outstandingPrincipalPaise'] as int,
      hasExposure = json['hasExposure'] as bool,
      history = List.unmodifiable(
        (json['history'] as List).map(
          (item) => LoanActivity.fromJson(item as Map<String, dynamic>),
        ),
      );

  final int? approvedLimitPaise;
  final int? availablePaise;
  final int reservedPaise;
  final int outstandingPrincipalPaise;
  final bool hasExposure;
  final List<LoanActivity> history;

  LoanActivity? get currentActivity => history
      .where(
        (activity) =>
            activity.status == LoanActivityStatus.submitted ||
            activity.status == LoanActivityStatus.active,
      )
      .firstOrNull;

  LoanActivity? get dashboardActivity =>
      currentActivity ??
      history
          .where((activity) => activity.status == LoanActivityStatus.closed)
          .firstOrNull;
}

class ServicedLoan {
  ServicedLoan.fromJson(Map<String, dynamic> json)
    : asOf = DateTime.parse(json['asOf'] as String),
      applicationId = json['applicationId'] as String,
      outstandingPrincipalPaise = json['outstandingPrincipalPaise'] as int,
      remainingRepaymentPaise = json['remainingRepaymentPaise'] as int,
      pendingPaymentId = json['pendingPaymentId'] as String?,
      sandboxDisbursement = SandboxDisbursementStatus.fromJson(
        json['sandboxDisbursementStatus'],
      ),
      lastPaymentId = json['lastPaymentId'] as String?,
      closed = json['closed'] == true,
      paidNumbers = Set.unmodifiable(
        (json['schedule'] as List)
            .cast<Map<String, dynamic>>()
            .where((row) => row['paid'] == true)
            .map((row) => row['number'] as int),
      ),
      schedule = List.unmodifiable(
        (json['schedule'] as List).map((item) {
          final row = item as Map<String, dynamic>;
          return LoanInstallment(
            number: row['number'] as int,
            dueDate: DateTime.parse(row['dueDate'] as String),
            amountPaise: row['amountPaise'] as int,
            principalPaise: row['principalPaise'] as int,
            interestPaise: row['interestPaise'] as int,
          );
        }),
      ) {
    if (schedule.isEmpty)
      throw const FormatException('Missing repayment schedule.');
  }

  final DateTime asOf;
  final String applicationId;
  final int outstandingPrincipalPaise;
  final int remainingRepaymentPaise;
  final List<LoanInstallment> schedule;
  final Set<int> paidNumbers;
  final String? pendingPaymentId;
  final SandboxDisbursementStatus? sandboxDisbursement;
  final String? lastPaymentId;
  final bool closed;

  LoanInstallment? get nextInstallment =>
      schedule.where((emi) => !paidNumbers.contains(emi.number)).firstOrNull;

  LoanInstallment? get payableInstallment =>
      closed ||
          pendingPaymentId != null ||
          sandboxDisbursement == SandboxDisbursementStatus.reversed
      ? null
      : nextInstallment;
}

abstract interface class LoanServicingService {
  Future<ServicingOverview> loadServicing(String token);
  Future<ServicedLoan> loadLoan(String token, String id);
}
