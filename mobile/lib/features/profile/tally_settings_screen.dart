import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import '../../shared/widgets.dart';
import '../tally/tally_connector_setup_screen.dart';
import '../tally/tally_sync_control.dart';
import '../tally/tally_ui.dart';
import '../tally/tally_workspace_screen.dart';

class _PreparedLedgerList extends StatefulWidget {
  const _PreparedLedgerList(
      {super.key, required this.connection, required this.count});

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
  const TallySettingsScreen({super.key});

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
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool recoverWorkspace = true}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final overview = await repos.tally.overview();
      final connections = await repos.tally.connections();
      final keys = await repos.tally.connectorKeys();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _connections = connections;
        _keys = keys;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final failure = ApiClient.mapError(e);
      final data = failure.data;
      if (recoverWorkspace && failure.statusCode == 409 &&
          (ApiClient.commercialRefreshPending ||
              (data is Map && data['code'] == 'workspace_revision_mismatch'))) {
        try {
          await SyncClient.instance.refreshAfterWorkspaceSwitch();
          if (mounted) await _load(recoverWorkspace: false);
          return;
        } catch (_) {
          if (!mounted) return;
          setState(() {
            _error = 'Could not reload the active workspace. Refresh to try again.';
            _loading = false;
          });
          return;
        }
      }
      setState(() {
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
    if (id == null) return;
    final confirmed = await confirmDialog(
      context,
      title: 'Remove connection',
      message:
          'Remove "$name" and all its imported Tally data? This cannot be undone.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await repos.tally.deleteConnection(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connection removed.')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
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

  Widget _companyWorkspacesTile() => TallyCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: const Icon(Icons.swap_horiz),
          title: const Text('Company workspaces'),
          subtitle: const Text('Review company status and switch workspaces'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final switched = await context.push<bool>(tallyWorkspacesPath);
            if (mounted && switched == true) await _load();
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final connections =
        _overview['connections'] as List<dynamic>? ?? _connections;
    final preparedConnections =
        _overview['prepared_connections'] as List<dynamic>? ?? const [];
    final menus = <(IconData, String, String, String)>[
      (
        Icons.health_and_safety_outlined,
        'Diagnostics',
        'Current blockers and evidence',
        '/admin/profile/tally/diagnostics',
      ),
      (
        Icons.sync_outlined,
        'Sync Status',
        'Progress, stage counts and errors',
        '/admin/profile/tally/status',
      ),
      (
        Icons.dns_outlined,
        'Imported Masters',
        'Customers, items, groups and units',
        '/admin/profile/tally/masters',
      ),
      (
        Icons.link_outlined,
        'Customer-Group Mapping',
        'Link imported ledgers to customer groups',
        '/admin/profile/tally/mapping',
      ),
      (
        Icons.groups_outlined,
        'Agent Assignment',
        'Assign customer groups to agents',
        '/admin/profile/tally/agents',
      ),
      (
        Icons.tune_outlined,
        'Invoice Setup',
        'Sales rules, GST and stock mapping',
        '/admin/profile/tally/accounting',
      ),
      (
        Icons.receipt_long_outlined,
        'Invoice Sync',
        'Validation, retries and reconciliation',
        '/admin/profile/tally/invoices',
      ),
      (
        Icons.receipt_outlined,
        'Sync Logs',
        'Requests, runs and management audit',
        '/admin/profile/tally/logs',
      ),
    ];
    return TallyPage(
      title: 'Tally Integration',
      leading: BackButton(
        onPressed: () =>
            context.canPop() ? context.pop() : context.go('/admin/profile'),
      ),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: _loading
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _companyWorkspacesTile(),
                const LinearProgressIndicator(),
              ],
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _companyWorkspacesTile(),
                  if (_error != null) TallyErrorBox(_error!),
                  TallyCard(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      leading: const Icon(Icons.desktop_windows_outlined),
                      title: const Text('Connect Windows connector'),
                      subtitle:
                          const Text('Sign in on Windows or use a pairing code'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await context.push(tallyConnectorSetupPath);
                        if (mounted) await _load();
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (connections.isEmpty && preparedConnections.isEmpty)
                    const TallyEmpty(
                      'No approved Tally company is available in this workspace.',
                      icon: Icons.cable_outlined,
                    ),
                  for (final connection in preparedConnections)
                    TallyCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TallySectionTitle(
                            tallyText(connection['name'], 'Tally company'),
                            trailing: const TallyStatusPill('VERIFIED'),
                          ),
                          const Text('Awaiting workspace activation'),
                          if (connection['ledger_sync_enabled'] == true) ...[
                            const SizedBox(height: 10),
                            TallySyncControl(
                              key: ValueKey(connection['id']),
                              connection:
                                  Map<String, dynamic>.from(connection as Map),
                              onCompleted: _load,
                            ),
                            if (connection['ledger_count'] is int &&
                                connection['ledger_count'] > 0)
                              _PreparedLedgerList(
                                key: ValueKey(
                                    ('prepared-ledgers', connection['id'])),
                                connection: connection['id'] as int,
                                count: connection['ledger_count'] as int,
                              ),
                          ],
                        ],
                      ),
                    ),
                  for (final connection in connections)
                    TallyCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TallySectionTitle(
                            tallyText(
                                connection['name'],
                                tallyText(connection['external_id'],
                                    'Tally company')),
                            trailing: IconButton(
                              tooltip: 'Remove connection',
                              icon: const Icon(Icons.delete_outline,
                                  color: Color(0xFFB91C1C)),
                              onPressed: _busy
                                  ? null
                                  : () => _confirmDelete(connection),
                            ),
                          ),
                          TallyStatusPill(
                            (connection['status'] ?? 'PENDING').toString(),
                          ),
                          const SizedBox(height: 4),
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
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                connection['last_error'].toString(),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFFB91C1C),
                                ),
                              ),
                            ),
                          const SizedBox(height: 10),
                          TallySyncControl(
                            connection: Map<String, dynamic>.from(
                              connection as Map,
                            ),
                            onCompleted: _load,
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 16),
                  const TallySectionTitle('Manage'),
                  TallyCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final (icon, title, subtitle, path) in menus)
                          ListTile(
                            leading: Icon(icon, color: AppColors.primary),
                            title: Text(title),
                            subtitle: Text(subtitle),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => context.push(path),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const TallySectionTitle('Overview'),
                  TallyMetricGrid(
                    children: [
                      TallyMetricCard(
                        label: 'Imported customers',
                        value: '${_overview['imported_customer_count'] ?? 0}',
                        icon: Icons.people_outline,
                      ),
                      TallyMetricCard(
                        label: 'Stock items',
                        value: '${_overview['stock_master_count'] ?? 0}',
                        icon: Icons.inventory_2_outlined,
                      ),
                      TallyMetricCard(
                        label: 'Units',
                        value: '${_overview['unit_count'] ?? 0}',
                        icon: Icons.straighten,
                      ),
                      TallyMetricCard(
                        label: 'Groups',
                        value: '${_overview['group_count'] ?? 0}',
                        icon: Icons.account_tree_outlined,
                      ),
                      TallyMetricCard(
                        label: 'Unlinked customers',
                        value: '${_overview['unmatched_customer_count'] ?? 0}',
                        icon: Icons.link_off,
                      ),
                      TallyMetricCard(
                        label: 'Receivable',
                        value: _overview['currency'] == null
                            ? 'See outstanding'
                            : "${_overview['currency']} ${_overview['total_receivable']}",
                        icon: Icons.account_balance_wallet_outlined,
                      ),
                    ],
                  ),
                  ExpansionTile(
                    title: const Text('Advanced tools'),
                    children: [
                      for (final tool in const [
                        ('Stock mappings', '/admin/profile/tally/stock'),
                        (
                          'Customer ledger sync',
                          '/admin/profile/tally/ledgers'
                        ),
                        (
                          'Legacy customer migration',
                          '/admin/profile/tally/migration'
                        ),
                        ('Data browser', '/admin/tally'),
                      ])
                        ListTile(
                          title: Text(tool.$1),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => context.push(tool.$2),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          children: [
                            TallySectionTitle(
                              'Legacy connector API keys',
                              trailing: TextButton.icon(
                                onPressed: _busy ? null : _generateKey,
                                icon: const Icon(Icons.add, size: 18),
                                label: const Text('Generate'),
                              ),
                            ),
                            if (_keys.isEmpty)
                              const TallyCard(child: Text('No API keys yet.')),
                            for (final key in _keys)
                              _keyCard(key as Map<dynamic, dynamic>),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
    );
  }
}
