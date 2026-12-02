import 'dart:typed_data';

import 'package:etf_loans/features/verification/face_movement_challenge.dart';
import 'package:flutter/services.dart';

// Use the same clockwise raw-buffer convention as the camera plugin's
// device-orientation events. Front preview mirroring only reverses X.
int androidFrontFrameRotation(int sensor, DeviceOrientation device) =>
    (sensor +
        switch (device) {
          DeviceOrientation.portraitUp => 0,
          DeviceOrientation.landscapeLeft => 90,
          DeviceOrientation.portraitDown => 180,
          DeviceOrientation.landscapeRight => 270,
        }) %
    360;

bool stableFacePosition(FacePosition first, FacePosition second) =>
    (first.x - second.x).abs() <= .035 &&
    (first.y - second.y).abs() <= .035 &&
    (first.scale - second.scale).abs() <= .04;

bool usableFaceLuminance(
  Uint8List bytes,
  int width,
  int height,
  int rowStride,
  int pixelStride,
) {
  if (width < 240 ||
      height < 240 ||
      pixelStride <= 0 ||
      rowStride < (width - 1) * pixelStride + 1 ||
      bytes.length <= (height - 1) * rowStride + (width - 1) * pixelStride) {
    return false;
  }
  final histogram = List<int>.filled(256, 0);
  var sum = 0;
  var count = 0;
  for (var y = height ~/ 4; y < height * 3 ~/ 4; y += 16) {
    for (var x = width ~/ 4; x < width * 3 ~/ 4; x += 16) {
      final sample = bytes[y * rowStride + x * pixelStride];
      histogram[sample]++;
      sum += sample;
      count++;
    }
  }
  int percentile(int percent) {
    final rank = (count * percent + 99) ~/ 100;
    var seen = 0;
    for (var i = 0; i < histogram.length; i++) {
      seen += histogram[i];
      if (seen >= rank) return i;
    }
    return histogram.length - 1;
  }

  // Keep the original exposure bounds. Reject a mostly dark center even if
  // a few bright pixels raise its mean, and reject flat or clipped frames.
  return sum >= 28 * count &&
      sum <= 235 * count &&
      percentile(50) >= 40 &&
      percentile(50) <= 225 &&
      percentile(90) - percentile(10) >= 24;
}
