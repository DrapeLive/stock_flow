import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_accounting_controls.dart';
import 'tally_ui.dart';

class TallyRuleConfigurationScreen extends StatefulWidget {
  const TallyRuleConfigurationScreen({
    super.key,
    this.connectionId,
    this.onAccountingSaved,
  });
  final int? connectionId;
  final VoidCallback? onAccountingSaved;

  @override
  State<TallyRuleConfigurationScreen> createState() =>
      _TallyRuleConfigurationScreenState();
}

class _TallyRuleConfigurationScreenState
    extends State<TallyRuleConfigurationScreen> {
  List<dynamic> _connections = const [];
  List<dynamic> _mappingRules = const [];
  List<dynamic> _taxRules = const [];
  List<dynamic> _masters = const [];
  List<dynamic> _ledgers = const [];
  int? _connectionId;
  bool _loading = true;
  int _tab = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _connectionId = widget.connectionId;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final connections = _connectionId == null
          ? await repos.tally.connections()
          : _connections;
      final selected = _connectionId ??
          (connections.isEmpty ? null : connections.first['id'] as int);
      if (selected == null) {
        setState(() {
          _connections = connections;
          _loading = false;
        });
        return;
      }
      final results = await Future.wait([
        repos.tally.mappingRules(selected),
        repos.tally.taxLedgerRules(selected),
        repos.tally.stockMasters(connectionId: selected, pageSize: 500),
        repos.tally.ledgers(connectionId: selected, pageSize: 500),
      ]);
      if (!mounted) return;
      setState(() {
        _connections = connections;
        _connectionId = selected;
        _mappingRules = results[0]['rules'] as List<dynamic>? ?? const [];
        _taxRules = results[1]['rules'] as List<dynamic>? ?? const [];
        _masters = results[2]['results'] as List<dynamic>? ?? const [];
        _ledgers = results[3]['results'] as List<dynamic>? ?? const [];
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

  Future<void> _createMappingRule() async {
    final name = TextEditingController();
    final category = TextEditingController();
    int? masterId;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add stock mapping rule'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Rule name')),
              TextField(
                  controller: category,
                  decoration:
                      const InputDecoration(labelText: 'StockFlow category')),
              DropdownButtonFormField<int>(
                value: masterId,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Imported Tally stock master'),
                items: _masters
                    .whereType<Map>()
                    .map((master) => DropdownMenuItem<int>(
                          value: master['id'] as int,
                          child: Text(
                              '${master['name']} · ${master['hsn'] ?? ''} · ${master['unit'] ?? ''}',
                              overflow: TextOverflow.ellipsis),
                        ))
                    .toList(),
                onChanged: (value) => setDialogState(() => masterId = value),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (result != true) return;
    if (name.text.trim().isEmpty ||
        category.text.trim().isEmpty ||
        masterId == null) {
      _message(
          'Enter a rule name/category and select an imported stock master.');
      return;
    }
    await _save(() => repos.tally.createMappingRule(_connectionId!, {
          'rule_name': name.text.trim(),
          'match_condition': {'category': category.text.trim()},
          'action': <String, dynamic>{},
          'priority': 0,
          'mode': 'REQUIRED',
          'stock_master_id': masterId,
        }));
    name.dispose();
    category.dispose();
  }

  Future<void> _createTaxRule() async {
    final name = TextEditingController();
    final minimum = TextEditingController(text: '0');
    final maximum = TextEditingController();
    final place = TextEditingController();
    String kind = 'CGST';
    int? ledgerId;
    final eligibleLedgers = _ledgers.whereType<Map>().where((ledger) {
      final group =
          '${ledger['group_path'] ?? ''} ${ledger['parent_group_name'] ?? ''}'
              .toUpperCase();
      final party =
          ledger['is_customer'] == true || ledger['party_type'] == 'CUSTOMER';
      return !party &&
          (group.contains('DUTIES & TAXES') ||
              group.contains('DUTIES AND TAXES'));
    }).toList();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add GST ledger rule'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                    controller: name,
                    decoration: const InputDecoration(labelText: 'Rule name')),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  value: kind,
                  decoration: const InputDecoration(labelText: 'Tax kind'),
                  items: const ['CGST', 'SGST', 'UTGST', 'IGST', 'CESS']
                      .map((value) =>
                          DropdownMenuItem(value: value, child: Text(value)))
                      .toList(),
                  onChanged: (value) =>
                      setDialogState(() => kind = value ?? 'CGST'),
                ),
                Row(children: [
                  Expanded(
                      child: TextField(
                          controller: minimum,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration:
                              const InputDecoration(labelText: 'Min rate'))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: TextField(
                          controller: maximum,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration:
                              const InputDecoration(labelText: 'Max rate'))),
                ]),
                TextField(
                    controller: place,
                    decoration: const InputDecoration(
                        labelText:
                            'Place-of-supply codes (optional, comma separated)')),
                DropdownButtonFormField<int>(
                  value: ledgerId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                      labelText: 'Imported Duties & Taxes ledger'),
                  items: eligibleLedgers
                      .map((ledger) => DropdownMenuItem<int>(
                          value: ledger['id'] as int,
                          child: Text('${ledger['name']}',
                              overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (value) => setDialogState(() => ledgerId = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (result != true) return;
    final minRate = double.tryParse(minimum.text.trim());
    final maxRate = double.tryParse(maximum.text.trim());
    if (name.text.trim().isEmpty ||
        minRate == null ||
        maxRate == null ||
        minRate < 0 ||
        maxRate > 100 ||
        minRate > maxRate ||
        ledgerId == null) {
      _message('Enter a valid rate range and select an imported tax ledger.');
      return;
    }
    await _save(() => repos.tally.createTaxLedgerRule(_connectionId!, {
          'rule_name': name.text.trim(),
          'tax_kind': kind,
          'rate_thresholds': [
            {'min_rate': minRate, 'max_rate': maxRate}
          ],
          'place_of_supply_codes': place.text.trim().isEmpty
              ? []
              : place.text.split(',').map((code) => code.trim()).toList(),
          'ledger_id': ledgerId,
        }));
    name.dispose();
    minimum.dispose();
    maximum.dispose();
    place.dispose();
  }

  Future<void> _save(Future<Map<String, dynamic>> Function() request) async {
    try {
      await request();
      await _load();
    } catch (e) {
      _message(ApiClient.mapError(e).message);
    }
  }

  Future<void> _toggleRule(Map rule, bool taxRule, bool active) => _save(() {
        final id = rule['id'] as int;
        return taxRule
            ? repos.tally
                .updateTaxLedgerRule(_connectionId!, id, {'is_active': active})
            : repos.tally
                .updateMappingRule(_connectionId!, id, {'is_active': active});
      });

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
      length: 3,
      child: TallyPage(
        title: 'Advanced settings',
        actions: [
          if (_tab != 2)
            IconButton(onPressed: _load, icon: const Icon(Icons.refresh))
        ],
        tabs: TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          onTap: (index) => setState(() => _tab = index),
          tabs: const [
            Tab(text: 'Stock Mapping'),
            Tab(text: 'GST Ledgers'),
            Tab(text: 'Accounting controls'),
          ],
        ),
        footer: _connectionId == null || _tab == 2
            ? null
            : FilledButton.icon(
                onPressed: _loading
                    ? null
                    : (_tab == 0 ? _createMappingRule : _createTaxRule),
                icon: const Icon(Icons.add),
                label: Text(_tab == 0 ? 'Add mapping' : 'Add tax rule'),
              ),
        body: _tab == 2
            ? TallyAccountingControls(
                key: ValueKey(_connectionId),
                connectionId: _connectionId,
                onSaved: widget.onAccountingSaved,
              )
            : _loading
                ? const LoadingSkeleton(layout: LoadingSkeletonLayout.settings)
                : Column(children: [
                    if (widget.connectionId == null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: TallyConnectionDropdown(
                          connections: _connections,
                          value: _connectionId,
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() => _connectionId = value);
                            _load();
                          },
                        ),
                      ),
                    if (_error != null) TallyErrorBox(_error!),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        children: _tab == 0
                            ? [
                                for (final raw in _mappingRules)
                                  ListTile(
                                    title: Text(
                                        '${raw['rule_name']} · ${raw['mode']}'),
                                    subtitle: Text(
                                        'Category ${raw['match_condition']?['category'] ?? '—'} · ${raw['stock_master_name'] ?? raw['stock_master_id'] ?? 'No stock master'}'),
                                    trailing: Switch(
                                      value: raw['is_active'] == true,
                                      onChanged: (active) =>
                                          _toggleRule(raw, false, active),
                                    ),
                                  ),
                                if (_mappingRules.isEmpty)
                                  const TallyEmpty(
                                      'No stock mapping rules configured.'),
                              ]
                            : [
                                for (final raw in _taxRules)
                                  ListTile(
                                    title: Text(
                                        '${raw['rule_name']} · ${raw['tax_kind']}'),
                                    subtitle: Text(
                                        '${raw['rate_thresholds']} · ${raw['ledger_name'] ?? ''} · POS ${raw['place_of_supply_codes']}'),
                                    trailing: Switch(
                                      value: raw['is_active'] == true,
                                      onChanged: (active) =>
                                          _toggleRule(raw, true, active),
                                    ),
                                  ),
                                if (_taxRules.isEmpty)
                                  const TallyEmpty(
                                      'No GST ledger rules configured.'),
                              ],
                      ),
                    ),
                  ]),
      ));
}
