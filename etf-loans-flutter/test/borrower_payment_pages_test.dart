import 'dart:async';

import 'package:etf_loans/features/authentication/screens/borrower_payment_pages.dart';
import 'package:etf_loans/features/authentication/services/api_borrower_payments.dart';
import 'package:etf_loans/features/loan_application/loan_quote.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

SyntheticPayment payment(SyntheticPaymentStatus status) =>
    SyntheticPayment.fromJson({
      'id': 'fixture-receipt',
      'status': status.name,
      'amountPaise': 933500,
      'principalPaise': 833500,
      'interestPaise': 100000,
      'number': 6,
      'closedLoan': status == SyntheticPaymentStatus.succeeded,
    });

Widget app(Widget home) => MaterialApp(
  theme: ThemeConfig.lightTheme,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: const TextScaler.linear(1.5)),
    child: child!,
  ),
  home: home,
);

void main() {
  testWidgets('reuses review key after an uncertain response', (tester) async {
    final keys = <String>[];
    await tester.pumpWidget(
      app(
        BorrowerPaymentPage(
          installment: LoanInstallment(
            number: 6,
            dueDate: DateTime(2027, 6, 2),
            amountPaise: 933500,
            principalPaise: 833500,
            interestPaise: 100000,
          ),
          start: (key, scenario) async {
            keys.add(key);
            if (keys.length == 1) throw StateError('response lost');
            return payment(scenario);
          },
          read: (_) async => payment(SyntheticPaymentStatus.succeeded),
        ),
      ),
    );
    await tester.ensureVisible(find.byIcon(Icons.arrow_drop_down));
    await tester.tap(find.byIcon(Icons.arrow_drop_down));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Immediate success').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Pay ₹9,335'));
    await tester.tap(find.text('Pay ₹9,335'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Retry payment request'));
    await tester.tap(find.text('Retry payment request'));
    await tester.pumpAndSettle();
    expect(keys, hasLength(2));
    expect(keys.first, keys.last);
    expect(find.text('EMI paid'), findsOneWidget);
    expect(find.textContaining('Your loan is closed.'), findsOneWidget);
  });

  testWidgets('requires explicit selection and sends pending as pending', (
    tester,
  ) async {
    final attempts = <SyntheticPaymentStatus>[];
    await tester.pumpWidget(
      app(
        BorrowerPaymentPage(
          installment: LoanInstallment(
            number: 6,
            dueDate: DateTime(2027, 6, 2),
            amountPaise: 933500,
            principalPaise: 833500,
            interestPaise: 100000,
          ),
          start: (_, scenario) async {
            attempts.add(scenario);
            return payment(scenario);
          },
          read: (_) async => payment(SyntheticPaymentStatus.pending),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Choose a synthetic outcome'));
    await tester.tap(find.text('Choose a synthetic outcome'));
    expect(attempts, isEmpty);
    await tester.ensureVisible(find.byIcon(Icons.arrow_drop_down));
    await tester.tap(find.byIcon(Icons.arrow_drop_down));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pending').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Submit pending payment'));
    await tester.tap(find.text('Submit pending payment'));
    await tester.pumpAndSettle();
    expect(attempts, [SyntheticPaymentStatus.pending]);
    expect(find.text('Payment pending'), findsOneWidget);
  });

  testWidgets('refreshes a pending payment into a terminal failure', (
    tester,
  ) async {
    final result = Completer<SyntheticPayment>();
    var reads = 0;
    await tester.pumpWidget(
      app(
        BorrowerPaymentResult(
          initial: payment(SyntheticPaymentStatus.pending),
          load: () {
            reads++;
            return result.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Payment pending'), findsOneWidget);
    await tester.ensureVisible(find.text('Refresh status'));
    await tester.tap(find.text('Refresh status'));
    await tester.tap(find.text('Refresh status'));
    await tester.pump();
    expect(reads, 1);
    expect(find.text('Payment pending'), findsOneWidget);
    expect(find.text('Refresh status'), findsNothing);
    result.complete(payment(SyntheticPaymentStatus.failed));
    await tester.pumpAndSettle();
    expect(find.text('Payment failed'), findsOneWidget);
    expect(find.text('Refresh status'), findsNothing);
  });

  testWidgets(
    'requires typed confirmation and permits canceling the saved request',
    (tester) async {
      final commands = <String>[];
      await tester.pumpWidget(
        app(
          BorrowerDeletionPage(
            load: () async => null,
            request: (key, text) async {
              commands.add(text);
              return 'saved-request';
            },
            cancel: (id) async {
              commands.add(id);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request account deletion'));
      expect(commands, isEmpty);
      await tester.enterText(find.byType(TextFormField), 'DELETE');
      await tester.pump();
      await tester.ensureVisible(find.text('Request account deletion'));
      await tester.tap(find.text('Request account deletion'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel deletion request'));
      await tester.pumpAndSettle();
      expect(commands, ['DELETE', 'saved-request']);
      expect(find.text('Deletion request canceled.'), findsOneWidget);
    },
  );
}
