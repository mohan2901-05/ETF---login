import 'package:etf_loans/features/authentication/models/auth_models.dart';
import 'package:etf_loans/features/authentication/screens/home_screen.dart';
import 'package:etf_loans/features/eligibility/eligibility_models.dart';
import 'package:etf_loans/features/eligibility/eligibility_service.dart';
import 'package:etf_loans/features/loan_application/loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_selection_screen.dart';
import 'package:etf_loans/features/onboarding/borrower_details.dart';
import 'package:etf_loans/features/onboarding/borrower_service.dart';
import 'package:etf_loans/features/verification/verification_checklist_screen.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/features/verification/verification_service.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('current offer resumes through authenticated loan selection', (
    tester,
  ) async {
    final eligibility = _Eligibility();
    final tokens = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeConfig.lightTheme,
        home: HomeScreen(
          initialUser: UserProfile(id: 'test-user', mobileNumber: '9000000000'),
          initialToken: 'test-session',
          borrowerService: _Profile(),
          eligibilityService: eligibility,
          loanQuoteService: const UnavailableLoanQuoteService(),
          verificationService: _Checklist(),
          loadCurrentEligibility: (token) async {
            tokens.add(token);
            return _offer;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Asha Rao'), findsOneWidget);
    expect(find.text('₹1,41,000'), findsOneWidget);
    expect(tokens, ['test-session']);
    expect(find.text('1 of 5 steps completed'), findsOneWidget);
    await tester.ensureVisible(find.text('Open checklist'));
    await tester.tap(find.text('Open checklist'));
    await tester.pumpAndSettle();
    expect(find.byType(VerificationChecklistScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Take a new loan'));
    await tester.tap(find.text('Take a new loan'));
    await tester.pumpAndSettle();

    expect(eligibility.confirmed, [_offer]);
    expect(
      tester
          .widget<LoanSelectionScreen>(find.byType(LoanSelectionScreen))
          .offerReference,
      'current-offer',
    );
  });
}

class _Checklist extends UnavailableLoanVerificationService {
  @override
  Future<Map<VerificationKind, VerificationCheck>> loadChecklist({
    required String accessToken,
    required String offerReference,
  }) async {
    expect(accessToken, 'test-session');
    expect(offerReference, 'current-offer');
    return const {
      VerificationKind.pan: VerificationCheck(VerificationStatus.completed),
      VerificationKind.aadhaar: VerificationCheck(
        VerificationStatus.pending,
        canStart: true,
      ),
    };
  }
}

const _offer = EligibilityAssessment(
  decision: EligibilityDecision.eligible,
  synthetic: true,
  offer: LoanOfferSummary(
    approvedLimitPaise: 14100000,
    applicationReference: 'current-offer',
  ),
);

class _Profile extends UnavailableBorrowerService {
  @override
  Future<BorrowerProfile?> loadProfile({required String accessToken}) async =>
      BorrowerProfile(
        maskedPan: '******123F',
        details: BorrowerDetails(
          fullName: 'Asha Rao',
          dateOfBirth: DateTime(1990, 1, 1),
          finances: const BorrowerFinances(
            employment: EmploymentType.salaried,
            monthlyIncome: '50000',
            externalEmi: '0',
          ),
        ),
      );
}

class _Eligibility extends UnavailableEligibilityService {
  final confirmed = <EligibilityAssessment>[];

  @override
  Future<void> confirmOffer({
    required String accessToken,
    required EligibilityAssessment assessment,
  }) async {
    expect(accessToken, 'test-session');
    confirmed.add(assessment);
  }
}
