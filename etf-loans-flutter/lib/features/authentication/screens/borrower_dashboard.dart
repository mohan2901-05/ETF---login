import 'package:etf_loans/features/eligibility/eligibility_models.dart';
import 'package:etf_loans/features/loan_application/loan_amount_format.dart';
import 'package:etf_loans/features/loan_application/loan_servicing.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/shared/widgets/borrower_detail_row.dart';
import 'package:etf_loans/shared/widgets/brand_card.dart';
import 'package:etf_loans/shared/widgets/custom_widgets.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

// Hallmark app screen. The borrowing limit leads the reference's two-column layout.
class BorrowerDashboard extends StatelessWidget {
  const BorrowerDashboard({
    required this.name,
    required this.loading,
    required this.hasProfile,
    required this.assessment,
    required this.loadFailed,
    required this.onRetry,
    required this.onDetails,
    required this.onProfile,
    required this.onRepayments,
    this.onLoan,
    this.verification,
    this.servicing,
    this.servicingLoading = false,
    this.servicingFailed = false,
    this.onRetryServicing,
    this.servicingError,
    this.repayment,
    this.repaymentError,
    this.onViewActivity,
    this.onPay,
    this.onPaymentStatus,
    this.loadError,
    this.onNotifications,
    super.key,
  });

