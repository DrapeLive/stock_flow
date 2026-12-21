import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import 'local_order_draft.dart';

class OrderSubmissionQueueScreen extends StatefulWidget {
  const OrderSubmissionQueueScreen({super.key});

  @override
  State<OrderSubmissionQueueScreen> createState() =>
      _OrderSubmissionQueueScreenState();
}

class _OrderSubmissionQueueScreenState
    extends State<OrderSubmissionQueueScreen> {
  List<Map<String, dynamic>> _rows = const [];
  int _read = 0;
  bool _loading = true;
  bool _error = false;
  Timer? _expiry;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _invalidate);
    LocalOrderDraft.revision.addListener(_load);
    ApiClient.commercialReadRevision.addListener(_invalidate);
    SyncSignals.instance.customerAccessRemoved.addListener(_invalidate);
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _expiry?.cancel();
    LocalOrderDraft.revision.removeListener(_load);
    ApiClient.commercialReadRevision.removeListener(_invalidate);
    SyncSignals.instance.customerAccessRemoved.removeListener(_invalidate);
    super.dispose();
  }

  void _invalidate() {
    _expiry?.cancel();
    setState(() {
      _rows = const [];
      _loading = true;
    });
    _load();
  }

  Future<void> _load() async {
    final read = ++_read;
    try {
      final entries = await LocalOrderDraft.queueEntries();
      if (!mounted || _read != read) return;
      _expiry?.cancel();
      if (entries.expiresAt case final expiry?) {
        _expiry = Timer(
            Duration(
                milliseconds: expiry - DateTime.now().millisecondsSinceEpoch),
            _invalidate);
      }
      setState(() {
        _rows = entries.rows;
        _loading = false;
        _error = false;
      });
    } catch (_) {
      if (!mounted || _read != read) return;
      setState(() {
        _rows = const [];
        _loading = false;
        _error = true;
      });
    }
  }

  Future<void> _remove(Map<String, dynamic> entry,
      {required bool restore}) async {
    try {
      await LocalOrderDraft.removeQueueEntry(entry, restore: restore);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'This submission is locked or another draft already exists.'),
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Submission queue'), actions: [
          IconButton(
            tooltip: 'Unfulfilled demand',
            icon: const Icon(Icons.inventory_2_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const _UnfulfilledDemandScreen())),
          ),
        ]),
        body: _rows.isEmpty
            ? Center(
                child: Text(_loading
                    ? 'Reading saved submissions…'
                    : _error
                        ? 'Saved submissions are unavailable.'
                        : 'No submissions available for this workspace.'))
            : ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _rows.length,
                itemBuilder: (context, index) {
                  final row = _rows[index];
                  final lines = (row['items'] as List).cast<Map>();
                  final result = row['result'] as Map?;
                  final adjustments =
                      (result?['adjustments'] as List? ?? const []).cast<Map>();
                  final status = switch (row['queue_state']) {
                    'submitted' => adjustments.isEmpty
                        ? 'Successfully submitted'
                        : 'Submitted with adjustments',
                    'attention' => 'Needs attention',
                    'synchronizing' => 'Synchronizing',
                    _ => 'Queued',
                  };
                  return Card(
                    child: ExpansionTile(
                      key: ValueKey(row['operation']),
                      title: Text('${row['customer_name']}'),
                      subtitle: Text([
                        status,
                        '${lines.length} requested lines',
                        if (row['reason'] != null) '${row['reason']}',
                      ].join(' · ')),
                      children: [
                        for (final line in lines)
                          ListTile(
                            title: Text('${line['name']}'),
                            subtitle: Text(
                                '${line['size_group']} · ₹${line['expected_price']}'),
                            trailing: Text('${line['quantity']} requested'),
                          ),
                        for (final adjustment in adjustments)
                          ListTile(
                            title: Text('${adjustment['name']}'),
                            subtitle: const Text('Insufficient stock'),
                            trailing: Text(
                                '${adjustment['unfulfilled']} unfulfilled'),
                          ),
                        if (result?['order_id'] case final int id)
                          ListTile(
                            title: Text('Order #$id'),
                            subtitle: Text(
                                '₹${result?['confirmed_value'] ?? '—'} confirmed'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () =>
                                context.push('/admin/order/status/$id'),
                          ),
                        if (row['queue_state'] == 'queued' &&
                                row['sent'] == null ||
                            row['can_revise'] == true)
                          Wrap(children: [
                            TextButton(
                                onPressed: () => _remove(row, restore: true),
                                child: const Text('Move back to drafts')),
                            TextButton(
                                onPressed: () => _remove(row, restore: false),
                                child: const Text('Cancel submission')),
                          ]),
                      ],
                    ),
                  );
                },
              ),
      );
}

