import 'package:etf_loans/features/loan_application/loan_servicing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('borrower activity labels each payout state as sandbox', () {
    final json = <String, dynamic>{
      'status': 'submitted',
      'applicationId': 'application',
      'quoteId': 'quote',
      'principalPaise': 100,
      'months': 1,
      'submittedAt': '2026-12-09T00:00:00Z',
    };
    expect(LoanActivity.fromJson(json).sandboxDisbursement, isNull);
    for (final state in SandboxDisbursementStatus.values) {
      json['sandboxDisbursementStatus'] = state.name;
      final activity = LoanActivity.fromJson(json);
      expect(activity.status, LoanActivityStatus.submitted);
      expect(activity.sandboxDisbursement, state);
      expect(state.label, startsWith('Sandbox disbursement'));
    }
  });

  test('a reversed sandbox payout keeps its schedule and blocks Pay EMI', () {
    final json = <String, dynamic>{
      'asOf': '2026-12-09',
      'applicationId': 'application',
      'outstandingPrincipalPaise': 100,
      'remainingRepaymentPaise': 110,
      'schedule': [
        {
          'number': 1,
          'dueDate': '2027-01-09',
          'amountPaise': 110,
          'principalPaise': 100,
          'interestPaise': 10,
        },
      ],
    };
    expect(ServicedLoan.fromJson(json).payableInstallment, isNotNull);
    json['sandboxDisbursementStatus'] = 'reversed';
    final loan = ServicedLoan.fromJson(json);
    expect(loan.nextInstallment, isNotNull);
    expect(loan.payableInstallment, isNull);
  });
}
