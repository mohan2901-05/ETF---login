import 'dart:async';
import 'dart:math';

import 'package:camera/camera.dart';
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
  Completer<_CameraFrame?>? _frame;
  final _challenge = FaceMovementChallenge(moveUp: Random.secure().nextBool());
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
    return _verify(() => _closed);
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
    final frame = _frame = Completer<_CameraFrame?>();
    _CameraFrame? sample;
    try {
      await _controller.startImageStream((image) {
        if (!frame.isCompleted) frame.complete(_downsample(image));
      });
      sample = await frame.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () => null,
      );
    } finally {
      _frame = null;
      if (!_closed && _controller.value.isStreamingImages)
        await _controller.stopImageStream();
    }
    if (_closed) throw VerificationIssue.unavailable;
    if (sample == null) throw VerificationIssue.poorCapture;
    if (defaultTargetPlatform != TargetPlatform.android) {
      return (detectorAvailable: false, face: null);
    }
    final deviceRotation = switch (_controller.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final position = await _positionChannel.invokeListMethod<double>('detect', {
      'luminance': sample.luminance,
      'width': sample.width,
      'height': sample.height,
      'rotation':
          (_controller.description.sensorOrientation + deviceRotation) % 360,
    });
    return (
      detectorAvailable: true,
      face: position == null
          ? null
          : (x: position[0], y: position[1], scale: position[2]),
    );
  }

  static _CameraFrame? _downsample(CameraImage image) {
    if (image.width < 240 || image.height < 240 || image.planes.isEmpty)
      return null;
    final luminance = image.planes.first;
    final stride = luminance.bytesPerPixel ?? 1;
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
    final longest = max(image.width, image.height);
    final width = (image.width * 100 ~/ longest) * 2;
    final height = (image.height * 100 ~/ longest) * 2;
    final pixels = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      final row = (y * image.height ~/ height) * luminance.bytesPerRow;
      for (var x = 0; x < width; x++) {
        final offset = row + (x * image.width ~/ width) * stride;
        if (offset >= luminance.bytes.length) return null;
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
}

class _CameraFrame {
  const _CameraFrame(this.width, this.height, this.luminance);

  final int width;
  final int height;
  final Uint8List luminance;
}
