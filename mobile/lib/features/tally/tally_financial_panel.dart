import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/ledger_mirror.dart';
import '../../core/sync/offline_entitlement.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/sync/sync_store.dart';
import '../../core/utils/perf.dart';
import '../../data/repositories.dart';
import '../../providers.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_financial_archive.dart';
import 'tally_ui.dart';

const _labels = {
  'receivable': 'Official receivable',
  'credit': 'Official credit',
  'pending_bills': 'Pending bills',
  'receipt': 'Receipts',
  'payment': 'Payments',
  'credit_note': 'Credit adjustments',
  'debit_note': 'Debit adjustments',
  'advance': 'Advances',
  'on_account': 'On account',
  'reversal': 'Reversals',
  'bill_credit': 'Bill credit',
  'aging_covered': 'Pending with verified aging',
  'aging_unavailable': 'Pending with aging unavailable',
  'aging_current': 'Due today or later',
  'aging_overdue_1_30': '1–30 days overdue',
  'aging_overdue_31_60': '31–60 days overdue',
  'aging_overdue_61_90': '61–90 days overdue',
  'aging_overdue_over_90': 'Over 90 days overdue',
};

List<Map<String, dynamic>> _rows(dynamic value) => (value as List? ?? [])
    .whereType<Map>()
    .map((row) => Map<String, dynamic>.from(row))
    .toList();

String _caption(dynamic value) =>
    (value?.toString() ?? 'Unavailable').replaceAll('_', ' ');

class TallyFinancialDetailScope extends StatefulWidget {
  const TallyFinancialDetailScope({super.key, required this.child});
  final Widget child;

  @override
  State<TallyFinancialDetailScope> createState() =>
      _TallyFinancialDetailScopeState();
}

class _TallyFinancialDetailScopeState extends State<TallyFinancialDetailScope> {
  final int _openedReadRevision = ApiClient.commercialReadRevision.value;
  final String? _openedSession = LedgerMirror.sessionScope();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: ApiClient.commercialReadRevision,
        builder: (context, value, child) {
          final sameWorkspace = _openedSession == null
              ? value == _openedReadRevision
              : LedgerMirror.sessionScope() == _openedSession;
          if (sameWorkspace && !ApiClient.commercialRefreshPending) {
            return child!;
          }
          return TallyPage(
            title: 'Financial details',
            body: const Center(
              child: Text('Reopen this record in the current workspace.'),
            ),
          );
        },
        child: widget.child,
      );
}

class TallyFinancialPanel extends ConsumerStatefulWidget {
  const TallyFinancialPanel({super.key, this.customerId, this.connectionId});

  final int? customerId;
  final int? connectionId;

  @override
  ConsumerState<TallyFinancialPanel> createState() =>
      _TallyFinancialPanelState();
}

