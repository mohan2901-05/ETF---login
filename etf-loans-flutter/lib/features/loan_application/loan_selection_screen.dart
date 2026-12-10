import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/features/eligibility/eligibility_service.dart';
import 'package:etf_loans/features/loan_application/loan_amount_format.dart';
import 'package:etf_loans/features/loan_application/loan_acceptance.dart';
import 'package:etf_loans/features/loan_application/loan_load_widgets.dart';
import 'package:etf_loans/features/loan_application/loan_quote.dart';
import 'package:etf_loans/features/loan_application/loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_review_screen.dart';
import 'package:etf_loans/features/onboarding/borrower_form_widgets.dart';
import 'package:etf_loans/shared/widgets/brand_card.dart';
import 'package:etf_loans/shared/widgets/borrower_detail_row.dart';
import 'package:etf_loans/shared/widgets/custom_widgets.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:etf_loans/features/verification/verification_checklist_screen.dart';
import 'package:etf_loans/features/verification/additional_verification_service.dart';
import 'package:etf_loans/features/verification/verification_service.dart';
import 'package:flutter/material.dart';

enum LoanSelectionExit { staleOffer }

/// Opened by the authenticated eligibility handoff, never a public route.
class LoanSelectionScreen extends StatefulWidget {
  const LoanSelectionScreen({
    required this.accessToken,
    required this.offerReference,
    required this.onSessionExpired,
    this.service = const UnavailableLoanQuoteService(),
    this.verificationService = const UnavailableLoanVerificationService(),
    this.additionalVerificationService,
    this.syntheticOffer = false,
    this.revalidateOffer,
    this.acceptanceService,
    super.key,
  });

  final String accessToken;
  final String offerReference;
  final VoidCallback onSessionExpired;
  final LoanQuoteService service;
  final LoanVerificationService verificationService;
  final AdditionalVerificationService? additionalVerificationService;
  final bool syntheticOffer;
  final Future<void> Function()? revalidateOffer;
  final LoanAcceptanceService? acceptanceService;

  @override
  State<LoanSelectionScreen> createState() => _LoanSelectionScreenState();
}

class _LoanSelectionScreenState extends State<LoanSelectionScreen> {
  late Future<List<LoanAmountOption>> _options = _loadOptions();
  int? _amountPaise;
  TextEditingController? _amountEditor;
  bool _invalidAmount = false;
  int? _months;
  bool _reviewOpen = false;
  bool _validatingOffer = false;
  bool _offerCheckFailed = false;
  AppLifecycleListener? _offerLifecycle;

  @override
  void initState() {
    super.initState();
    if (widget.revalidateOffer != null) {
      _offerLifecycle = AppLifecycleListener(onResume: _verifyCurrentOffer);
    }
  }

  Future<void> _verifyCurrentOffer() async {
    final verify = widget.revalidateOffer;
    if (verify == null ||
        _validatingOffer ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    setState(() {
      _validatingOffer = true;
      _offerCheckFailed = false;
    });
    try {
      await verify();
    } on EligibilityAssessmentStale {
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.of(context).pop(LoanSelectionExit.staleOffer);
      }
    } on InvalidSessionException {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      _offerCheckFailed = true;
    } finally {
      if (mounted) setState(() => _validatingOffer = false);
    }
  }

  @override
  void dispose() {
    _amountEditor?.dispose();
    _offerLifecycle?.dispose();
    super.dispose();
  }

