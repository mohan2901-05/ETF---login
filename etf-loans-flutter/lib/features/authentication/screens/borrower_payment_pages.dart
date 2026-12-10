import 'package:etf_loans/core/errors/app_errors.dart';
import 'package:etf_loans/features/authentication/services/api_borrower_payments.dart';
import 'package:etf_loans/features/loan_application/loan_amount_format.dart';
import 'package:etf_loans/features/loan_application/loan_load_widgets.dart';
import 'package:etf_loans/features/loan_application/loan_quote.dart';
import 'package:etf_loans/features/onboarding/borrower_form_widgets.dart';
import 'package:etf_loans/shared/widgets/borrower_detail_row.dart';
import 'package:etf_loans/shared/widgets/brand_card.dart';
import 'package:etf_loans/shared/widgets/custom_widgets.dart';
import 'package:flutter/material.dart';

// Hallmark app screens. Amount review and result use the shared ETF loan layout.
class BorrowerPaymentPage extends StatefulWidget {
  const BorrowerPaymentPage({
    required this.installment,
    required this.start,
    required this.read,
    this.returnLabel = 'Back to repayment schedule',
    super.key,
  });

  final LoanInstallment installment;
  final Future<SyntheticPayment> Function(String, SyntheticPaymentStatus) start;
  final Future<SyntheticPayment> Function(String) read;
  final String returnLabel;

  @override
  State<BorrowerPaymentPage> createState() => _BorrowerPaymentPageState();
}

class _BorrowerPaymentPageState extends State<BorrowerPaymentPage> {
  final _key = newBorrowerRequestId();
  SyntheticPaymentStatus? _scenario;
  bool _started = false;
  bool _busy = false;
  bool _conflict = false;
  String? _error;

  Future<void> _submit() async {
    final scenario = _scenario;
    if (_busy || scenario == null) return;
    setState(() {
      _started = _busy = true;
      _error = null;
    });
    try {
      final payment = await widget.start(_key, scenario);
      if (!mounted) return;
      setState(() => _busy = false);
      final read = widget.read;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BorrowerPaymentResult(
            initial: payment,
            load: () => read(payment.id),
            returnLabel: widget.returnLabel,
          ),
        ),
      );
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context);
      }
    } on BorrowerPaymentConflict catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _conflict = true;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is AppError
            ? '${error.message} Retry with the same payment request.'
            : 'Could not confirm the payment. Retry with the same request.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final emi = widget.installment;
    return BorrowerPage(
      title: 'Pay EMI',
      description:
          'Review your next installment before making a synthetic payment.',
      referenceHeader: true,
      submitting: _busy,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BrandCard(
            child: Column(
              children: [
                BorrowerDetailRow('Installment', 'EMI ${emi.number}'),
                BorrowerDetailRow('Due date', formatBorrowerDate(emi.dueDate)),
                BorrowerDetailRow(
                  'Principal',
                  formatLoanAmount(emi.principalPaise!),
                ),
                BorrowerDetailRow(
                  'Interest',
                  formatLoanAmount(emi.interestPaise!),
                ),
                BorrowerDetailRow(
                  'Amount due',
                  formatLoanAmount(emi.amountPaise),
                  divider: false,
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          DropdownButtonFormField<SyntheticPaymentStatus>(
            isExpanded: true,
            initialValue: _scenario,
            decoration: const InputDecoration(
              labelText: 'Synthetic outcome',
              helperText: 'Only a successful payment reduces the balance.',
              helperMaxLines: 4,
            ),
            items: const [
              DropdownMenuItem(
                value: SyntheticPaymentStatus.succeeded,
                child: Text('Immediate success'),
              ),
              DropdownMenuItem(
                value: SyntheticPaymentStatus.failed,
                child: Text('Immediate failure'),
              ),
              DropdownMenuItem(
                value: SyntheticPaymentStatus.pending,
                child: Text('Pending'),
              ),
            ],
            onChanged: _started
                ? null
                : (value) => setState(() => _scenario = value),
          ),
          const SizedBox(height: 18),
          if (_error case final error?) BorrowerNotice(error, isError: true),
          PrimaryButton(
            title: _started
                ? 'Retry payment request'
                : switch (_scenario) {
                    SyntheticPaymentStatus.succeeded =>
                      'Pay ${formatLoanAmount(emi.amountPaise)}',
                    SyntheticPaymentStatus.failed => 'Submit failed payment',
                    SyntheticPaymentStatus.pending => 'Submit pending payment',
                    null => 'Choose a synthetic outcome',
                  },
            onPressed: _submit,
            enabled: !_conflict && _scenario != null,
            isLoading: _busy,
          ),
        ],
      ),
    );
  }
}

class BorrowerPaymentResult extends StatefulWidget {
  const BorrowerPaymentResult({
    this.initial,
    required this.load,
    this.returnLabel = 'Back to repayment schedule',
    super.key,
  });

  final SyntheticPayment? initial;
  final Future<SyntheticPayment> Function() load;
  final String returnLabel;

  @override
  State<BorrowerPaymentResult> createState() => _BorrowerPaymentResultState();
}

class _BorrowerPaymentResultState extends State<BorrowerPaymentResult> {
  late Future<SyntheticPayment> _result = widget.initial == null
      ? widget.load()
      : Future.value(widget.initial);
  bool _refreshing = false;

