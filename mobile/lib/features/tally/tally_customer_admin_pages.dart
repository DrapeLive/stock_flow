import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import '../profile/tally_customer_administration.dart';
import 'tally_sync_control.dart';
import 'tally_ui.dart';
import 'tally_workspace_screen.dart';

class TallyCustomersAgentsScreen extends StatefulWidget {
  const TallyCustomersAgentsScreen({super.key});

  @override
  State<TallyCustomersAgentsScreen> createState() =>
      _TallyCustomersAgentsScreenState();
}

class _TallyCustomersAgentsScreenState
    extends State<TallyCustomersAgentsScreen> {
  Map<String, dynamic> _overview = {};
  int? _agents;
  bool _loading = true;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    SyncSignals.instance.customers.addListener(_refreshCustomers);
    _load();
  }

  @override
  void dispose() {
    SyncSignals.instance.customers.removeListener(_refreshCustomers);
    super.dispose();
  }

  void _refreshCustomers() => _load(background: true);

  Future<void> _load({bool background = false}) async {
    final request = ++_request;
    if (!background) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final [overview, agents] = await Future.wait<Object>(
          [repos.tally.overview(), repos.tally.agents()]);
      if (!mounted || request != _request) return;
      setState(() {
        _overview = overview as Map<String, dynamic>;
        _agents = (agents as List).length;
        _error = null;
      });
    } catch (error) {
      if (mounted && request == _request) {
        setState(() => _error = ApiClient.mapError(error).message);
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _open(String path) async {
    await context.push(path);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final company = (_overview['connections'] as List? ?? const [])
            .whereType<Map>()
            .firstOrNull ??
        {};
    final id = company['id'];
    final options = [
      (
        Icons.people_outline,
        'Customer mapping',
        'Link Tally ledgers to customer groups',
        '/admin/profile/tally/mapping'
      ),
      (
        Icons.layers_outlined,
        'Group assignment',
        'Assign customer groups to agents',
        '/admin/profile/tally/agents'
      ),
      (
        Icons.link_off,
        'Unlinked customers',
        'Review and link remaining Tally ledgers',
        '/admin/profile/tally/unlinked${id is int ? '?connection=$id' : ''}'
      ),
      (
        Icons.sync,
        'Ledger sync',
        'Import and update customer ledgers from Tally',
        '/admin/profile/tally/ledgers'
      ),
    ];
    return TallyPage(
      title: 'Customers & Agents',
      actions: [
        IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh))
      ],
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading && _overview.isEmpty)
              const LoadingSkeleton(
                  layout: LoadingSkeletonLayout.dashboard, inline: true, count: 2),
            if (_error != null) TallyErrorBox(_error!),
            TallyCompanyCard(
                company: company, onTap: () => _open(tallyWorkspacesPath)),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, constraints) {
              final metrics = [
                (
                  'Mapped customers',
                  _overview['linked_customer_count'],
                  Icons.people_outline
                ),
                (
                  'Unlinked customers',
                  _overview['unmatched_customer_count'],
                  Icons.link_off
                ),
                ('Agents', _agents, Icons.groups_outlined),
              ];
              final useRow = constraints.maxWidth /
                      MediaQuery.textScalerOf(context).scale(1) >=
                  320;
              final width = useRow
                  ? (constraints.maxWidth - 16) / 3
                  : constraints.maxWidth;
              return Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (label, value, icon) in metrics)
                  SizedBox(
                      width: width,
                      child: TallyMetricCard(
                        label: label,
                        value: tallyCount(value),
                        icon: icon,
                      )),
              ]);
            }),
            const SizedBox(height: 12),
            if (company.isNotEmpty)
              TallyCard(
                  color: DateTime.tryParse(
                              company['last_successful_sync_at']?.toString() ??
                                  '') !=
                          null
                      ? const Color(0xFFF0F8EF)
                      : Colors.white,
                  child: TallySyncSummary(
                    lastSync: company['last_successful_sync_at'],
                    ledger: true,
                  )),
            const SizedBox(height: 16),
            const TallySectionTitle('Manage'),
            TallyCard(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  for (final (index, (icon, title, subtitle, path))
                      in options.indexed) ...[
                    if (index > 0)
                      const Divider(height: 1, indent: 16, endIndent: 16),
                    TallyHubRow(
                        icon: icon,
                        title: title,
                        subtitle: subtitle,
                        onTap: () => _open(path)),
                  ],
                ])),
          ],
        ),
      ),
    );
  }
}

class TallyCustomerMappingPage extends StatelessWidget {
  const TallyCustomerMappingPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const _CustomerAdminPage(
      title: 'Customer-Group Mapping',
      showAssignment: true,
      showMigration: false,
    );
  }
}

class TallyCustomerMigrationPage extends StatelessWidget {
  const TallyCustomerMigrationPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const _CustomerAdminPage(
      title: 'Customer Migration',
      showAssignment: false,
      showMigration: true,
    );
  }
}

class _CustomerAdminPage extends StatefulWidget {
  const _CustomerAdminPage({
    required this.title,
    required this.showAssignment,
    required this.showMigration,
  });

  final String title;
  final bool showAssignment;
  final bool showMigration;

  @override
  State<_CustomerAdminPage> createState() => _CustomerAdminPageState();
}

class _CustomerAdminPageState extends State<_CustomerAdminPage> {
  List<dynamic> _connections = [];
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
      if (!mounted) return;
      setState(() {
        _connections = connections;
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
    return TallyPage(
      title: widget.title,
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
          ? const LoadingSkeleton(layout: LoadingSkeletonLayout.settings)
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Color(0xFF991B1B)),
                    ),
                  ),
                TallyCustomerAdministration(
                  connections: _connections,
                  showAssignment: widget.showAssignment,
                  showMigration: widget.showMigration,
                ),
              ],
            ),
    );
  }
}