class _UnfulfilledDemandScreen extends StatefulWidget {
  const _UnfulfilledDemandScreen();

  @override
  State<_UnfulfilledDemandScreen> createState() =>
      _UnfulfilledDemandScreenState();
}

class _UnfulfilledDemandScreenState extends State<_UnfulfilledDemandScreen> {
  List<Map<String, dynamic>> _orders = const [];
  bool _followingUp = false;
  final _customer = TextEditingController();
  final _agent = TextEditingController();
  DateTimeRange? _dates;
  Map<String, String> _filters = const {};
  int _generation = 0;
  int _page = 1;
  bool _more = false;
  bool _loading = true;
  bool _error = false;
  late final StreamSubscription<List<ConnectivityResult>> _network;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    ApiClient.commercialReadRevision.addListener(_invalidate);
    SyncSignals.instance.customerAccessRemoved.addListener(_invalidate);
    SyncSignals.instance.orders.addListener(_refresh);
    _network =
        Connectivity().onConnectivityChanged.listen((_) => _invalidate());
    _lifecycle = AppLifecycleListener(onResume: _invalidate);
    _load();
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_invalidate);
    SyncSignals.instance.customerAccessRemoved.removeListener(_invalidate);
    SyncSignals.instance.orders.removeListener(_refresh);
    _lifecycle.dispose();
    unawaited(_network.cancel());
    _customer.dispose();
    _agent.dispose();
    super.dispose();
  }

  void _invalidate() {
    setState(() => _orders = const []);
    _load();
  }

  void _refresh() => _load();

  Future<void> _followUp(int order, int line) async {
    final workspace = ApiClient.workspace;
    final scope = ApiClient.commercialReadRevision.value;
    if (_followingUp || workspace == null) return;
    bool current() =>
        mounted &&
        workspace == ApiClient.workspace &&
        scope == ApiClient.commercialReadRevision.value;
    final path = '/api/orders/$order/demand-follow-up/';
    setState(() => _followingUp = true);
    try {
      final preview = (await ApiClient.getCommercial<Map<String, dynamic>>(path,
              workspace: workspace, queryParameters: {'line': line}))
          .data!;
      if (!mounted || !current()) return;
      if (preview['order_id'] != null) {
        _refresh();
        return;
      }
      if ((preview['available'] as int) < (preview['quantity'] as int)) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('The full unfulfilled quantity is not yet in stock.'),
        ));
        return;
      }
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialog) => ValueListenableBuilder<int>(
          valueListenable: ApiClient.commercialReadRevision,
          builder: (_, revision, __) => revision != scope
              ? AlertDialog(
                  title: const Text('Workspace changed'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialog, false),
                        child: const Text('Close'))
                  ],
                )
              : AlertDialog(
                  title: const Text('Create follow-up order?'),
                  content: Text(
                      '${preview['name']} · ${preview['size_group']}\n'
                      '${preview['quantity']} sets at ₹${preview['price']} per piece'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialog, false),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () => Navigator.pop(dialog, true),
                        child: const Text('Place follow-up')),
                  ],
                ),
        ),
      );
      if (accepted != true || !current()) return;
      final response = await ApiClient.dio.post<Map<String, dynamic>>(path,
          data: {'line': line, 'expected_price': preview['price']},
          options: ApiClient.pinWorkspace(workspace));
      if (!mounted || !current()) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Follow-up order #${response.data!['order_id']} confirmed')),
      );
      _refresh();
    } catch (error) {
      if (!mounted || !current()) return;
      final response = error is DioException ? error.response?.data : null;
      final message =
          response is Map ? response['error'] ?? response['detail'] : null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
        message is String
            ? message
            : 'Could not confirm the follow-up. Check the latest demand before retrying.',
      )));
    } finally {
      if (mounted) setState(() => _followingUp = false);
    }
  }

  String _dateParam(DateTime date) => date.toIso8601String().split('T').first;

  Future<void> _selectDates() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      initialDateRange: _dates,
    );
    if (!mounted || range == null) return;
    setState(() => _dates = range);
    _applyFilters();
  }

  void _clearFilters() {
    _customer.clear();
    _agent.clear();
    setState(() => _dates = null);
    _applyFilters();
  }

  void _applyFilters() {
    _filters = {
      if (_customer.text.trim().isNotEmpty)
        'customer_name': _customer.text.trim(),
      if (_agent.text.trim().isNotEmpty) 'agent_name': _agent.text.trim(),
      if (_dates case final dates?) ...{
        'from': _dateParam(dates.start),
        'to': _dateParam(dates.end),
      },
    };
    _invalidate();
  }

  Future<void> _load({bool append = false}) async {
    final read = ++_generation;
    final page = append ? _page + 1 : 1;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final response = await ApiClient.getCommercial<Map<String, dynamic>>(
          '/api/orders/unfulfilled-demand/',
          queryParameters: {'page': page, ..._filters});
      if (!mounted || read != _generation) return;
      final data = response.data!;
      setState(() {
        _orders = [
          if (append) ..._orders,
          ...(data['results'] as List).cast<Map<String, dynamic>>(),
        ];
        _more = data['next'] != null;
        _page = page;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || read != _generation) return;
      final status = error is DioException ? error.response?.statusCode : null;
      setState(() {
        if ({401, 403, 409}.contains(status)) _orders = const [];
        _loading = false;
        _error = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Unfulfilled demand')),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(children: [
              TextField(
                  controller: _customer,
                  decoration: const InputDecoration(labelText: 'Customer'),
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _applyFilters()),
              TextField(
                  controller: _agent,
                  decoration: const InputDecoration(labelText: 'Agent'),
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _applyFilters()),
              Wrap(spacing: 8, children: [
                TextButton(
                    onPressed: _selectDates,
                    child: Text(_dates == null
                        ? 'Date range'
                        : '${_dateParam(_dates!.start)} – ${_dateParam(_dates!.end)}')),
                TextButton(
                    onPressed: _applyFilters,
                    child: const Text('Apply filters')),
                TextButton(
                    onPressed: _clearFilters, child: const Text('Clear')),
              ]),
            ]),
          ),
          Expanded(
              child: _orders.isEmpty
                  ? Center(
                      child: Text(_loading
                          ? 'Loading demand…'
                          : _error
                              ? 'Connect to verify unfulfilled demand.'
                              : 'No unfulfilled demand.'))
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _orders.length + (_more ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index == _orders.length) {
                          return TextButton(
                              onPressed:
                                  _loading ? null : () => _load(append: true),
                              child: const Text('Show more'));
                        }
                        final order = _orders[index];
                        return Card(
                            child: ExpansionTile(
                          key: ValueKey(order['order_id']),
                          title: Text('${order['customer_name']}'),
                          subtitle: Text('Order #${order['order_id']}'),
                          children: [
                            for (final line
                                in (order['adjustments'] as List).cast<Map>())
                              ListTile(
                                title: Text('${line['name']}'),
                                subtitle: Text(
                                    '${line['size_group']} · ₹${line['price']} · ${line['unfulfilled']} unfulfilled'),
                                trailing: (order['fulfilled_lines'] as List? ??
                                            const [])
                                        .contains(line['line'])
                                    ? const Text('Followed up')
                                    : TextButton(
                                        onPressed: _followingUp
                                            ? null
                                            : () => _followUp(
                                                order['order_id'] as int,
                                                line['line'] as int),
                                        child: const Text('Follow up'),
                                      ),
                              ),
                          ],
                        ));
                      },
                    )),
        ]),
      );
}
