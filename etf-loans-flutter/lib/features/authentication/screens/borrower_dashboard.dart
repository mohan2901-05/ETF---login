import 'package:etf_loans/features/eligibility/eligibility_models.dart';
import 'package:etf_loans/features/loan_application/loan_amount_format.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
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
    required this.onSignOut,
    this.onLoan,
    this.onApplication,
    this.verification,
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
  final VoidCallback? onSignOut;
  final VoidCallback? onLoan;
  final VoidCallback? onApplication;
  final Widget? verification;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, viewport) {
      final wide = viewport.maxWidth >= 900;
      return Column(
        children: [
          _header(wide && MediaQuery.textScalerOf(context).scale(16) < 24),
          Expanded(
            child: SingleChildScrollView(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1480),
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
                        Text(name, style: _heading(wide ? 46 : 34)),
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

  Widget _header(bool wide) => DecoratedBox(
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: ThemeConfig.ruleLight)),
    ),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 48 : 16,
            vertical: 12,
          ),
          child: Row(
            children: [
              Image.asset(
                'assets/logos/logo.png',
                width: 38,
                height: 38,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 10),
              if (wide) ...[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('ETF Loans', style: _heading(22)),
                    const Text(
                      'By Epic Taasforce',
                      style: TextStyle(color: ThemeConfig.mutedText),
                    ),
                  ],
                ),
                const SizedBox(width: 24),
                const Chip(
                  label: Text('Home'),
                  backgroundColor: ThemeConfig.tintGreen,
                  side: BorderSide.none,
                ),
                if (onLoan != null)
                  TextButton(onPressed: onLoan, child: const Text('Loans')),
                TextButton(onPressed: onProfile, child: const Text('Profile')),
                const Spacer(),
                ExcludeSemantics(
                  child: CircleAvatar(
                    backgroundColor: ThemeConfig.primaryGreenDeep,
                    foregroundColor: ThemeConfig.accentLime,
                    child: Text(name.characters.first.toUpperCase()),
                  ),
                ),
              ] else
                Expanded(child: Text('ETF Loans', style: _heading(17))),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: onSignOut,
                child: const Text('Sign out'),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _overview(bool wide) {
    final limit = assessment?.offer?.approvedLimitPaise;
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
                const Text(
                  'Available to borrow',
                  style: TextStyle(color: ThemeConfig.onDeepMuted),
                ),
                const SizedBox(height: 8),
                if (loading)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Loading eligibility',
                  )
                else
                  Text(
                    limit != null
                        ? formatLoanAmount(limit)
                        : _eligibilityMessage,
                    style: _heading(
                      limit == null ? 23 : (wide ? 58 : 40),
                      color: ThemeConfig.onDeep,
                    ),
                  ),
                if (limit != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    height: 7,
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: ThemeConfig.onDeepMuted.withValues(alpha: .28),
                      borderRadius: BorderRadius.circular(
                        ThemeConfig.radiusPill,
                      ),
                    ),
                  ),
                  const Text(
                    'Current eligible limit',
                    style: TextStyle(color: ThemeConfig.onDeepMuted),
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
        if (verification != null) ...[
          const SizedBox(height: 22),
          verification!,
        ],
      ],
    );
  }

  String get _eligibilityMessage {
    if (loadFailed) return 'Eligibility could not be loaded';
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
            if (onApplication != null) ...[
              _row('Submitted application', null, onApplication),
              const Divider(color: ThemeConfig.ruleLight, height: 1),
            ],
            if (onLoan != null) ...[
              _row(
                'Take a new loan',
                limit == null
                    ? null
                    : 'Up to ${formatLoanAmount(limit)} available',
                onLoan,
              ),
              const Divider(color: ThemeConfig.ruleLight, height: 1),
            ],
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
                'Credit score: ${score.value}',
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
