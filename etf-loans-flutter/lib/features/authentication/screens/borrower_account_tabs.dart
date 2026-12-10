import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/core/constants/app_routes.dart';
import 'package:etf_loans/features/loan_application/loan_acceptance.dart';
import 'package:etf_loans/features/loan_application/loan_amount_format.dart';
import 'package:etf_loans/features/loan_application/loan_load_widgets.dart';
import 'package:etf_loans/features/loan_application/loan_servicing.dart';
import 'package:etf_loans/features/onboarding/borrower_details.dart';
import 'package:etf_loans/features/onboarding/borrower_form_widgets.dart';
import 'package:etf_loans/features/verification/verification_models.dart';
import 'package:etf_loans/features/verification/additional_verification_models.dart';
import 'package:etf_loans/shared/widgets/borrower_detail_row.dart';
import 'package:etf_loans/shared/widgets/brand_card.dart';
import 'package:etf_loans/shared/widgets/custom_widgets.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';

enum BorrowerTab { home, loans, profile }

// Hallmark app screen. ETF account tabs and cards follow the supplied screenshots.
class BorrowerTabBar extends StatelessWidget {
  const BorrowerTabBar({
    required this.selected,
    required this.onSelect,
    required this.desktop,
    super.key,
  });

  final BorrowerTab selected;
  final ValueChanged<BorrowerTab> onSelect;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final tabs = [
      for (final tab in BorrowerTab.values)
        Expanded(
          child: Semantics(
            selected: selected == tab,
            child: TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 48),
                textStyle: const TextStyle(
                  fontFamily: ThemeConfig.bodyFontFamily,
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.none,
                ),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                foregroundColor: selected == tab
                    ? ThemeConfig.primaryGreenDeep
                    : ThemeConfig.mutedText,
                backgroundColor: selected == tab ? ThemeConfig.tintGreen : null,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(ThemeConfig.radiusBase),
                ),
              ),
              onPressed: () => onSelect(tab),
              child: Text(switch (tab) {
                BorrowerTab.home => 'Home',
                BorrowerTab.loans => 'Loans',
                BorrowerTab.profile => 'Profile',
              }, textAlign: TextAlign.center),
            ),
          ),
        ),
    ];
    return Material(
      color: ThemeConfig.cardBg,
      borderRadius: desktop
          ? BorderRadius.zero
          : const BorderRadius.vertical(top: Radius.circular(24)),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: desktop ? 48 : 8,
              vertical: 8,
            ),
            child: Row(
              children: [
                if (desktop) ...[
                  Image.asset('assets/logos/logo.png', width: 36, height: 36),
                  const SizedBox(width: 12),
                  Text(
                    'ETF Loans',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(width: 32),
                  SizedBox(width: 320, child: Row(children: tabs)),
                ] else
                  ...tabs,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class BorrowerLoansTab extends StatelessWidget {
  const BorrowerLoansTab({
    required this.application,
    required this.onRetry,
    required this.onLimit,
    required this.onOpen,
    this.history,
    this.refreshing = false,
    this.failed = false,
    this.onLoan,
    super.key,
  });

  final Future<LoanApplication?>? application;
  final VoidCallback onRetry;
  final VoidCallback onLimit;
  final ValueChanged<LoanApplication> onOpen;
  final List<LoanActivity>? history;
  final bool refreshing;
  final bool failed;
  final ValueChanged<String>? onLoan;

  @override
  Widget build(BuildContext context) => _AccountPage(
    title: 'Loans',
    child: refreshing
        ? const LoanProgress('Loading your loans')
        : failed
        ? LoanLoadError('Your loans could not be loaded.', onRetry: onRetry)
        : history != null
        ? _history(context, history!)
        : FutureBuilder<LoanApplication?>(
            future: application,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const LoanProgress('Loading your loans');
              }
              if (snapshot.hasError) {
                return LoanLoadError(
                  'Your loans could not be loaded.',
                  onRetry: onRetry,
                );
              }
              final submitted = snapshot.data;
              if (submitted == null) {
                return _empty(context);
              }
              return BrandCard(
                padding: const EdgeInsets.all(10),
                child: ListTile(
                  title: const Text('Submitted application'),
                  subtitle: Text(
                    '${formatLoanAmount(submitted.principalPaise)}\n'
                    'Submitted ${formatBorrowerDate(submitted.submittedAt.toLocal())}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => onOpen(submitted),
                ),
              );
            },
          ),
  );

  Widget _empty(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 28),
      Text('No loans yet', style: _accountHeading(23)),
      const SizedBox(height: 12),
      const Text('When you take a loan, its EMIs and schedule appear here.'),
      const SizedBox(height: 20),
      PrimaryButton(title: 'See my limit', onPressed: onLimit),
    ],
  );

  Widget _history(BuildContext context, List<LoanActivity> activities) {
    if (activities.isEmpty) return _empty(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final activity in activities)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: BrandCard(
              padding: const EdgeInsets.all(8),
              child: ListTile(
                title: Text(
                  activity.sandboxDisbursement?.label ??
                      switch (activity.status) {
                        LoanActivityStatus.active => 'Active synthetic loan',
                        LoanActivityStatus.closed => 'Closed synthetic loan',
                        LoanActivityStatus.submitted => 'Submitted application',
                        LoanActivityStatus.cancelled => 'Canceled application',
                      },
                ),
                subtitle: Text(
                  '${formatLoanAmount(activity.application.principalPaise)}\n'
                  '${activity.cancelledAt == null ? 'Submitted' : 'Canceled'} '
                  '${formatBorrowerDate((activity.cancelledAt ?? activity.application.submittedAt).toLocal())}',
                ),
                trailing: activity.status == LoanActivityStatus.cancelled
                    ? null
                    : const Icon(Icons.chevron_right),
                onTap: switch (activity.status) {
                  LoanActivityStatus.active || LoanActivityStatus.closed =>
                    () => onLoan?.call(activity.loanId!),
                  LoanActivityStatus.submitted => () => onOpen(
                    activity.application,
                  ),
                  LoanActivityStatus.cancelled => null,
                },
              ),
            ),
          ),
      ],
    );
  }
}

