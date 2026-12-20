import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_ui.dart';

class TallySyncLogsScreen extends StatefulWidget {
  const TallySyncLogsScreen({super.key});

  @override
  State<TallySyncLogsScreen> createState() => _TallySyncLogsScreenState();
}

class _TallySyncLogsScreenState extends State<TallySyncLogsScreen> {
  List<dynamic> _connections = [];
  List<dynamic> _requests = [];
  List<dynamic> _runs = [];
  List<dynamic> _audit = [];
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
          repos.tally.syncRequests(connectionId: selected, pageSize: 100),
        if (selected != null)
          repos.tally.syncRuns(connectionId: selected, pageSize: 100),
        if (selected != null)
          repos.tally.managementAudit(connectionId: selected, pageSize: 100),
      ]);
      if (!mounted) return;
      setState(() {
        _connections = connections;
        _connectionId = selected;
        _requests = selected == null
            ? []
            : results[0]['results'] as List<dynamic>? ?? [];
        _runs = selected == null
            ? []
            : results[1]['results'] as List<dynamic>? ?? [];
        _audit = selected == null
            ? []
            : results[2]['results'] as List<dynamic>? ?? [];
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

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: TallyPage(
        title: 'Sync Logs',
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
        tabs: const TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: 'Requests'),
            Tab(text: 'Runs'),
            Tab(text: 'Audit'),
          ],
        ),
        body: _loading
            ? const LoadingSkeleton(layout: LoadingSkeletonLayout.list)
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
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
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${_requests.length} requests • ${_runs.length} runs • ${_audit.length} audit entries',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _requestList(),
                        _runList(),
                        _auditList(),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _requestList() {
    if (_requests.isEmpty) {
      return const TallyEmpty(
        'No sync requests yet.',
        icon: Icons.sync_outlined,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        itemCount: _requests.length,
        itemBuilder: (context, index) {
          final request = _requests[index] as Map;
          final progress =
              request['progress'] is Map ? request['progress'] as Map : null;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            child: TallyCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Request ${request['id']} • ${tallyText(request['connection_name'])}',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TallyStatusPill(
                        (request['status'] ?? '').toString(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Requested ${tallyDate(request['requested_at'])} • Claimed ${tallyDate(request['claimed_at'])} • Completed ${tallyDate(request['completed_at'])}',
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.textMuted,
                    ),
                  ),
                  if (progress != null)
                    Text(
                      'Ledgers ${progress['received_ledgers'] ?? 0}/${progress['total_ledgers'] ?? 0} • ${progress['status'] ?? ''}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  if ((request['error_message'] ?? '').toString().isNotEmpty)
                    Text(
                      request['error_message'].toString(),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _runList() {
    if (_runs.isEmpty) {
      return const TallyEmpty(
        'No sync runs yet.',
        icon: Icons.history,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        itemCount: _runs.length,
        itemBuilder: (context, index) {
          final run = _runs[index] as Map;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            child: TallyCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Run ${run['sync_id']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TallyStatusPill((run['status'] ?? '').toString()),
                    ],
                  ),
                  Text(
                    'Started ${tallyDate(run['started_at'])} • Completed ${tallyDate(run['completed_at'])}',
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.textMuted,
                    ),
                  ),
                  Text(
                    'Batches ${run['received_batches'] ?? 0}/${run['expected_batches'] ?? 0} • Ledgers ${run['received_ledger_count'] ?? 0}/${run['total_ledger_count'] ?? 0} • Vouchers ${run['received_voucher_count'] ?? 0}/${run['total_voucher_count'] ?? 0}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  if ((run['errors'] as List<dynamic>? ?? []).isNotEmpty)
                    Text(
                      (run['errors'] as List<dynamic>)
                          .map((e) => e.toString())
                          .join('\n'),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _auditList() {
    if (_audit.isEmpty) {
      return const TallyEmpty(
        'No management audit entries yet.',
        icon: Icons.policy_outlined,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        itemCount: _audit.length,
        itemBuilder: (context, index) {
          final entry = _audit[index] as Map;
          final details = entry['details'];
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            child: TallyCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tallyText(entry['action']),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        tallyDate(entry['created_at']),
                        style: const TextStyle(
                          fontSize: 10,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    'By ${tallyText(entry['actor_name'], 'System')}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textMuted,
                    ),
                  ),
                  if (details is Map && details.isNotEmpty)
                    Text(
                      details.entries
                          .map((e) => '${e.key}: ${e.value}')
                          .join(' • '),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
