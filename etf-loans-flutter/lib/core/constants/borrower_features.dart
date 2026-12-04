class BorrowerFeatures {
  static const loanAcceptance = bool.fromEnvironment(
    'SYNTHETIC_LOAN_ACCEPTANCE',
  );
  static const loanServicing = bool.fromEnvironment('SYNTHETIC_LOAN_SERVICING');
  static const payments =
      loanServicing && bool.fromEnvironment('SYNTHETIC_PAYMENTS');
}
