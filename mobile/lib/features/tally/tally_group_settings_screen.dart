import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_ui.dart';

class TallyGroupSettingsScreen extends StatefulWidget {
  const TallyGroupSettingsScreen({super.key, required this.groupId});
  final int groupId;

  @override
  State<TallyGroupSettingsScreen> createState() =>
      _TallyGroupSettingsScreenState();
}

class _TallyGroupSettingsScreenState extends State<TallyGroupSettingsScreen> {
  Map<String, dynamic> _group = {};
  bool _loading = true;
  bool _removing = false;
  String? _error;
  late final int _revision;

  bool get _current =>
      _revision == ApiClient.commercialReadRevision.value &&
      !ApiClient.commercialRefreshPending;

  @override
  void initState() {
    super.initState();
    _revision = ApiClient.commercialReadRevision.value;
    _load();
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final group = await repos.tally.groupDetail(widget.groupId);
      if (!mounted || !_current) return;
      setState(() {
        _group = group;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || !_current) return;
      setState(() {
        _error = ApiClient.mapError(e).message;
        _loading = false;
      });
    }
  }

  Future<void> _assign() async {
    final saved =
        await showTallyGroupAssignment(context, groupId: widget.groupId);
    if (mounted && saved != null) await _load();
  }

  Future<void> _remove(Map assignment) async {
    if (_removing || !_current) return;
    final workspace = ApiClient.workspace;
    setState(() => _removing = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Remove assignment?'),
          content: const Text(
              'This removes direct access from this assignment. A parent assignment can still provide access.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Remove')),
          ],
        ),
      );
      if (confirmed != true || !mounted || !_current) return;
      await repos.tally
          .removeGroupAssignment(assignment['id'] as int, workspace: workspace);
      await _load();
    } catch (e) {
      if (!mounted || !_current) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(ApiClient.mapError(e).message)));
    } finally {
      if (mounted && _current) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: ApiClient.commercialReadRevision,
        builder: (context, _, child) => _buildPage(context),
      );

  Widget _buildPage(BuildContext context) {
    final assignments = _group['assignments'] as List<dynamic>? ?? [];
    return TallyPage(
      title: 'Group Settings',
      leading: BackButton(
        onPressed: () => context.canPop()
            ? context.pop()
            : context.go('/admin/profile/tally/agents'),
      ),
      body: !_current
          ? const TallyEmpty(
              'The active workspace changed. Reopen the group from Agent Assignment.')
          : _loading
              ? const LoadingSkeleton(layout: LoadingSkeletonLayout.list)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (_error != null)
                        Text(_error!,
                            style: const TextStyle(color: Colors.red)),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_group['name']?.toString() ?? '',
                                  style:
                                      Theme.of(context).textTheme.titleLarge),
                              Text(tallyText(_group['path'], '')),
                              Text(
                                  'Tally company: ${_group['connection_name'] ?? ''}'),
                              Text('Ledgers: ${_group['ledger_count'] ?? 0}'),
                              Text(
                                  'Customers: ${_group['customer_count'] ?? _group['linked_customer_count'] ?? 0}'),
                              Text(
                                  'Linked customers: ${_group['linked_customer_count'] ?? 0}'),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TallySectionTitle(
                        'Assigned agents',
                        trailing: FilledButton.icon(
                          onPressed:
                              _removing || _group.isEmpty ? null : _assign,
                          icon: const Icon(Icons.person_add),
                          label: const Text('Assign'),
                        ),
                      ),
                      if (assignments.isEmpty)
                        const Card(
                            child: ListTile(
                                title:
                                    Text('No agents assigned to this group'))),
                      ...assignments.map((raw) {
                        final assignment = raw as Map;
                        return Card(
                          child: ListTile(
                            title: Text(
                                assignment['agent_display_name']?.toString() ??
                                    assignment['agent_name'].toString()),
                            subtitle: Text(assignment['include_nested'] == true
                                ? 'Includes nested groups'
                                : 'This group only'),
                            trailing: IconButton(
                                tooltip: 'Remove assignment',
                                icon: const Icon(Icons.remove_circle_outline),
                                onPressed: _removing
                                    ? null
                                    : () => _remove(assignment)),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
    );
  }
}

Future<Map<String, dynamic>?> showTallyGroupAssignment(
  BuildContext context, {
  required int groupId,
  List<Map> groups = const [],
}) {
  final workspace = ApiClient.workspace;
  final revision = ApiClient.commercialReadRevision.value;
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _GroupAssignmentEditor(
      groupId: groupId,
      groups: groups,
      revision: revision,
      workspace: workspace,
    ),
  );
}

class _GroupAssignmentEditor extends StatefulWidget {
  const _GroupAssignmentEditor({
    required this.groupId,
    required this.groups,
    required this.revision,
    required this.workspace,
  });

  final int groupId;
  final List<Map> groups;
  final int revision;
  final String? workspace;

  @override
  State<_GroupAssignmentEditor> createState() => _GroupAssignmentEditorState();
}

class _GroupAssignmentEditorState extends State<_GroupAssignmentEditor> {
  Map<String, dynamic>? _group;
  Map? _assignment;
  List<Map> _agents = [];
  String _query = '';
  bool _includeNested = true;
  bool _loading = true;
  bool _saving = false;
  int? _agent;
  String? _error;

  bool get _current =>
      widget.revision == ApiClient.commercialReadRevision.value &&
      !ApiClient.commercialRefreshPending;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await Future.wait([
        repos.tally.groupDetail(widget.groupId),
        repos.tally.agents(),
      ]);
      if (!mounted || !_current) return;
      final group = result[0] as Map<String, dynamic>;
      final assignment =
          (group['assignments'] as List? ?? []).whereType<Map>().firstOrNull;
      final agents = (result[1] as List)
          .whereType<Map>()
          .where((agent) => agent['id'] is int && agent['is_active'] != false)
          .toList()
        ..sort(
            (a, b) => _name(a).toLowerCase().compareTo(_name(b).toLowerCase()));
      setState(() {
        _group = group;
        _assignment = assignment;
        _agents = agents;
        _includeNested = assignment?['include_nested'] != false;
        final assigned = assignment?['agent'];
        _agent = agents.any((agent) => agent['id'] == assigned)
            ? assigned as int
            : null;
      });
    } catch (error) {
      if (mounted && _current) {
        setState(() => _error = ApiClient.mapError(error).message);
      }
    } finally {
      if (mounted && _current) setState(() => _loading = false);
    }
  }

  String _name(Map agent) =>
      tallyText(agent['display_name'], tallyText(agent['username'], 'Agent'));

  bool get _replacing => _assignment != null && _assignment?['agent'] != _agent;

  Future<void> _save() async {
    final agent = _agent;
    if (_saving || !_current || agent == null || _group == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final assignment = await repos.tally.assignGroup(
        agentId: agent,
        groupId: widget.groupId,
        includeNested: _includeNested,
        confirmChange: _replacing,
        workspace: widget.workspace,
      );
      if (!mounted || !_current) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop(assignment);
      messenger.showSnackBar(const SnackBar(content: Text('Assignment saved')));
    } catch (error) {
      if (!mounted || !_current) return;
      final failure = ApiClient.mapError(error);
      final data = failure.data;
      final conflicts = data is Map ? data['conflicts'] : null;
      final groups = <String>{};
      if (conflicts is List) {
        for (final conflict in conflicts.whereType<Map>()) {
          final group = widget.groups
              .where((row) => row['id'] == conflict['group'])
              .firstOrNull;
          if (group != null) {
            groups.add(tallyText(group['path'], tallyText(group['name'])));
          }
        }
      }
      setState(() => _error = conflicts is List && conflicts.isNotEmpty
          ? (groups.isEmpty
              ? 'Another assignment covers this group or its subgroups. Review that assignment or turn off Include nested groups and retry.'
              : 'Assignment overlaps ${groups.join(', ')}. Review those assignments or turn off Include nested groups and retry.')
          : failure.message);
    } finally {
      if (mounted && _current) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: ApiClient.commercialReadRevision,
        builder: (context, _, child) {
          if (!_current) {
            return const SafeArea(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                    'The active workspace changed. Close this sheet and reopen the group.'),
              ),
            );
          }
          final agents = _agents
              .where((agent) =>
                  _name(agent).toLowerCase().contains(_query) ||
                  tallyText(agent['username'], '')
                      .toLowerCase()
                      .contains(_query))
              .toList();
          return PopScope(
            canPop: !_saving,
            child: Padding(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: FractionallySizedBox(
                heightFactor: .82,
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                          _assignment == null
                              ? 'Assign agent'
                              : 'Edit assignment',
                          style: Theme.of(context).textTheme.titleLarge),
                      if (_group != null)
                        Text(tallyText(
                            _group?['path'], tallyText(_group?['name']))),
                      const SizedBox(height: 12),
                      if (_loading) const LinearProgressIndicator(),
                      if (_group != null && !_loading)
                        TextField(
                          enabled: !_saving,
                          onChanged: (value) => setState(
                              () => _query = value.trim().toLowerCase()),
                          decoration: const InputDecoration(
                            hintText: 'Search agents',
                            prefixIcon: Icon(Icons.search),
                          ),
                        ),
                      Expanded(
                        child: ListView(
                          children: [
                            if (_error != null) ...[
                              const SizedBox(height: 8),
                              TallyErrorBox(_error!),
                              if (_group == null)
                                TextButton(
                                    onPressed: _load,
                                    child: const Text('Retry')),
                            ],
                            if (!_loading && _group != null && agents.isEmpty)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                child: Text(_agents.isEmpty
                                    ? 'No active agents are available.'
                                    : 'No agents match your search.'),
                              ),
                            for (final agent in agents)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                enabled: !_saving,
                                selected: _agent == agent['id'],
                                title: Text(_name(agent)),
                                trailing: Icon(_agent == agent['id']
                                    ? Icons.check_circle
                                    : Icons.radio_button_unchecked),
                                onTap: () {
                                  FocusScope.of(context).unfocus();
                                  setState(() {
                                    _agent = agent['id'] as int;
                                    _error = null;
                                  });
                                },
                              ),
                          ],
                        ),
                      ),
                      if (_agent != null &&
                          MediaQuery.viewInsetsOf(context).bottom == 0)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _includeNested,
                          onChanged: _saving
                              ? null
                              : (value) => setState(() {
                                    _includeNested = value ?? false;
                                    _error = null;
                                  }),
                          title: const Text('Include nested groups'),
                          subtitle: _replacing
                              ? const Text(
                                  'Replacing the assignment changes customer access. Historical orders keep their original owner.')
                              : null,
                        ),
                      FilledButton(
                        onPressed: _saving ||
                                _agent == null ||
                                _group == null ||
                                MediaQuery.viewInsetsOf(context).bottom > 0
                            ? null
                            : _save,
                        child: Text(_saving
                            ? 'Saving…'
                            : _replacing
                                ? 'Replace assignment'
                                : 'Save assignment'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
}
