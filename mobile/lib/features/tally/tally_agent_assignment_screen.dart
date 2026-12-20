import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import '../items/catalogue_sync.dart';
import 'tally_group_settings_screen.dart';
import 'tally_ui.dart';

enum _AssignmentFilter { all, unassigned, assigned }

class TallyAgentAssignmentScreen extends StatefulWidget {
  const TallyAgentAssignmentScreen({super.key});

  @override
  State<TallyAgentAssignmentScreen> createState() =>
      _TallyAgentAssignmentScreenState();
}

class _TallyAgentAssignmentScreenState
    extends State<TallyAgentAssignmentScreen> {
  final _search = TextEditingController();
  List<Map> _connections = [];
  List<Map> _groups = [];
  Map<String, String> _parentNames = {};
  Map<int, int> _customerCounts = {};
  int? _connectionId;
  _AssignmentFilter _filter = _AssignmentFilter.all;
  bool _loading = true;
  bool _hasLoadedGroups = false;
  bool _refreshPending = false;
  bool _loadedFromRetained = false;
  bool _showingEditor = false;
  String? _error;
  int _read = 0;
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    ApiClient.commercialReadRevision.addListener(_clearGroups);
    CatalogueSync.ledgerGroups.directoryRevision.addListener(_refreshGroups);
    if (ApiClient.commercialRefreshPending) {
      _loading = false;
    } else {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_clearGroups);
    CatalogueSync.ledgerGroups.directoryRevision.removeListener(_refreshGroups);
    _expiry?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool live = false, int? connectionId}) async {
    if (ApiClient.commercialRefreshPending) return;
    final read = ++_read;
    final workspaceRevision = ApiClient.commercialReadRevision.value;
    bool current() =>
        mounted &&
        read == _read &&
        workspaceRevision == ApiClient.commercialReadRevision.value;
    setState(() {
      if (connectionId != null && connectionId != _connectionId) {
        _connectionId = connectionId;
        _groups = [];
        _hasLoadedGroups = false;
        _loadedFromRetained = false;
        _expiry?.cancel();
      }
      _loading = true;
      _error = null;
    });

    try {
      final connections = (await repos.tally.connections(allowRetained: !live))
          .whereType<Map>()
          .where((company) =>
              company['id'] is int && company['retired_at'] == null)
          .toList();
      if (!current()) return;
      final selected =
          connections.any((company) => company['id'] == _connectionId)
              ? _connectionId
              : connections.firstOrNull?['id'] as int?;
      if (selected != _connectionId) {
        setState(() {
          _connections = connections;
          _connectionId = selected;
          _groups = [];
          _hasLoadedGroups = false;
          _loadedFromRetained = false;
        });
        _expiry?.cancel();
      }
      final rows = <int, Map>{};
      int? expiresAt;
      if (selected != null) {
        const pageSize = 500;
        Future<Map<String, dynamic>> onlinePage(int page) => repos.tally
            .groups(connectionId: selected, page: page, pageSize: pageSize);
        Future<Map<String, dynamic>?> retainedPage(int page) =>
            CatalogueSync.ledgerGroups.accountingPage(
                connectionId: selected, page: page, pageSize: pageSize);
        final saved = live ? null : await retainedPage(1);
        var page = saved ?? await onlinePage(1);
        expiresAt = saved?['_retained_until'] as int?;
        for (var number = 1; current(); number++) {
          for (final group
              in (page['results'] as List? ?? []).whereType<Map>()) {
            if (group['id'] case final int id) rows[id] = group;
          }
          if (page['next'] == null) break;
          final next = number + 1;
          if (saved == null) {
            page = await onlinePage(next);
          } else {
            final cached = await retainedPage(next);
            if (cached == null || cached['_retained_until'] != expiresAt) {
              throw ApiException(
                  'Saved groups changed during loading. Refresh to try again.');
            }
            page = cached;
          }
        }
      }
      if (!current()) return;
      setState(() {
        _connections = connections;
        _storeGroups(rows.values.toList());
        _loadedFromRetained = expiresAt != null;
      });
      _expiry?.cancel();
      if (expiresAt != null) {
        final delay = expiresAt - DateTime.now().millisecondsSinceEpoch;
        _expiry =
            Timer(Duration(milliseconds: delay > 0 ? delay : 0), _clearGroups);
      }
    } catch (error) {
      if (!current()) return;
      final failure = ApiClient.mapError(error);
      setState(() {
        if (failure.statusCode == 401 || failure.statusCode == 403) {
          _groups = [];
          _hasLoadedGroups = false;
          _expiry?.cancel();
        }
        _error = failure.message;
      });
    } finally {
      if (current()) {
        setState(() => _loading = false);
        if (_refreshPending) {
          _refreshPending = false;
          _refreshGroups();
        }
      }
    }
  }

  void _storeGroups(List<Map> groups) {
    _hasLoadedGroups = true;
    final byExternalId = {
      for (final group in groups)
        if (group['external_id'] case final String id) id: group,
    };
    _parentNames = {
      for (final entry in byExternalId.entries)
        entry.key: tallyText(entry.value['name'], ''),
    };
    final counts = <int, int>{};
    for (final group in groups) {
      if (group['customer_count'] is! int) continue;
      final count = group['customer_count'] as int;
      Map? current = group;
      final visited = <int>{};
      while (current != null && visited.add(current['id'] as int)) {
        final id = current['id'] as int;
        counts.update(id, (sum) => sum + count, ifAbsent: () => count);
        current = byExternalId[current['parent_external_id']];
      }
    }
    _customerCounts = counts;
    bool includesCustomers(Map group) => (counts[group['id']] ?? 0) > 0;
    _groups = groups
      ..sort((a, b) {
        final priority =
            (includesCustomers(b) ? 1 : 0) - (includesCustomers(a) ? 1 : 0);
        return priority != 0
            ? priority
            : _path(a).toLowerCase().compareTo(_path(b).toLowerCase());
      });
  }

  void _refreshGroups() {
    if (_loading || _showingEditor) {
      _refreshPending = true;
    } else {
      unawaited(_load(live: !_loadedFromRetained));
    }
  }

  void _clearGroups() {
    _read++;
    _expiry?.cancel();
    _refreshPending = false;
    setState(() {
      _connectionId = null;
      _connections = [];
      _groups = [];
      _hasLoadedGroups = false;
      _loading = false;
      _loadedFromRetained = false;
      _error = 'Reconnect to verify access to this company’s groups.';
    });
    if (ApiClient.workspace != null && !ApiClient.commercialRefreshPending) {
      unawaited(_load());
    }
  }

  Future<void> _assign(Map group) async {
    if (_showingEditor) return;
    final revision = ApiClient.commercialReadRevision.value;
    _showingEditor = true;
    final assignment = await showTallyGroupAssignment(
      context,
      groupId: group['id'] as int,
      groups: _groups,
    );
    _showingEditor = false;
    if (!mounted || revision != ApiClient.commercialReadRevision.value) return;
    if (assignment != null) {
      setState(() => _storeGroups([
            for (final row in _groups)
              if (row['id'] == group['id'])
                {
                  ...row,
                  'assignment_count': 1,
                  'assigned_agents': [assignment]
                }
              else
                row,
          ]));
      _refreshPending = false;
      await _load(live: true);
    } else if (_refreshPending) {
      _refreshPending = false;
      _refreshGroups();
    }
  }

  Future<void> _manage(Map group) async {
    await context.push('/admin/tally/group/${group['id']}');
    if (mounted) await _load(live: true);
  }

  String _path(Map group) => tallyText(group['path'], tallyText(group['name']));
  List<Map> _agents(Map group) =>
      (group['assigned_agents'] as List? ?? []).whereType<Map>().toList();
  bool _assigned(Map group) =>
      (group['assignment_count'] as int? ?? _agents(group).length) > 0;

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final assigned = _groups.where(_assigned).length;
    final groups = _groups.where((group) {
      final hasAssignment = _assigned(group);
      if (_filter == _AssignmentFilter.assigned && !hasAssignment ||
          _filter == _AssignmentFilter.unassigned && hasAssignment) {
        return false;
      }
      return query.isEmpty ||
          _path(group).toLowerCase().contains(query) ||
          _agents(group).any((agent) => [
                agent['agent_display_name'],
                agent['agent_name'],
              ].any((value) =>
                  tallyText(value, '').toLowerCase().contains(query)));
    }).toList();
    final size = MediaQuery.sizeOf(context).width;
    final scrollTabs =
        size < 350 || MediaQuery.textScalerOf(context).scale(14) > 16;
    final empty = _groups.isEmpty
        ? _connections.isEmpty
            ? 'Connect a Tally company to view its groups.'
            : 'No groups have been synced for this company.'
        : query.isNotEmpty
            ? 'No groups or agents match your search.'
            : _filter == _AssignmentFilter.assigned
                ? 'No groups have a direct assignment.'
                : 'All groups have a direct assignment.';

    return TallyPage(
      title: 'Agent Assignment',
      backgroundColor: AppColors.scaffold,
      leading: BackButton(
          onPressed: () => context.canPop()
              ? context.pop()
              : context.go('/admin/profile/tally')),
      actions: [
        IconButton(
            tooltip: 'Refresh groups',
            onPressed: _loading ? null : () => _load(live: true),
            icon: const Icon(Icons.refresh)),
      ],
      body: DefaultTabController(
        length: _AssignmentFilter.values.length,
        child: RefreshIndicator(
          onRefresh: () => _load(live: true),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: ColoredBox(
                  color: AppColors.grayBg,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Column(children: [
                      if (_connections.isNotEmpty) ...[
                        if (_connections.length == 1)
                          InputDecorator(
                            decoration: const InputDecoration(
                              labelText: 'Tally company',
                              prefixIcon: Icon(Icons.apartment_outlined,
                                  color: AppColors.primary),
                              filled: true,
                              fillColor: AppColors.scaffold,
                            ),
                            child: Text(
                              tallyText(
                                  _connections.single['name'], 'Tally company'),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          )
                        else
                          TallyConnectionDropdown(
                            key: ValueKey(_connectionId),
                            connections: _connections,
                            value: _connectionId,
                            prefixIcon: const Icon(Icons.apartment_outlined,
                                color: AppColors.primary),
                            onChanged: (id) {
                              if (id != null) {
                                unawaited(_load(connectionId: id));
                              }
                            },
                          ),
                        const SizedBox(height: 12),
                      ],
                      TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: 'Search groups or agents',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear search',
                                  onPressed: () => setState(_search.clear),
                                  icon: const Icon(Icons.close),
                                ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TabBar(
                        isScrollable: scrollTabs,
                        tabAlignment:
                            scrollTabs ? TabAlignment.start : TabAlignment.fill,
                        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                        indicatorSize: TabBarIndicatorSize.tab,
                        onTap: (index) => setState(
                            () => _filter = _AssignmentFilter.values[index]),
                        tabs: [
                          Tab(text: 'All ${tallyCount(_groups.length)}'),
                          Tab(
                              text:
                                  'Unassigned ${tallyCount(_groups.length - assigned)}'),
                          Tab(text: 'Assigned ${tallyCount(assigned)}'),
                        ],
                      ),
                    ]),
                  ),
                ),
              ),
              if (_loading && !_hasLoadedGroups)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: LoadingSkeleton(inline: true),
                  ),
                ),
              if (_error != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: TallyErrorBox(_error!),
                  ),
                ),
              if (groups.isEmpty &&
                  (!_loading || _hasLoadedGroups) &&
                  _error == null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: TallyEmpty(empty, icon: Icons.groups_outlined),
                ),
              if (groups.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                    child: Text('Groups',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: AppColors.grayFg,
                            fontWeight: FontWeight.w600)),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  sliver: SliverList.builder(
                    itemCount: groups.length,
                    itemBuilder: (context, index) {
                      final group = groups[index];
                      final assigned = _assigned(group);
                      final parent = _parentNames[group['parent_external_id']];
                      final count = _customerCounts[group['id']];
                      final direct = group['customer_count'] as int?;
                      final people = _agents(group)
                          .map((agent) => tallyText(agent['agent_display_name'],
                              tallyText(agent['agent_name'], 'Agent')))
                          .join(', ');
                      return Column(
                        key: ValueKey(group['id']),
                        children: [
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 6),
                            onTap: () => _manage(group),
                            title: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (parent != null && parent.isNotEmpty)
                                  Text(parent,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall),
                                Text(tallyText(group['name']),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(
                                            fontWeight: FontWeight.w700)),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(count == null
                                    ? 'Customer count unavailable'
                                    : '${tallyCount(count)} ${count == 1 ? 'customer' : 'customers'}${direct != null && count > direct ? ' including subgroups' : ''}'),
                                if (people.isNotEmpty)
                                  Text(people,
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      )),
                              ],
                            ),
                            trailing: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                side:
                                    const BorderSide(color: AppColors.primary),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () =>
                                  assigned ? _manage(group) : _assign(group),
                              child: Text(assigned ? 'Manage' : 'Assign'),
                            ),
                          ),
                          const Divider(height: 1),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
