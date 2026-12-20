import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import '../items/catalogue_sync.dart';
import '../orders/order_status_screen.dart';
import 'voucher_document_screen.dart';

const _components = {
  'OUTSTANDING': 'Official outstanding',
  'LEDGER_BALANCE': 'Ledger balances',
  'VOUCHER_HISTORY': 'Vouchers and bills',
};

class TallyFinancialArchive extends StatefulWidget {
  const TallyFinancialArchive(
      {super.key, required this.workspace, this.datasetId, this.ordersOnly = false, this.refresh = 0});
  final String workspace;
  final int? datasetId;
  final bool ordersOnly;
  final int refresh;

  @override
  State<TallyFinancialArchive> createState() => _TallyFinancialArchiveState();
}

class _TallyFinancialArchiveState extends State<TallyFinancialArchive> {
  Map<String, dynamic>? _generation;
  Map<String, dynamic>? _capture;
  Map<String, dynamic>? _bill;
  String _component = 'OUTSTANDING';
  String _part = 'generations';
  int _page = 1;
  int _request = 0;

  Timer? _selectionLease;

  void _clearSelection() {
    if (!mounted) return;
    _selectionLease?.cancel();
    _generation = null;
    _capture = null;
    _bill = null;
    _select('generations');
  }

  @override
  void initState() {
    super.initState();
    ApiClient.commercialReadRevision.addListener(_clearSelection);
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_clearSelection);
    _selectionLease?.cancel();
    super.dispose();
  }

  void _select(String part) => setState(() {
        _part = part;
        _page = 1;
        _request++;
      });

  void _pageBy(int offset) => setState(() {
        _page += offset;
        _request++;
      });

  void _openVoucher(Map<String, dynamic> row, Map generation, Map capture) {
    final revision = ApiClient.commercialReadRevision.value;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (context) => ValueListenableBuilder(
            valueListenable: ApiClient.commercialReadRevision,
            builder: (context, current, _) => current != revision ||
                    ApiClient.workspace != widget.workspace
                ? const Scaffold(
                    body: Center(
                        child: Text(
                            'Reopen the historical voucher from Company workspaces.')))
                : VoucherDocumentScreen.archived(archivedLoader: () async {
                    final response = await repos.tally
                        .archivedFinance(workspace: widget.workspace, filters: {
                      'part': 'voucher_document',
                      'component': 'VOUCHER_HISTORY',
                      'dataset': generation['dataset_id'] as int,
                      'connection': generation['connection_id'] as int,
                      'capture': capture['capture_id'] as String,
                      'version': row['version_id'] as int,
                    });
                    final document = response['document'];
                    if (document is! Map<String, dynamic> ||
                        ApiClient.workspace != widget.workspace ||
                        ApiClient.commercialReadRevision.value != revision) {
                      throw StateError(
                          'Historical voucher unavailable. Reopen it from Company workspaces.');
                    }
                    return document;
                  }))));
  }

  @override
  Widget build(BuildContext context) {
    final generation = _generation;
    final capture = _capture;
    final bill = _bill;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const ListTile(
        leading: Icon(Icons.history),
        title: Text('Archived financial history'),
        subtitle: Text('Historical records · Read only'),
      ),
      if (generation != null) ...[
        Text('${generation['name']}'),
        if (generation['fiscal_year_start'] != null)
          Text(
              "${generation['fiscal_year_start']} to ${generation['fiscal_year_end']}"),
        if (generation['archived_at'] != null)
          TextButton(
              onPressed: () {
                _capture = null;
                _bill = null;
                _select('orders');
              },
              child: const Text('Orders, dispatches and invoices')),
        TextButton(
            onPressed: () {
              _generation = null;
              _capture = null;
              _bill = null;
              _select('generations');
            },
            child: const Text('Choose archived generation')),
        if (!widget.ordersOnly) DropdownButton<String>(
          value: _component,
          isExpanded: true,
          items: _components.entries
              .map((entry) => DropdownMenuItem(
                    value: entry.key,
                    child: Text(entry.value, overflow: TextOverflow.ellipsis),
                  ))
              .toList(),
          onChanged: (component) {
            if (component == null) return;
            _component = component;
            _capture = null;
            _bill = null;
            _select('captures');
          },
        ),
      ],
      if (capture != null) ...[
        Text(
            "Original capture ${capture['source_as_of']} · Published ${capture['published_at']}"),
        if (capture['period_start'] != null)
          Text(
              "Accounting period ${capture['period_start']} to ${capture['period_end']}"),
        if (capture['accounting_as_of'] != null)
          Text("Accounting date ${capture['accounting_as_of']}"),
        Wrap(children: [
          TextButton(
              onPressed: () {
                _capture = null;
                _bill = null;
                _select('captures');
              },
              child: const Text('Choose capture')),
          if (_component == 'VOUCHER_HISTORY') ...[
            TextButton(
                onPressed: () {
                  _bill = null;
                  _select('bills');
                },
                child: const Text('Captured bills')),
            TextButton(
                onPressed: () {
                  _bill = null;
                  _select('vouchers');
                },
                child: const Text('Captured vouchers')),
          ],
          if (_component == 'OUTSTANDING') ...[
            TextButton(
                onPressed: () => _select('balances'),
                child: const Text('Outstanding balances')),
            TextButton(
                onPressed: () => _select('bills'),
                child: const Text('Pending bills')),
          ],
        ]),
      ],
      _ArchivePage(
        key: ValueKey(_request),
        refresh: widget.refresh,
        workspace: widget.workspace,
        filters: {
          'part': _part,
          'page': _page,
          if (generation == null && widget.datasetId != null)
            'dataset': widget.datasetId!,
          if (generation != null) ...{
            'dataset': generation['dataset_id'] as int,
            'connection': generation['connection_id'] as int,
            'component': _component,
          },
          if (capture != null) 'capture': capture['capture_id'] as String,
          if (bill != null) ...{
            'bill': bill['bill_guid'] as String,
            'customer': bill['customer_id'] as int
          },
        },
        item: (row, retainedUntil) {
          if (_part == 'generations') {
            return ListTile(
                title: Text(row['name'].toString()),
                subtitle:
                    Text("Archived ${row['retired_at'] ?? row['archived_at']}"),
                onTap: () {
                  _selectionLease?.cancel();
                  if (retainedUntil != null) {
                    final remaining = retainedUntil - DateTime.now().millisecondsSinceEpoch;
                    if (remaining <= 0) {
                      _clearSelection();
                      return;
                    }
                    _selectionLease = Timer(Duration(milliseconds: remaining), _clearSelection);
                  }
                  _generation = row;
                  _select(widget.ordersOnly ? 'orders' : 'captures');
                });
          }
          if (_part == 'captures') {
            return ListTile(
                title: Text(row['source_as_of'].toString()),
                subtitle: Text(
                    "${row['capture_state']} · ${row['freshness']} · Held ${row['held_count'] ?? 0}"),
                onTap: () {
                  _capture = row;
                  _select(_component == 'VOUCHER_HISTORY'
                      ? 'vouchers'
                      : 'balances');
                });
          }
          if (_part == 'orders') {
            final invoices = row['invoices'] as List? ?? const [];
            return ListTile(
              title: Text("Order #${row['id']} · ${row['customer']}"),
              subtitle: Text([
                "${row['status']} · ${row['dispatched_at'] ?? row['created_at']}",
                for (final invoice in invoices)
                  "${invoice['invoice_number']} · ₹${invoice['total']}",
              ].join('\n')),
              onTap: !CatalogueSync.ordersEnabled || generation == null ? null : () {
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OrderStatusScreen(
                    orderId: row['id'] as int, archiveDataset: generation['dataset_id'] as int)));
              },
            );
          }
          if (_part == 'balances') {
            return ListTile(
                title: Text(
                    "${row['ledger_name'] ?? 'Ledger ${row['ledger_id']}'}"),
                subtitle: Text(_component == 'OUTSTANDING'
                    ? "${row['currency']} ${row['receivable']} receivable · ${row['credit']} credit"
                    : "${row['currency']} ${row['signed_amount']} closing · ${row['opening_amount'] ?? 'Unavailable'} opening"));
          }
          if (_part == 'bills') {
            final aging = row['aging_bucket'] as String?;
            return ListTile(
                title: Text("${row['bill_reference']} · ${row['status']}"),
                subtitle: Text([
                  "${row['currency']} ${row['pending_amount']}",
                  "Bill date ${row['bill_date'] ?? 'unavailable'}",
                  "Due ${row['due_date'] ?? 'unavailable'}",
                  if (aging != null)
                    "Aging ${aging.toLowerCase().replaceAll('_', ' ')}",
                  "Accounting date ${row['as_of']}",
                ].join(' · ')),
                trailing: row['bill_guid'] == null || row['customer_id'] == null
                    ? null
                    : TextButton(
                        onPressed: () {
                          _bill = row;
                          _select('vouchers');
                        },
                        child: const Text('Allocations')));
          }
          if (row['postings'] is List) {
            return ListTile(
              title: Text("${row['voucher_number']} · ${row['voucher_type']}"),
              subtitle: Text("${row['voucher_date']} · ${row['state']}"),
              trailing: const Icon(Icons.chevron_right),
              onTap: generation != null &&
                      capture != null &&
                      row['version_id'] is int
                  ? () => _openVoucher(row, generation, capture)
                  : null,
            );
          }
          return ListTile(
              title: Text(
                  "${row['voucher_number']} · ${row['category']} · ${row['state']}"),
              subtitle: Text(
                  "Version ${row['version_id']} · ${row['voucher_date']}\n"
                  "Customer posting ${row['currency']} ${row['customer_posting_amount']}\n"
                  "Source voucher amount ${row['currency']} ${row['source_voucher_amount']}\n"
                  "${(row['allocations'] as List? ?? []).map((a) => '${a['classification']} ${a['amount']}').join(' · ')}"));
        },
        onPage: _pageBy,
      ),
    ]);
  }
}

