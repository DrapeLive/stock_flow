import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import '../items/catalogue_sync.dart';
import 'tally_ui.dart';

class TallyAgentAssignmentScreen extends StatefulWidget {
  const TallyAgentAssignmentScreen({super.key});

  @override
  State<TallyAgentAssignmentScreen> createState() =>
      _TallyAgentAssignmentScreenState();
}

class _TallyAgentAssignmentScreenState
    extends State<TallyAgentAssignmentScreen> {
  final _search = TextEditingController();
  List<dynamic> _connections = [];
  List<dynamic> _groups = [];
  int? _connectionId;
  bool _unassignedOnly = false;
  bool _loading = true;
  String? _error;
  int _read = 0;
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    ApiClient.commercialReadRevision.addListener(_clearGroups);
    CatalogueSync.ledgerGroups.directoryRevision.addListener(_refreshGroups);
    _load();
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_clearGroups);
    CatalogueSync.ledgerGroups.directoryRevision.removeListener(_refreshGroups);
    _expiry?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final read = ++_read;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final connections = await repos.tally.connections(allowRetained: true);
      final selected = _connectionId ??
          (connections.isNotEmpty ? connections.first['id'] as int : null);
      final page = selected == null ? null : await repos.tally.groups(
          connectionId: selected, pageSize: 500, preferRetained: true);
      if (!mounted || read != _read) return;
      setState(() {
        _connections = connections;
        _connectionId = selected;
        _groups = page?['results'] as List<dynamic>? ?? [];
        _loading = false;
      });
      _expiry?.cancel();
      if (page?['_retained_until'] case final int expiresAt) {
        final delay = expiresAt - DateTime.now().millisecondsSinceEpoch;
        _expiry = Timer(Duration(milliseconds: delay < 0 ? 0 : delay), _clearGroups);
      }
    } catch (e) {
      if (!mounted || read != _read) return;
      setState(() {
        _error = ApiClient.mapError(e).message;
        _loading = false;
      });
    }
  }

  void _refreshGroups() {
    if (!_loading) unawaited(_load());
  }

  void _clearGroups() {
    _read++;
    _expiry?.cancel();
    setState(() {
      _connectionId = null;
      _connections = [];
      _groups = [];
      _loading = false;
      _error = 'Reconnect to verify access to the active company’s ledger groups.';
    });
    if (ApiClient.workspace != null && !ApiClient.commercialRefreshPending) {
      unawaited(_load());
    }
  }

  bool _assigned(Map group) =>
      (group['assigned_agents'] as List<dynamic>? ?? []).isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final groups = _groups.whereType<Map>().where((group) {
      if (_unassignedOnly && _assigned(group)) return false;
      if (query.isEmpty) return true;
      return tallyText(group['path'], tallyText(group['name']))
              .toLowerCase()
              .contains(query) ||
          (group['assigned_agents'] as List<dynamic>? ?? []).any(
            (a) => (a['agent_display_name'] ?? a['agent_name'] ?? '')
                .toString()
                .toLowerCase()
                .contains(query),
          );
    }).toList()
      ..sort(
        (a, b) => tallyText(a['path'], tallyText(a['name']))
            .compareTo(tallyText(b['path'], tallyText(b['name']))),
      );
    final assignedCount = _groups.whereType<Map>().where(_assigned).length;
    return TallyPage(
      title: 'Agent Assignment',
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
          : _error != null
              ? Padding(padding: const EdgeInsets.all(16), child: TallyErrorBox(_error!))
              : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    children: [
                      TallyConnectionDropdown(
                        connections: _connections,
                        value: _connectionId,
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() => _connectionId = value);
                          _load();
                        },
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          hintText: 'Search groups or agents',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$assignedCount of ${_groups.length} groups assigned',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ),
                          Switch(
                            value: _unassignedOnly,
                            onChanged: (value) =>
                                setState(() => _unassignedOnly = value),
                          ),
                          const Text(
                            'Unassigned',
                            style: TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: groups.isEmpty
                      ? const TallyEmpty(
                          'No groups match this filter. Run a sync to import Tally groups.',
                          icon: Icons.groups_outlined,
                        )
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                            itemCount: groups.length,
                            itemBuilder: (context, index) {
                              final group = groups[index];
                              final agents =
                                  group['assigned_agents'] as List<dynamic>? ??
                                      [];
                              return Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                child: TallyCard(
                                  padding: const EdgeInsets.all(12),
                                  child: InkWell(
                                    onTap: () async {
                                      await context.push(
                                        '/admin/tally/group/${group['id']}',
                                      );
                                      if (mounted) await _load();
                                    },
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                tallyText(
                                                  group['path'],
                                                  tallyText(group['name']),
                                                ),
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              '${group['customer_count'] ?? 0} customers',
                                              style: const TextStyle(
                                                fontSize: 10,
                                                color: AppColors.textMuted,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            const Icon(
                                              Icons.chevron_right,
                                              size: 18,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 4,
                                          runSpacing: 4,
                                          children: [
                                            for (final agent in agents)
                                              Chip(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                label: Text(
                                                  (agent['agent_display_name'] ??
                                                          agent['agent_name'] ??
                                                          'Agent')
                                                      .toString(),
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                  ),
                                                ),
                                              ),
                                            if (agents.isEmpty)
                                              const Text(
                                                'No agent assigned',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: AppColors.textMuted,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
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