  void _refresh() {
    if (_refreshing) return;
    final result = Future.sync(widget.load).whenComplete(() {
      if (mounted) setState(() => _refreshing = false);
    });
    setState(() {
      _refreshing = true;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<SyntheticPayment>(
    future: _result,
    builder: (context, snapshot) {
      final payment = snapshot.data;
      final pending = payment?.status == SyntheticPaymentStatus.pending;
      final error = snapshot.error;
      final title = switch (payment?.status) {
        SyntheticPaymentStatus.succeeded => 'EMI paid',
        SyntheticPaymentStatus.failed => 'Payment failed',
        SyntheticPaymentStatus.pending => 'Payment pending',
        null => 'Payment status',
      };
      return BorrowerPage(
        title: title,
        referenceHeader: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (payment == null &&
                snapshot.connectionState != ConnectionState.done)
              const LoanProgress('Checking payment status')
            else if (snapshot.hasError || payment == null)
              LoanLoadError(
                error is AppError
                    ? error.message
                    : 'The payment status could not be loaded.',
                onRetry: _refresh,
              )
            else ...[
              BorrowerNotice(
                switch (payment.status) {
                  SyntheticPaymentStatus.succeeded =>
                    payment.closedLoan
                        ? 'Your final synthetic EMI is settled. Your loan is closed.'
                        : 'Your synthetic installment is settled.',
                  SyntheticPaymentStatus.failed => 'This installment is still unpaid. You can retry from the schedule.',
                  SyntheticPaymentStatus.pending => 'This EMI is awaiting confirmation. Refresh its status before trying to pay again. Your balance updates after a successful payment.',
                },
                isError: payment.status == SyntheticPaymentStatus.failed,
                icon: switch (payment.status) {
                  SyntheticPaymentStatus.succeeded =>
                    Icons.check_circle_outline,
                  SyntheticPaymentStatus.failed => Icons.error_outline,
                  SyntheticPaymentStatus.pending => Icons.schedule,
                },
              ),
              const SizedBox(height: 16),
              if (pending) ...[
                PrimaryButton(
                  title: _refreshing
                      ? 'Checking payment status'
                      : 'Refresh status',
                  isLoading: _refreshing,
                  onPressed: _refresh,
                ),
                const SizedBox(height: 16),
              ],
              BrandCard(
                child: Column(
                  children: [
                    BorrowerDetailRow('Installment', 'EMI ${payment.number}'),
                    BorrowerDetailRow(
                      'Amount',
                      formatLoanAmount(payment.amountPaise),
                    ),
                    BorrowerDetailRow(
                      'Principal',
                      formatLoanAmount(payment.principalPaise),
                    ),
                    BorrowerDetailRow(
                      'Interest',
                      formatLoanAmount(payment.interestPaise),
                    ),
                    BorrowerDetailRow('Reference', payment.id, divider: false),
                  ],
                ),
              ),
            ],
            SecondaryButton(
              title: widget.returnLabel,
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
      );
    },
  );
}

class BorrowerDeletionPage extends StatefulWidget {
  const BorrowerDeletionPage({
    required this.load,
    required this.request,
    required this.cancel,
    super.key,
  });

  final Future<String?> Function() load;
  final Future<String?> Function(String key, String confirmation) request;
  final Future<void> Function(String id) cancel;

  @override
  State<BorrowerDeletionPage> createState() => _BorrowerDeletionPageState();
}

class _BorrowerDeletionPageState extends State<BorrowerDeletionPage> {
  late Future<String?> _request = widget.load();
  var _key = newBorrowerRequestId();
  String _confirmation = '';
  String? _feedback;
  bool _failed = false;
  bool _busy = false;

  void _refresh() {
    final request = widget.load();
    setState(() {
      _request = request;
    });
  }

  Future<void> _change(String? active) async {
    if (_busy || (active == null && _confirmation != 'DELETE')) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      String? id;
      if (active == null) {
        id = await widget.request(_key, _confirmation);
      } else {
        await widget.cancel(active);
      }
      if (!mounted) return;
      final next = Future<String?>.value(id);
      setState(() {
        _request = next;
        _key = newBorrowerRequestId();
        _confirmation = '';
        _feedback = active != null
            ? 'Deletion request canceled.'
            : id != null
            ? 'Deletion request submitted for review.'
            : 'This deletion request was already canceled.';
        _failed = false;
      });
    } on BorrowerPaymentConflict catch (error) {
      if (mounted) {
        _refresh();
        setState(() {
          _feedback = error.message;
          _failed = true;
        });
      }
    } catch (_) {
      if (mounted)
        setState(() {
          _feedback = 'The request could not be confirmed. Please retry.';
          _failed = true;
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => BorrowerPage(
    title: 'Delete account',
    description: 'Submit a reversible request for review. You can sign in and access your loan history while it is open.',
    referenceHeader: true,
    submitting: _busy,
    child: FutureBuilder<String?>(
      future: _request,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done)
          return const LoanProgress('Loading request status');
        if (snapshot.hasError)
          return LoanLoadError(
            'Could not load your deletion request.',
            onRetry: _refresh,
          );
        final active = snapshot.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_feedback case final feedback?)
              BorrowerNotice(feedback, isError: _failed)
            else if (active != null)
              const BorrowerNotice(
                'Your deletion request is open. Cancel it to apply for a new loan.',
              ),
            if (active == null) ...[
              const SizedBox(height: 16),
              const Text(
                'Resolve any outstanding application or loan before requesting deletion.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Type DELETE to confirm',
                ),
                onChanged: (value) => setState(() => _confirmation = value),
              ),
            ],
            const SizedBox(height: 18),
            PrimaryButton(
              title: active != null
                  ? 'Cancel deletion request'
                  : 'Request account deletion',
              enabled: active != null || _confirmation == 'DELETE',
              isLoading: _busy,
              onPressed: () => _change(active),
            ),
          ],
        );
      },
    ),
  );
}
