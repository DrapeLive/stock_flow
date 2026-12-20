import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_ui.dart';

class TallyLedgerSyncScreen extends StatefulWidget {
  const TallyLedgerSyncScreen({super.key});

  @override
  State<TallyLedgerSyncScreen> createState() => _TallyLedgerSyncScreenState();
}

class _TallyLedgerSyncScreenState extends State<TallyLedgerSyncScreen> {
  final _search = TextEditingController();
  List<dynamic> _connections = [];
  List<dynamic> _jobs = [];
  String _status = '';
  int? _busyJob;
  bool _loading = true;
  String? _error;
  bool? _outboundWrites;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        repos.tally.connections(),
        repos.tally.ledgerSyncJobs(
          status: _status.isEmpty ? null : _status,
          search: _search.text.trim(),
          pageSize: 100,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _connections = results[0] as List<dynamic>;
        final page = results[1] as Map<String, dynamic>;
        _outboundWrites = page['outbound_writes_enabled'] as bool?;
        _jobs = page['results'] as List<dynamic>? ?? [];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiClient.mapError(e).message;
        _loading = false;
      });
    }
  }

  Future<void> _queueCustomer() async {
    final customer = TextEditingController();
    int? connectionId =
        _connections.isNotEmpty ? _connections.first['id'] as int : null;
    final submitted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Queue customer ledger sync'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: customer,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Customer ID'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                value: _connections.any((c) => c['id'] == connectionId)
                    ? connectionId
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Tally company'),
                items: _connections
                    .map(
                      (c) => DropdownMenuItem<int>(
                        value: c['id'] as int,
                        child: Text(
                          (c['name'] ?? c['external_id'] ?? '').toString(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) =>
                    setDialogState(() => connectionId = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Queue'),
            ),
          ],
        ),
      ),
    );
    if (submitted != true) return;
    final customerId = int.tryParse(customer.text.trim());
    if (customerId == null) return;
    try {
      await repos.tally.requestLedgerSync(
        customerId: customerId,
        connectionId: connectionId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Customer ledger queued for Tally sync')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    }
  }

  Future<void> _action(Map job, String action) async {
    final id = tallyInt(job['id']);
    setState(() => _busyJob = id);
    try {
      if (action == 'approve') {
        await repos.tally.approveLedgerSync(id);
      } else if (action == 'retry') {
        await repos.tally.retryLedgerSync(id);
      } else {
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ledger sync updated')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    } finally {
      if (mounted) setState(() => _busyJob = null);
    }
  }

  void _details(Map job) {
    final actions = job['actions'] as List<dynamic>? ?? [];
    final snapshot = job['ledger_snapshot'] as Map<String, dynamic>? ?? {};
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                TallySectionTitle(
                  '${tallyText(job['operation'])} ${tallyText(job['customer_name'])}',
                  trailing: TallyStatusPill((job['status'] ?? '').toString()),
                ),
                const SizedBox(height: 8),
                TallyDetailRow('Ledger', tallyText(snapshot['name'])),
                TallyDetailRow('Group', tallyText(snapshot['group'])),
                TallyDetailRow('GSTIN', tallyText(snapshot['gstin'], 'None')),
                TallyDetailRow('Connection', tallyText(job['connection_name'])),
                TallyDetailRow('Attempts', '${job['attempt_count'] ?? 0}'),
                TallyDetailRow(
                  'Tally ledger',
                  tallyText(job['tally_ledger_identifier']),
                ),
                TallyDetailRow(
                    'Error code', tallyText(job['error_code'], 'None')),
                if ((job['error_message'] ?? '').toString().isNotEmpty)
                  TallyDetailRow('Error', tallyText(job['error_message'])),
                const SizedBox(height: 12),
                const Text(
                  'Action log',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                if (actions.isEmpty)
                  const Text(
                    'No actions recorded yet.',
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                for (final raw in actions)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      (raw['action'] ?? '').toString(),
                      style: const TextStyle(fontSize: 12),
                    ),
                    subtitle: Text(
                      '${raw['previous_status'] ?? ''} → ${raw['new_status'] ?? ''} • ${tallyDate(raw['created_at'])}',
                      style: const TextStyle(fontSize: 10),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _outboundWrites == false ||
        (_outboundWrites == null &&
            _jobs.isNotEmpty &&
            _jobs.first['outbound_writes_enabled'] == false);
    return TallyPage(
      title: 'Ledger Sync',
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () => context.canPop()
            ? context.pop()
            : context.go('/admin/profile/tally'),
      ),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
      footer: FilledButton.icon(
        onPressed: _connections.isEmpty ? null : _queueCustomer,
        icon: const Icon(Icons.add),
        label: Text(disabled ? 'Queue ledger validation' : 'Queue customer'),
      ),
      body: _loading
          ? const LoadingSkeleton(layout: LoadingSkeletonLayout.ledger)
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_error != null) TallyErrorBox(_error!),
                      if (disabled)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: const Text(
                            'Outbound Tally writes are temporarily unavailable. Approved ledger jobs can be validated.',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      TextField(
                        controller: _search,
                        onSubmitted: (_) => _load(),
                        decoration: const InputDecoration(
                          hintText: 'Search customer or GSTIN',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final option in const [
                              ('', 'All'),
                              ('VALIDATION_REQUIRED', 'Needs input'),
                              ('AWAITING_APPROVAL', 'Awaiting approval'),
                              ('QUEUED', 'Queued'),
                              ('SYNCED', 'Synced'),
                              ('FAILED', 'Failed'),
                              ('NEEDS_REVIEW', 'Needs review'),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(option.$2),
                                  selected: _status == option.$1,
                                  onSelected: (_) {
                                    setState(() => _status = option.$1);
                                    _load();
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _jobs.isEmpty
                      ? const TallyEmpty(
                          'No ledger sync jobs match this filter.',
                          icon: Icons.person_outline,
                        )
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                            itemCount: _jobs.length,
                            itemBuilder: (context, index) {
                              final job = _jobs[index] as Map;
                              final status = (job['status'] ?? '').toString();
                              final create = job['operation'] == 'CREATE';
                              final canApprove =
                                  create && status == 'AWAITING_APPROVAL';
                              final canRetry = create &&
                                  ((status == 'FAILED' &&
                                          job['error_code'] ==
                                              'VALIDATION_FAILED') ||
                                      status == 'VALIDATION_ONLY');
                              final uncertain = status == 'NEEDS_REVIEW' ||
                                  status == 'UNKNOWN_OUTCOME' ||
                                  (status == 'FAILED' &&
                                      job['error_code'] != 'VALIDATION_FAILED');
                              final busy = _busyJob == tallyInt(job['id']);
                              return Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                child: TallyCard(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      TallySectionTitle(
                                        '${tallyText(job['operation'])} ${tallyText(job['customer_name'])}',
                                        trailing: TallyStatusPill(uncertain
                                            ? 'NEEDS_REVIEW'
                                            : status),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${tallyText(job['gstin'], 'No GSTIN')} • ${tallyText(job['connection_name'])}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                      if ((job['error_message'] ?? '')
                                          .toString()
                                          .isNotEmpty)
                                        Text(
                                          job['error_message'].toString(),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFFB91C1C),
                                          ),
                                        ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 4,
                                        children: [
                                          if (canApprove)
                                            TextButton.icon(
                                              onPressed: busy
                                                  ? null
                                                  : () =>
                                                      _action(job, 'approve'),
                                              icon: const Icon(
                                                Icons.check_circle_outline,
                                                size: 16,
                                              ),
                                              label: const Text('Approve'),
                                            ),
                                          if (canRetry)
                                            TextButton.icon(
                                              onPressed: busy
                                                  ? null
                                                  : () => _action(job, 'retry'),
                                              icon: const Icon(
                                                Icons.replay,
                                                size: 16,
                                              ),
                                              label: const Text('Retry'),
                                            ),
                                          if (uncertain)
                                            const Text(
                                                'The original attempt needs verified readback before retry.'),
                                          TextButton(
                                            onPressed: () => _details(job),
                                            child: const Text('Details'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                ),
              ],
            ),
    );
  }
}
