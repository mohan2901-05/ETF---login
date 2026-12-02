import 'dart:async';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:etf_loans/features/verification/android_face_frame.dart';
import 'package:etf_loans/features/verification/face_movement_challenge.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/features/verification/verification_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'discard_camera_capture.dart'
    if (dart.library.js_interop) 'discard_camera_capture_web.dart';

class CameraFaceSession implements GuidedFaceSession {
  CameraFaceSession._(this._controller, this._verify);

  final CameraController _controller;
  final Future<FaceVerificationResult> Function(bool Function()) _verify;
  bool _closed = false;
  bool _capturing = false;
  bool _guidedOnly = false;
  int _streamFrames = 0;
  int? _challengeRotation;
  Completer<_CameraFrame?>? _frame;
  static bool get _usesAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final _challenge = FaceMovementChallenge(
    moveUp: Random.secure().nextBool(),
    requireReturnToStart: _usesAndroid,
  );
  static const _positionChannel = MethodChannel('etf_loans/face_position');

  static Future<CameraFaceSession> open(
    Future<FaceVerificationResult> Function(bool Function()) verify,
  ) async {
    CameraController? controller;
    try {
      final cameras = await availableCameras();
      final front = cameras.where(
        (camera) => camera.lensDirection == CameraLensDirection.front,
      );
      if (front.isEmpty && (!kIsWeb || cameras.isEmpty))
        throw VerificationIssue.unavailable;
      controller = CameraController(
        front.isEmpty ? cameras.first : front.first,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      return CameraFaceSession._(controller, verify);
    } on CameraException catch (error) {
      if (controller != null) await _dispose(controller);
      if (error.code.startsWith('CameraAccessDenied') ||
          error.code == 'CameraAccessRestricted' ||
          error.code == 'permissionDenied') {
        throw VerificationIssue.permissionDenied;
      }
      throw VerificationIssue.unavailable;
    } catch (_) {
      if (controller != null) await _dispose(controller);
      throw VerificationIssue.unavailable;
    }
  }

  @override
  int? get textureId => null;

  @override
  Widget buildPreview() => CameraPreview(_controller);

  @override
  String get instruction => _challenge.instruction;

  @override
  bool get readyToCapture => _challenge.readyToCapture;

  @override
  bool get guidedOnly => _guidedOnly;

  @override
  Future<void> checkPosition() => _observeCapture();

  @override
  Future<FaceVerificationResult> captureAndVerify() async {
    if (!readyToCapture) throw VerificationIssue.facePosition;
    await _observeCapture();
    if (_closed) throw VerificationIssue.unavailable;
    if (_usesAndroid)
      _diagnose('capture accepted; requesting synthetic result');
    final result = await _verify(() => _closed);
    if (_usesAndroid) _diagnose('synthetic result: ${result.status.name}');
    return result;
  }

  Future<void> _observeCapture() async {
    if (_closed || _capturing) throw VerificationIssue.unavailable;
    _capturing = true;
    try {
      final observation = kIsWeb ? await _captureWeb() : await _captureFrame();
      if (_closed) throw VerificationIssue.unavailable;
      _guidedOnly = _guidedOnly || !observation.detectorAvailable;
      _challenge.observe(observation.face, detectorAvailable: !_guidedOnly);
    } finally {
      _capturing = false;
    }
  }

  Future<FaceObservation> _captureWeb() async {
    final photo = await _controller.takePicture();
    try {
      final size = _controller.value.previewSize;
      if (size == null ||
          size.shortestSide < 240 ||
          await photo.length() == 0) {
        throw VerificationIssue.poorCapture;
      }
      return await observeWebFace(photo.path, size.width, size.height);
    } finally {
      discardCameraCapture(photo.path);
    }
  }

  Future<FaceObservation> _captureFrame() async {
    if (!_controller.supportsImageStreaming())
      throw VerificationIssue.unavailable;
    if (!_usesAndroid) {
      final frame = _frame = Completer<_CameraFrame?>();
      try {
        await _controller.startImageStream((image) {
          if (!frame.isCompleted) frame.complete(_downsample(image));
        });
        final sample = await frame.future.timeout(
          const Duration(seconds: 4),
          onTimeout: () => null,
        );
        if (sample == null) throw VerificationIssue.poorCapture;
        sample.discard();
      } finally {
        _frame = null;
        if (!_closed && _controller.value.isStreamingImages)
          await _controller.stopImageStream();
      }
      return (detectorAvailable: false, face: null);
    }

    // Binding CameraX analysis can restart the preview pipeline. Keep the
    // analyzer bound across the challenge and ignore its opening frames.
    if (!_controller.value.isStreamingImages) {
      _streamFrames = 0;
      await _controller.startImageStream((image) {
        final waiting = _frame;
        if (!_closed &&
            ++_streamFrames > 4 &&
            waiting != null &&
            !waiting.isCompleted) {
          waiting.complete(_downsample(image));
        }
      });
    }
    final rotation = _rotation;
    _checkOrientation(rotation);
    _diagnose('sampling upright frames at rotation $rotation');

    final elapsed = Stopwatch()..start();
    const budget = Duration(seconds: 4);
    VerificationIssue issue = VerificationIssue.facePosition;
    FacePosition? previous;
    for (var i = 0; i < 6 && elapsed.elapsed < budget; i++) {
      if (i != 0) await Future<void>.delayed(const Duration(milliseconds: 90));
      if (_closed) throw VerificationIssue.unavailable;
      final remaining = budget - elapsed.elapsed;
      if (remaining <= Duration.zero) break;
      final sample = await _nextFrame(remaining);
      if (sample == null) {
        issue = VerificationIssue.poorCapture;
        previous = null;
        continue;
      }
      List<double>? position;
      try {
        if (_closed) throw VerificationIssue.unavailable;
        _checkOrientation(rotation);
        position = await _positionChannel
            .invokeListMethod<double>('detect', {
              'luminance': sample.luminance,
              'width': sample.width,
              'height': sample.height,
              'rotation': rotation,
            })
            .timeout(budget - elapsed.elapsed);
      } finally {
        sample.discard();
      }
      if (_closed) throw VerificationIssue.unavailable;
      _checkOrientation(rotation);
      final face = position == null
          ? null
          : (x: position[0], y: position[1], scale: position[2]);
      try {
        _challenge.validate(face);
      } on VerificationIssue catch (failure) {
        issue = failure;
        previous = null;
        continue;
      }
      if (previous != null && stableFacePosition(previous, face!)) {
        _challengeRotation = rotation;
        return (detectorAvailable: true, face: face);
      }
      previous = face;
      issue = VerificationIssue.facePosition;
    }
    _diagnose('check rejected: ${issue.name}');
    throw issue;
  }

  int get _rotation => androidFrontFrameRotation(
    _controller.description.sensorOrientation,
    _controller.value.deviceOrientation,
  );

  void _checkOrientation(int sampleRotation) {
    if (_rotation != sampleRotation ||
        (_challengeRotation != null && _challengeRotation != sampleRotation)) {
      _challenge.reset();
      _challengeRotation = null;
      throw VerificationIssue.orientationChanged;
    }
  }

  Future<_CameraFrame?> _nextFrame(Duration timeout) async {
    final frame = _frame = Completer<_CameraFrame?>();
    try {
      return await frame.future.timeout(timeout);
    } finally {
      _frame = null;
    }
  }

  static _CameraFrame? _downsample(CameraImage image) {
    if (image.width < 240 || image.height < 240 || image.planes.isEmpty)
      return null;
    final luminance = image.planes.first;
    final stride = luminance.bytesPerPixel ?? 1;
    if (_usesAndroid) {
      if (!usableFaceLuminance(
        luminance.bytes,
        image.width,
        image.height,
        luminance.bytesPerRow,
        stride,
      ))
        return null;
    } else {
      var total = 0;
      var samples = 0;
      for (var y = image.height ~/ 4; y < image.height * 3 ~/ 4; y += 16) {
        for (var x = image.width ~/ 4; x < image.width * 3 ~/ 4; x += 16) {
          final offset = y * luminance.bytesPerRow + x * stride;
          if (offset >= luminance.bytes.length) continue;
          total += luminance.bytes[offset];
          samples++;
        }
      }
      if (samples == 0 || total < 28 * samples || total > 235 * samples)
        return null;
    }
    final longest = max(image.width, image.height);
    final halfSize = _usesAndroid ? 160 : 100;
    final width = (image.width * halfSize ~/ longest) * 2;
    final height = (image.height * halfSize ~/ longest) * 2;
    final pixels = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      final row = (y * image.height ~/ height) * luminance.bytesPerRow;
      for (var x = 0; x < width; x++) {
        final offset = row + (x * image.width ~/ width) * stride;
        if (offset >= luminance.bytes.length) {
          pixels.fillRange(0, pixels.length, 0);
          return null;
        }
        pixels[y * width + x] = luminance.bytes[offset];
      }
    }
    return _CameraFrame(width, height, pixels);
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    if (_frame case final frame? when !frame.isCompleted) frame.complete(null);
    unawaited(_dispose(_controller));
  }

  static Future<void> _dispose(CameraController controller) async {
    try {
      await controller.dispose();
    } on CameraException {
      // The operating system may already have detached the camera.
    }
  }

  static void _diagnose(String message) {
    if (kDebugMode) debugPrint('QA05Selfie $message');
  }
}

class _CameraFrame {
  const _CameraFrame(this.width, this.height, this.luminance);

  final int width;
  final int height;
  final Uint8List luminance;

  void discard() => luminance.fillRange(0, luminance.length, 0);
}
