import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:etf_loans/core/constants/app_routes.dart';
import 'package:etf_loans/core/constants/api_constants.dart';
import 'package:etf_loans/core/errors/app_errors.dart' as errors;
import 'package:etf_loans/core/network/network_service.dart';
import 'package:etf_loans/features/authentication/models/auth_models.dart';
import 'package:etf_loans/features/authentication/models/auth_purpose.dart';
import 'package:etf_loans/features/authentication/screens/account_access_screen.dart';
import 'package:etf_loans/features/authentication/screens/login_screen.dart';
import 'package:etf_loans/features/authentication/screens/home_screen.dart';
import 'package:etf_loans/features/authentication/screens/otp_verification_screen.dart';
import 'package:etf_loans/features/authentication/services/authentication_service.dart';
import 'package:etf_loans/features/authentication/services/borrower_session.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:etf_loans/main.dart';
import 'package:etf_loans/features/welcome/welcome_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _OtpService extends AuthenticationService {
  final challengeIds = <String>[];

  @override
  Future<OtpSendResponse> resendChallenge({
    required AuthPurpose purpose,
    required String mobileNumber,
    required String challengeId,
  }) async {
    expect(challengeId, 'initial');
    return OtpSendResponse(success: true, challengeId: 'replacement');
  }

  @override
  Future<String> verifyPasswordGrant({
    required AuthPurpose purpose,
    required String mobileNumber,
    required String challengeId,
    required String otp,
  }) async {
    expect(purpose, AuthPurpose.recovery);
    challengeIds.add(challengeId);
    return 'fixture-grant';
  }
}

class _NoSessionStorage implements SecureStorage {
  @override
  Future<void> write({required String key, required String value}) async {
    fail('Recovery must never write a bearer token.');
  }
}

