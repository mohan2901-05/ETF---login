import 'dart:async';

import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/features/loan_application/loan_amount_format.dart';
import 'package:etf_loans/features/loan_application/loan_acceptance.dart';
import 'package:etf_loans/features/loan_application/loan_confirmation_screen.dart';
import 'package:etf_loans/features/loan_application/loan_pdf_file.dart';
import 'package:etf_loans/features/loan_application/loan_quote.dart';
import 'package:etf_loans/features/loan_application/loan_quote_service.dart';
import 'package:etf_loans/features/loan_application/loan_load_widgets.dart';
import 'package:etf_loans/features/onboarding/borrower_form_widgets.dart';
import 'package:etf_loans/shared/widgets/brand_card.dart';
import 'package:etf_loans/shared/widgets/custom_widgets.dart';
import 'package:etf_loans/shared/widgets/borrower_detail_row.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';

class LoanReviewScreen extends StatefulWidget {
  const LoanReviewScreen({
    required this.loadQuote,
    required this.onSessionExpired,
    this.openVerification,
    this.revalidateQuote,
    this.renewQuote,
    this.acceptance,
    this.accessToken = '',
    super.key,
  });

  final Future<LoanQuote> Function() loadQuote;
  final VoidCallback onSessionExpired;
  final Future<void> Function()? openVerification;
  final Future<LoanQuote> Function()? revalidateQuote;
  final Future<LoanQuote> Function()? renewQuote;
  final LoanAcceptanceService? acceptance;
  final String accessToken;

  @override
  State<LoanReviewScreen> createState() => _LoanReviewScreenState();
}

class _LoanReviewScreenState extends State<LoanReviewScreen> {
  late Future<LoanQuote> _quote = _loadQuote();
  AppLifecycleListener? _lifecycle;
  bool _loading = false;
  bool _verificationOpen = false;
  final _submissionKeys = <String, String>{};

  @override
  void initState() {
    super.initState();
    if (widget.revalidateQuote != null) {
      _lifecycle = AppLifecycleListener(
        onResume: () {
          if (ModalRoute.isCurrentOf(context) == true) _refresh();
        },
      );
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<LoanQuote> _loadQuote([Future<LoanQuote> Function()? load]) async {
    _loading = true;
    try {
      return await (load ?? widget.loadQuote)();
    } on InvalidSessionException {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true)
          widget.onSessionExpired();
      });
      rethrow;
    } finally {
      _loading = false;
    }
  }

  void _refresh() {
    if (!_loading) {
      final next = _loadQuote(widget.revalidateQuote)..ignore();
      setState(() {
        _quote = next;
      });
    }
  }

  void _renew() {
    if (!_loading) {
      final next = _loadQuote(widget.renewQuote)..ignore();
      setState(() {
        _quote = next;
      });
    }
  }

  Future<void> _verify() async {
    final open = widget.openVerification;
    if (open == null || _verificationOpen || _loading) return;
    _verificationOpen = true;
    try {
      final validate = widget.revalidateQuote;
      if (validate != null) {
        final current = _loadQuote(validate)..ignore();
        setState(() {
          _quote = current;
        });
        try {
          await current;
        } catch (_) {
          return; // The review displays the authoritative load error.
        }
      }
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      await open();
      if (mounted && widget.revalidateQuote != null) _refresh();
    } finally {
      _verificationOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) => BorrowerPage(
    title: 'Review your loan',
    referenceHeader: true,
    description: 'Check the quoted cost, repayment dates and documents.',
    child: FutureBuilder<LoanQuote>(
      future: _quote,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done)
          return const LoanProgress('Loading your loan quote');
        if (snapshot.error is InvalidSessionException)
          return const BorrowerNotice('Your session has expired.');
        if (snapshot.error is LoanQuoteUnavailable)
          return const BorrowerNotice(
            'Your loan quote is currently unavailable.',
          );
        if (snapshot.error is LoanQuoteStale)
          return LoanLoadError(
            'This quote or offer has expired, or your borrower details changed.',
            onRetry: _renew,
          );
        if (snapshot.error is LoanQuoteRejected)
          return const BorrowerNotice(
            'This selection is unavailable. Go back and choose another amount or term.',
          );
        if (snapshot.hasError)
          return LoanLoadError(
            'We couldn’t load your loan quote.',
            onRetry: _refresh,
          );
        return _QuoteDetails(
          key: ValueKey((
            snapshot.requireData.id,
            snapshot.requireData.expiresAt,
          )),
          quote: snapshot.requireData,
          acceptance: widget.acceptance,
          accessToken: widget.accessToken,
          onSessionExpired: widget.onSessionExpired,
          submissionKey: snapshot.requireData.id == null
              ? null
              : _submissionKeys.putIfAbsent(
                  snapshot.requireData.id!,
                  newLoanQuoteKey,
                ),
          onRefresh: _renew,
          onReturnFromDisclosure: widget.revalidateQuote == null
              ? () {}
              : _refresh,
          openVerification: widget.openVerification == null ? null : _verify,
        );
      },
    ),
  );
}

