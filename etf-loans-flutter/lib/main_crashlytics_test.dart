import 'package:etf_loans/core/services/crashlytics_reporting.dart';
import 'package:etf_loans/main.dart' as borrower;
import 'package:flutter/material.dart';

Future<void> main() async {
  if (!CrashlyticsReporting.enabled ||
      !const bool.fromEnvironment('ETF_CRASHLYTICS_TEST')) {
    borrower.main();
    return;
  }

  WidgetsFlutterBinding.ensureInitialized();
  final crashlytics = await CrashlyticsReporting.start();
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: crashlytics == null
              ? const Text('QA Crashlytics is unavailable.')
              : ElevatedButton(
                  onPressed: crashlytics.crash,
                  child: const Text('Send QA test crash'),
                ),
        ),
      ),
    ),
  );
}
