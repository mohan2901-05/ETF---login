import 'package:etf_loans/features/authentication/models/auth_models.dart';
import 'package:etf_loans/features/authentication/screens/home_screen.dart';
import 'package:etf_loans/features/eligibility/eligibility_models.dart';
import 'package:etf_loans/features/eligibility/eligibility_service.dart';
import 'package:etf_loans/features/loan_application/loan_acceptance.dart';
import 'package:etf_loans/features/loan_application/loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_selection_screen.dart';
import 'package:etf_loans/features/loan_application/loan_servicing.dart';
import 'package:etf_loans/features/onboarding/borrower_details.dart';
import 'package:etf_loans/features/onboarding/borrower_service.dart';
import 'package:etf_loans/features/verification/verification_checklist_screen.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/features/verification/verification_service.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dart:async';
import 'dart:typed_data';

void main() {
  testWidgets(
    'active balance blocks another loan and shows persisted EMI breakdown',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeConfig.lightTheme,
          home: HomeScreen(
            initialUser: UserProfile(
              id: 'test-user',
              mobileNumber: '9000000000',
            ),
            initialToken: 'test-session',
            borrowerService: _Profile(),
            eligibilityService: _Eligibility(),
            loanServicingService: _ActiveServicing(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('₹91,000'), findsOneWidget);
      expect(find.text('₹50,000 outstanding principal'), findsOneWidget);
      expect(find.text('Take a new loan'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, 'Loans'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Active synthetic loan'));
      await tester.pumpAndSettle();
      expect(find.text('Repayment schedule'), findsOneWidget);
      expect(
        find.text('Your repayment schedule could not be loaded.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('₹56,000'), findsWidgets);
      final tile = find.text('EMI 1 — ₹56,000');
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('Interest'), findsOneWidget);
      expect(find.text('₹6,000'), findsOneWidget);
    },
  );

  testWidgets('narrow account tabs show empty loans and masked profile', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeConfig.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.5)),
          child: child!,
        ),
        home: HomeScreen(
          initialUser: UserProfile(id: 'test-user', mobileNumber: '9000000000'),
          initialToken: 'test-session',
          borrowerService: _Profile(),
          eligibilityService: _Eligibility(),
          loanAcceptanceService: _Applications(() async => null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Loans'));
    await tester.pumpAndSettle();
    expect(find.text('No loans yet'), findsOneWidget);
    await tester.tap(find.text('See my limit'));
    await tester.pumpAndSettle();
    expect(find.text('Current eligible limit'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Profile'));
    await tester.pumpAndSettle();
    expect(find.text('******123F'), findsOneWidget);
    expect(find.text('•••• 0000'), findsOneWidget);
    expect(find.text('9000000000'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Loans loads, retries and opens the V7 submitted receipt', (
    tester,
  ) async {
    final pending = Completer<LoanApplication?>();
    var requests = 0;
    final submitted = LoanApplication(
      reference: 'application-reference',
      quoteId: 'quote-reference',
      principalPaise: 5000000,
      months: 6,
      submittedAt: DateTime.utc(2026, 12, 2),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeConfig.lightTheme,
        home: HomeScreen(
          initialUser: UserProfile(id: 'test-user', mobileNumber: '9000000000'),
          initialToken: 'test-session',
          borrowerService: _Profile(),
          eligibilityService: _Eligibility(),
          loanAcceptanceService: _Applications(() async {
            requests++;
            return requests == 1 ? pending.future : submitted;
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Loans'));
    await tester.pump();
    expect(find.text('Loading your loans'), findsOneWidget);
    pending.completeError(StateError('Unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('Your loans could not be loaded.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submitted application'));
    await tester.pumpAndSettle();
    expect(find.text('Application submitted'), findsOneWidget);
    expect(requests, 2);
  });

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

class _ActiveServicing implements LoanServicingService {
  int detailRequests = 0;

  @override
  Future<ServicingOverview> loadServicing(String token) async {
    expect(token, 'test-session');
    return ServicingOverview.fromJson({
      'approvedLimitPaise': 14100000,
      'availablePaise': 9100000,
      'reservedPaise': 0,
      'outstandingPrincipalPaise': 5000000,
      'hasExposure': true,
      'history': [
        {
          'applicationId': 'active-application',
          'quoteId': 'accepted-quote',
          'loanId': 'active-loan',
          'status': 'active',
          'principalPaise': 5000000,
          'months': 1,
          'submittedAt': '2026-12-02T00:00:00Z',
        },
      ],
    });
  }

  @override
  Future<ServicedLoan> loadLoan(String token, String id) async {
    expect(token, 'test-session');
    expect(id, 'active-loan');
    if (++detailRequests == 1) throw StateError('Unavailable');
    return ServicedLoan.fromJson({
      'applicationId': 'active-application',
      'asOf': '2026-12-03',
      'outstandingPrincipalPaise': 5000000,
      'remainingRepaymentPaise': 5600000,
      'schedule': [
        {
          'number': 1,
          'dueDate': '2027-01-02',
          'amountPaise': 5600000,
          'principalPaise': 5000000,
          'interestPaise': 600000,
        },
      ],
    });
  }
}

class _Applications implements LoanAcceptanceService {
  _Applications(this.load);

  final Future<LoanApplication?> Function() load;

  @override
  Future<LoanApplication?> latest(String token) {
    expect(token, 'test-session');
    return load();
  }

  @override
  Future<LoanDocuments> documents(String token, String quote) =>
      throw UnsupportedError('documents');

  @override
  Future<Uint8List> download(String token, String quote, LoanDocument type) =>
      throw UnsupportedError('download');

  @override
  Future<LoanApplication> submit(
    String token,
    String quote,
    String key,
    LoanDocuments documents,
  ) => throw UnsupportedError('submit');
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
