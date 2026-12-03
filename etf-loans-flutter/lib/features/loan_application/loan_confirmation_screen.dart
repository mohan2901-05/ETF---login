import 'package:etf_loans/features/loan_application/loan_acceptance.dart';
import 'package:etf_loans/features/loan_application/loan_amount_format.dart';
import 'package:etf_loans/features/onboarding/borrower_form_widgets.dart';
import 'package:etf_loans/shared/widgets/brand_card.dart';
import 'package:etf_loans/shared/widgets/borrower_detail_row.dart';
import 'package:etf_loans/shared/widgets/custom_widgets.dart';
import 'package:flutter/material.dart';

class LoanConfirmationScreen extends StatelessWidget {
  const LoanConfirmationScreen({
    required this.application,
    required this.onBack,
    super.key,
  });

  final LoanApplication application;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => BorrowerPage(
    title: 'Application submitted',
    description: 'Your synthetic application is recorded. No funds were sent.',
    referenceHeader: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BrandCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              BorrowerDetailRow('Application reference', application.reference),
              BorrowerDetailRow(
                'Loan amount',
                formatLoanAmount(application.principalPaise),
              ),
              BorrowerDetailRow(
                'Repayment term',
                '${application.months} months',
              ),
              BorrowerDetailRow(
                'Submitted on',
                formatBorrowerDate(application.submittedAt.toLocal()),
                divider: false,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        PrimaryButton(title: 'Done', onPressed: onBack),
      ],
    ),
  );
}
