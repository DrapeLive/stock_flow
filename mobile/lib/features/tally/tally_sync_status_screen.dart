import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import 'tally_sync_control.dart';
import 'tally_ui.dart';

class TallySyncStatusScreen extends StatefulWidget {
  const TallySyncStatusScreen({super.key});

  @override
  State<TallySyncStatusScreen> createState() => _TallySyncStatusScreenState();
}

class _TallySyncStatusScreenState extends State<TallySyncStatusScreen> {
  List<dynamic> _connections = [];
  Map<String, dynamic> _requests = {};
  Map<String, dynamic> _runs = {};
  int? _connectionId;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final connections = await repos.tally.connections();
      final selected = _connectionId ??
          (connections.isNotEmpty ? connections.first['id'] as int : null);
      final results = await Future.wait([
        if (selected != null)
          repos.tally.syncRequests(connectionId: selected, pageSize: 10),
        if (selected != null)
          repos.tally.syncRuns(connectionId: selected, pageSize: 20),
      ]);
      if (!mounted) return;
      setState(() {
        _connections = connections;
        _connectionId = selected;
        _requests = selected == null ? {} : results[0];
        _runs = selected == null ? {} : results[1];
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

  Future<void> _syncNow() async {
    final id = _connectionId;
    if (id == null) return;
    try {
      await repos.tally.requestSync(connectionId: id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Sync requested. The connector will pick it up.')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    Map? connection;
    for (final c in _connections) {
      if (c is Map && c['id'] == _connectionId) {
        connection = c;
        break;
      }
    }
    final requests = _requests['results'] as List<dynamic>? ?? [];
    final runs = _runs['results'] as List<dynamic>? ?? [];
    final latestRequest = requests.isNotEmpty ? requests.first as Map : null;
    final progress = latestRequest?['progress'] is Map
        ? latestRequest!['progress'] as Map
        : null;
    final latestRun = runs.isNotEmpty ? runs.first as Map : null;
    return TallyPage(
      title: 'Sync Status',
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
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null) TallyErrorBox(_error!),
                  TallyConnectionDropdown(
                    connections: _connections,
                    value: _connectionId,
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _connectionId = value);
                      _load();
                    },
                  ),
                  const SizedBox(height: 12),
                  if (connection != null)
                    TallyCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TallySectionTitle(
                            'Connector',
                            trailing: TallyStatusPill(
                                (connection['status'] ?? 'PENDING').toString()),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Last successful sync: ${tallyDate(connection['last_successful_sync_at'])}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textMuted,
                            ),
                          ),
                          if ((connection['last_error'] ?? '')
                              .toString()
                              .isNotEmpty)
                            Text(
                              connection['last_error'].toString(),
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFFB91C1C),
                              ),
                            ),
                          const SizedBox(height: 10),
                          TallySyncControl(
                            connection: Map<String, dynamic>.from(connection),
                            onCompleted: _load,
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: _syncNow,
                            icon: const Icon(Icons.sync, size: 18),
                            label: const Text('Sync now'),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 14),
                  if (latestRequest != null)
                    TallyCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TallySectionTitle(
                            'Latest request',
                            trailing: TallyStatusPill(
                                (latestRequest['status'] ?? '').toString()),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Requested ${tallyDate(latestRequest['requested_at'])}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textMuted,
                            ),
                          ),
                          if (progress != null) ...[
                            const SizedBox(height: 10),
                            LinearProgressIndicator(
                              value: (tallyInt(progress['total_ledgers']) == 0)
                                  ? null
                                  : tallyInt(progress['received_ledgers']) /
                                      tallyInt(progress['total_ledgers']),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Ledgers ${progress['received_ledgers'] ?? 0}/${progress['total_ledgers'] ?? 0} • ${progress['status'] ?? ''}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                          if ((latestRequest['error_message'] ?? '')
                              .toString()
                              .isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                latestRequest['error_message'].toString(),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFFB91C1C),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 14),
                  if (latestRun != null)
                    TallyCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TallySectionTitle(
                            'Stage counts',
                            trailing: TallyStatusPill(
                                (latestRun['status'] ?? '').toString()),
                          ),
                          const SizedBox(height: 8),
                          _stageRow(
                            'Batches',
                            latestRun['received_batches'],
                            latestRun['expected_batches'],
                          ),
                          _stageRow(
                            'Ledgers',
                            latestRun['received_ledger_count'],
                            latestRun['total_ledger_count'],
                          ),
                          _stageRow(
                            'Voucher batches',
                            latestRun['received_voucher_batches'],
                            latestRun['expected_voucher_batches'],
                          ),
                          _stageRow(
                            'Vouchers',
                            latestRun['received_voucher_count'],
                            latestRun['total_voucher_count'],
                          ),
                          if ((latestRun['errors'] as List<dynamic>? ?? [])
                              .isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                (latestRun['errors'] as List<dynamic>)
                                    .map((e) => e.toString())
                                    .join('\n'),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFFB91C1C),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 18),
                  const TallySectionTitle('Recent runs'),
                  if (runs.isEmpty)
                    const TallyEmpty(
                      'No sync runs yet.',
                      icon: Icons.sync_outlined,
                    ),
                  for (final raw in runs.take(10)) _runTile(raw as Map),
                ],
              ),
            ),
    );
  }

  Widget _stageRow(String label, dynamic received, dynamic total) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          Text(
            '${received ?? 0} / ${total ?? 0}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _runTile(Map run) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: TallyCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Started ${tallyDate(run['started_at'])}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Batches ${run['received_batches'] ?? 0}/${run['expected_batches'] ?? 0} • Ledgers ${run['received_ledger_count'] ?? 0}/${run['total_ledger_count'] ?? 0}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            TallyStatusPill((run['status'] ?? '').toString()),
          ],
        ),
      ),
    );
  }
}