class _TallyFinancialPanelState extends ConsumerState<TallyFinancialPanel>
    with WidgetsBindingObserver {
  bool _open = false;
  bool _foreground = true;
  String _part = 'overview';
  String? _nativeId;
  int _page = 1;
  int _revision = 0;
  DateTimeRange? _range;

  void _invalidate() => setState(() => _revision++);

  void _navigate(String part, [String? nativeId]) => setState(() {
        _part = part;
        _nativeId = nativeId;
        _page = 1;
      });

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SyncSignals.instance.customers.addListener(_invalidate);
    SyncSignals.instance.agents.addListener(_invalidate);
    SyncSignals.instance.financial.addListener(_invalidate);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() {
      _foreground = state == AppLifecycleState.resumed;
      _revision++;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SyncSignals.instance.customers.removeListener(_invalidate);
    SyncSignals.instance.agents.removeListener(_invalidate);
    SyncSignals.instance.financial.removeListener(_invalidate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final online = ref.watch(connectivityProvider).valueOrNull == true;
    return Card(
      child: ExpansionTile(
        title: Text(widget.customerId == null
            ? 'Customer financial reporting'
            : 'Customer finances'),
        onExpansionChanged: (open) => setState(() {
          _open = open;
          _revision++;
        }),
        children: [
          if (_open)
            ValueListenableBuilder<int>(
              valueListenable: ApiClient.commercialReadRevision,
              builder: (context, scopeRevision, _) {
                final verifiedWorkspace = ApiClient.workspace;
                final live = online && verifiedWorkspace != null;
                final workspace = verifiedWorkspace ??
                    (LedgerMirror.enabled && LedgerMirror.sessionScope() != null
                        ? SyncStore.instance.workspace
                        : null);
                if (workspace == null ||
                    session == null ||
                    !ApiClient.hasToken ||
                    (!live && (!LedgerMirror.enabled || _part == 'archive')) ||
                    !_foreground ||
                    ApiClient.commercialRefreshPending) {
                  return const ListTile(
                      title: Text('Financial data unavailable'),
                      subtitle:
                          Text('Reconnect and verify the current workspace.'));
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final item in widget.customerId == null
                            ? const {
                                'overview': 'Overview',
                                'customers': 'Customers',
                                'agents': 'Agents',
                                'archive': 'Archive',
                              }.entries
                            : const {
                                'overview': 'Overview',
                                'bills': 'Bills',
                                'vouchers': 'Receipts and payments'
                              }.entries)
                          ChoiceChip(
                            label: Text(item.value),
                            selected: _part == item.key,
                            onSelected: (_) => _navigate(item.key),
                          ),
                        IconButton(
                            onPressed: _invalidate,
                            tooltip: 'Refresh finances',
                            icon: const Icon(Icons.refresh)),
                        IconButton(
                            tooltip: 'Accounting period',
                            icon: const Icon(Icons.date_range),
                            onPressed: () async {
                              final selection = await showDateRangePicker(
                                context: context,
                                firstDate: DateTime(1900),
                                lastDate: DateTime(2100),
                                initialDateRange: _range,
                              );
                              if (mounted && selection != null) {
                                setState(() {
                                  _range = selection;
                                  _page = 1;
                                });
                              }
                            }),
                      ],
                    ),
                    if (_part == 'archive')
                      TallyFinancialArchive(
                        key: ValueKey((
                          session.access,
                          workspace,
                          scopeRevision,
                          live,
                          SyncSignals.instance.customers.value,
                          SyncSignals.instance.agents.value,
                        )),
                        refresh: _revision,
                        workspace: workspace,
                      )
                    else
                      _FinancialResult(
                        part: _part,
                        key: ValueKey((
                          session.access,
                          workspace,
                          scopeRevision,
                          widget.customerId,
                          widget.connectionId,
                          _part,
                          _nativeId,
                          _page,
                          _range,
                        )),
                        refresh: (_revision, live),
                        load: () => repos.tally.retainedFinancialReport(
                          workspace: workspace,
                          online: live,
                          customerId: widget.customerId,
                          connectionId: widget.connectionId,
                          part: _part,
                          page: _page,
                          nativeId: _nativeId,
                          from:
                              _range?.start.toIso8601String().split('T').first,
                          to: _range?.end.toIso8601String().split('T').first,
                        ),
                        onPage: (offset) => setState(() => _page += offset),
                        onRelated: _navigate,
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

class _FinancialResult extends StatefulWidget {
  const _FinancialResult(
      {super.key,
      required this.part,
      required this.refresh,
      required this.load,
      required this.onPage,
      required this.onRelated});
  final Stream<Map<String, dynamic>> Function() load;
  final (int, bool) refresh;
  final String part;
  final ValueChanged<int> onPage;
  final void Function(String part, String nativeId) onRelated;

  @override
  State<_FinancialResult> createState() => _FinancialResultState();
}

class _FinancialResultState extends State<_FinancialResult> {
  final _firstContent = FirstContentTiming();
  late Stream<Map<String, dynamic>> _result = _load();
  late final AppLifecycleListener _lifecycle;
  bool _retained = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () {
      if (_retained) {
        setState(() {
          _expired = true;
          _result = _load();
        });
      }
    });
  }

  @override
  void didUpdateWidget(covariant _FinancialResult oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refresh != oldWidget.refresh) _result = _load();
  }

  Stream<Map<String, dynamic>> _load() => widget.load().map((data) {
    _retained = data['_retained_until'] is int;
    if (data['_retained_until'] case final int expiry) {
      _expiry?.cancel();
      _expired = false;
      _expiry = Timer(Duration(milliseconds: expiry - DateTime.now().millisecondsSinceEpoch), () {
        if (mounted) setState(() => _expired = true);
      });
    } else {
      _expiry?.cancel();
      _expired = false;
    }
    return data;
  });
  Timer? _expiry;
  bool _expired = false;

  @override
  void dispose() {
    _expiry?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  List<Widget> _amounts(dynamic value) => [
        for (final amounts in _rows(value))
          for (final label in _labels.entries)
            if (amounts[label.key] != null)
              Text(
                  '${label.value} · ${amounts['currency']} ${amounts[label.key]}'),
      ];

  Widget _source(Map source) => Text(
        [
          if (source['accounting_as_of'] != null)
            "As of ${source['accounting_as_of']}",
          if (source['source_as_of'] != null)
            "Imported ${tallyDate(source['source_as_of'])}",
          if (source['freshness'] == 'STALE') 'May be out of date',
        ].join(' · '),
        style: Theme.of(context).textTheme.bodySmall,
      );

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, dynamic>>(
        stream: _result,
        builder: (context, snapshot) {
          if (!snapshot.hasData && snapshot.connectionState != ConnectionState.done) {
            return const LoadingSkeleton(layout: LoadingSkeletonLayout.dashboard, inline: true, count: 2);
          }
          final data = snapshot.data;
          if (_expired) {
            return const TallyErrorBox(OfflineEntitlement.expiredMessage);
          }
          if (data == null || data['mode'] != 'TALLY') {
            return const ListTile(
                title: Text('Financial data unavailable'),
                subtitle:
                    Text('Verify the current workspace and your access.'));
          }
          final coverage = data['coverage'];
          final period = data['period'];
          final sources = data['sources'] as Map? ?? {};
          final exposure = data['pending_exposure'];
          final records = _rows(data['results']);
          if (records.isNotEmpty ||
              data['availability'] == 'VERIFIED' ||
              data['availability'] == 'VERIFIED_EMPTY') {
            _firstContent.submit('finance-${widget.part}', context);
          }
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (data['_retained_at'] case final int saved)
                  Text('Last synced ${tallyDate(DateTime.fromMillisecondsSinceEpoch(saved).toIso8601String())}'),
                if (period is Map)
                  Text("Activity period ${period['from']} to ${period['to']}"),
                if (coverage is Map) ...[
                  Text(
                      "${coverage['verified_outstanding']} of ${coverage['customers']} customers have verified outstanding."),
                  if (coverage['outstanding_scope'] == 'COVERED_SUBTOTAL')
                    const Text('Showing a covered subtotal.'),
                  if (coverage['activity_scope'] != 'COMPLETE')
                    const Text('Activity coverage is incomplete.'),
                  if (coverage['bill_scope'] == 'COVERED_SUBTOTAL')
                    const Text(
                        'Pending bills reflect the captured observations.'),
                ],
                if (data['availability'] == 'UNAVAILABLE')
                  const Text('No verified amounts are available.'),
                if (coverage == 'COVERED_SUBTOTAL')
                  const Text('Pending bills reflect the captured observations.'),
                if (data['verified_zero_bills'] case final Map source) ...[
                  Text(source['currency'] == null
                      ? 'No outstanding bills or bill credits in this Tally snapshot.'
                      : "Verified outstanding ${source['currency'] == 'INR' ? '₹' : '${source['currency']} '}0.00"),
                  _source(source),
                ],
                if (data['bill_tracking'] == 'NON_BILL_WISE')
                  const Text('This ledger does not track bills individually.'),
                if (data['ledger_outstandings'] case final Map report) ...[
                  Text(report['report_scope'] == 'NAMED_BILLS_ONLY'
                      ? 'Named bills reported by Tally'
                      : 'Amounts reported by Tally for this ledger'),
                  Text("Debit ${report['currency']} ${report['receivable']}"
                      " · Credit ${report['currency']} ${report['credit']}"),
                  if (report['on_account_receivable'] != null)
                    Text("On account · Debit ${report['on_account_receivable']}"
                        " · Credit ${report['on_account_credit']}")
                  else
                    const Text('On-account amounts unavailable'),
                  _source(report['source'] as Map),
                ],
                ..._amounts(data['currencies']),
                for (final source in sources.entries)
                  if (_labels.containsKey(source.key)) ...[
                    Text(_labels[source.key]!),
                    for (final row in _rows(source.value)) _source(row),
                  ],
                for (final line in _rows(data['ledger_balance'])) ...[
                  Text(
                      "Ledger closing balance · ${line['currency']} ${line['closing_amount'] ?? 'Unavailable'}"),
                  _source(line['source'] as Map),
                  if (line['opening'] == null)
                    const Text('Opening balance unavailable')
                  else ...[
                    Text(
                        "${line['opening']['basis'] == 'RETAINED_OBSERVATION' ? 'Retained opening observation' : 'Opening balance'} · ${line['currency']} ${line['opening']['amount']}"),
                    _source(line['opening']['source'] as Map),
                  ],
                ],
                if (exposure is Map && exposure.isNotEmpty) ...[
                  const Text('Operational invoice exposure'),
                  for (final item in exposure.entries)
                    Text('${_caption(item.key)} · ${item.value}'),
                ],
                if (exposure is List && exposure.isNotEmpty) ...[
                  const Text('Operational invoice exposure'),
                  for (final item in _rows(exposure))
                    Text("${item['number']} · ${_caption(item['state'])}"),
                ],
                for (final row in records) ...[
                  const Divider(),
                  if (row['name'] != null)
                    TextButton(
                        onPressed: row['association'] != null ||
                                row['latest_sync'] != null
                            ? () => context
                                .push("/admin/users/customers/${row['id']}")
                            : null,
                        child: Text(row['name'].toString())),
                  ..._amounts(row['currencies']),
                  if (row['coverage'] is Map)
                    Text("${row['coverage']['verified_outstanding']} of "
                        "${row['coverage']['customers']} customers have verified outstanding"),
                  if (row['bill_guid'] != null ||
                      row['snapshot_row_id'] != null) ...[
                    Text(
                        "${row['bill_reference']} · ${row['is_advance'] == true ? 'Advance' : row['status']} · ${row['currency']} ${row['pending_amount']}"),
                    if (row['original_amount'] != null)
                      Text(
                          "Original ${row['currency']} ${row['original_amount']}"),
                    Text(
                        "Bill date ${row['bill_date'] ?? 'unavailable'} · Due ${row['due_date'] ?? 'unavailable'}"),
                    if (row['aging_bucket'] != null)
                      Text([
                        "Aging · ${_caption(row['aging_bucket'])}",
                        if (row['aging_as_of'] ?? row['as_of'] case final String date)
                          'as of $date',
                      ].join(' · ')),
                    for (final settlement
                        in _rows(row['settlement_observations']))
                      Text(
                          "${settlement['voucher_number']} · ${settlement['voucher_date']} · "
                          "${settlement['currency']} ${settlement['amount']}"),
                  ],
                  if (row['voucher_guid'] != null) ...[
                    Text(
                        "${row['voucher_number']} · ${_caption(row['category'])} · ${row['state']} · ${row['voucher_date']}"),
                    Text(
                        "Customer posting · ${row['currency']} ${row['customer_posting_amount']}"),
                    if (row['source_voucher_amount'] != null)
                      Text(
                          "Source voucher amount · ${row['currency']} ${row['source_voucher_amount']}"),
                  ],
                  if (row['source'] case final Map source) _source(source),
                  if (row['allocation_coverage'] == 'VOUCHER_OBSERVATIONS')
                    for (final allocation
                        in _rows(row['allocation_observations']))
                      Text([
                        'Tally allocation observation',
                        if (allocation['bill_reference'] case final String ref
                            when ref.isNotEmpty)
                          ref,
                        if (allocation['bill_type'] case final String type
                            when type.isNotEmpty)
                          type,
                        "${allocation['currency']} ${allocation['amount']}",
                        if (allocation['due_date'] != null)
                          "Due ${allocation['due_date']}",
                      ].join(' · ')),
                  for (final allocation in _rows(row['allocations']))
                    Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                              "${_caption(allocation['classification'])} · ${row['currency']} ${allocation['amount']}"),
                          if (row['voucher_guid'] != null &&
                              allocation['bill_guid'] is String)
                            TextButton(
                                onPressed: () => widget.onRelated(
                                    'bills', allocation['bill_guid']),
                                child: const Text('View bill')),
                          if (row['bill_guid'] != null &&
                              allocation['voucher_guid'] is String)
                            TextButton(
                                onPressed: () => widget.onRelated(
                                    'vouchers', allocation['voucher_guid']),
                                child: const Text('View voucher')),
                        ]),
                ],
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
              ],
            ),
          );
        },
      );
}
