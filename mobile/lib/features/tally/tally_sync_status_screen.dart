import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/ledger_mirror.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_sync_control.dart';
import 'tally_ui.dart';

class TallySyncStatusScreen extends StatefulWidget {
  const TallySyncStatusScreen({super.key});

  @override
  State<TallySyncStatusScreen> createState() => _TallySyncStatusScreenState();
}

class _TallySyncStatusScreenState extends State<TallySyncStatusScreen> {
  static const _scheduleLabels = {
    'master': 'Customer and master sync',
    'voucher_history': 'Voucher sync',
    'ledger_balance': 'Ledger balance sync',
    'outstanding': 'Outstanding balances sync',
  };
  final _scheduleForm = GlobalKey<FormState>();
  final _scheduleEdits = <String, String>{};
  List<dynamic> _connections = [];
  Map<String, dynamic> _requests = {};
  Map<String, dynamic> _runs = {};
  Map<String, dynamic> _schedule = {};
  int? _connectionId;
  bool _loading = true;
  bool _savingSchedule = false;
  String? _error;
  String? _scheduleError;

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
      final selected = connections.any((row) => row['id'] == _connectionId)
          ? _connectionId
          : connections.firstOrNull?['id'] as int?;
      String? scheduleError;
      final results = await Future.wait([
        if (selected != null)
          repos.tally.syncRequests(connectionId: selected, pageSize: 10),
        if (selected != null)
          repos.tally.syncRuns(connectionId: selected, pageSize: 20),
        if (selected != null)
          repos.tally.syncSchedule(selected).catchError((Object error) {
            scheduleError = ApiClient.mapError(error).message;
            return <String, dynamic>{};
          }),
      ]);
      if (!mounted) return;
      setState(() {
        _connections = connections;
        _connectionId = selected;
        _requests = selected == null ? {} : results[0];
        _runs = selected == null ? {} : results[1];
        _schedule = selected == null ? {} : results[2];
        _scheduleError = scheduleError;
        _scheduleEdits.clear();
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

  Future<void> _saveSchedule() async {
    final id = _connectionId;
    final scope = _schedule['workspace'];
    if (id == null ||
        scope is! Map ||
        _scheduleEdits.isEmpty ||
        _scheduleForm.currentState?.validate() != true) return;
    final workspace = '${scope['company_id']}:${scope['workspace']}';
    setState(() {
      _savingSchedule = true;
      _scheduleError = null;
    });
    try {
      await repos.tally.saveSyncSchedule(id, workspace, {
        for (final entry in _scheduleEdits.entries)
          entry.key: int.tryParse(entry.value.trim()),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sync settings saved.')),
      );
      await _load();
    } catch (e) {
      if (mounted)
        setState(() => _scheduleError = ApiClient.mapError(e).message);
    } finally {
      if (mounted) setState(() => _savingSchedule = false);
    }
  }

  Widget _scheduleCard() {
    final minimums = _schedule['minimums'] as Map? ?? const {};
    final intervals = _schedule['intervals'] as Map? ?? const {};
    final master = _requests['scheduling'] as Map? ?? const {};
    final components = _requests['components'] as Map? ?? const {};
    final financialFollowsMaster = components.values
        .any((item) => item is Map && item['scheduled_with'] == 'master');
    final maximum = _schedule['maximum'] as int?;
    final operations = _scheduleLabels.keys.where(minimums.containsKey);
    final nextDue = master['next_due_at'];
    return TallyCard(
      child: Form(
        key: _scheduleForm,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TallySectionTitle('Sync Settings'),
            if (_scheduleError != null) TallyErrorBox(_scheduleError!),
            if (master['action'] case final String action) Text(action),
            if (nextDue != null)
              Text('Next master sync: ${tallyDate(nextDue)}'),
            if (operations.isEmpty && _scheduleError == null)
              const Text(
                  'Automatic sync is awaiting qualification for this company.'),
            if (operations.isNotEmpty) ...[
              if (nextDue == null && minimums.containsKey('master'))
                Text(intervals['master'] == null
                    ? 'Automatic master sync is off.'
                    : 'No master sync is currently scheduled.'),
              const Text('Leave an interval blank to turn it off.'),
              for (final operation in operations)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextFormField(
                    initialValue: intervals[operation]?.toString() ?? '',
                    enabled: !_savingSchedule,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: '${_scheduleLabels[operation]} (seconds)',
                      hintText: 'Off',
                    ),
                    onChanged: (value) =>
                        setState(() => _scheduleEdits[operation] = value),
                    validator: (raw) {
                      final value = raw?.trim() ?? '';
                      if (value.isEmpty) return null;
                      final seconds = int.tryParse(value);
                      final minimum = minimums[operation] as int;
                      if (seconds == null ||
                          seconds < minimum ||
                          (maximum != null && seconds > maximum)) {
                        return 'Enter $minimum–$maximum seconds.';
                      }
                      return null;
                    },
                  ),
                ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _savingSchedule || _scheduleEdits.isEmpty
                    ? null
                    : _saveSchedule,
                child: Text(_savingSchedule ? 'Saving…' : 'Save sync settings'),
              ),
            ],
            if (financialFollowsMaster)
              const Text('Financial updates follow the master sync schedule.')
            else if (operations.length == 1 && operations.first == 'master')
              const Text(
                  'Automatic accounting sync is awaiting provider qualification.'),
          ],
        ),
      ),
    );
  }

  Widget _componentCard(Map components) => TallyCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TallySectionTitle('Synchronization coverage'),
            for (final (key, title) in const [
              ('master', 'Masters'),
              ('voucher_history', 'Vouchers'),
              ('ledger_balance', 'Ledger balances'),
              ('outstanding', 'Outstanding'),
            ])
              if (components[key] case final Map component)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(title),
                  subtitle: Text([
                    if (component['last_success'] != null)
                      'Last synced ${tallyDate(component['last_success'])}'
                    else
                      'No verified synchronization yet',
                    if (component['as_of'] case final String date)
                      'Data through $date',
                    if (component['records'] case final int count)
                      '${tallyCount(count)} records',
                    if (component['changes'] case final Map counts)
                      for (final (name, label) in const [
                        ('records_added', 'added'),
                        ('records_updated', 'updated'),
                        ('records_retired', 'retired'),
                      ])
                        if (counts[name] case final int count)
                          '${tallyCount(count)} $label',
                    if (component['scheduled_with'] == 'master')
                      component['automatic'] == true
                          ? 'Runs with scheduled master sync'
                          : 'Scheduled master sync is off'
                    else if (component['automatic'] == false)
                      'Routine sync awaiting qualification',
                  ].join(' · ')),
                ),
          ],
        ),
      );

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
          ? const LoadingSkeleton(layout: LoadingSkeletonLayout.dashboard)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null) TallyErrorBox(_error!),
                  ValueListenableBuilder(
                    valueListenable: ApiClient.commercialReadRevision,
                    builder: (context, revision, child) =>
                        ValueListenableBuilder(
                      valueListenable: repos.tally.ledgerHistoryStatus,
                      builder: (context, status, child) {
                        if (status == null ||
                            status.scope != LedgerMirror.sessionScope()) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: TallyCard(child: Text(status.text)),
                        );
                      },
                    ),
                  ),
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
                            key: ValueKey(connection['id']),
                            connection: Map<String, dynamic>.from(connection),
                            compact: true,
                            onCompleted: () async {
                              if (_scheduleEdits.isEmpty && !_savingSchedule) {
                                await _load();
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 14),
                  if (_requests['components'] case final Map components)
                    _componentCard(components),
                  if (connection != null) _scheduleCard(),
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
                            if (progress['records_added'] != null)
                              Text(
                                  'Master records added: ${tallyCount(progress['records_added'])}'),
                            if (progress['records_updated'] != null)
                              Text(
                                  'Master records updated: ${tallyCount(progress['records_updated'])}'),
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