class BorrowerLoanDetail extends StatefulWidget {
  const BorrowerLoanDetail({
    required this.load,
    this.onPay,
    this.onPaymentResult,
    super.key,
  });

  final Future<ServicedLoan?> Function() load;
  final Future<void> Function(ServicedLoan)? onPay;
  final Future<void> Function(String)? onPaymentResult;

  @override
  State<BorrowerLoanDetail> createState() => _BorrowerLoanDetailState();
}

class _BorrowerLoanDetailState extends State<BorrowerLoanDetail> {
  late Future<ServicedLoan?> _detail = widget.load();
  bool _opening = false;

  void _reload() {
    final detail = widget.load();
    setState(() {
      _detail = detail;
    });
  }

  Future<void> _open(Future<void> Function() navigate) async {
    if (_opening) return;
    _opening = true;
    try {
      await navigate();
      if (mounted && ModalRoute.isCurrentOf(context) == true) _reload();
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => BorrowerPage(
    title: 'Repayment schedule',
    description: 'Synthetic loan schedule',
    referenceHeader: true,
    child: FutureBuilder<ServicedLoan?>(
      future: _detail,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const LoanProgress('Loading your repayment schedule');
        }
        final loan = snapshot.data;
        if (loan == null) {
          final error = snapshot.error;
          return LoanLoadError(
            error is AppError
                ? error.message
                : 'Your repayment schedule could not be loaded.',
            onRetry: _reload,
          );
        }
        final first = loan.nextInstallment;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BrandCard(
              child: Column(
                children: [
                  BorrowerDetailRow(
                    'Principal outstanding',
                    formatLoanAmount(loan.outstandingPrincipalPaise),
                  ),
                  BorrowerDetailRow(
                    'Remaining repayment',
                    formatLoanAmount(loan.remainingRepaymentPaise),
                  ),
                  if (first != null)
                    BorrowerDetailRow(
                      'First unpaid EMI',
                      formatLoanAmount(first.amountPaise),
                    ),
                  if (first != null)
                    BorrowerDetailRow(
                      'Due date',
                      formatBorrowerDate(first.dueDate),
                    ),
                  BorrowerDetailRow(
                    'Installments paid',
                    '${loan.paidNumbers.length} of ${loan.schedule.length}',
                    divider: false,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            if (loan.closed)
              const BorrowerNotice('Loan closed. All installments are paid.')
            else if (loan.pendingPaymentId case final pending?) ...[
              const BorrowerNotice(
                'This EMI is awaiting confirmation. Check its status before trying to pay again.',
              ),
              if (widget.onPaymentResult != null) ...[
                const SizedBox(height: 12),
                PrimaryButton(
                  title: 'View pending payment',
                  onPressed: () =>
                      _open(() => widget.onPaymentResult!(pending)),
                ),
              ],
            ] else if (loan.payableInstallment != null && widget.onPay != null)
              PrimaryButton(
                title: 'Pay EMI',
                onPressed: () => _open(() => widget.onPay!(loan)),
              ),
            if (loan.lastPaymentId case final latest?
                when loan.pendingPaymentId == null &&
                    widget.onPaymentResult != null)
              SecondaryButton(
                title: 'View latest payment',
                onPressed: () => _open(() => widget.onPaymentResult!(latest)),
              ),
            const SizedBox(height: 12),
            BrandCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Column(
                children: [
                  for (final emi in loan.schedule)
                    ExpansionTile(
                      expansionAnimationStyle:
                          MediaQuery.disableAnimationsOf(context)
                          ? AnimationStyle.noAnimation
                          : const AnimationStyle(
                              duration: Duration(milliseconds: 180),
                            ),
                      title: Text(
                        'EMI ${emi.number} — ${formatLoanAmount(emi.amountPaise)}',
                      ),
                      subtitle: Text(
                        '${formatBorrowerDate(emi.dueDate)}\n'
                        '${loan.paidNumbers.contains(emi.number)
                            ? 'Paid'
                            : emi.dueDate.isBefore(loan.asOf)
                            ? 'Past due'
                            : 'Unpaid'}',
                      ),
                      children: [
                        BorrowerDetailRow(
                          'Principal',
                          formatLoanAmount(emi.principalPaise!),
                        ),
                        BorrowerDetailRow(
                          'Interest',
                          formatLoanAmount(emi.interestPaise!),
                          divider: false,
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (widget.onPay == null)
              const Text('EMI payments are unavailable in this preview.'),
          ],
        );
      },
    ),
  );
}

class BorrowerProfileTab extends StatelessWidget {
  const BorrowerProfileTab({
    required this.name,
    required this.mobile,
    required this.profile,
    required this.checks,
    this.address,
    required this.loading,
    required this.failed,
    required this.onRetry,
    this.onUpdate,
    this.onVerification,
    this.onSignOut,
    this.onDeleteAccount,
    super.key,
  });

  final String name;
  final String mobile;
  final BorrowerProfile? profile;
  final Map<VerificationKind, VerificationCheck>? checks;
  final AddressDetails? address;
  final bool loading;
  final bool failed;
  final VoidCallback onRetry;
  final VoidCallback? onUpdate;
  final VoidCallback? onVerification;
  final VoidCallback? onSignOut;
  final VoidCallback? onDeleteAccount;

  @override
  Widget build(BuildContext context) {
    final borrower = profile;
    final details = borrower?.details;
    final rows = <(String, String)>[
      ('Name', name),
      (
        'Mobile',
        mobile.length > 4
            ? '•••• ${mobile.substring(mobile.length - 4)}'
            : 'Unavailable',
      ),
      if (borrower != null && details != null) ...[
        ('PAN', borrower.maskedPan),
        ('Date of birth', formatBorrowerDate(details.dateOfBirth)),
        ('Employment', details.finances.employment.label),
        ('Works at', address?.fields[AddressField.employer] ?? 'Unavailable'),
        (
          'Address',
          address == null
              ? _verification(VerificationKind.address)
              : [
                      AddressField.street,
                      AddressField.city,
                      AddressField.state,
                      AddressField.pin,
                    ]
                    .map((field) => address?.fields[field])
                    .whereType<String>()
                    .join(', '),
        ),
        ('Monthly income', _formatIncome(details.finances.monthlyIncome)),
        ('Face check', _verification(VerificationKind.face)),
        ('Aadhaar', _verification(VerificationKind.aadhaar)),
        ('Bank account', _verification(VerificationKind.bank)),
      ],
    ];
    return _AccountPage(
      title: 'Profile',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (loading)
            const LoanProgress('Loading borrower details')
          else if (failed)
            LoanLoadError(
              'Your borrower details could not be loaded.',
              onRetry: onRetry,
            )
          else ...[
            BrandCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  for (var i = 0; i < rows.length; i++)
                    BorrowerDetailRow(
                      rows[i].$1,
                      rows[i].$2,
                      divider: i < rows.length - 1,
                    ),
                ],
              ),
            ),
            if (onVerification != null)
              TextButton(
                onPressed: onVerification,
                child: const Text('Open verification checklist'),
              ),
            const SizedBox(height: 18),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
              onPressed: onUpdate,
              child: Text(
                borrower == null
                    ? 'Complete borrower details'
                    : 'Update income and recheck limit',
                textAlign: TextAlign.center,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            children: [
              TextButton(
                onPressed: () => Navigator.pushNamed(context, AppRoutes.terms),
                child: const Text('Terms of Service'),
              ),
              TextButton(
                onPressed: () =>
                    Navigator.pushNamed(context, AppRoutes.privacy),
                child: const Text('Privacy Policy'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextButton(onPressed: onSignOut, child: const Text('Sign out')),
          if (onDeleteAccount != null)
            TextButton(
              onPressed: onDeleteAccount,
              style: TextButton.styleFrom(
                foregroundColor: ThemeConfig.errorRed,
              ),
              child: const Text('Delete account'),
            ),
        ],
      ),
    );
  }

  String _verification(VerificationKind kind) {
    final check = checks?[kind];
    if (check == null) return 'Unavailable';
    if (check.status != VerificationStatus.completed) return check.status.label;
    if (check.evidence == 'self-declared') return 'Self-declared';
    final masked = check.maskedReference;
    if (kind == VerificationKind.bank &&
        masked != null &&
        RegExp(r'^•••• [0-9]{4}$').hasMatch(masked)) {
      return '$masked (test)';
    }
    return check.evidence == 'synthetic' ? 'Completed (test)' : 'Completed';
  }

  String _formatIncome(String amount) {
    final parts = amount.split('.');
    final rupees = int.parse(parts.first);
    final fraction = parts.length == 1
        ? 0
        : int.parse(parts.last.padRight(2, '0'));
    return formatLoanAmount(rupees * 100 + fraction);
  }
}

class _AccountPage extends StatelessWidget {
  const _AccountPage({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: _accountHeading(28)),
              ),
              const SizedBox(height: 24),
              child,
            ],
          ),
        ),
      ),
    ),
  );
}

TextStyle _accountHeading(double size) => TextStyle(
  fontFamily: ThemeConfig.headingFontFamily,
  fontSize: size,
  fontWeight: FontWeight.w700,
  color: ThemeConfig.ink,
);
