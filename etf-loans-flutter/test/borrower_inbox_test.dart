import 'dart:async';

import 'package:etf_loans/features/authentication/screens/borrower_inbox.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final created = DateTime.utc(2026, 12, 1, 3, 36);
  BorrowerInboxEntry entry({DateTime? readAt}) => BorrowerInboxEntry(
    id: 'eligibility-event',
    kind: BorrowerNoticeKind.eligibility,
    title: 'Your loan limit is ready',
    message: 'Your synthetic eligibility result is available.',
    createdAt: created,
    readAt: readAt,
  );

  Widget app({
    required Future<List<BorrowerInboxEntry>> Function() load,
    required Future<void> Function(String) markRead,
  }) => MaterialApp(
    theme: ThemeConfig.lightTheme,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: const TextScaler.linear(1.5),
        disableAnimations: true,
      ),
      child: child!,
    ),
    home: BorrowerInbox(load: load, markRead: markRead),
  );

  testWidgets('shows Kolkata time and waits for confirmed read state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final marking = Completer<void>();
    final marked = <String>[];
    await tester.pumpWidget(
      app(
        load: () async => [entry()],
        markRead: (id) {
          marked.add(id);
          return marking.future;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 Dec 2026 at 09:06 AM'), findsOneWidget);
    await tester.tap(find.text('Mark as read'));
    await tester.pump();
    expect(find.text('Marking as read'), findsOneWidget);
    expect(find.text('Read'), findsNothing);
    expect(marked, ['eligibility-event']);
    marking.complete();
    await tester.pumpAndSettle();
    expect(find.text('Read'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offers retry after a load error and shows an empty inbox', (
    tester,
  ) async {
    var loads = 0;
    await tester.pumpWidget(
      app(
        load: () async {
          if (++loads == 1) throw StateError('unavailable');
          return [];
        },
        markRead: (_) async {},
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Notifications could not be loaded.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('No notifications yet.'), findsOneWidget);
  });

  testWidgets('retains a previously read entry and permits retry on another', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      app(
        load: () async => [
          entry(),
          BorrowerInboxEntry(
            id: 'closure-event',
            kind: BorrowerNoticeKind.loanClosed,
            title: 'Loan closed',
            message: 'All synthetic installments are paid.',
            createdAt: created,
            readAt: created,
          ),
        ],
        markRead: (_) async {
          if (++attempts == 1) throw StateError('unavailable');
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Read'), findsOneWidget);
    await tester.tap(find.text('Mark as read'));
    await tester.pumpAndSettle();
    expect(find.text('Could not mark as read.'), findsOneWidget);
    await tester.tap(find.text('Mark as read'));
    await tester.pumpAndSettle();
    expect(find.text('Read'), findsNWidgets(2));
  });
}
