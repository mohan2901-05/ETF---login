import 'package:etf_loans/features/authentication/screens/login_screen.dart';
import 'package:etf_loans/features/welcome/welcome_screen.dart';
import 'package:etf_loans/main.dart';
import 'package:etf_loans/shared/widgets/custom_widgets.dart';
import 'package:etf_loans/shared/widgets/emi_calculator.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'primary action uses native feedback only when activated',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final feedback = <Object?>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate')
          feedback.add(call.arguments);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      var activations = 0;
      Future<void> render({required bool loading}) => tester.pumpWidget(
        MaterialApp(
          theme: ThemeConfig.lightTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: PrimaryButton(
              title: 'Continue',
              isLoading: loading,
              onPressed: () => activations++,
            ),
          ),
        ),
      );
      await render(loading: false);
      await tester.tap(find.byType(ElevatedButton));
      expect(feedback, contains('HapticFeedbackType.selectionClick'));
      expect(activations, 1);
      feedback.clear();
      await render(loading: true);
      final button = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
      expect(button.onPressed, isNull);
      expect(button.style?.animationDuration, Duration.zero);
      expect(find.text('Please wait'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(feedback, isEmpty);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('sign-in and eligibility open the existing login', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ETFLoansApp());
    expect(find.byType(WelcomeScreen), findsOneWidget);

    final actions = [find.text('Log in'), find.text('Check my eligibility')];
    for (final action in actions) {
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);
    }
  });

  for (final size in [const Size(320, 680), const Size(844, 390)]) {
    testWidgets('both entry actions stay above the safe inset at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.padding = const FakeViewPadding(
        bottom: 34,
        left: 8,
        right: 8,
      );
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeConfig.lightTheme.copyWith(platform: TargetPlatform.iOS),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: const WelcomeScreen(),
        ),
      );
      final actions = [find.text('Check my eligibility'), find.text('Log in')];
      final initial = actions.map(tester.getRect).toList();
      for (final action in actions) {
        expect(action, findsOneWidget);
        expect(action.hitTestable(), findsOneWidget);
        expect(
          tester.getBottomRight(action).dy,
          lessThanOrEqualTo(size.height - 34),
        );
      }
      final footer = find.text('Privacy Policy');
      await tester.ensureVisible(footer);
      await tester.pumpAndSettle();
      expect(footer.hitTestable(), findsOneWidget);
      expect(actions.map(tester.getRect), orderedEquals(initial));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('keyboard can activate the persistent login action', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ETFLoansApp());
    final button = find.widgetWithText(TextButton, 'Log in');
    final loginFocus = Focus.of(tester.element(find.text('Log in')));
    for (var step = 0; step < 40 && !loginFocus.hasFocus; step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(loginFocus.hasFocus, isTrue);
    expect(button.hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('calculator updates the estimate for tenure and amount', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(460, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeConfig.lightTheme,
        home: const Scaffold(body: EmiCalculator()),
      ),
    );
    expect(find.text('₹9,333'), findsOneWidget);
    expect(find.text('₹9,335'), findsOneWidget);
    expect(find.text('₹56,000'), findsOneWidget);
    expect(find.textContaining('Illustrative estimate only'), findsOneWidget);
    await tester.tap(find.text('9 mo'));
    await tester.pumpAndSettle();
    expect(find.text('3% a month, flat'), findsOneWidget);
    expect(find.text('₹63,500'), findsOneWidget);

    final slider = find.byType(Slider);
    await tester.drag(slider, const Offset(460, 0));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, 500000);
    expect(find.text('₹6,35,000'), findsOneWidget);
  });

  testWidgets('FAQ expands and collapses on a narrow, large-text layout', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeConfig.lightTheme,
        home: const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2)),
          child: WelcomeScreen(),
        ),
      ),
    );
    final question = find.text('Will checking my limit lower my credit score?');
    final answer = find.text(
      'This demo simulates credit checks. No bureau enquiry is made.',
    );
    expect(answer, findsNothing);
    await tester.ensureVisible(question);
    await tester.tap(question);
    await tester.pumpAndSettle();
    expect(answer, findsOneWidget);
    await tester.tap(question);
    await tester.pumpAndSettle();
    expect(answer, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide layout exposes the footer navigation callbacks', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeConfig.lightTheme,
        home: WelcomeScreen(
          onTerms: () => opened.add('terms'),
          onPrivacy: () => opened.add('privacy'),
        ),
      ),
    );
    expect(
      tester.getTopLeft(find.text('Work out your EMI')).dx,
      tester.getTopLeft(find.text('Who can apply')).dx,
    );
    final nineMonths = find.text('9 mo');
    await tester.ensureVisible(nineMonths);
    await tester.tap(nineMonths);
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpAndSettle();
    expect(find.text('₹1,27,000'), findsOneWidget);

    final terms = find.text('Terms of Service');
    await tester.ensureVisible(terms);
    await tester.tap(terms);
    await tester.tap(find.text('Privacy Policy'));
    expect(opened, ['terms', 'privacy']);
    expect(tester.takeException(), isNull);
  });
}
