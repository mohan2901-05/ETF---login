import 'package:etf_loans/core/services/firebase_messaging_service.dart';
// FlutterFire supplies its native Core mocks through the resolved platform package.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('plugins.flutter.io/firebase_messaging');

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('skips Firebase on unsupported platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final service = FirebaseMessagingService();

    await service.start(
      onForegroundNotification: () => fail('Unexpected notification'),
      onNotificationTap: () => fail('Unexpected notification tap'),
    );

    expect(service.registrationToken, isNull);
  });

  test(
    'Android messaging checks config and permission before registering',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final calls = <String>[];
      final autoInit = <bool>[];
      const notification = {
        'notification': {'title': 'FCM test'},
      };
      var permissionGranted = false;
      var deniedForeground = 0;
      var foreground = 0;
      var taps = 0;

      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'Messaging#setAutoInitEnabled') {
          final enabled = call.arguments['enabled'] as bool;
          autoInit.add(enabled);
          return {'isAutoInitEnabled': enabled};
        }
        return switch (call.method) {
          'Messaging#startBackgroundIsolate' => null,
          'Messaging#getInitialMessage' =>
            permissionGranted ? notification : null,
          'Messaging#requestPermission' => {
            'authorizationStatus': permissionGranted ? 1 : 0,
          },
          'Messaging#getToken' => {'token': 'initial-test-token'},
          _ => fail('Unexpected platform call ${call.method}'),
        };
      });

      Future<void> deliver(String method, Object data) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, data)),
          null,
        );
      }

      final unconfigured = FirebaseMessagingService();
      await unconfigured.start(
        onForegroundNotification: () => fail('Unexpected notification'),
        onNotificationTap: () => fail('Unexpected notification tap'),
      );
      expect(unconfigured.registrationToken, isNull);
      expect(calls, isEmpty);

      setupFirebaseCoreMocks();
      final denied = FirebaseMessagingService();
      await denied.start(
        onForegroundNotification: () => deniedForeground++,
        onNotificationTap: () {},
      );
      expect(denied.registrationToken, isNull);
      expect(calls, contains('Messaging#startBackgroundIsolate'));
      expect(calls, contains('Messaging#requestPermission'));
      expect(calls, isNot(contains('Messaging#getToken')));
      expect(autoInit, [false]);

      permissionGranted = true;
      final allowed = FirebaseMessagingService();
      Future<void> startAllowed() => allowed.start(
        onForegroundNotification: () => foreground++,
        onNotificationTap: () => taps++,
      );
      await startAllowed();
      await startAllowed();
      expect(autoInit, [false, true]);
      expect(allowed.registrationToken, 'initial-test-token');
      expect(taps, 1);
      expect(
        calls.where((method) => method == 'Messaging#getToken'),
        hasLength(1),
      );

      await deliver('Messaging#onTokenRefresh', 'refreshed-test-token');
      await deliver('Messaging#onMessage', const {
        'data': {'type': 'ignored'},
      });
      await deliver('Messaging#onMessage', notification);
      await deliver('Messaging#onMessageOpenedApp', notification);
      expect(allowed.registrationToken, 'refreshed-test-token');
      expect(foreground, 1);
      expect(deniedForeground, 0);
      expect(taps, 2);
    },
  );
}
