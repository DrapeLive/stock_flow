import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../data/repositories.dart';
import '../../shared/widgets.dart';
import '../tally/tally_connector_setup_screen.dart';
import '../tally/tally_sync_control.dart';
import '../tally/tally_ui.dart';
import '../tally/tally_workspace_screen.dart';

class _PreparedLedgerList extends StatefulWidget {
  const _PreparedLedgerList({required this.connection, required this.count});

  final int connection;
  final int count;

  @override
  State<_PreparedLedgerList> createState() => _PreparedLedgerListState();
}

class _PreparedLedgerListState extends State<_PreparedLedgerList> {
  final List<dynamic> _rows = [];
  int _page = 1;
  bool _loading = false;
  bool _more = true;
  String? _error;

  Future<void> _load() async {
    if (_loading || !_more) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await repos.tally.preparedLedgers(
        widget.connection,
        page: _page,
      );
      if (!mounted) return;
      setState(() {
        _rows.addAll(result['results'] as List? ?? const []);
        _more = result['next'] != null;
        _page++;
      });
    } catch (error) {
      if (mounted) setState(() => _error = ApiClient.mapError(error).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => ExpansionTile(
        title: Text('View ${widget.count} synced ledgers'),
        tilePadding: EdgeInsets.zero,
        onExpansionChanged: (expanded) {
          if (expanded && _rows.isEmpty) _load();
        },
        children: [
          for (final row in _rows)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(tallyText(row['name'], 'Ledger')),
              subtitle: Text(tallyText(row['group_path'], '')),
            ),
          if (_error != null) TallyErrorBox(_error!),
          if (_loading)
            const LinearProgressIndicator()
          else if (_more)
            TextButton(
              onPressed: _load,
              child: Text(_error == null ? 'Load more' : 'Retry'),
            ),
        ],
      );
}

class TallySettingsScreen extends ConsumerStatefulWidget {
  const TallySettingsScreen({super.key, this.advanced = false});

  final bool advanced;

  @override
  ConsumerState<TallySettingsScreen> createState() =>
      _TallySettingsScreenState();
}

class _TallySettingsScreenState extends ConsumerState<TallySettingsScreen> {
  bool _loading = true;
  bool _busy = false;
  Map<String, dynamic> _overview = {};
  List<dynamic> _connections = [];
  List<dynamic> _keys = [];
  bool _keysLoaded = false;
  String? _error;
  Timer? _overviewRefresh;
  int _overviewRequest = 0;

  @override
  void initState() {
    super.initState();
    if (repos.tally.retainedOverview() case final saved?) {
      _overview = saved;
      _connections = saved['connections'] is List ? saved['connections'] as List : [];
      _loading = false;
    }
    ApiClient.commercialReadRevision.addListener(_onWorkspaceChanged);
    SyncSignals.instance.tallyStatus.addListener(_onTallyStatus);
    SyncSignals.instance.financial.addListener(_onTallyStatus);
    _load();
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_onWorkspaceChanged);
    SyncSignals.instance.tallyStatus.removeListener(_onTallyStatus);
    SyncSignals.instance.financial.removeListener(_onTallyStatus);
    _overviewRefresh?.cancel();
    super.dispose();
  }

  void _onWorkspaceChanged() {
    _overviewRefresh?.cancel();
    setState(() {
      _loading = true;
      _overview = {};
      _connections = [];
      _keys = [];
      _keysLoaded = false;
      _error = null;
    });
    if (!ApiClient.commercialRefreshPending && ApiClient.workspace != null) {
      _load(recoverWorkspace: false, background: true);
    }
  }

  void _onTallyStatus() {
    _overviewRefresh?.cancel();
    _overviewRefresh = Timer(const Duration(milliseconds: 250), () {
      if (mounted && !ApiClient.commercialRefreshPending) {
        unawaited(_load(recoverWorkspace: false, background: true));
      }
    });
  }