  final String name;
  final bool loading;
  final bool hasProfile;
  final EligibilityAssessment? assessment;
  final bool loadFailed;
  final VoidCallback onRetry;
  final VoidCallback? onDetails;
  final VoidCallback? onProfile;
  final VoidCallback onRepayments;
  final VoidCallback? onLoan;
  final Widget? verification;
  final ServicingOverview? servicing;
  final bool servicingLoading;
  final bool servicingFailed;
  final VoidCallback? onRetryServicing;
  final String? servicingError;
  final ServicedLoan? repayment;
  final String? repaymentError;
  final VoidCallback? onViewActivity;
  final VoidCallback? onPay;
  final VoidCallback? onPaymentStatus;
  final String? loadError;
  final VoidCallback? onNotifications;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, viewport) {
      final wide =
          viewport.maxWidth >= 900 &&
          viewport.maxWidth >= MediaQuery.textScalerOf(context).scale(16) * 52;
      return Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1200),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      wide ? 48 : 20,
                      20,
                      wide ? 48 : 20,
                      36,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Welcome',
                          style: TextStyle(color: ThemeConfig.mutedText),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                name,
                                style: _heading(wide ? 36 : 28),
                              ),
                            ),
                            if (onNotifications != null)
                              IconButton(
                                tooltip: 'Notifications',
                                onPressed: onNotifications,
                                icon: const Icon(
                                  Icons.notifications_none_outlined,
                                ),
                              )
                            else
                              const Tooltip(
                                message: 'Notifications are not available yet',
                                child: ExcludeSemantics(
                                  child: Icon(
                                    Icons.notifications_none_outlined,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 28),
                        if (assessment?.synthetic == true) ...[
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              color: ThemeConfig.tintGreen,
                              borderRadius: BorderRadius.all(
                                Radius.circular(ThemeConfig.radiusBase),
                              ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                'Demo eligibility. The amounts and verification results use synthetic data.',
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                        ],
                        if (wide)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 7, child: _overview(wide)),
                              const SizedBox(width: 26),
                              Expanded(flex: 5, child: _actions()),
                            ],
                          )
                        else ...[
                          _overview(wide),
                          const SizedBox(height: 18),
                          _actions(),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _overview(bool wide) {
    final account = servicing;
    final activity = account?.dashboardActivity;
    final limit = servicingFailed
        ? null
        : account == null
        ? assessment?.offer?.approvedLimitPaise
        : account.availablePaise;
    final approved = account?.approvedLimitPaise;
    final reserved = account?.reservedPaise ?? 0;
    final outstanding = account?.outstandingPrincipalPaise ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: ThemeConfig.heroGradientMobile,
            borderRadius: BorderRadius.circular(wide ? 32 : 24),
          ),
          child: Padding(
            padding: EdgeInsets.all(wide ? 36 : 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  servicingFailed
                      ? 'Credit balance'
                      : account?.hasExposure == true
                      ? 'Unused credit'
                      : account == null
                      ? 'Current eligible limit'
                      : 'Available to borrow',
                  style: const TextStyle(color: ThemeConfig.onDeepMuted),
                ),
                const SizedBox(height: 8),
                if (loading || (account == null && servicingLoading))
                  const LinearProgressIndicator(
                    semanticsLabel: 'Loading eligibility',
                  )
                else if (limit != null)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      formatLoanAmount(limit),
                      maxLines: 1,
                      softWrap: false,
                      style: _heading(
                        wide ? 58 : 40,
                        color: ThemeConfig.onDeep,
                      ),
                    ),
                  )
                else
                  Text(
                    servicingFailed
                        ? 'Loan balances unavailable'
                        : _eligibilityMessage,
                    style: _heading(23, color: ThemeConfig.onDeep),
                  ),
                if (account != null) ...[
                  if (approved != null && approved > 0) ...[
                    const SizedBox(height: 14),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(
                        ThemeConfig.radiusPill,
                      ),
                      child: LinearProgressIndicator(
                        value: ((reserved + outstanding) / approved).clamp(
                          0.0,
                          1.0,
                        ),
                        minHeight: 7,
                        backgroundColor: ThemeConfig.onDeepMuted.withValues(
                          alpha: .28,
                        ),
                        color: ThemeConfig.onDeepMuted,
                        semanticsLabel: 'Credit in use',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${formatLoanAmount(reserved + outstanding)} in use of ${formatLoanAmount(approved)}',
                      style: const TextStyle(color: ThemeConfig.onDeepMuted),
                    ),
                  ],
                  if (reserved > 0)
                    Text(
                      '${formatLoanAmount(reserved)} reserved for your application',
                      style: const TextStyle(color: ThemeConfig.onDeepMuted),
                    ),
                  if (outstanding > 0)
                    Text(
                      '${formatLoanAmount(outstanding)} outstanding principal',
                      style: const TextStyle(color: ThemeConfig.onDeepMuted),
                    ),
                ],
                if (servicingFailed) ...[
                  if (servicingError case final message?)
                    Text(
                      message,
                      style: const TextStyle(color: ThemeConfig.onDeepMuted),
                    ),
                  TextButton(
                    onPressed: onRetryServicing,
                    child: const Text(
                      'Retry loading loan balances',
                      style: TextStyle(color: ThemeConfig.onDeep),
                    ),
                  ),
                ],
                if (loadFailed)
                  TextButton(
                    onPressed: onRetry,
                    child: const Text(
                      'Retry',
                      style: TextStyle(color: ThemeConfig.onDeep),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (activity != null) ...[
          const SizedBox(height: 18),
          _loanStatus(activity),
        ],
        if (verification != null) ...[
          const SizedBox(height: 22),
          verification!,
        ],
      ],
    );
  }

  Widget _loanStatus(LoanActivity activity) {
    final loan = repayment;
    final pending = loan?.pendingPaymentId != null;
    final closed =
        activity.status == LoanActivityStatus.closed || loan?.closed == true;
    final submitted = activity.status == LoanActivityStatus.submitted;
    final payout = activity.sandboxDisbursement;
    final reversed = payout == SandboxDisbursementStatus.reversed;
    final next = loan?.nextInstallment;
    final title = payout?.label ?? (closed
        ? 'Loan closed'
        : submitted
        ? 'Application submitted'
        : pending
        ? 'Payment pending'
        : 'Active loan');
    final message = switch (payout) {
      SandboxDisbursementStatus.pending => 'Waiting for sandbox transfer confirmation.',
      SandboxDisbursementStatus.successful => 'The sandbox transfer was confirmed.',
      SandboxDisbursementStatus.failed => 'The sandbox transfer failed. Contact support for the application status.',
      SandboxDisbursementStatus.reversed => 'The sandbox transfer was reversed. Repayments are on hold.',
      null => closed
        ? 'All installments are paid. Your repayment schedule is still available.'
        : submitted
        ? 'Part of your credit is reserved while your application awaits activation. You can apply again after this loan closes or the application is canceled.'
        : pending
        ? 'Check this EMI’s status before trying to pay again.'
        : 'You can apply for a new loan once this loan is closed.',
    };
    return BrandCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            liveRegion: true,
            child: Text(title, style: _heading(20)),
          ),
          const SizedBox(height: 6),
          Text(message),
          if (!closed && !submitted && !reversed && next != null) ...[
            const SizedBox(height: 8),
            Text(
              'EMI ${next.number}: ${formatLoanAmount(next.amountPaise)}. Due ${formatBorrowerDate(next.dueDate)}.',
              style: _heading(16),
            ),
          ],
          if (servicingLoading) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(
              semanticsLabel: 'Refreshing loan status',
            ),
          ],
          if (repaymentError case final error?) ...[
            const SizedBox(height: 8),
            Text(error),
            TextButton(
              onPressed: onRetryServicing,
              child: const Text('Retry EMI status'),
            ),
          ],
          if ((pending ? onPaymentStatus : onPay) case final action?
              when !closed && !submitted && !reversed) ...[
            const SizedBox(height: 12),
            PrimaryButton(
              title: pending ? 'Check payment status' : 'Pay EMI',
              onPressed: action,
            ),
          ],
          if (onViewActivity != null)
            TextButton(
              onPressed: onViewActivity,
              child: Text(
                submitted ? 'View application' : 'View repayment schedule',
              ),
            ),
        ],
      ),
    );
  }

  String get _eligibilityMessage {
    if (loadFailed) return loadError ?? 'Eligibility could not be loaded';
    if (assessment?.decision == EligibilityDecision.ineligible)
      return 'No offer available';
    return hasProfile ? 'No current offer' : 'Check your eligibility';
  }

  Widget _actions() {
    final limit = assessment?.offer?.approvedLimitPaise;
    final score = assessment?.creditScore;
    final checked = assessment?.checkedAt;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ThemeConfig.cardBg,
        borderRadius: BorderRadius.circular(ThemeConfig.radiusLarge),
        boxShadow: ThemeConfig.shadowBase,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            if (onLoan != null) ...[
              _row(
                'Take a new loan',
                limit == null ? null : 'View options for your eligible limit',
                onLoan,
              ),
              const Divider(color: ThemeConfig.ruleLight, height: 1),
            ],
            _row('Repayment schedule', 'View your loan activity', onRepayments),
            const Divider(color: ThemeConfig.ruleLight, height: 1),
            _row(
              'Personal details',
              hasProfile
                  ? 'View onboarding details'
                  : 'Continue borrower onboarding',
              onDetails,
            ),
            const Divider(color: ThemeConfig.ruleLight, height: 1),
            _row('Manage Account', 'Update employment and finances', onProfile),
            if (score != null) ...[
              const Divider(color: ThemeConfig.ruleLight, height: 1),
              _row(
                '${assessment?.synthetic == true ? 'Synthetic credit score' : 'Credit score'}: ${score.value}',
                checked == null
                    ? score.band
                    : 'Checked ${DateFormat('d MMM yyyy').format(checked.toLocal())}',
                null,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(String title, String? description, VoidCallback? onTap) =>
      Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          title: Text(title, style: _heading(17)),
          subtitle: description == null ? null : Text(description),
          trailing: onTap == null ? null : const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
      );

  static TextStyle _heading(double size, {Color color = ThemeConfig.ink}) =>
      TextStyle(
        fontFamily: ThemeConfig.headingFontFamily,
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: color,
      );
}

class DashboardVerification extends StatelessWidget {
  const DashboardVerification({
    required this.checks,
    required this.failed,
    this.onOpen,
    super.key,
  });

  final Map<VerificationKind, VerificationCheck>? checks;
  final bool failed;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final completed = checks?.values
        .where((check) => check.status == VerificationStatus.completed)
        .length;
    final aadhaar = checks?[VerificationKind.aadhaar];
    final title =
        aadhaar?.canStart == true &&
            aadhaar?.status != VerificationStatus.completed
        ? 'Verify your Aadhaar'
        : 'Verification checklist';
    final description = failed
        ? 'Verification status is unavailable.'
        : completed == null
        ? 'Loading verification progress'
        : '$completed of ${VerificationKind.values.length} steps completed';

    return DecoratedBox(
      decoration: BoxDecoration(
        color: ThemeConfig.cardBg,
        borderRadius: BorderRadius.circular(ThemeConfig.radiusLarge),
        boxShadow: ThemeConfig.shadowBase,
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 12,
          spacing: 16,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  description,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
            if (onOpen != null)
              ElevatedButton(
                style: ElevatedButton.styleFrom(minimumSize: const Size(0, 46)),
                onPressed: onOpen,
                child: const Text('Open checklist'),
              ),
          ],
        ),
      ),
    );
  }
}
