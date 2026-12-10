import 'package:etf_loans/features/loan_application/loan_servicing.dart';
import 'package:flutter_test/flutter_test.dart';

class ServicingFixture implements LoanServicingService {
  ServicingFixture(this.token, {this.approvedLimitPaise, this.overview});

  final String token;
  final int? approvedLimitPaise;
  final Future<ServicingOverview> Function()? overview;

  @override
  Future<ServicingOverview> loadServicing(String token) async {
    expect(token, this.token);
    if (overview case final load?) return load();
    return ServicingOverview.fromJson({
      'approvedLimitPaise': approvedLimitPaise,
      'availablePaise': approvedLimitPaise,
      'reservedPaise': 0,
      'outstandingPrincipalPaise': 0,
      'hasExposure': false,
      'history': [],
    });
  }

  @override
  Future<ServicedLoan> loadLoan(String token, String id) =>
      throw UnsupportedError('No active loan in this fixture');
}
