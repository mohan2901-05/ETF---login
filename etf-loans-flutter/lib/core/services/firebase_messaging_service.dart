import 'dart:async';

import 'package:etf_loans/core/network/network_service.dart';
import 'package:etf_loans/core/services/firebase_app.dart';
import 'package:etf_loans/core/services/push_registration_sync.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Android displays notification payloads in the tray. The isolate records
  // a generic delivery diagnostic.
  try {
    await Firebase.initializeApp();
    if (kDebugMode) debugPrint('FCM background message received.');
  } on Exception {
    if (kDebugMode) debugPrint('FCM background initialization unavailable.');
  }
}

/// Owns the Android debug messaging listeners for the lifetime of the app.
class FirebaseMessagingService {
  static final shared = FirebaseMessagingService();
  static const _useSessionPush = bool.fromEnvironment('ETF_PUSH_ENABLED');
  static const _bindingMarker = 'pushTokenNeedsRotation';
  static const _storage = FlutterSecureStorage();
  Future<void>? _startup;
  String? _registrationToken;
  String? _session;
  PushRegistrationSync? _sync;

  String? get registrationToken => _registrationToken;

  void sessionChanged(String? session) {
    if (!_useSessionPush ||
        kIsWeb ||
        !kDebugMode ||
        defaultTargetPlatform != TargetPlatform.android)
      return;
    _session = session;
    unawaited(_sync?.sessionChanged(session));
  }

  void refreshSession() => unawaited(_sync?.refresh(force: true));

  Future<void> start({
    required VoidCallback onForegroundNotification,
    required VoidCallback onNotificationTap,
  }) async {
    if (kIsWeb ||
        !kDebugMode ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await (_startup ??= _start(onForegroundNotification, onNotificationTap));
  }

  Future<void> _start(
    VoidCallback onForegroundNotification,
    VoidCallback onNotificationTap,
  ) async {
    final FirebaseMessaging messaging;
    try {
      await initializeDefaultFirebase();
      messaging = FirebaseMessaging.instance;
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    } on Exception {
      debugPrint('FCM initialization unavailable.');
      return;
    }

    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      if (message.notification != null &&
          (!_useSessionPush || _session != null)) {
        onNotificationTap();
      }
    }, onError: _reportStreamError);
    try {
      final message = await messaging.getInitialMessage();
      if (message?.notification != null &&
          (!_useSessionPush || _session != null)) {
        onNotificationTap();
      }
    } on Exception {
      debugPrint('FCM initial notification unavailable.');
    }

    try {
      final settings = await messaging.requestPermission();
      final allowed =
          settings.authorizationStatus == AuthorizationStatus.authorized;
      if (!allowed && !_useSessionPush) {
        await messaging.setAutoInitEnabled(false);
        return;
      }
      if (_useSessionPush) {
        await messaging.setAutoInitEnabled(false);
        _sync = PushRegistrationSync(
          network: NetworkService(),
          readToken: () async {
            if ((await messaging.getNotificationSettings())
                    .authorizationStatus !=
                AuthorizationStatus.authorized) {
              return null;
            }
            // ignore: deprecated_member_use
            return messaging.getToken();
          },
          // ignore: deprecated_member_use
          deleteToken: messaging.deleteToken,
          readBindingMarker: () async =>
              await _storage.read(key: _bindingMarker) == 'true',
          writeBindingMarker: (pending) => pending
              ? _storage.write(key: _bindingMarker, value: 'true')
              : _storage.delete(key: _bindingMarker),
        );
        // ignore: deprecated_member_use
        messaging.onTokenRefresh.listen(
          (_) => unawaited(_sync?.refresh()),
          onError: _reportStreamError,
        );
        unawaited(_sync?.sessionChanged(_session));
      }
      FirebaseMessaging.onMessage.listen((message) {
        if (message.notification != null &&
            (!_useSessionPush || _session != null)) {
          onForegroundNotification();
        }
      }, onError: _reportStreamError);
      if (_useSessionPush) return;
      // FCM-01 uses registration tokens for the device console test.
      // ignore: deprecated_member_use
      messaging.onTokenRefresh.listen(
        _updateToken,
        onError: _reportStreamError,
      );
      await messaging.setAutoInitEnabled(true);
      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      // Prefer a refresh delivered while the initial lookup was in flight.
      if (_registrationToken == null && token != null) _updateToken(token);
    } on Exception {
      debugPrint('FCM permission or registration unavailable.');
    }
  }

  void _updateToken(String token) {
    // Inspect this argument with a local debugger for console testing.
    _registrationToken = token;
  }

  static void _reportStreamError(Object _) {
    debugPrint('FCM event unavailable.');
  }
}