  Future<void> _load({bool recoverWorkspace = true, bool background = false}) async {
    final revision = ApiClient.commercialReadRevision.value;
    final request = ++_overviewRequest;
    bool current() => mounted && revision == ApiClient.commercialReadRevision.value && request == _overviewRequest;
    if (!background && _overview.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final overview = await repos.tally.overview();
      final connections = overview['connections'] is List
          ? overview['connections'] as List<dynamic>
          : await repos.tally.connections();
      if (!current()) return;
      setState(() {
        _overview = overview;
        _connections = connections;
        _error = null;
        _loading = false;
      });
      if (widget.advanced && (!background || !_keysLoaded)) {
        final keys = await repos.tally.connectorKeys();
        if (current()) setState(() {
          _keys = keys;
          _keysLoaded = true;
        });
      }
    } catch (e) {
      if (!current()) return;
      final failure = ApiClient.mapError(e);
      final data = failure.data;
      if (recoverWorkspace &&
          failure.statusCode == 409 &&
          (ApiClient.commercialRefreshPending ||
              (data is Map && data['code'] == 'workspace_revision_mismatch'))) {
        try {
          await SyncClient.instance.refreshAfterWorkspaceSwitch();
          if (mounted) await _load(recoverWorkspace: false);
          return;
        } catch (_) {
          if (!mounted) return;
          setState(() {
            _error =
                'Could not reload the active workspace. Refresh to try again.';
            _loading = false;
          });
          return;
        }
      }
      setState(() {
        if ([401, 403, 409].contains(failure.statusCode)) {
          _overview = {};
          _connections = [];
          _keys = [];
        }
        _error = failure.message;
        _loading = false;
      });
    }
  }

  Future<void> _confirmDelete(Map<String, dynamic> connection) async {
    final id = connection['id'] as int?;
    final name =
        (connection['name'] ?? connection['external_id'] ?? 'Tally company')
            .toString();
    if (id == null || _busy) return;
    final scope = ApiClient.workspace;
    var removed = false;
    setState(() => _busy = true);
    await PinDialog.showSheet(
      context,
      title: 'Delete Tally company',
      subject: name,
      confirmLabel: 'Delete company',
      validityChanges: ApiClient.commercialReadRevision,
      isValid: () =>
          mounted &&
          ApiClient.workspace == scope &&
          !ApiClient.commercialRefreshPending,
      onConfirm: (pin) async {
        if (ApiClient.workspace != scope ||
            ApiClient.commercialRefreshPending) {
          return 'The active workspace changed. Reopen company settings.';
        }
        try {
          await repos.tally.deleteConnection(id, pin, workspace: scope);
          removed = true;
          return null;
        } catch (e) {
          return ApiClient.mapError(e).message;
        }
      },
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (removed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tally company removed.')),
      );
      await _load();
    }
  }

