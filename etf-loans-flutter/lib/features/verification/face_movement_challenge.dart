import 'package:etf_loans/features/verification/verification_service.dart';

typedef FacePosition = ({double x, double y, double scale});
typedef FaceObservation = ({bool detectorAvailable, FacePosition? face});

class FaceMovementChallenge {
  FaceMovementChallenge({required this.moveUp});

  final bool moveUp;
  int _step = 0;
  double? _startY;

  bool get readyToCapture => _step == 2;

  String get instruction => switch (_step) {
    0 => 'Center your face in the oval and look at the camera.',
    1 =>
      'Move your head slightly ${moveUp ? 'up' : 'down'} while still looking at the camera.',
    _ => 'Return to the center, hold still, then capture.',
  };

  void observe(FacePosition? face, {required bool detectorAvailable}) {
    if (detectorAvailable) {
      if (face == null ||
          face.scale < .08 ||
          face.scale > .42 ||
          (face.x - .5).abs() > .25 ||
          (_step != 1 && (face.y - .46).abs() > .22)) {
        throw VerificationIssue.facePosition;
      }
      if (_step == 1 && _startY != null) {
        final movement = moveUp ? _startY! - face.y : face.y - _startY!;
        if (movement < .07) throw VerificationIssue.facePosition;
      }
      if (_step == 0) _startY = face.y;
    }
    if (_step < 2) _step++;
  }
}