class _QuoteDetails extends StatefulWidget {
  const _QuoteDetails({
    required this.quote,
    required this.onRefresh,
    required this.openVerification,
    required this.onReturnFromDisclosure,
    required this.acceptance,
    required this.accessToken,
    required this.onSessionExpired,
    required this.submissionKey,
    super.key,
  });

  final LoanQuote quote;
  final VoidCallback onRefresh;
  final VoidCallback? openVerification;
  final VoidCallback onReturnFromDisclosure;
  final LoanAcceptanceService? acceptance;
  final String accessToken;
  final VoidCallback onSessionExpired;
  final String? submissionKey;

  @override
  State<_QuoteDetails> createState() => _QuoteDetailsState();
}

class _QuoteDetailsState extends State<_QuoteDetails> {
  bool _consent = false;
  bool _submitting = false;
  bool _pdfLoading = false;
  String? _submissionError;
  Future<LoanDocuments>? _documents;
  Timer? _expiryTimer;

  @override
  void initState() {
    super.initState();
    if (widget.acceptance != null && widget.quote.id != null) _loadDocuments();
    final expiry = widget.quote.expiresAt;
    if (expiry != null) {
      final remaining = expiry.difference(DateTime.now());
      if (remaining > Duration.zero) {
        _expiryTimer = Timer(remaining, () => setState(() => _consent = false));
      }
    }
  }

  void _loadDocuments() {
    _documents = widget.acceptance!
        .documents(widget.accessToken, widget.quote.id!)
        .onError<InvalidSessionException>((error, stack) {
          if (mounted) widget.onSessionExpired();
          throw error;
        });
  }

