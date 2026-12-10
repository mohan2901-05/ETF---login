import 'dart:async';
import 'dart:typed_data';

import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/features/loan_application/loan_acceptance.dart';
import 'package:etf_loans/features/loan_application/loan_quote.dart';
import 'package:etf_loans/features/loan_application/loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_selection_screen.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'compact EMI choice displays the whole monthly amount below the term',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 740);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _open(tester, _MonthlyPlanService());
      await tester.pumpAndSettle();
      final chip = find.widgetWithText(ChoiceChip, '6 months');
      final emi = find.text('₹9,333 a month');
      await tester.ensureVisible(chip);
      expect(
        tester.getTopLeft(emi).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.text('6 months')).dy),
      );
      expect(tester.getRect(chip).contains(tester.getCenter(emi)), isTrue);
      expect(DefaultTextStyle.of(tester.element(emi)).softWrap, isTrue);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
    },
  );
  testWidgets('verified terms require consent before showing ETF-027', (
    tester,
  ) async {
    final acceptance = _AcceptanceFixture();
    await _open(tester, _PersistedService(), acceptance: acceptance);
    await tester.pumpAndSettle();
    await _tap(tester, '6 months');
    await _tap(tester, 'Review quote');
    expect(find.text('48.43%'), findsOneWidget);
    final submit = find.widgetWithText(ElevatedButton, 'Submit application');
    expect(tester.widget<ElevatedButton>(submit).onPressed, isNull);
    await _tap(
      tester,
      'I have read the loan agreement and Key Facts Statement.',
    );
    await _tap(tester, 'Submit application');
    expect(acceptance.submissions, 1);
    expect(find.text('Application submitted'), findsOneWidget);
    expect(find.text('fixture-reference'), findsOneWidget);
  });

  testWidgets('blank offer does not request loan options', (tester) async {
    final service = _SyntheticService();
    await _open(tester, service, reference: ' ');
    await tester.pumpAndSettle();
    expect(service.loads, 0);
    expect(
      find.text('Loan options are currently unavailable.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'review retries and displays quoted terms, schedule and documents',
    (tester) async {
      final service = _SyntheticService();
      await _open(tester, service);
      await tester.pumpAndSettle();
      await _tap(tester, '6 months');
      await tester.tap(find.text('Review quote'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Loading your loan quote'), findsOneWidget);
      service.quote.completeError(NetworkException());
      await tester.pumpAndSettle();
      expect(find.text('We couldn’t load your loan quote.'), findsOneWidget);
      service.quote = Completer<LoanQuote>()..complete(_syntheticQuote);
      await _tap(tester, 'Retry');
      expect(service.selection, (5000000, 6));
      expect(find.text('40.05%'), findsOneWidget);
      expect(find.text('₹56,000'), findsOneWidget);

      await _tap(tester, 'Verification checklist');
      expect(
        find.text('Verification services are currently unavailable.'),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      for (final (action, result) in [
        ('View repayment schedule', 'Installment 6'),
        ('Disclosure details', 'Version synthetic-kfs-v1'),
      ]) {
        await _tap(tester, action);
        expect(find.text(result), findsOneWidget);
        await _tap(tester, action);
      }
      await _tap(tester, 'Loan agreement');
      expect(find.text('Version synthetic-agreement-v1'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Download PDF'))
            .onPressed,
        isNull,
      );
      await _tap(tester, 'Done');
      await _tap(
        tester,
        'I have read the loan agreement and Key Facts Statement.',
      );
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      final accept = find.ancestor(
        of: find.text('Accept loan'),
        matching: find.byType(ElevatedButton),
      );
      expect(tester.widget<ElevatedButton>(accept).onPressed, isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<ChoiceChip>(find.byType(ChoiceChip)).selected,
        isTrue,
      );
    },
  );

  testWidgets('unavailable quote shows no terms or consent', (tester) async {
    final service = _SyntheticService();
    await _open(tester, service);
    await tester.pumpAndSettle();
    await _tap(tester, '6 months');
    await tester.tap(find.text('Review quote'));
    await tester.pump();
    service.quote.completeError(const LoanQuoteUnavailable());
    await tester.pumpAndSettle();
    expect(
      find.text('Your loan quote is currently unavailable.'),
      findsOneWidget,
    );
    expect(find.byType(CheckboxListTile), findsNothing);
  });

  testWidgets('typed amounts must match a server option before review', (
    tester,
  ) async {
    final service = _SyntheticService();
    await _open(tester, service);
    await tester.pumpAndSettle();
    await _tap(tester, '6 months');
    final amount = find.byType(TextField);
    await tester.enterText(amount, '49,999');
    await tester.pumpAndSettle();
    final review = find.widgetWithText(ElevatedButton, 'Review quote');
    expect(tester.widget<ElevatedButton>(review).onPressed, isNull);
    await tester.enterText(amount, '50,000.00');
    await tester.pumpAndSettle();
    expect(tester.widget<ElevatedButton>(review).onPressed, isNotNull);
  });

  testWidgets(
    'checklist round-trip revalidates the same quote and keeps the selection',
    (tester) async {
      final service = _PersistedService();
      await _open(tester, service);
      await tester.pumpAndSettle();
      await _tap(tester, '6 months');
      await _tap(tester, 'Review quote');
      await _tap(tester, 'Verification checklist');
      await _tap(tester, 'Return to loan review');

      expect(service.requests, 1);
      expect(service.reads, ['persisted-quote', 'persisted-quote']);
      expect(find.text('₹56,000'), findsOneWidget);
      final accept = find.ancestor(
        of: find.text('Accept loan'),
        matching: find.byType(ElevatedButton),
      );
      expect(tester.widget<ElevatedButton>(accept).onPressed, isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<ChoiceChip>(find.byType(ChoiceChip)).selected,
        isTrue,
      );
    },
  );

  testWidgets(
    'an offer invalidated during verification hides the old quote on return',
    (tester) async {
      final service = _PersistedService();
      await _open(tester, service);
      await tester.pumpAndSettle();
      await _tap(tester, '6 months');
      await _tap(tester, 'Review quote');
      await _tap(tester, 'Verification checklist');

      service.stale = true;
      await _tap(tester, 'Return to loan review');
      expect(
        find.text(
          'This quote or offer has expired, or your borrower details changed.',
        ),
        findsOneWidget,
      );
      expect(find.text('₹56,000'), findsNothing);
      expect(find.text('Verification checklist'), findsNothing);
      expect(find.text('Accept loan'), findsNothing);
      await _tap(tester, 'Retry');
      expect(service.requests, 2);
      expect(find.text('₹56,000'), findsNothing);
    },
  );
}

// Synthetic values and documents used only by these widget tests.
final _syntheticQuote = LoanQuote(
  id: 'persisted-quote',
  principalPaise: 5000000,
  months: 6,
  totalRepaymentPaise: 5600000,
  interestPaise: 600000,
  netProceedsPaise: 5000000,
  regularEmiPaise: 933300,
  finalEmiPaise: 933500,
  apr: '40.05%',
  schedule: [
    LoanInstallment(
      number: 6,
      dueDate: DateTime(2027, 7, 5),
      amountPaise: 933500,
    ),
  ],
  agreement: const LoanDisclosure(
    version: 'synthetic-agreement-v1',
    text: 'Synthetic test agreement placeholder.',
  ),
  keyFacts: const LoanDisclosure(
    version: 'synthetic-kfs-v1',
    text: 'Synthetic test KFS placeholder.',
  ),
);

class _SyntheticService implements LoanQuoteService {
  int loads = 0;
  var quote = Completer<LoanQuote>();
  (int, int)? selection;

  @override
  Future<List<LoanAmountOption>> loadOptions({
    required String accessToken,
    required String offerReference,
  }) async {
    loads++;
    expect(offerReference, 'synthetic-offer');
    return const [
      LoanAmountOption(amountPaise: 5000000, plans: [LoanPlan(months: 6)]),
    ];
  }

  @override
  Future<LoanQuote> requestQuote({
    required String accessToken,
    required String offerReference,
    required int amountPaise,
    required int months,
  }) {
    expect(accessToken, 'synthetic-session');
    expect(offerReference, 'synthetic-offer');
    selection = (amountPaise, months);
    return quote.future;
  }
}

class _MonthlyPlanService extends _SyntheticService {
  @override
  Future<List<LoanAmountOption>> loadOptions({
    required String accessToken,
    required String offerReference,
  }) async => const [
    LoanAmountOption(
      amountPaise: 5000000,
      plans: [LoanPlan(months: 6, emiPaise: 933300)],
    ),
  ];
}

class _PersistedService extends _SyntheticService
    implements PersistedLoanQuoteService {
  bool stale = false;
  int requests = 0;
  final reads = <String>[];

  @override
  Future<LoanQuote> getQuote({
    required String accessToken,
    required String id,
  }) async {
    reads.add(id);
    if (stale) throw const LoanQuoteStale();
    return _syntheticQuote;
  }

  @override
  Future<LoanQuote> requestQuote({
    required String accessToken,
    required String offerReference,
    required int amountPaise,
    required int months,
    String? idempotencyKey,
  }) async {
    requests++;
    expect((amountPaise, months), (5000000, 6));
    expect(idempotencyKey, isNotEmpty);
    if (stale) throw const LoanQuoteStale();
    return _syntheticQuote;
  }
}

class _AcceptanceFixture implements LoanAcceptanceService {
  int submissions = 0;

  @override
  Future<LoanDocuments> documents(String token, String quote) async =>
      const LoanDocuments(
        version: 'test-policy',
        kfsSha256: 'kfs-digest',
        agreementSha256: 'agreement-digest',
        aprPercent: 48.43,
        verificationComplete: true,
      );

  @override
  Future<Uint8List> download(String token, String quote, LoanDocument type) =>
      throw UnimplementedError();

  @override
  Future<LoanApplication?> latest(String token) async => null;

  @override
  Future<LoanApplication> submit(
    String token,
    String quote,
    String key,
    LoanDocuments documents,
  ) async {
    submissions++;
    expect(token, 'synthetic-session');
    expect(quote, 'persisted-quote');
    expect(key, isNotEmpty);
    expect(
      (documents.version, documents.kfsSha256, documents.agreementSha256),
      ('test-policy', 'kfs-digest', 'agreement-digest'),
    );
    return LoanApplication(
      reference: 'fixture-reference',
      quoteId: quote,
      principalPaise: 5000000,
      months: 6,
      submittedAt: DateTime.utc(2026, 12, 2),
    );
  }
}

Future<void> _open(
  WidgetTester tester,
  LoanQuoteService service, {
  String reference = 'synthetic-offer',
  LoanAcceptanceService? acceptance,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeConfig.lightTheme,
      home: LoanSelectionScreen(
        accessToken: 'synthetic-session',
        offerReference: reference,
        service: service,
        acceptanceService: acceptance,
        onSessionExpired: () {},
      ),
    ),
  );
}

Future<void> _tap(WidgetTester tester, String text) async {
  final label = find.text(text);
  final chip = find.ancestor(of: label, matching: find.byType(ChoiceChip));
  final finder = chip.evaluate().isEmpty ? label : chip;
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
