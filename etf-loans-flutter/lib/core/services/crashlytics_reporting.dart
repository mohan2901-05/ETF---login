import 'dart:async';

import 'package:etf_loans/core/constants/api_constants.dart';
import 'package:etf_loans/core/services/firebase_app.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

class CrashlyticsReporting {
  static Future<FirebaseCrashlytics?>? _startup;

  static bool get enabled {
    if (!kDebugMode ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !const bool.fromEnvironment('ETF_CRASHLYTICS_ENABLED') ||
        !const bool.fromEnvironment('USE_MOCK_AUTH') ||
        const String.fromEnvironment('ETF_ENV') != 'local') {
      return false;
    }
    final api = Uri.tryParse(Constants.baseUrl);
    return api != null &&
        api.scheme == 'http' &&
        const {'localhost', '127.0.0.1', '10.0.2.2'}.contains(api.host) &&
        api.userInfo.isEmpty;
  }

  static Future<FirebaseCrashlytics?> start() {
    if (!enabled) return Future.value();
    return _startup ??= _start();
  }

  static Future<FirebaseCrashlytics?> _start() async {
    try {
      final app = await initializeDefaultFirebase();
      if (app.options.projectId != 'etf-loans-qa') return null;
      final crashlytics = FirebaseCrashlytics.instance;
      if (crashlytics.isCrashlyticsCollectionEnabled) {
        await crashlytics.setCrashlyticsCollectionEnabled(false);
        return null;
      }

      installCrashlyticsErrorHandlers(
        (label, stack) =>
            crashlytics.recordError(label, stack, printDetails: false),
      );
      unawaited(_sendPendingReports(crashlytics));
      return crashlytics;
    } catch (_) {
      debugPrint('QA Crashlytics unavailable.');
      return null;
    }
  }

  static Future<void> _sendPendingReports(
    FirebaseCrashlytics crashlytics,
  ) async {
    try {
      if (await crashlytics.checkForUnsentReports()) {
        await crashlytics.sendUnsentReports();
      }
    } catch (_) {
      debugPrint('QA Crashlytics upload unavailable.');
    }
  }
}

@visibleForTesting
void installCrashlyticsErrorHandlers(
  Future<void> Function(String label, StackTrace stack) record,
) {
  final frameworkHandler = FlutterError.onError;
  final dispatcher = PlatformDispatcher.instance;
  final asyncHandler = dispatcher.onError;

  Future<void> report(String label, StackTrace? stack) async {
    try {
      await record(label, _appFrames(stack));
    } catch (_) {
      // Diagnostics must not alter the app's error handling.
    }
  }

  FlutterError.onError = (details) {
    unawaited(report('ETF Flutter framework error', details.stack));
    frameworkHandler?.call(details);
  };
  dispatcher.onError = (error, stack) {
    unawaited(report('ETF uncaught asynchronous error', stack));
    return asyncHandler?.call(error, stack) ?? false;
  };
}

final _appFrame = RegExp(
  r'^#\d+\s+([A-Za-z0-9_.$<> ]+?)\s+\((package:etf_loans/[A-Za-z_][A-Za-z0-9_./-]*\.dart:\d{1,5}:\d{1,4})\)$',
);

StackTrace _appFrames(StackTrace? stack) {
  // Exclude caller-supplied textual stacks, source URLs outside this app,
  // and any lines other than VM stack frames.
  if (stack == null || stack.runtimeType != StackTrace.current.runtimeType) {
    return StackTrace.empty;
  }
  final frames = stack
      .toString()
      .split('\n')
      .map(_appFrame.firstMatch)
      .whereType<RegExpMatch>()
      .take(24);
  return StackTrace.fromString(
    frames.indexed
        .map((entry) => '#${entry.$1} ${entry.$2[1]} (${entry.$2[2]})')
        .join('\n'),
  );
}
