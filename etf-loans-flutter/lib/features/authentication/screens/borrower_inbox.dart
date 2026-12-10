import 'package:etf_loans/features/authentication/models/borrower_inbox_entry.dart';
import 'package:etf_loans/features/loan_application/loan_load_widgets.dart';
import 'package:etf_loans/features/onboarding/borrower_form_widgets.dart';
import 'package:etf_loans/shared/widgets/brand_card.dart';
import 'package:etf_loans/theme/theme_config.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

export 'package:etf_loans/features/authentication/models/borrower_inbox_entry.dart';

// Hallmark app screen. ETF-032 uses the reference icon tiles, cards and back bar.
class BorrowerInbox extends StatefulWidget {
  const BorrowerInbox({
    required this.load,
    required this.markRead,
    this.navigation,
    super.key,
  });

  final Future<List<BorrowerInboxEntry>> Function() load;
  final Future<void> Function(String id) markRead;
  final Widget? navigation;

  @override
  State<BorrowerInbox> createState() => _BorrowerInboxState();
}

class _BorrowerInboxState extends State<BorrowerInbox> {
  final _busy = <String>{};
  final _failed = <String>{};
  final _read = <String>{};
  late Future<List<BorrowerInboxEntry>> _entries;

  @override
  void initState() {
    super.initState();
    _entries = Future.sync(widget.load);
  }

  Future<void> _markRead(String id) async {
    if (_busy.contains(id)) return;
    setState(() {
      _busy.add(id);
      _failed.remove(id);
    });
    try {
      await widget.markRead(id);
      if (mounted) setState(() => _read.add(id));
    } catch (_) {
      if (mounted) setState(() => _failed.add(id));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) => BorrowerPage(
    title: 'Notifications',
    referenceHeader: true,
    bottomNavigationBar: widget.navigation,
    child: FutureBuilder<List<BorrowerInboxEntry>>(
      future: _entries,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LoanProgress('Loading notifications');
        }
        if (snapshot.hasError) {
          return LoanLoadError(
            'Notifications could not be loaded.',
            onRetry: () {
              final retry = Future.sync(widget.load);
              setState(() {
                _entries = retry;
              });
            },
          );
        }
        final entries = snapshot.requireData;
        if (entries.isEmpty) {
          return const BrandCard(child: Text('No notifications yet.'));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in entries)
              Padding(
                key: ValueKey(entry.id),
                padding: const EdgeInsets.only(bottom: 18),
                child: _InboxCard(
                  entry: entry,
                  read: entry.readAt != null || _read.contains(entry.id),
                  busy: _busy.contains(entry.id),
                  failed: _failed.contains(entry.id),
                  onRead: () => _markRead(entry.id),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _InboxCard extends StatelessWidget {
  const _InboxCard({
    required this.entry,
    required this.read,
    required this.busy,
    required this.failed,
    required this.onRead,
  });

  final BorrowerInboxEntry entry;
  final bool read;
  final bool busy;
  final bool failed;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context) {
    final typography = Theme.of(context).textTheme;
    final timestamp = entry.createdAt.toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    return BrandCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: ThemeConfig.tintGreen,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                switch (entry.kind) {
                  BorrowerNoticeKind.eligibility => Icons.star_rounded,
                  BorrowerNoticeKind.paymentSucceeded => Icons.check_rounded,
                  BorrowerNoticeKind.paymentFailed => Icons.error_outline,
                  BorrowerNoticeKind.paymentPending => Icons.schedule,
                  BorrowerNoticeKind.loanClosed => Icons.task_alt,
                  BorrowerNoticeKind.loanStatus => Icons.description_outlined,
                  BorrowerNoticeKind.emiReminder => Icons.schedule,
                },
                color: ThemeConfig.primaryGreen,
                size: 18,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.title, style: typography.titleSmall),
                const SizedBox(height: 4),
                Text(entry.message, style: typography.bodyMedium),
                const SizedBox(height: 8),
                Text(
                  DateFormat(
                    "d MMM yyyy 'at' hh:mm a",
                    'en_US',
                  ).format(timestamp),
                  style: typography.bodySmall,
                  semanticsLabel:
                      '${DateFormat('d MMM yyyy, h:mm a', 'en_US').format(timestamp)} India time',
                ),
                if (!read) ...[
                  if (failed)
                    const BorrowerNotice(
                      'Could not mark as read.',
                      isError: true,
                    ),
                  TextButton(
                    onPressed: busy ? null : onRead,
                    child: Text(busy ? 'Marking as read' : 'Mark as read'),
                  ),
                ] else
                  Semantics(liveRegion: true, child: const Text('Read')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