  Future<List<LoanAmountOption>> _loadOptions() async {
    if (widget.accessToken.isEmpty || widget.offerReference.trim().isEmpty) {
      throw const LoanQuoteUnavailable();
    }
    try {
      final options = await widget.service.loadOptions(
        accessToken: widget.accessToken,
        offerReference: widget.offerReference,
      );
      return options.where((option) => option.plans.isNotEmpty).toList()
        ..sort((a, b) => a.amountPaise.compareTo(b.amountPaise));
    } on LoanQuoteStale {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) {
          Navigator.of(context).pop(LoanSelectionExit.staleOffer);
        }
      });
      rethrow;
    } on InvalidSessionException {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true)
          widget.onSessionExpired();
      });
      rethrow;
    }
  }

  void _selectAmount(int amountPaise) {
    setState(() {
      _invalidAmount = false;
      if (_amountPaise == amountPaise) return;
      _amountPaise = amountPaise;
      _months = null;
    });
  }

  Future<void> _review(LoanAmountOption option, LoanPlan plan) async {
    if (_reviewOpen) return;
    _reviewOpen = true;
    final service = widget.service;
    String? key;
    String? quoteId;
    Future<LoanQuote> load() async {
      if (service is PersistedLoanQuoteService) {
        if (quoteId case final id?) {
          return service.getQuote(accessToken: widget.accessToken, id: id);
        }
        final quote = await service.requestQuote(
          accessToken: widget.accessToken,
          offerReference: widget.offerReference,
          amountPaise: option.amountPaise,
          months: plan.months,
          idempotencyKey: key ??= newLoanQuoteKey(),
        );
        quoteId = quote.id;
        return quote;
      }
      return service.requestQuote(
        accessToken: widget.accessToken,
        offerReference: widget.offerReference,
        amountPaise: option.amountPaise,
        months: plan.months,
      );
    }

    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          settings: const RouteSettings(name: '/review'),
          builder: (reviewContext) => LoanReviewScreen(
            onSessionExpired: widget.onSessionExpired,
            acceptance: widget.acceptanceService,
            accessToken: widget.accessToken,
            openVerification: () async {
              if (ModalRoute.isCurrentOf(reviewContext) != true) return;
              await Navigator.of(reviewContext).push<void>(
                MaterialPageRoute(
                  builder: (_) => VerificationChecklistScreen(
                    accessToken: widget.accessToken,
                    offerReference: widget.offerReference,
                    service: widget.verificationService,
                    additionalService: widget.additionalVerificationService,
                    onSessionExpired: widget.onSessionExpired,
                  ),
                ),
              );
            },
            loadQuote: load,
            revalidateQuote: service is PersistedLoanQuoteService ? load : null,
            renewQuote: service is PersistedLoanQuoteService
                ? () {
                    key = null;
                    quoteId = null;
                    return load();
                  }
                : null,
          ),
        ),
      );
      if (mounted && service is PersistedLoanQuoteService) {
        await _verifyCurrentOffer();
      }
    } finally {
      _reviewOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) => BorrowerPage(
    title: 'Choose your loan',
    referenceHeader: true,
    description: widget.syntheticOffer
        ? 'Synthetic development offer'
        : 'Select a loan amount and repayment term from your offer.',
    child: _validatingOffer
        ? const LoanProgress('Checking your offer')
        : _offerCheckFailed
        ? LoanLoadError(
            'We couldn’t check your offer.',
            onRetry: _verifyCurrentOffer,
          )
        : FutureBuilder<List<LoanAmountOption>>(
            future: _options,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LoanProgress('Loading loan options');
              }
              if (snapshot.error is InvalidSessionException) {
                return const BorrowerNotice('Your session has expired.');
              }
              if (snapshot.error is LoanQuoteStale) {
                return const BorrowerNotice('This offer is no longer current.');
              }
              if (snapshot.error is LoanQuoteUnavailable ||
                  snapshot.data?.isEmpty == true) {
                return const BorrowerNotice(
                  'Loan options are currently unavailable.',
                );
              }
              if (snapshot.hasError) {
                return LoanLoadError(
                  'We couldn’t load your loan options.',
                  onRetry: () {
                    final options = _loadOptions()..ignore();
                    setState(() {
                      _options = options;
                    });
                  },
                );
              }
              return _selection(context, snapshot.requireData);
            },
          ),
  );

  Widget _planChoice(BuildContext context, LoanPlan plan, bool selected) {
    final text = Theme.of(context).textTheme;
    final active = selected && !_invalidAmount;
    final compact =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(16) * 20;
    final amount = plan.emiPaise == null
        ? null
        : Text(
            '${formatLoanAmount(plan.emiPaise!)} a month',
            style: text.labelLarge,
            textAlign: compact ? TextAlign.start : TextAlign.end,
          );
    final label = DefaultTextStyle(
      style: text.bodyMedium!,
      child: Row(
        children: [
          Icon(
            active ? Icons.radio_button_checked : Icons.radio_button_unchecked,
            color: active ? ThemeConfig.primaryGreenMid : ThemeConfig.mutedText,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${plan.months} months', style: text.labelLarge),
                if (plan.monthlyFlatRatePercent case final rate?)
                  Text('$rate% a month, flat', style: text.bodySmall),
                if (plan.affordabilityNote case final note?)
                  Text(note, style: text.bodySmall),
                if (compact && amount != null) amount,
              ],
            ),
          ),
          if (!compact && amount != null) ...[
            const SizedBox(width: 8),
            Flexible(child: amount),
          ],
        ],
      ),
    );
    if (plan.affordabilityNote != null) {
      return Semantics(
        enabled: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: ThemeConfig.cardBg,
            borderRadius: BorderRadius.circular(ThemeConfig.radiusBase),
            border: Border.all(color: ThemeConfig.ruleLight),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: label,
          ),
        ),
      );
    }
    return ChoiceChip(
      label: label,
      selected: active,
      showCheckmark: false,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      backgroundColor: ThemeConfig.cardBg,
      selectedColor: ThemeConfig.tintGreen,
      side: BorderSide(
        color: active ? ThemeConfig.primaryGreenMid : ThemeConfig.ruleStrong,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ThemeConfig.radiusBase),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      onSelected: _invalidAmount
          ? null
          : (_) => setState(() => _months = plan.months),
    );
  }

  Widget _selection(BuildContext context, List<LoanAmountOption> options) {
    final typography = Theme.of(context).textTheme;
    final selectedAmount = options.indexWhere(
      (option) => option.amountPaise == _amountPaise,
    );
    final index = selectedAmount < 0 ? 0 : selectedAmount;
    final option = options[index];
    _amountPaise ??= option.amountPaise;
    final selectedPlan = option.plans.indexWhere(
      (plan) => plan.months == _months,
    );
    final planIndex = selectedPlan < 0 ? null : selectedPlan;
    final plan = planIndex == null ? null : option.plans[planIndex];
    final amountEditor = _amountEditor ??= TextEditingController(
      text: formatLoanAmount(option.amountPaise).substring(1),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('How much do you need?', style: typography.labelLarge),
        const SizedBox(height: 8),
        TextField(
          controller: amountEditor,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.done,
          style: typography.displayMedium,
          decoration: InputDecoration(
            labelText: 'Loan amount',
            prefixText: '₹ ',
            errorText: _invalidAmount
                ? 'Enter an available amount from your offer.'
                : null,
            errorMaxLines: 3,
          ),
          onChanged: (value) {
            final parts = RegExp(r'^([0-9]{1,7})(?:\.([0-9]{1,2}))?$')
                .firstMatch(value.trim().replaceAll(',', ''));
            final amount = parts == null
                ? null
                : int.parse(parts[1]!) * 100 +
                      int.parse((parts[2] ?? '').padRight(2, '0'));
            if (amount != null &&
                options.any((choice) => choice.amountPaise == amount)) {
              _selectAmount(amount);
            } else {
              setState(() => _invalidAmount = true);
            }
          },
        ),
        if (options.length > 1) ...[
          Semantics(
            label: 'Available loan amounts',
            child: Slider(
              max: (options.length - 1).toDouble(),
              divisions: options.length - 1,
              value: index.toDouble(),
              semanticFormatterCallback: (value) =>
                  formatLoanAmount(options[value.round()].amountPaise),
              onChanged: (value) {
                final amount = options[value.round()].amountPaise;
                amountEditor.text = formatLoanAmount(amount).substring(1);
                _selectAmount(amount);
              },
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  formatLoanAmount(options.first.amountPaise),
                  style: typography.bodySmall,
                ),
              ),
              Expanded(
                child: Text(
                  formatLoanAmount(options.last.amountPaise),
                  style: typography.bodySmall,
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        Text('Choose your EMI plan', style: typography.titleMedium),
        const SizedBox(height: 8),
        for (final (index, choice) in option.plans.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _planChoice(context, choice, planIndex == index),
          ),
        if (!_invalidAmount &&
            plan?.totalInterestPaise != null &&
            plan?.totalRepaymentPaise != null) ...[
          const SizedBox(height: 8),
          BrandCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Estimated repayment', style: typography.titleMedium),
                if (plan!.emiPaise case final emi?)
                  BorrowerDetailRow('Monthly EMI', formatLoanAmount(emi)),
                if (plan.finalEmiPaise case final finalEmi?
                    when finalEmi != plan.emiPaise)
                  BorrowerDetailRow('Final EMI', formatLoanAmount(finalEmi)),
                BorrowerDetailRow(
                  'Total interest',
                  formatLoanAmount(plan.totalInterestPaise!),
                ),
                BorrowerDetailRow(
                  'Total you repay',
                  formatLoanAmount(plan.totalRepaymentPaise!),
                  divider: false,
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 24),
        PrimaryButton(
          title: 'Review quote',
          enabled:
              !_invalidAmount && plan != null && plan.affordabilityNote == null,
          onPressed: () {
            if (!_invalidAmount &&
                plan != null &&
                plan.affordabilityNote == null) {
              _review(option, plan);
            }
          },
        ),
      ],
    );
  }
}
