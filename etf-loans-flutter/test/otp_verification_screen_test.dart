import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:etf_loans/features/authentication/screens/otp_verification_screen.dart';

class _FakeSecureStorage implements SecureStorage {
  final Map<String, String> _data = {};
  @override
  Future<void> write({required String key, required String value}) async {
    _data[key] = value;
  }
}

void main() {
  group('OtpVerificationScreen', () {
    testWidgets('reduced motion preserves the full resend cooldown', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: OtpVerificationScreen(
            mobileNumber: '+91 98765 12345',
            resendAfterSeconds: 10,
            secureStorage: _FakeSecureStorage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Resend in 0:08'), findsOneWidget);
      expect(find.text('Resend code'), findsNothing);
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('Resend code'), findsOneWidget);
    });

    testWidgets('renders OTP verification title', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: OtpVerificationScreen(
            mobileNumber: '+91 98765 12345',
            secureStorage: _FakeSecureStorage(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Enter the code'), findsOneWidget);
    });

    testWidgets('renders mobile number display', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: OtpVerificationScreen(
            mobileNumber: '+91 98765 12345',
            secureStorage: _FakeSecureStorage(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('+91 98765 12345'), findsOneWidget);
    });
  });
}
