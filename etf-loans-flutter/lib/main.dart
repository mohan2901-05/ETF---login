import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:etf_loans/core/constants/deployment_configuration.dart';
import 'package:etf_loans/core/constants/app_routes.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:etf_loans/features/authentication/screens/login_screen.dart';
import 'package:etf_loans/features/authentication/screens/home_screen.dart';
import 'package:etf_loans/features/authentication/services/authentication_service.dart';
import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/core/services/crashlytics_reporting.dart';
import 'package:etf_loans/core/services/firebase_messaging_service.dart';
import 'package:etf_loans/features/authentication/services/borrower_session.dart';
import 'package:etf_loans/features/welcome/welcome_screen.dart';
import 'package:etf_loans/features/legal/terms_screen.dart';
import 'package:etf_loans/features/legal/privacy_screen.dart';

void main() {
  validateDeploymentConfiguration(
    release: kReleaseMode,
    webOrigin: kIsWeb ? Uri.base : null,
  );
  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  final messaging = FirebaseMessagingService.shared;
  BorrowerSession.onChanged = messaging.sessionChanged;
  runApp(ETFLoansApp(scaffoldMessengerKey: messengerKey));
  unawaited(CrashlyticsReporting.start());
  AppLifecycleListener(onResume: messaging.refreshSession);

  void showNotificationStatus(String text) {
    messengerKey.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(
      messaging.start(
        onForegroundNotification: () =>
            showNotificationStatus('New notification received.'),
        onNotificationTap: () => showNotificationStatus('Notification opened.'),
      ),
    );
  });
}

class ETFLoansApp extends StatelessWidget {
  const ETFLoansApp({
    this.authenticationService,
    this.scaffoldMessengerKey,
    super.key,
  });

  final AuthenticationService? authenticationService;
  final GlobalKey<ScaffoldMessengerState>? scaffoldMessengerKey;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ETF Loans',
      scaffoldMessengerKey: scaffoldMessengerKey,
      theme: ThemeConfig.lightTheme,
      darkTheme: ThemeConfig.darkTheme,
      themeMode: ThemeMode.light,
      home: _SessionEntry(authenticationService),
      routes: {
        AppRoutes.borrowerHome: (_) => _SessionEntry(authenticationService),
        AppRoutes.signIn: (_) => _SessionEntry(
          authenticationService,
          child: LoginScreen(authenticationService: authenticationService),
        ),
        AppRoutes.terms: (_) => const TermsScreen(),
        AppRoutes.privacy: (_) => const PrivacyScreen(),
      },
      debugShowCheckedModeBanner: false,
    );
  }
}

class _SessionEntry extends StatefulWidget {
  const _SessionEntry(
    this.authenticationService, {
    this.child = const WelcomeScreen(),
  });

  final AuthenticationService? authenticationService;
  final Widget child;

  @override
  State<_SessionEntry> createState() => _SessionEntryState();
}

class _SessionEntryState extends State<_SessionEntry> {
  late final _auth = widget.authenticationService ?? AuthenticationService();
  bool _restoring = false;
  bool _checkingStoredToken = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _restore());
  }

  Future<void> _restore() async {
    if (!mounted || _restoring || ModalRoute.isCurrentOf(context) != true)
      return;
    _restoring = true;
    String? token;
    try {
      token = await BorrowerSession.read();
      final storedToken = token;
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (storedToken == null || storedToken.isEmpty) {
        _redirectSignedOutHome();
        return;
      }
      setState(() => _checkingStoredToken = true);
      final user = await _auth.getUserProfile(accessToken: storedToken);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (await BorrowerSession.read() != storedToken) return;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      FirebaseMessagingService.shared.sessionChanged(storedToken);
      final navigator = Navigator.of(context);
      final home = MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.borrowerHome),
        builder: (_) => HomeScreen(
          initialUser: user,
          initialToken: storedToken,
          authenticationService: widget.authenticationService,
        ),
      );
      navigator.pushAndRemoveUntil(home, (_) => false);
    } on InvalidSessionException {
      if (token != null) {
        try {
          await BorrowerSession.clearIfCurrent(token);
        } catch (_) {
          // Keep sign-in available if secure storage is inaccessible.
        }
      }
      _showRestoreError(InvalidSessionException());
      _redirectSignedOutHome();
    } on AppError catch (error) {
      _showRestoreError(error, retry: true);
    } catch (_) {
      // Keep the public entry point usable when secure storage or the API is offline.
    } finally {
      _restoring = false;
      if (mounted && _checkingStoredToken) {
        setState(() => _checkingStoredToken = false);
      }
    }
  }

  void _redirectSignedOutHome() {
    if (!mounted ||
        ModalRoute.isCurrentOf(context) != true ||
        ModalRoute.settingsOf(context)?.name != AppRoutes.borrowerHome) {
      return;
    }
    Navigator.of(context).pushNamedAndRemoveUntil(AppRoutes.signIn, (_) => false);
  }

  void _showRestoreError(AppError error, {bool retry = false}) {
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error.message),
        action: retry
            ? SnackBarAction(label: 'Retry', onPressed: _restore)
            : null,
      ),
    );
  }

  @override
  void dispose() {
    if (widget.authenticationService == null) _auth.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _checkingStoredToken
      ? const Scaffold(
          body: Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Checking session',
            ),
          ),
        )
      : widget.child;
}