  Future<void> _generateKey() async {
    final name = TextEditingController();
    final days = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final submitted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Generate Tally API key'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'The key is shown once. Enter it in the Tally agent settings.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: name,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Key name (optional)',
                ),
              ),
              TextFormField(
                controller: days,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Expires in days (optional)',
                ),
                validator: (v) {
                  final text = v?.trim() ?? '';
                  if (text.isEmpty) return null;
                  final value = int.tryParse(text);
                  if (value == null || value < 1 || value > 3650) {
                    return 'Enter 1-3650';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Generate'),
          ),
        ],
      ),
    );
    if (submitted != true || !mounted) {
      name.dispose();
      days.dispose();
      return;
    }
    setState(() => _busy = true);
    try {
      final data = await repos.tally.createConnectorKey(
        name: name.text.trim(),
        expiresInDays: int.tryParse(days.text.trim()),
      );
      if (!mounted) return;
      await _showKey(data);
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      name.dispose();
      days.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rotateKey(Map<dynamic, dynamic> key) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Rotate API key'),
        content: const Text(
          'The current key stops working immediately. The agent must be updated with the new key.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Rotate'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final data = await repos.tally.rotateConnectorKey(key['id'] as int);
      if (!mounted) return;
      await _showKey(data);
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revokeKey(Map<dynamic, dynamic> key) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Revoke API key'),
        content: const Text('The Tally agent will stop syncing immediately.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await repos.tally.revokeConnectorKey(key['id'] as int);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('API key revoked')));
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showKey(Map<String, dynamic> data) async {
    final key = data['api_key']?.toString() ?? '';
    final business =
        _overview['company'] is Map ? _overview['company']['name'] : null;
    final expires = data['expires_at']?.toString() ?? 'Never';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Tally API key generated'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Enter this key in the Tally agent. It is shown only once.',
            ),
            const SizedBox(height: 12),
            if (business != null) _copyRow('Business', business.toString()),
            _copyRow('API key', key),
            _copyRow('Expires', expires),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Widget _copyRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF9CA3AF),
                  ),
                ),
                SelectableText(
                  value,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: value));
              if (!mounted) return;
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('$label copied')));
            },
          ),
        ],
      ),
    );
  }

  Widget _keyCard(Map<dynamic, dynamic> key) {
    final status = key['status']?.toString() ?? '';
    final active = status == 'active';
    final title = (key['name']?.toString().trim().isNotEmpty ?? false)
        ? key['name'].toString()
        : 'API key ${key['key_prefix'] ?? ''}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TallyCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TallySectionTitle(title, trailing: TallyStatusPill(status)),
            const SizedBox(height: 4),
            Text(
              'Prefix: ${key['key_prefix'] ?? ''}',
              style: const TextStyle(color: Color(0xFF4B5563)),
            ),
            Text(
              'Created: ${key['created_at'] ?? ''}',
              style: const TextStyle(color: Color(0xFF9CA3AF)),
            ),
            Text(
              'Last used: ${key['last_used_at'] ?? 'never'}',
              style: const TextStyle(color: Color(0xFF9CA3AF)),
            ),
            if (active)
              Wrap(
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => _rotateKey(key),
                    child: const Text('Rotate'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _revokeKey(key),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF991B1B),
                    ),
                    child: const Text('Revoke'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _open(String path) async {
    await context.push(path);
    if (mounted &&
        (path == tallyWorkspacesPath ||
            path == tallyConnectorSetupPath ||
            path == '/admin/profile/tally/settings')) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.advanced) return _advancedPage();

    final activeId = _overview['active_connection_id'];
    final active = activeId == null
        ? (_overview.containsKey('active_connection_id') ? null : _connections.whereType<Map>().firstOrNull)
        : _connections.whereType<Map>().where((row) => row['id'] == activeId).firstOrNull;
    final currency = _overview['currency'];
    final receivable = _overview['total_receivable'];
    final receivablesCoverage = tallyReceivablesCoverageText(_overview['receivables_coverage']);
    return TallyPage(
      title: 'Tally Integration',
      leading: BackButton(
        onPressed: () =>
            context.canPop() ? context.pop() : context.go('/admin/profile'),
      ),
      actions: [
        IconButton(
          tooltip: 'Tally settings',
          onPressed: () => _open('/admin/profile/tally/settings'),
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) TallyErrorBox(_error!),
            TallyCard(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      const Expanded(child: Text('Active company')),
                      if (active != null) const TallyStatusPill('Active'),
                    ]),
                    TallyHubRow(
                      icon: Icons.apartment_outlined,
                      title:
                          tallyText(active?['name'], 'Choose a Tally company'),
                      subtitle:
                          active == null ? null : tallyFinancialYear(active),
                      trailing: const Icon(Icons.expand_more),
                      onTap: () => _open(tallyWorkspacesPath),
                    ),
                    if (active != null) ...[
                      const Divider(height: 16),
                      if (active['status'] case final String status
                          when status.isNotEmpty)
                        TallyDetailRow('Connection status', status),
                      TallySyncControl(
                        key: ValueKey(active['id']),
                        connection: Map<String, dynamic>.from(active),
                        compact: true,
                        onCompleted: _load,
                        onDetails: () => _open('/admin/profile/tally/status'),
                      ),
                    ],
                    if (currency is String &&
                        currency.isNotEmpty &&
                        receivable != null)
                      TallyDetailRow(
                          'Total receivable', '$currency $receivable'),
                    if (receivablesCoverage != null)
                      TallyDetailRow('Receivables', receivablesCoverage),
                  ]),
            ),
            const SizedBox(height: 16),
            const TallySectionTitle('Manage'),
            TallyCard(
              padding: EdgeInsets.zero,
              child: Column(children: [
                _row(
                    Icons.storage_outlined,
                    'Imported Masters',
                    'Customers, items, groups & units',
                    '/admin/profile/tally/masters'),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _row(
                    Icons.groups_outlined,
                    'Customers & Agents',
                    'Group mapping and agent assignment',
                    '/admin/profile/tally/customers-agents'),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _row(
                    Icons.tune,
                    'Invoice Setup',
                    'Sales ledger, GST and stock mapping',
                    '/admin/profile/tally/accounting'),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _row(
                    Icons.receipt_long_outlined,
                    'Invoice Sync',
                    'Manage invoices and pending entries',
                    '/admin/profile/tally/invoices'),
              ]),
            ),
            const SizedBox(height: 16),
            const TallySectionTitle('Connection'),
            TallyCard(
              padding: EdgeInsets.zero,
              child: _row(Icons.desktop_windows_outlined, 'Windows Connector',
                  'Manage connection and settings', tallyConnectorSetupPath),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(IconData icon, String title, String subtitle, String path) =>
      TallyHubRow(
        icon: icon,
        title: title,
        subtitle: subtitle,
        onTap: () => _open(path),
      );

  Widget _advancedPage() {
    final prepared = (_overview['prepared_connections'] as List? ?? const [])
        .whereType<Map>();
    return TallyPage(
      title: 'Tally settings',
      actions: [
        IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh)),
      ],
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) TallyErrorBox(_error!),
          TallyCard(
              padding: EdgeInsets.zero,
              child: Column(children: [
                _row(
                    Icons.monitor_heart_outlined,
                    'Diagnostics',
                    'Current blockers and evidence',
                    '/admin/profile/tally/diagnostics'),
                _row(
                    Icons.history,
                    'Sync Logs',
                    'Requests, runs and management audit',
                    '/admin/profile/tally/logs'),
                _row(
                    Icons.backup_outlined,
                    'Customer Migration',
                    'Review historical customer links',
                    '/admin/profile/tally/migration'),
                _row(Icons.table_rows_outlined, 'Data browser',
                    'Browse Tally records', '/admin/tally'),
              ])),
          for (final company in prepared)
            TallyCard(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  TallySectionTitle(
                      tallyText(company['name'], 'Tally company')),
                  const TallyStatusPill('VERIFIED'),
                  const Text('Awaiting workspace activation'),
                  if (company['ledger_sync_enabled'] == true) ...[
                    TallySyncControl(
                      key: ValueKey(company['id']),
                      connection: Map<String, dynamic>.from(company),
                      onCompleted: _load,
                    ),
                    if (tallyInt(company['ledger_count']) > 0)
                      _PreparedLedgerList(
                          connection: company['id'] as int,
                          count: tallyInt(company['ledger_count'])),
                  ],
                ])),
          for (final company in _connections.whereType<Map>())
            if (company['dataset_id'] == null)
              TallyCard(
                child: OverflowBar(children: [
                  Text(tallyText(company['name'], 'Tally company')),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () =>
                            _confirmDelete(Map<String, dynamic>.from(company)),
                    child: const Text('Delete company'),
                  ),
                ]),
              ),
          ExpansionTile(
              title: const Text('Legacy connector API keys'),
              children: [
                TextButton(
                    onPressed: _busy ? null : _generateKey,
                    child: const Text('Generate')),
                if (_keys.isEmpty) const Text('No API keys yet.'),
                for (final key in _keys.whereType<Map>()) _keyCard(key),
              ]),
        ],
      ),
    );
  }
}