  Future<void> _pdf(LoanDocument type, {required bool save}) async {
    if (_pdfLoading) return;
    _pdfLoading = true;
    try {
      final bytes = await widget.acceptance!.download(
        widget.accessToken,
        widget.quote.id!,
        type,
      );
      if (mounted)
        await showLoanPdf(context, bytes, 'etf-${type.name}.pdf', save: save);
    } on InvalidSessionException {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open the PDF. Try downloading it.'),
          ),
        );
      }
    } finally {
      _pdfLoading = false;
    }
  }

  Future<void> _submit(LoanDocuments documents) async {
    if (_submitting || !_consent || !documents.verificationComplete) return;
    setState(() {
      _submitting = true;
      _submissionError = null;
    });
    try {
      final application = await widget.acceptance!.submit(
        widget.accessToken,
        widget.quote.id!,
        widget.submissionKey!,
        documents,
      );
      if (!mounted) return;
      final navigator = Navigator.of(context);
      navigator.pushReplacement<void, void>(
        MaterialPageRoute(
          builder: (_) => LoanConfirmationScreen(
            application: application,
            onBack: navigator.pop,
          ),
        ),
      );
    } on InvalidSessionException {
      if (mounted) widget.onSessionExpired();
    } on LoanQuoteStale {
      if (mounted) {
        setState(() {
          _consent = false;
          _submissionError = 'The quote expired or your details changed. Request a current quote.';
        });
      }
    } on LoanAcceptanceConflict {
      if (mounted) {
        setState(() {
          _consent = false;
          _submissionError = 'Review the current documents or check your submitted application from Home.';
          _loadDocuments();
        });
      }
    } catch (_) {
      if (mounted)
        setState(
          () => _submissionError =
              'Submission could not be confirmed. Try again.',
        );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    super.dispose();
  }

  Future<void> _showAgreement(
    BuildContext context,
    LoanDocuments? documents,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: Duration(milliseconds: 200)),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (context) => FractionallySizedBox(
        heightFactor: .72,
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Loan agreement',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
              Expanded(
                child: SingleChildScrollView(
                  child: documents == null
                      ? _DisclosureBody(widget.quote.agreement)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Version ${documents.version}'),
                            const SizedBox(height: 12),
                            for (final (heading, body) in [
                              (
                                '1. Parties and purpose',
                                'ETF Loans synthetic test service and the authenticated test borrower.',
                              ),
                              (
                                '2. Loan and disbursement',
                                '${formatLoanAmount(widget.quote.principalPaise)} for ${widget.quote.months} months. No funds are sent.',
                              ),
                              (
                                '3. Interest and fees',
                                '${documents.aprPercent.toStringAsFixed(2)}% effective APR on an Actual/365 basis. See the PDF for rate and fees.',
                              ),
                              (
                                '4. Repayment',
                                'Total repayment is ${formatLoanAmount(widget.quote.totalRepaymentPaise)}. The PDF contains all dated installments.',
                              ),
                              (
                                '5. Consent',
                                'Submitting records consent to the exact agreement and Key Facts Statement for local testing.',
                              ),
                            ]) ...[
                              Text(
                                heading,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              Text(body),
                              const SizedBox(height: 12),
                            ],
                            const SizedBox(height: 12),
                            TextButton(
                              onPressed: () =>
                                  _pdf(LoanDocument.agreement, save: false),
                              child: const Text('View agreement PDF'),
                            ),
                          ],
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 12,
                children: [
                  TextButton(
                    onPressed: documents == null
                        ? null
                        : () => _pdf(LoanDocument.agreement, save: true),
                    child: const Text('Download PDF'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted) widget.onReturnFromDisclosure();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<LoanDocuments>(
    future: _documents,
    builder: (context, snapshot) => _buildDetails(context, snapshot),
  );

  Widget _buildDetails(
    BuildContext context,
    AsyncSnapshot<LoanDocuments> snapshot,
  ) {
    final quote = widget.quote;
    final expiry = quote.expiresAt;
    final expired = expiry != null && !expiry.isAfter(DateTime.now());
    final openVerification = widget.openVerification;
    final documents = snapshot.data;
    final integrated = widget.acceptance != null;
    final documentsReady = integrated
        ? documents != null &&
              !snapshot.hasError &&
              snapshot.connectionState == ConnectionState.done
        : quote.agreement?.isAvailable == true &&
              quote.keyFacts?.isAvailable == true;
    final canSubmit =
        integrated &&
        documentsReady &&
        documents!.verificationComplete &&
        !expired;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (expired) ...[
          const BorrowerNotice(
            'This quote has expired. Request a current quote to review the latest terms.',
          ),
          const SizedBox(height: 12),
          PrimaryButton(title: 'Refresh quote', onPressed: widget.onRefresh),
          const SizedBox(height: 18),
        ],
        BrandCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BorrowerDetailRow(
                'Loan amount',
                formatLoanAmount(quote.principalPaise),
              ),
              BorrowerDetailRow('Repayment term', '${quote.months} months'),
              if (quote.interestRate case final rate?)
                BorrowerDetailRow('Interest rate', rate),
              BorrowerDetailRow(
                'Total interest',
                formatLoanAmount(quote.interestPaise),
              ),
              for (final charge in quote.charges)
                BorrowerDetailRow(
                  charge.label,
                  formatLoanAmount(charge.amountPaise),
                ),
              BorrowerDetailRow(
                'Monthly EMI',
                formatLoanAmount(quote.regularEmiPaise),
              ),
              if (quote.finalEmiPaise != quote.regularEmiPaise)
                BorrowerDetailRow(
                  'Final EMI',
                  formatLoanAmount(quote.finalEmiPaise),
                ),
              if (quote.firstDueDate case final date?)
                BorrowerDetailRow('First EMI due', formatBorrowerDate(date)),
              BorrowerDetailRow(
                'Total you repay',
                formatLoanAmount(quote.totalRepaymentPaise),
              ),
              if (expiry != null)
                BorrowerDetailRow(
                  'Quote expires',
                  '${formatBorrowerDate(expiry.toLocal())} ${TimeOfDay.fromDateTime(expiry.toLocal()).format(context)}',
                ),
              if (!expired)
                ExpansionTile(
                  expansionAnimationStyle:
                      MediaQuery.disableAnimationsOf(context)
                      ? AnimationStyle.noAnimation
                      : const AnimationStyle(
                          duration: Duration(milliseconds: 180),
                        ),
                  tilePadding: EdgeInsets.zero,
                  title: const Text('View repayment schedule'),
                  children: [_ScheduleRows(quote.schedule)],
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        BrandCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Key Facts Statement', style: text.titleMedium),
              BorrowerDetailRow(
                'Net proceeds',
                formatLoanAmount(quote.netProceedsPaise),
              ),
              BorrowerDetailRow(
                'Annual percentage rate (APR)',
                documents == null
                    ? quote.apr
                    : '${documents.aprPercent.toStringAsFixed(2)}%',
              ),
              ExpansionTile(
                expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
                    ? AnimationStyle.noAnimation
                    : const AnimationStyle(
                        duration: Duration(milliseconds: 180),
                      ),
                tilePadding: EdgeInsets.zero,
                title: const Text('Disclosure details'),
                children: [
                  if (documents == null)
                    _DisclosureBody(quote.keyFacts)
                  else
                    const Text(
                      'Synthetic, non-binding disclosure. APR uses dated cash flows on an Actual/365 basis.',
                    ),
                ],
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: expired || (integrated && !documentsReady)
                          ? null
                          : () => _showAgreement(context, documents),
                      child: const Text('Loan agreement'),
                    ),
                    if (integrated)
                      TextButton(
                        onPressed: documentsReady && !expired
                            ? () => _pdf(LoanDocument.kfs, save: false)
                            : null,
                        child: const Text('View KFS (PDF)'),
                      ),
                    TextButton(
                      onPressed: integrated && documentsReady && !expired
                          ? () => _pdf(LoanDocument.kfs, save: true)
                          : null,
                      child: const Text('Download KFS (PDF)'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(
            'I have read the loan agreement and Key Facts Statement.',
          ),
          value: _consent && !expired,
          subtitle: integrated
              ? const Text(
                  'I consent to submitting this synthetic application under these exact terms.',
                )
              : null,
          onChanged:
              (integrated ? canSubmit : documentsReady && !expired) &&
                  !_submitting
              ? (value) => setState(() => _consent = value ?? false)
              : null,
        ),
        if (integrated && snapshot.connectionState == ConnectionState.waiting)
          const LoanProgress('Preparing your loan documents')
        else if (integrated && snapshot.hasError && !expired)
          LoanLoadError(
            'We couldn’t load the loan documents.',
            onRetry: () => setState(_loadDocuments),
          )
        else if (!documentsReady)
          const BorrowerNotice(
            'Both documents are required before you can acknowledge them.',
          ),
        const SizedBox(height: 12),
        if (!expired &&
            openVerification != null &&
            (!integrated || documents?.verificationComplete != true)) ...[
          OutlineButton(
            title: 'Verification checklist',
            onPressed: openVerification,
          ),
          const SizedBox(height: 12),
        ],
        if (!integrated)
          const BorrowerNotice('Loan acceptance is currently unavailable.')
        else if (documentsReady && documents?.verificationComplete != true)
          const BorrowerNotice(
            'Complete the verification checklist before submitting.',
          ),
        if (_submissionError case final error?)
          BorrowerNotice(error, isError: true),
        const SizedBox(height: 12),
        PrimaryButton(
          title: integrated ? 'Submit application' : 'Accept loan',
          enabled: canSubmit && _consent,
          isLoading: _submitting,
          onPressed: () {
            if (canSubmit) _submit(documents);
          },
        ),
      ],
    );
  }
}

class RepaymentScheduleScreen extends StatefulWidget {
  const RepaymentScheduleScreen({
    required this.installments,
    this.loadCurrentQuote,
    this.onSessionExpired,
    super.key,
  });

  final List<LoanInstallment> installments;
  final Future<LoanQuote> Function()? loadCurrentQuote;
  final VoidCallback? onSessionExpired;

  @override
  State<RepaymentScheduleScreen> createState() =>
      _RepaymentScheduleScreenState();
}

class _RepaymentScheduleScreenState extends State<RepaymentScheduleScreen> {
  Future<LoanQuote>? _current;
  AppLifecycleListener? _lifecycle;
  Timer? _expiryTimer;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.loadCurrentQuote != null) {
      _current = _load();
      _lifecycle = AppLifecycleListener(onResume: _refresh);
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _expiryTimer?.cancel();
    super.dispose();
  }

  Future<LoanQuote> _load() async {
    _expiryTimer?.cancel();
    _loading = true;
    try {
      final quote = await widget.loadCurrentQuote!();
      final remaining = quote.expiresAt?.difference(DateTime.now());
      if (mounted && remaining != null && remaining > Duration.zero) {
        _expiryTimer = Timer(remaining, () => setState(() {}));
      }
      return quote;
    } on InvalidSessionException {
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        widget.onSessionExpired?.call();
      }
      rethrow;
    } finally {
      _loading = false;
    }
  }

  void _refresh() {
    if (!_loading) {
      final next = _load();
      setState(() {
        _current = next;
      });
    }
  }

  @override
  Widget build(BuildContext context) => BorrowerPage(
    title: 'Repayment schedule',
    description: 'Review the amounts and due dates in your quote.',
    child: _current == null
        ? _rows(context, widget.installments)
        : FutureBuilder<LoanQuote>(
            future: _current,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LoanProgress('Checking your loan quote');
              }
              if (snapshot.error is LoanQuoteStale ||
                  (snapshot.data?.expiresAt?.isAfter(DateTime.now()) ==
                      false)) {
                return const BorrowerNotice('This quote is no longer current.');
              }
              if (snapshot.error is InvalidSessionException) {
                return const BorrowerNotice('Your session has expired.');
              }
              if (snapshot.hasError) {
                return LoanLoadError(
                  'We couldn’t load your schedule.',
                  onRetry: _refresh,
                );
              }
              return _rows(context, snapshot.requireData.schedule);
            },
          ),
  );

  Widget _rows(BuildContext context, List<LoanInstallment> installments) =>
      BrandCard(child: _ScheduleRows(installments));
}

class _ScheduleRows extends StatelessWidget {
  const _ScheduleRows(this.installments);

  final List<LoanInstallment> installments;

  @override
  Widget build(BuildContext context) => installments.isEmpty
      ? const BorrowerNotice('The repayment schedule is currently unavailable.')
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in installments) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: LayoutBuilder(
                  builder: (context, bounds) {
                    final label = Text('Installment ${item.number}');
                    final date = Text(formatBorrowerDate(item.dueDate));
                    final amount = Text(
                      formatLoanAmount(item.amountPaise),
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      textAlign: TextAlign.end,
                    );
                    if (bounds.maxWidth <
                        MediaQuery.textScalerOf(context).scale(14) * 20) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          label,
                          const SizedBox(height: 4),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 12,
                            children: [date, amount],
                          ),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: label),
                        const SizedBox(width: 8),
                        Expanded(child: date),
                        const SizedBox(width: 8),
                        Expanded(child: amount),
                      ],
                    );
                  },
                ),
              ),
              if (item.principalPaise != null && item.interestPaise != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Principal ${formatLoanAmount(item.principalPaise!)} · Interest ${formatLoanAmount(item.interestPaise!)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              const Divider(height: 1, color: ThemeConfig.ruleLight),
            ],
          ],
        );
}

class LoanDisclosureScreen extends StatelessWidget {
  const LoanDisclosureScreen({
    required this.title,
    required this.document,
    super.key,
  });

  final String title;
  final LoanDisclosure? document;

  @override
  Widget build(BuildContext context) {
    return BorrowerPage(
      title: title,
      referenceHeader: true,
      description: 'Review the document supplied with your quote.',
      child: BrandCard(child: _DisclosureBody(document)),
    );
  }
}

class _DisclosureBody extends StatelessWidget {
  const _DisclosureBody(this.document);

  final LoanDisclosure? document;

  @override
  Widget build(BuildContext context) {
    final disclosure = document;
    if (disclosure == null || !disclosure.isAvailable) {
      return const BorrowerNotice('This document is currently unavailable.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Version ${disclosure.version}',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 12),
        SelectableText(
          disclosure.text,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
      ],
    );
  }
}
