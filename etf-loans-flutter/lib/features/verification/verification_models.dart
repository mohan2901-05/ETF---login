enum VerificationKind {
  pan('PAN'),
  aadhaar('Aadhaar'),
  face('Face verification'),
  address('Address and work'),
  bank('Bank account');

  const VerificationKind(this.label);
  final String label;
}

enum VerificationStatus {
  pending('Pending'),
  completed('Completed'),
  failed('Failed'),
  unavailable('Unavailable');

  const VerificationStatus(this.label);
  final String label;
}

class VerificationCheck {
  const VerificationCheck(
    this.status, {
    this.canStart = false,
    this.evidence,
    this.maskedReference,
  });

  final VerificationStatus status;
  final bool canStart;
  final String? evidence;
  final String? maskedReference;
}

class FaceVerificationResult {
  const FaceVerificationResult({
    required this.status,
    this.canRetry = false,
    this.synthetic = false,
  });

  final VerificationStatus status;
  final bool canRetry;
  final bool synthetic;
}
