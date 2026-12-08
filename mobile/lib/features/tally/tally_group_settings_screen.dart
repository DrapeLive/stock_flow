import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../data/repositories.dart';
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
  List<dynamic> _agents = [];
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
      final values = await Future.wait([
        repos.tally.groupDetail(widget.groupId),
        repos.tally.agents(),
      ]);
      if (!mounted) return;
      setState(() {
        _group = values[0] as Map<String, dynamic>;
        _agents = values[1] as List<dynamic>;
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

  Future<void> _assign() async {
    final agents = _agents
        .whereType<Map>()
        .where((a) => a['id'] != null && a['is_active'] != false)
        .toList();
    if (agents.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('No active agents are available to assign.')),
      );
      return;
    }
    int? selected;
    bool includeNested = true;
    final agentId = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Assign agent'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  value: selected,
                  isExpanded: true,
                  hint: const Text('Select an agent'),
                  items: agents
                      .map((raw) => DropdownMenuItem<int>(
                            value: raw['id'] as int,
                            child: Text(
                              (raw['display_name'] ??
                                      raw['username'] ??
                                      'Agent')
                                  .toString(),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ))
                      .toList(),
                  onChanged: (value) => setDialogState(() => selected = value),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: includeNested,
                  title: const Text('Include nested groups'),
                  onChanged: (value) =>
                      setDialogState(() => includeNested = value ?? false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: selected == null
                    ? null
                    : () => Navigator.pop(context, selected),
                child: const Text('Assign')),
          ],
        ),
      ),
    );
    if (agentId == null || !mounted) return;
    final assignments = _group['assignments'] as List<dynamic>? ?? [];
    final hasExisting = assignments.isNotEmpty;
    if (hasExisting) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Replace existing assignment?'),
          content: const Text(
            'This group already has an agent. Replacing the assignment moves access for these customers. Historical orders keep their original owner.',
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Replace')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    try {
      await repos.tally.assignGroup(
        agentId: agentId,
        groupId: widget.groupId,
        includeNested: includeNested,
        confirmChange: hasExisting,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Agent assigned')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(ApiClient.mapError(e).message)));
    }
  }

  Future<void> _remove(Map assignment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove assignment?'),
        content: const Text('This does not change customer ownership.'),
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
    if (confirmed != true) return;
    try {
      await repos.tally.removeGroupAssignment(assignment['id'] as int);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(ApiClient.mapError(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final assignments = _group['assignments'] as List<dynamic>? ?? [];
    return TallyPage(
      title: 'Group Settings',
      leading: BackButton(
        onPressed: () => context.canPop()
            ? context.pop()
            : context.go('/admin/profile/tally/agents'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null)
                    Text(_error!, style: const TextStyle(color: Colors.red)),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_group['name']?.toString() ?? '',
                              style: Theme.of(context).textTheme.titleLarge),
                          Text(
                              'Parent: ${_group['parent_external_id'] ?? 'Root'}'),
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
                      onPressed: _assign,
                      icon: const Icon(Icons.person_add),
                      label: const Text('Assign'),
                    ),
                  ),
                  if (assignments.isEmpty)
                    const Card(
                        child: ListTile(
                            title: Text('No agents assigned to this group'))),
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
                            onPressed: () => _remove(assignment)),
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }
}
