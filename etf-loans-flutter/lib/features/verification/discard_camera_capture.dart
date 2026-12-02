import 'package:etf_loans/features/verification/face_movement_challenge.dart';

void discardCameraCapture(String path) {}

Future<FaceObservation> observeWebFace(
  String path,
  double width,
  double height,
) async => (detectorAvailable: false, face: null);
