import 'dart:async';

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
  final _search = TextEditingController();
  final _followedUp = <(int, int)>{};
  int _read = 0;
  int _authorization = 0;
  bool _followingUp = false;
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
    _search.dispose();
    _lifecycle.dispose();
    _expiry?.cancel();
    LocalOrderDraft.revision.removeListener(_load);
    ApiClient.commercialReadRevision.removeListener(_invalidate);
    SyncSignals.instance.customerAccessRemoved.removeListener(_invalidate);
    super.dispose();
  }

  void _invalidate() {
    _expiry?.cancel();
    _authorization++;
    _followedUp.clear();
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

  Future<void> _followUp(int order, int line) async {
    final workspace = ApiClient.workspace;
    final scope = ApiClient.commercialReadRevision.value;
    final authorization = _authorization;
    if (_followingUp || workspace == null) return;
    bool current() =>
        mounted &&
        authorization == _authorization &&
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
        setState(() => _followedUp.add((order, line)));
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
        builder: (dialog) => ListenableBuilder(
          listenable: Listenable.merge([
            ApiClient.commercialReadRevision,
            SyncSignals.instance.customerAccessRemoved,
          ]),
          builder: (_, __) => !current()
              ? AlertDialog(
                  title: const Text('Order access changed'),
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
      setState(() => _followedUp.add((order, line)));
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

  bool _matches(Map<String, dynamic> row, String term) {
    if (term.isEmpty) return true;
    final order = (row['result'] as Map?)?['order_id'];
    final items = (row['items'] as List).cast<Map>();
    return [
      row['customer_name'],
      if (order != null) 'Order #$order',
      for (final item in items) ...[item['name'], item['size_group']],
    ].any((value) => value?.toString().toLowerCase().contains(term) ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final term = _search.text.trim().toLowerCase();
    final rows = _rows.where((row) => _matches(row, term)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Submission queue')),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Search customer, order or item',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(_search.clear),
                        ),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            if (rows.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('Submission results',
                    style: theme.textTheme.titleSmall),
              ),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _loading
                            ? 'Reading saved submissions…'
                            : _error
                                ? 'Saved submissions are unavailable.'
                                : _rows.isEmpty
                                    ? 'No submissions available for this workspace.'
                                    : 'No matching submissions.',
                        textAlign: TextAlign.center,
                      ),
                    ))
                  : ListView.separated(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      itemCount: rows.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (_, index) => _submissionCard(rows[index]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _submissionCard(Map<String, dynamic> row) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lines = (row['items'] as List).cast<Map>();
    final result = row['result'] as Map?;
    final orderId = result?['order_id'] as int?;
    final adjustments =
        (result?['adjustments'] as List? ?? const []).cast<Map>();
    final submitted = row['queue_state'] == 'submitted';
    final (status, icon, color) = switch (row['queue_state']) {
      'submitted' when adjustments.isEmpty => (
          'Submitted',
          Icons.check_circle_outline,
          theme.brightness == Brightness.dark
              ? Colors.green.shade300
              : Colors.green.shade800,
        ),
      'submitted' => (
          'Submitted with adjustments',
          Icons.error_outline,
          colors.primary
        ),
      'attention' => ('Needs attention', Icons.error_outline, colors.error),
      'synchronizing' => ('Synchronizing', Icons.sync, colors.primary),
      _ => ('Queued', Icons.schedule, colors.onSurfaceVariant),
    };
    return Card(
      margin: EdgeInsets.zero,
      color: colors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey(row['operation']),
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        title: Text('${row['customer_name']}',
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: color),
                  const SizedBox(width: 8),
                  Flexible(
                      child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: color.withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(8)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      child: Text(status,
                          style: theme.textTheme.labelLarge
                              ?.copyWith(color: color)),
                    ),
                  )),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                  '${lines.length} requested ${lines.length == 1 ? 'line' : 'lines'}'),
              if (row['reason'] case final String reason) Text(reason),
            ],
          ),
        ),
        children: [
          const Divider(height: 1),
          for (final line in lines)
            ListTile(
              title: Text('${line['name']}'),
              subtitle:
                  Text('${line['size_group']} · ₹${line['expected_price']}'),
              trailing: Text('${line['quantity']} requested'),
            ),
          for (final adjustment in adjustments)
            ListTile(
              title: Text('${adjustment['name']}'),
              subtitle: Text(
                  '${adjustment['unfulfilled']} unfulfilled · Insufficient stock'),
              trailing: orderId != null && adjustment['line'] is int
                  ? _followedUp.contains((orderId, adjustment['line'] as int))
                      ? const Text('Followed up')
                      : TextButton(
                          onPressed: _followingUp
                              ? null
                              : () =>
                                  _followUp(orderId, adjustment['line'] as int),
                          child: const Text('Follow up'),
                        )
                  : null,
            ),
          if (orderId != null)
            ListTile(
              title: Text('Order #$orderId'),
              subtitle: Text(result?['confirmed_value'] == null
                  ? 'View confirmed order'
                  : '₹${result!['confirmed_value']} confirmed'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/admin/order/status/$orderId'),
            ),
          if (!submitted &&
              ((row['queue_state'] == 'queued' && row['sent'] == null) ||
                  row['can_revise'] == true))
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
  }
}