void main() {
  testWidgets('authentication reports a timeout separately from a 503', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    final service = AuthenticationService(
      networkService: NetworkService(
        client: MockClient((_) => response.future),
      ),
    );
    addTearDown(service.close);
    final request = expectLater(
      service.sendOtp('9100000020'),
      throwsA(isA<errors.TimeoutException>()),
    );
    await tester.pump(Constants.connectionTimeout);
    await request;
    response.complete(http.Response('maintenance', 503));
    await expectLater(
      service.sendOtp('9100000020'),
      throwsA(isA<errors.ServiceUnavailableException>()),
    );
  });

  test('a stale expiry cannot delete a newer borrower session', () async {
    FlutterSecureStorage.setMockInitialValues({
      BorrowerSession.tokenKey: 'previous-fixture',
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    await Future.wait([
      BorrowerSession.save('new-fixture'),
      BorrowerSession.clearIfCurrent('previous-fixture'),
    ]);
    expect(await BorrowerSession.read(), 'new-fixture');
  });

  testWidgets('503 during restore preserves the session and offers retry', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      BorrowerSession.tokenKey: 'restore-fixture',
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final service = AuthenticationService(
      networkService: NetworkService(
        client: MockClient((_) async => http.Response('maintenance', 503)),
      ),
    );
    addTearDown(service.close);
    await tester.pumpWidget(ETFLoansApp(authenticationService: service));
    await tester.pumpAndSettle();
    expect(
      find.text(errors.ServiceUnavailableException().message),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    expect(await BorrowerSession.read(), 'restore-fixture');
  });

  test(
    'HTTP 429 uses Retry-After seconds for the authentication error',
    () async {
      final client = MockClient(
        (_) async => http.Response(
          '{"message":"Generic server error"}',
          429,
          headers: {'Retry-After': '10'},
        ),
      );
      final network = NetworkService(client: client);
      addTearDown(network.close);
      final response = await network.post('/api/auth/password/login/start');
      expect(response['error'], 'Too many requests. Try again in 10 seconds.');
    },
  );

  for (final valid in [false, true]) {
    testWidgets(
      valid
          ? 'valid password opens OTP verification'
          : 'invalid password stays on sign-in',
      (tester) async {
        const error = 'Invalid mobile number or password. Please try again.';
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 780);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var requests = 0;
        final client = MockClient((request) async {
          requests++;
          expect(request.url.path, '/api/auth/password/login/start');
          expect(jsonDecode(request.body), {
            'mobileNumber': '9100000020',
            'password': 'fixture-password',
          });
          return http.Response(
            jsonEncode(
              valid
                  ? {
                      'success': true,
                      'challengeId': 'fixture-challenge',
                      'expirySeconds': 300,
                      'resendAfterSeconds': 30,
                    }
                  : {'success': false, 'message': error},
            ),
            valid ? 200 : 401,
          );
        });
        final service = AuthenticationService(
          networkService: NetworkService(client: client),
        );
        addTearDown(service.close);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeConfig.lightTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: LoginScreen(authenticationService: service),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.first, '9100000020');
        await tester.enterText(fields.last, 'fixture-password');
        final submit = find.text('Send code');
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(requests, 1);
        if (valid) {
          final otpScreen = tester.widget<OtpVerificationScreen>(
            find.byType(OtpVerificationScreen),
          );
          expect(otpScreen.challengeId, 'fixture-challenge');
          expect(otpScreen.purpose, AuthPurpose.passwordLogin);
        } else {
          expect(find.byType(LoginScreen), findsOneWidget);
          expect(find.text(error), findsWidgets);
          expect(find.byType(OtpVerificationScreen), findsNothing);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final valid in [true, false]) {
    for (final route in ['/', AppRoutes.signIn, AppRoutes.borrowerHome]) {
      testWidgets(
        valid
            ? 'restores a validated session from $route'
            : 'clears an expired stored session from $route',
        (tester) async {
          tester.binding.platformDispatcher.defaultRouteNameTestValue = route;
          addTearDown(
            tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
          );
          FlutterSecureStorage.setMockInitialValues({
            'accessToken': 'stored-fixture-token',
          });
          addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
          final auth = AuthenticationService(
            networkService: NetworkService(
              client: MockClient((request) async {
                expect(request.url.path, '/api/auth/me');
                expect(
                  request.headers['authorization'],
                  'Bearer stored-fixture-token',
                );
                return valid
                    ? http.Response(
                        '{"id":"fixture","mobileNumber":"9590000000","fullName":"Test User"}',
                        200,
                      )
                    : http.Response(
                        '{"message":"Invalid or expired token"}',
                        401,
                      );
              }),
            ),
          );
          addTearDown(auth.close);
          await tester.pumpWidget(ETFLoansApp(authenticationService: auth));
          await tester.pumpAndSettle();
          const storage = FlutterSecureStorage();
          if (valid) {
            expect(find.byType(HomeScreen), findsOneWidget);
            final home = tester.element(find.byType(HomeScreen));
            expect(Navigator.of(home).canPop(), isFalse);
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(find.byType(HomeScreen), findsOneWidget);
            expect(
              await storage.read(key: 'accessToken'),
              'stored-fixture-token',
            );
          } else {
            if (route == AppRoutes.signIn || route == AppRoutes.borrowerHome) {
              expect(find.byType(LoginScreen), findsOneWidget);
            } else {
              expect(find.byType(WelcomeScreen), findsOneWidget);
            }
            expect(await storage.read(key: 'accessToken'), isNull);
          }
        },
      );
    }
  }

  testWidgets('OTP success and logout replace the previous route stack', (
    tester,
  ) async {
    const token = 'login-fixture-token';
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    var logoutCalls = 0;
    final auth = AuthenticationService(
      networkService: NetworkService(
        client: MockClient((request) async {
          switch (request.url.path) {
            case '/api/auth/password/login/start':
              return http.Response(
                '{"success":true,"challengeId":"fixture","expirySeconds":300,"resendAfterSeconds":30}',
                200,
              );
            case '/api/auth/password/login/verify':
              return http.Response(
                '{"success":true,"accessToken":"$token"}',
                200,
              );
            case '/api/auth/me':
              return http.Response(
                '{"id":"fixture","mobileNumber":"9100000020","fullName":"Test User"}',
                200,
              );
            case '/api/auth/logout':
              expect(request.headers['authorization'], 'Bearer $token');
              logoutCalls++;
              return http.Response('{}', 200);
            default:
              fail('Unexpected request to ${request.url.path}');
          }
        }),
      ),
    );
    addTearDown(auth.close);
    await tester.pumpWidget(ETFLoansApp(authenticationService: auth));
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.pushNamed<void>(AppRoutes.signIn));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, '9100000020');
    await tester.enterText(fields.last, 'fixture-password');
    final send = find.text('Send code');
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(navigator.canPop(), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(await BorrowerSession.read(), token);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    final signOut = find.text('Sign out');
    await tester.ensureVisible(signOut);
    await tester.tap(signOut);
    await tester.pumpAndSettle();
    expect(logoutCalls, 1);
    expect(await BorrowerSession.read(), isNull);
    expect(navigator.canPop(), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(HomeScreen, skipOffstage: false), findsNothing);
  });

  testWidgets('sign-in keeps legacy OTP available and opens recovery', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(theme: ThemeConfig.lightTheme, home: const LoginScreen()),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Password'), findsOneWidget);
    final legacy = find.text('Sign in without a password');
    await tester.ensureVisible(legacy);
    await tester.tap(legacy);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Password'), findsNothing);
    final recover = find.text('Forgot password');
    await tester.ensureVisible(recover);
    await tester.tap(recover);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid 10-digit mobile number'), findsOneWidget);
  });

  testWidgets('a mouse click on the OTP tiles refocuses the code field', (
    tester,
  ) async {
    final auth = _OtpService();
    addTearDown(auth.close);
    await tester.pumpWidget(
      MaterialApp(
        home: OtpVerificationScreen(
          mobileNumber: '9100000020',
          challengeId: 'initial',
          purpose: AuthPurpose.recovery,
          authenticationService: auth,
          secureStorage: _NoSessionStorage(),
          passwordScreen: (_) => const Scaffold(body: Text('Password setup')),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final finder = find.byType(TextField);
    final focus = tester.widget<TextField>(finder).focusNode!;
    focus.unfocus();
    await tester.pump();
    final target = tester.getRect(finder).centerRight - const Offset(12, 0);
    await tester.tapAt(target, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    tester.testTextInput.enterText('123456');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(auth.challengeIds, ['initial']);
    expect(find.text('Password setup'), findsOneWidget);
  });

  for (final width in [360.0, 390.0, 412.0]) {
    testWidgets(
      'password form at ${width.toInt()} px with large text and keyboard',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 820);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeConfig.lightTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: const AccountAccessScreen(flow: AccountAccess.resetPassword),
          ),
        );
        final fields = find.byType(TextFormField);
        await tester.ensureVisible(fields.first);
        await tester.enterText(fields.first, 'fixture-password');
        await tester.tap(find.byTooltip('Show password').first);
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).first)
              .obscureText,
          isFalse,
        );
        await tester.ensureVisible(fields.last);
        await tester.enterText(fields.last, 'different-password');
        final save = find.text('Save password');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.text('Passwords do not match'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'clicking either end of the OTP boxes accepts input during a 429 resend',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final resend = Completer<http.Response>();
      final verification = <Map<String, dynamic>>[];
      final service = AuthenticationService(
        networkService: NetworkService(
          client: MockClient((request) async {
            if (request.url.path.endsWith('/resend')) return resend.future;
            expect(request.url.path, endsWith('/recovery/verify'));
            verification.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response('{"grantToken":"fixture-grant"}', 200);
          }),
        ),
      );
      addTearDown(service.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeConfig.lightTheme,
          home: OtpVerificationScreen(
            mobileNumber: '9590000000',
            challengeId: 'initial',
            resendAfterSeconds: 0,
            purpose: AuthPurpose.recovery,
            authenticationService: service,
            secureStorage: _NoSessionStorage(),
            passwordScreen: (grant) => Scaffold(body: Text(grant)),
          ),
        ),
      );
      await tester.pump();
      final input = find.byType(TextField);
      final field = tester.widget<TextField>(input);
      final boxes = tester.getRect(input);
      field.focusNode!.unfocus();
      await tester.pump();
      await tester.tapAt(boxes.centerLeft + const Offset(30, 0));
      await tester.pump();
      expect(field.focusNode!.hasFocus, isTrue);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '12',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump();
      expect(field.controller!.text, '12');

      final resendButton = find.text('Resend code');
      await tester.ensureVisible(resendButton);
      await tester.tap(resendButton);
      await tester.pump();
      field.focusNode!.unfocus();
      await tester.pump();
      await tester.ensureVisible(input);
      await tester.tapAt(
        tester.getRect(input).centerRight - const Offset(30, 0),
      );
      await tester.pump();
      expect(field.focusNode!.hasFocus, isTrue);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '654321',
          selection: TextSelection.collapsed(offset: 6),
        ),
      );
      await tester.pump();
      expect(verification, isEmpty);

      resend.complete(http.Response('{"message":"Rate limited"}', 429));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(verification.single['otp'], '654321');
      expect(verification.single['challengeId'], 'initial');
      expect(find.text('fixture-grant'), findsOneWidget);
    },
  );

  testWidgets('registration does not confirm SMS delivery and can return to sign in', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeConfig.lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => OtpVerificationScreen(
                    mobileNumber: '9590000000',
                    challengeId: 'initial',
                    resendAfterSeconds: 0,
                    purpose: AuthPurpose.registration,
                    passwordScreen: (_) => const SizedBox.shrink(),
                  ),
                ),
              ),
              child: const Text('Sign in screen'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Sign in screen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Requested for '), findsOneWidget);
    expect(find.text('Sent to '), findsNothing);
    await tester.tap(find.text('Already have an account? Sign in'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Sign in screen'), findsOneWidget);
  });

  testWidgets(
    'recovery OTP verifies the replacement challenge and issues no session',
    (tester) async {
      final service = _OtpService();
      addTearDown(service.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeConfig.lightTheme,
          home: OtpVerificationScreen(
            mobileNumber: '9590000000',
            challengeId: 'initial',
            resendAfterSeconds: 0,
            purpose: AuthPurpose.recovery,
            authenticationService: service,
            secureStorage: _NoSessionStorage(),
            passwordScreen: (grant) => Scaffold(body: Text(grant)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 700));
      final resend = find.text('Resend code');
      await tester.ensureVisible(resend);
      await tester.tap(resend);
      await tester.pump();
      await tester.enterText(find.byType(TextField), '654321');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('fixture-grant'), findsOneWidget);
      expect(service.challengeIds, ['replacement']);
    },
  );
}