class _ArchivePage extends StatefulWidget {
  const _ArchivePage(
      {super.key,
      required this.workspace,
      required this.filters,
      required this.refresh,
      required this.item,
      required this.onPage});
  final String workspace;
  final Map<String, Object> filters;
  final int refresh;
  final Widget Function(Map<String, dynamic>, int?) item;
  final ValueChanged<int> onPage;

  @override
  State<_ArchivePage> createState() => _ArchivePageState();
}

class _ArchivePageState extends State<_ArchivePage> {
  late Stream<Map<String, dynamic>> _result;
  Timer? _expiry;
  int? _expiresAt;
  bool _invalidated = false;

  @override
  void initState() {
    super.initState();
    ApiClient.commercialReadRevision.addListener(_invalidate);
    _result = _load();
  }

  Stream<Map<String, dynamic>> _load() => repos.tally.archivedFinancePages(
      workspace: widget.workspace, filters: widget.filters);

  @override
  void didUpdateWidget(_ArchivePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) _result = _load();
  }

  void _invalidate() {
    if (mounted) setState(() => _invalidated = true);
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_invalidate);
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, dynamic>>(
        stream: _result,
        builder: (context, state) {
          if (_invalidated) return const Text('Reopen this workspace to verify access to historical orders.');
          if (!state.hasData && !state.hasError && state.connectionState != ConnectionState.done) {
            return const LoadingSkeleton(layout: LoadingSkeletonLayout.financial, inline: true, count: 2);
          }
          final data = state.data ?? {};
          if (data['_retained_until'] case final int expiresAt when _expiresAt != expiresAt) {
            _expiresAt = expiresAt;
            _expiry?.cancel();
            final delay = expiresAt - DateTime.now().millisecondsSinceEpoch;
            _expiry = Timer(Duration(milliseconds: delay < 0 ? 0 : delay), () {
              if (mounted) setState(() {});
            });
          }
          if (data['_retained_until'] == null) {
            _expiry?.cancel();
            _expiresAt = null;
          } else if (_expiresAt! <= DateTime.now().millisecondsSinceEpoch) {
            return const Text('Reconnect to verify access to historical orders.');
          }
          final rows = data['results'] as List? ?? [];
          final attempt = data['latest_attempt'];
          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (attempt is Map)
                  Text(
                      "Last attempt ${attempt['status']} · ${attempt['source_as_of']}"),
                if (rows.isEmpty)
                  const ListTile(
                      title: Text('Historical evidence unavailable'),
                      subtitle: Text(
                          'Choose a verified generation and capture. Review attribution if evidence is missing.')),
                for (final row in rows.whereType<Map>())
                  widget.item(Map<String, dynamic>.from(row), data['_retained_until'] as int?),
                if (data['previous'] != null || data['next'] != null)
                  Row(children: [
                    if (data['previous'] != null)
                      TextButton(
                          onPressed: () => widget.onPage(-1),
                          child: const Text('Previous')),
                    if (data['next'] != null)
                      TextButton(
                          onPressed: () => widget.onPage(1),
                          child: const Text('Next')),
                  ]),
              ]);
        },
      );
}
