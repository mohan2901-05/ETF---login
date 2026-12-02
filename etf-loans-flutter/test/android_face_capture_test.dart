import 'dart:async';
import 'dart:typed_data';

import 'package:etf_loans/features/verification/android_face_frame.dart';
import 'package:etf_loans/features/verification/face_movement_challenge.dart';
import 'package:etf_loans/features/verification/face_verification_screen.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/features/verification/verification_service.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rejects poor exposure that a mean-only test can miss', () {
    const width = 320, height = 240, stride = 336;
    Uint8List frame(int Function(int) brightness) => Uint8List.fromList(
      List.generate(height * stride, (index) => brightness(index % stride)),
    );
    bool check(Uint8List bytes) =>
        usableFaceLuminance(bytes, width, height, stride, 1);
    expect(check(frame((x) => x < 160 ? 80 : 140)), isTrue);
    expect(check(frame((x) => x < 208 ? 20 : 200)), isFalse);
    expect(check(frame((x) => x < 112 ? 90 : 253)), isFalse);
    expect(check(frame((x) => 110)), isFalse);
    expect(check(Uint8List(200)), isFalse);
  });

  test(
    'uses the front sensor rotation and requires agreeing face positions',
    () {
      expect(androidFrontFrameRotation(270, DeviceOrientation.portraitUp), 270);
      expect(
        androidFrontFrameRotation(270, DeviceOrientation.landscapeLeft),
        0,
      );
      expect(
        androidFrontFrameRotation(270, DeviceOrientation.portraitDown),
        90,
      );
      expect(
        androidFrontFrameRotation(270, DeviceOrientation.landscapeRight),
        180,
      );
      const first = (x: .48, y: .38, scale: .2);
      expect(stableFacePosition(first, (x: .49, y: .39, scale: .21)), isTrue);
      expect(stableFacePosition(first, (x: .48, y: .45, scale: .2)), isFalse);
    },
  );

  for (final up in [true, false]) {
    test(
      'rejects opposite motion and requires recentering after ${up ? 'up' : 'down'}',
      () {
        final challenge = FaceMovementChallenge(
          moveUp: up,
          requireReturnToStart: true,
        );
        const start = (x: .48, y: .46, scale: .20);
        challenge.observe(start, detectorAvailable: true);
        expect(challenge.instruction, contains(up ? 'top' : 'bottom'));
        expect(
          () => challenge.observe((
            x: .48,
            y: up ? .55 : .37,
            scale: .20,
          ), detectorAvailable: true),
          throwsA(VerificationIssue.wrongMovement),
        );
        expect(challenge.readyToCapture, isFalse);
        final moved = (x: .48, y: up ? .37 : .55, scale: .20);
        challenge.observe(moved, detectorAvailable: true);
        expect(challenge.readyToCapture, isTrue);
        expect(
          () => challenge.observe(moved, detectorAvailable: true),
          throwsA(VerificationIssue.returnToStart),
        );
        challenge.observe(start, detectorAvailable: true);
        challenge.reset();
        expect(challenge.readyToCapture, isFalse);
      },
    );
  }

  testWidgets('cancellation closes the session and suppresses a late result', (
    tester,
  ) async {
    final completion = Completer<FaceVerificationResult>();
    final session = _Session(() => completion.future);
    await _openSession(tester, session);
    await tester.ensureVisible(find.text('Capture'));
    await tester.tap(find.text('Capture'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    completion.complete(
      const FaceVerificationResult(
        status: VerificationStatus.completed,
        synthetic: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(session.closeCount, 1);
    expect(find.text('Face verification result'), findsNothing);
  });

  testWidgets('an expired offer closes the camera and prevents a retry', (
    tester,
  ) async {
    final session = _Session(() async => throw VerificationIssue.expired);
    await _openSession(tester, session);
    await tester.ensureVisible(find.text('Capture'));
    await tester.tap(find.text('Capture'));
    await tester.pumpAndSettle();
    expect(session.closeCount, 1);
    expect(find.textContaining('This offer expired.'), findsOneWidget);
    expect(find.text('Capture'), findsNothing);
    expect(find.text('Try again'), findsNothing);
  });
}

class _Session implements FaceVerificationSession {
  _Session(this.capture);
  final Future<FaceVerificationResult> Function() capture;
  int closeCount = 0;

  @override
  int? get textureId => null;

  @override
  Future<FaceVerificationResult> captureAndVerify() => capture();

  @override
  void close() => closeCount++;
}

Future<void> _openSession(
  WidgetTester tester,
  FaceVerificationSession session,
) async {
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
}
