enum BorrowerNoticeKind {
  loanStatus,
  emiReminder,
  eligibility,
  paymentSucceeded,
  paymentFailed,
  paymentPending,
  loanClosed,
}

class BorrowerInboxEntry {
  const BorrowerInboxEntry({
    required this.id,
    required this.kind,
    required this.title,
    required this.message,
    required this.createdAt,
    this.readAt,
  });

  final String id;
  final BorrowerNoticeKind kind;
  final String title;
  final String message;
  final DateTime createdAt;
  final DateTime? readAt;
}
