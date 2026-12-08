import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import '../../core/api/api_client.dart';
import '../../data/repositories.dart';

/// Embedded in the existing Tally Configuration screen.
class TallyCustomerAdministration extends StatefulWidget {
  const TallyCustomerAdministration({
    super.key,
    required this.connections,
    this.showAssignment = true,
    this.showMigration = true,
  });
  final List<dynamic> connections;
  final bool showAssignment;
  final bool showMigration;
  @override
  State<TallyCustomerAdministration> createState() =>
      _TallyCustomerAdministrationState();
}

class _TallyCustomerAdministrationState
    extends State<TallyCustomerAdministration> {
  int? _connection;
  List<dynamic> _groups = [], _agents = [];
  Map<String, dynamic>? _preview;
  String _search = '';
  bool _unassigned = false, _busy = false;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    if (widget.connections.isNotEmpty) {
      _connection = widget.connections.first['id'] as int;
      _load();
    }
  }

  Future<void> _load() async {
    if (_connection == null) return;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
    });
    try {
      final results = await Future.wait([
        ApiClient.dio.get('/api/tally/customer-groups/',
            queryParameters: {'connection': _connection}),
        ApiClient.dio.get('/api/tally/agents/'),
      ]);
      if (!mounted || generation != _generation) return;
      setState(() {
        _groups = results[0].data['results'] as List<dynamic>;
        _agents = results[1].data as List<dynamic>;
      });
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() => _error = ApiClient.mapError(e).message);
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                title: Text(title),
                content: Text(message),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Confirm')),
                ],
              )) ??
      false;

  Future<void> _assign(Map group, int agent) async {
    if (!await _confirm('Assign customer group?',
        '${group['customer_count']} customers in ${group['name']} and its subgroups will be available to this agent. Historical orders keep their original owner.')) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repos.tally.assignGroup(
        groupId: group['id'] as int,
        agentId: agent,
        confirmChange: true,
      );
      await _load();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = ApiClient.mapError(e).message;
          if (e is DioException && e.response?.data is Map) {
            final conflicts = e.response?.data['conflicts'];
            if (conflicts is List) {
              _error =
                  '$_error\n${conflicts.map((c) => 'Group ${c['group']} overlaps agent ${c['agent']} (assignment ${c['assignment']}).').join('\n')}';
            }
          }
          _busy = false;
        });
      }
    }
  }

  Future<void> _remove(Map group) async {
    if (!await _confirm('Remove assignment?',
        'Remove the direct assignment for ${group['name']}? A parent assignment may still provide access.')) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await repos.tally.removeGroupAssignment(group['assignment_id'] as int);
      await _load();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = ApiClient.mapError(e).message;
          _busy = false;
        });
      }
    }
  }

  Future<void> _previewMigration() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ApiClient.dio.get('/api/tally/customer-migration/',
          queryParameters: {'connection': _connection});
      if (mounted) {
        setState(
            () => _preview = Map<String, dynamic>.from(result.data as Map));
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiClient.mapError(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _migrate() async {
    final preview = _preview;
    if (preview == null ||
        !await _confirm('Confirm legacy customer migration?',
            'Deactivate ${preview['legacy_customers_to_deactivate']} verified legacy customers? Their historical records remain attached and readable. Unmatched customers remain active.')) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await ApiClient.dio.post('/api/tally/customer-migration/', data: {
        'connection': _connection,
        'confirm': true,
        'preview_token': preview['preview_token'],
      });
      await _previewMigration();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = ApiClient.mapError(e).message;
          _busy = false;
        });
      }
    }
  }

  Future<void> _verify(Map legacy) async {
    final ledgers = <int, Map>{};
    for (final raw in _groups) {
      for (final customer in (raw['customers'] as List<dynamic>)) {
        ledgers[customer['ledger'] as int] = customer as Map;
      }
    }
    int? ledgerId;
    final selected = await showDialog<int>(
        context: context,
        builder: (ctx) => StatefulBuilder(
              builder: (ctx, update) => AlertDialog(
                  title: Text('Verify ${legacy['name']}'),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text(
                        'Select the exact imported identity. Names alone do not establish a match. Verify GSTIN and business details before confirming.'),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                        isExpanded: true,
                        value: ledgerId,
                        hint: const Text('Imported replacement'),
                        items: ledgers.entries
                            .map((entry) => DropdownMenuItem(
                                value: entry.key,
                                child: Text(
                                    '${entry.value['name']} | GSTIN: ${entry.value['gst']} | Ledger ${entry.key}',
                                    overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: (value) => update(() => ledgerId = value)),
                  ]),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: ledgerId == null
                            ? null
                            : () => Navigator.pop(ctx, ledgerId),
                        child: const Text('Verify identity')),
                  ]),
            ));
    if (selected == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ApiClient.dio.post('/api/tally/ledgers/$selected/link/', data: {
        'customer_id': legacy['id'],
        'confirm_change': true,
      });
      await _previewMigration();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = ApiClient.mapError(e).message;
          _busy = false;
        });
      }
    }
  }

  Future<void> _rollback(int id) async {
    if (!await _confirm('Restore migrated customers?',
        'Restore only records that have not been changed since this migration? Later changes will be skipped.')) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final response = await ApiClient.dio.post(
          '/api/tally/customer-migration/$id/rollback/',
          data: {'confirm': true});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Restored: ${response.data['restored']}; skipped: ${response.data['skipped']}')));
      }
      await _previewMigration();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = ApiClient.mapError(e).message;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups.where((g) =>
        g['name'].toString().toLowerCase().contains(_search.toLowerCase()) &&
        (!_unassigned || g['mapping_status'] == 'UNASSIGNED'));
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    widget.showMigration && !widget.showAssignment
                        ? 'Customer Migration'
                        : widget.showAssignment && !widget.showMigration
                            ? 'Customer Groups & Agent Assignment'
                            : 'Customer Groups, Assignment & Migration',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                    value: _connection,
                    isExpanded: true,
                    decoration:
                        const InputDecoration(labelText: 'Tally company'),
                    items: widget.connections
                        .map((c) => DropdownMenuItem<int>(
                            value: c['id'] as int,
                            child: Text(c['name'].toString(),
                                overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: _busy
                        ? null
                        : (id) {
                            setState(() => _connection = id);
                            _load();
                          }),
                if (_connection == null)
                  const Text('Complete a Tally company sync to get started.'),
                if (_busy) const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error))),
                const SizedBox(height: 12),
                if (widget.showAssignment) ...[
                  TextField(
                      decoration: const InputDecoration(
                          labelText: 'Search customer groups',
                          prefixIcon: Icon(Icons.search)),
                      onChanged: (text) => setState(() => _search = text)),
                  SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Unassigned groups only'),
                      value: _unassigned,
                      onChanged: (value) =>
                          setState(() => _unassigned = value)),
                  for (final raw in groups)
                    Builder(builder: (context) {
                      final group = raw as Map;
                      return ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(group['name'].toString()),
                          subtitle: Text(
                              '${group['parent'] ?? 'Root group'} ? ${group['customer_count']} customers ? ${group['mapping_status']}'),
                          children: [
                            Text('Last sync: ${group['last_sync'] ?? 'Never'}'),
                            if ((group['inherited_agents'] as List).isNotEmpty)
                              Text(
                                  'Effective agents: ${(group['inherited_agents'] as List).join(', ')}'),
                            DropdownButtonFormField<int>(
                                isExpanded: true,
                                value: _agents.any((a) =>
                                        a['id'] == group['assigned_agent'])
                                    ? group['assigned_agent'] as int?
                                    : null,
                                decoration: const InputDecoration(
                                    labelText:
                                        'Assign agent (includes subgroups)'),
                                items: _agents
                                    .map((a) => DropdownMenuItem<int>(
                                        value: a['id'] as int,
                                        child: Text(
                                            (a['display_name'] ?? a['username'])
                                                .toString())))
                                    .toList(),
                                onChanged: _busy
                                    ? null
                                    : (id) {
                                        if (id != null) _assign(group, id);
                                      }),
                            if (group['assignment_id'] != null)
                              TextButton(
                                  onPressed:
                                      _busy ? null : () => _remove(group),
                                  child:
                                      const Text('Remove direct assignment')),
                            for (final c in group['customers'] as List<dynamic>)
                              ListTile(
                                  dense: true,
                                  title: Text(c['name'].toString()),
                                  subtitle: Text(
                                      'GSTIN: ${c['gst'].toString().isEmpty ? 'Not provided' : c['gst']} ? ${c['import_status']}')),
                          ]);
                    }),
                ],
                if (widget.showMigration) ...[
                  if (widget.showAssignment) const Divider(height: 28),
                  if (widget.showAssignment)
                    Text('Customer Migration',
                        style: Theme.of(context).textTheme.titleMedium),
                  const Text(
                      'Preview verified legacy replacements. No customer is deactivated until you confirm.'),
                  Wrap(spacing: 8, children: [
                    OutlinedButton(
                        onPressed: _busy || _connection == null
                            ? null
                            : _previewMigration,
                        child: const Text('Preview Migration')),
                    if (_preview != null)
                      TextButton(
                          onPressed: _busy
                              ? null
                              : () => showDialog<void>(
                                  context: context,
                                  builder: (ctx) =>
                                      AlertDialog(
                                          title:
                                              const Text('Migration conflicts'),
                                          content: SingleChildScrollView(
                                              child: Text((_preview!['rows']
                                                      as List)
                                                  .where(
                                                      (r) => r['ready'] != true)
                                                  .map((r) =>
                                                      '${r['name']}: ${r['reason']}')
                                                  .join('\n'))),
                                          actions: [
                                            TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(ctx),
                                                child: const Text('Close'))
                                          ])),
                          child: const Text('Review Conflicts')),
                  ]),
                  if (_preview != null) ...[
                    Text(
                        'Legacy ready: ${_preview!['legacy_customers_to_deactivate']} ? Imported: ${_preview!['imported_customers']}'),
                    Text(
                        'Already linked: ${_preview!['already_linked']} ? Historical orders: ${_preview!['historical_orders_affected']}'),
                    Text(
                        'Assignments: ${_preview!['existing_agent_assignments']} ? Identity conflicts: ${_preview!['identity_conflicts']} ? Needs review: ${_preview!['cannot_safely_transition']}'),
                    for (final row in _preview!['rows'] as List)
                      ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(row['name'].toString()),
                          subtitle: Text(row['reason'].toString()),
                          trailing: TextButton(
                              onPressed:
                                  _busy ? null : () => _verify(row as Map),
                              child: const Text('Verify'))),
                    FilledButton(
                        onPressed: _busy ||
                                _preview!['legacy_customers_to_deactivate'] == 0
                            ? null
                            : _migrate,
                        child: const Text('Confirm Migration')),
                    for (final migration in _preview!['migrations'] as List)
                      if (migration['rolled_back'] != true)
                        TextButton(
                            onPressed: _busy
                                ? null
                                : () => _rollback(migration['id'] as int),
                            child:
                                Text('Rollback migration ${migration['id']}')),
                  ],
                ],
              ],
            )));
  }
}
