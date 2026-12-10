import 'package:etf_loans/core/constants/deployment_configuration.dart';
import 'package:etf_loans/core/services/crashlytics_reporting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('collection requires an explicit QA Android build', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(CrashlyticsReporting.enabled, isFalse);
    expect(await CrashlyticsReporting.start(), isNull);
  });

  test(
    'preserves handlers and discards raw errors and custom stacks',
    () async {
      final dispatcher = PlatformDispatcher.instance;
      final originalFramework = FlutterError.onError;
      final originalAsync = dispatcher.onError;
      addTearDown(() {
        FlutterError.onError = originalFramework;
        dispatcher.onError = originalAsync;
      });

      final sensitive = StateError('synthetic OTP, token and bank details');
      final suppliedStack = StackTrace.fromString(
        '#0 secret (package:etf_loans/private/fake.dart:12:34)',
      );
      final sent = <(String, String)>[];
      FlutterError.onError = (details) =>
          expect(details.exception, same(sensitive));
      dispatcher.onError = (error, stack) {
        expect(error, same(sensitive));
        expect(stack, same(suppliedStack));
        return true;
      };
      installCrashlyticsErrorHandlers((label, stack) async {
        sent.add((label, stack.toString()));
      });
      FlutterError.onError!(
        FlutterErrorDetails(
          exception: sensitive,
          stack: suppliedStack,
          informationCollector: () =>
              throw StateError('collector must not run'),
        ),
      );
      expect(dispatcher.onError!(sensitive, suppliedStack), isTrue);
      expect(sent, [
        ('ETF Flutter framework error', ''),
        ('ETF uncaught asynchronous error', ''),
      ]);
    },
  );

  test('keeps real app frames and tolerates a recording failure', () async {
    final dispatcher = PlatformDispatcher.instance;
    final original = dispatcher.onError;
    final originalFramework = FlutterError.onError;
    addTearDown(() {
      dispatcher.onError = original;
      FlutterError.onError = originalFramework;
    });
    dispatcher.onError = null;
    String? captured;
    installCrashlyticsErrorHandlers((_, stack) async {
      captured = stack.toString();
      throw StateError('reporting unavailable');
    });
    try {
      validateDeploymentConfiguration(release: true, environment: 'invalid');
      fail('Expected the build guard to reject the configuration.');
    } on StateError catch (error, stack) {
      expect(dispatcher.onError!(error, stack), isFalse);
    }
    expect(
      captured,
      contains(
        'package:etf_loans/core/constants/deployment_configuration.dart',
      ),
    );
    expect(captured, isNot(contains('package:flutter_test/')));
  });
}
