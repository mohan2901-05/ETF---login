import 'package:etf_loans/features/verification/verification_service.dart';

typedef FacePosition = ({double x, double y, double scale});
typedef FaceObservation = ({bool detectorAvailable, FacePosition? face});

class FaceMovementChallenge {
  FaceMovementChallenge({
    required this.moveUp,
    this.requireReturnToStart = false,
  });

  final bool moveUp;
  final bool requireReturnToStart;
  int _step = 0;
  FacePosition? _start;

  bool get readyToCapture => _step == 2;

  String get instruction => switch (_step) {
    0 => 'Center your face in the oval and look at the camera.',
    1 when requireReturnToStart =>
      'Slide your head ${moveUp ? 'toward the top' : 'toward the bottom'} of the screen. Look straight at the camera and hold there while you check.',
    1 =>
      'Move your head slightly ${moveUp ? 'up' : 'down'} while still looking at the camera.',
    _ => 'Return to the center, hold still, then capture.',
  };

  void reset() {
    _step = 0;
    _start = null;
  }

  void observe(FacePosition? face, {required bool detectorAvailable}) {
    if (detectorAvailable) {
      validate(face);
      if (_step == 0) _start = face;
    }
    if (_step < 2) _step++;
  }

  void validate(FacePosition? face) {
    if (face == null ||
        !face.x.isFinite ||
        !face.y.isFinite ||
        !face.scale.isFinite ||
        face.y < 0 ||
        face.y > 1 ||
        face.scale < .08 ||
        face.scale > .42 ||
        (face.x - .5).abs() > .25 ||
        (_step != 1 && (face.y - .46).abs() > .22)) {
      throw VerificationIssue.facePosition;
    }
    final start = _start;
    if (start == null) return;
    if (_step == 1) {
      final movement = moveUp ? start.y - face.y : face.y - start.y;
      if (movement < .07) {
        throw requireReturnToStart
            ? VerificationIssue.wrongMovement
            : VerificationIssue.facePosition;
      }
    }
    if (requireReturnToStart &&
        _step == 2 &&
        ((start.y - face.y).abs() > .055 || (start.x - face.x).abs() > .08)) {
      throw VerificationIssue.returnToStart;
    }
  }
}
