import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/perf.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_ui.dart';

class TallyLedgerVouchers extends StatefulWidget {
  const TallyLedgerVouchers(
      {super.key, required this.ledgerId, this.customerId});

  final int ledgerId;
  final int? customerId;

  @override
  State<TallyLedgerVouchers> createState() => _TallyLedgerVouchersState();
}

class _TallyLedgerVouchersState extends State<TallyLedgerVouchers> {
  final _firstContent = FirstContentTiming();
  Map<String, dynamic> _data = {};
  DateTimeRange? _range;
  int _page = 1;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int page) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final source = _data['source'] as Map?;
      final range = _range;
      final data = await repos.tally.ledgerVouchers(
        widget.ledgerId,
        customerId: widget.customerId,
        page: page,
        capture: page == 1 ? null : source?['capture_id'] as String?,
        from: range == null ? null : toApiDate(range.start),
        to: range == null ? null : toApiDate(range.end),
      );
      if (!mounted) return;
      setState(() {
        _data = data;
        _page = page;
      });
    } catch (error) {
      if (mounted) setState(() => _error = ApiClient.mapError(error).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectPeriod(Map source) async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime.parse(source['period_start'] as String),
      lastDate: DateTime.parse(source['period_end'] as String),
      initialDateRange: _range,
    );
    if (!mounted || range == null) return;
    _range = range;
    await _load(1);
  }

  @override
  Widget build(BuildContext context) {
    final source = _data['source'] as Map?;
    final period = _data['period'] as Map?;
    final rows = _data['results'] as List? ?? [];
    final regularized = _data['recent_regularized_invoices'] as List? ?? [];
    if (rows.isNotEmpty || regularized.isNotEmpty) {
      _firstContent.submit('ledger-vouchers', context);
    }
    if (_data.isEmpty && _loading) {
      return const LoadingSkeleton(layout: LoadingSkeletonLayout.ledger);
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (period != null)
              Text(
                  '${formatDate(period['from'] as String?)} – ${formatDate(period['to'] as String?)}'),
            if (source != null)
              IconButton(
                tooltip: 'Filter voucher dates',
                icon: const Icon(Icons.date_range_outlined),
                onPressed: _loading ? null : () => _selectPeriod(source),
              ),
            IconButton(
              tooltip: 'Refresh vouchers',
              icon: const Icon(Icons.refresh),
              onPressed: _loading
                  ? null
                  : () {
                      _range = null;
                      _load(1);
                    },
            ),
          ],
        ),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null) TallyErrorBox(_error!),
        if (regularized.isNotEmpty) ...[
          Text('Recently regularized invoices',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final row in regularized.cast<Map<String, dynamic>>())
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TallyCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  title: Text([row['voucher_type'], row['voucher_number']]
                      .whereType<String>()
                      .where((value) => value.isNotEmpty)
                      .join(' · ')),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(formatDate(row['voucher_date'] as String?)),
                      TallyPostingAmounts(posting: row),
                    ],
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      context.push('/admin/invoice/${row['invoice_id']}'),
                ),
              ),
            ),
        ],
        if (rows.isEmpty && regularized.isEmpty && _error == null)
          TallyEmpty(
            source == null
                ? 'Verified voucher activity is unavailable.'
                : 'No posted vouchers in this period.',
            icon: Icons.receipt_long_outlined,
          ),
        for (final row in rows.cast<Map<String, dynamic>>())
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TallyCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                title: Text([row['voucher_type'], row['voucher_number']]
                    .whereType<String>()
                    .where((value) => value.isNotEmpty)
                    .join(' · ')),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(formatDate(row['voucher_date'] as String?)),
                    if ((row['counterparties'] as List).isNotEmpty)
                      Text((row['counterparties'] as List).join(', '),
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 4),
                    TallyPostingAmounts(posting: row),
                  ],
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(
                    '/admin/tally/voucher/${row['id']}?postedVersion=${row['version']}',
                    extra: row),
              ),
            ),
          ),
        if (rows.isNotEmpty)
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.center,
            children: [
              Text('${_data['count']} posted vouchers'),
              if (_data['previous'] != null)
                TextButton(
                    onPressed: _loading ? null : () => _load(_page - 1),
                    child: const Text('Previous')),
              if (_data['next'] != null)
                TextButton(
                    onPressed: _loading ? null : () => _load(_page + 1),
                    child: const Text('Next')),
            ],
          ),
      ],
    );
  }
}
