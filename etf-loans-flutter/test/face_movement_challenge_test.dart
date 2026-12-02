import 'package:etf_loans/features/verification/face_verification_screen.dart';
import 'package:etf_loans/features/verification/face_movement_challenge.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/features/verification/verification_service.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('backgrounding releases a live camera before capture', (
    tester,
  ) async {
    final session = _Session();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeConfig.lightTheme,
        home: LiveFaceVerificationScreen(
          openSession: () async => session,
          onSessionExpired: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Capture'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(session.closeCount, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Capture'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(session.closeCount, 1);
  });
  test(
    'requires a centered face, requested movement and a centered capture',
    () {
      final challenge = FaceMovementChallenge(moveUp: true);
      const centered = (x: .5, y: .46, scale: .2);
      expect(
        () => challenge.observe(null, detectorAvailable: true),
        throwsA(VerificationIssue.facePosition),
      );
      challenge.observe(centered, detectorAvailable: true);
      expect(challenge.instruction, contains('up'));
      expect(
        () => challenge.observe(centered, detectorAvailable: true),
        throwsA(VerificationIssue.facePosition),
      );
      expect(challenge.readyToCapture, isFalse);
      challenge.observe((x: .5, y: .32, scale: .2), detectorAvailable: true);
      expect(challenge.readyToCapture, isTrue);
      expect(
        () => challenge.observe((
          x: .1,
          y: .46,
          scale: .2,
        ), detectorAvailable: true),
        throwsA(VerificationIssue.facePosition),
      );
      challenge.observe(centered, detectorAvailable: true);
    },
  );

  test('keeps guided steps available where a detector is unavailable', () {
    final challenge = FaceMovementChallenge(moveUp: false);
    challenge.observe(null, detectorAvailable: false);
    expect(challenge.instruction, contains('down'));
    expect(challenge.readyToCapture, isFalse);
    challenge.observe(null, detectorAvailable: false);
    expect(challenge.readyToCapture, isTrue);
  });
}

class _Session implements FaceVerificationSession {
  int closeCount = 0;

  @override
  int? get textureId => null;

  @override
  Future<FaceVerificationResult> captureAndVerify() async =>
      throw StateError('Capture was cancelled');

  @override
  void close() => closeCount++;
}
