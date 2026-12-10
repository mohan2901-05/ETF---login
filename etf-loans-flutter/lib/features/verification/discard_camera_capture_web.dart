import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';

import 'package:etf_loans/features/verification/face_movement_challenge.dart';

@JS('URL.revokeObjectURL')
external void _revokeObjectUrl(JSString url);

void discardCameraCapture(String path) => _revokeObjectUrl(path.toJS);

@JS('fetch')
external JSPromise<_BlobResponse> _fetch(JSString url);

extension type _BlobResponse._(JSObject value) implements JSObject {
  external JSPromise<JSObject> blob();
}

@JS('FaceDetector')
extension type _FaceDetector._(JSObject value) implements JSObject {
  external factory _FaceDetector();
  external JSPromise<JSArray<_DetectedFace>> detect(JSObject image);
}

extension type _DetectedFace._(JSObject value) implements JSObject {
  external _FaceBox get boundingBox;
}

extension type _FaceBox._(JSObject value) implements JSObject {
  external double get x;
  external double get y;
  external double get width;
  external double get height;
}

Future<FaceObservation> observeWebFace(
  String path,
  double width,
  double height,
) async {
  const unavailable = (detectorAvailable: false, face: null);
  if (!path.startsWith('blob:') || !globalContext.has('FaceDetector'))
    return unavailable;
  try {
    final response = await _fetch(path.toJS).toDart;
    final blob = await response.blob().toDart;
    final faces = (await _FaceDetector().detect(blob).toDart).toDart;
    if (faces.length != 1) return (detectorAvailable: true, face: null);
    final box = faces.single.boundingBox;
    return (
      detectorAvailable: true,
      face: (
        x: (box.x + box.width / 2) / width,
        y: (box.y + box.height * .35) / height,
        scale: box.width * .45 / min(width, height),
      ),
    );
  } catch (_) {
    // The interface can exist without an operating-system detector.
    return unavailable;
  }
}
