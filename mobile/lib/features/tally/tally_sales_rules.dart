import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../data/repositories.dart';
import 'tally_ui.dart';

class TallySalesRules extends StatefulWidget {
  const TallySalesRules({super.key, required this.connectionId});

  final int connectionId;

  @override
  State<TallySalesRules> createState() => _TallySalesRulesState();
}

class _TallySalesRulesState extends State<TallySalesRules> {
  final _settings = ValueNotifier<Map<String, dynamic>?>(null);
  String? _error;
  bool _saving = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    SyncSignals.instance.tallyConfiguration.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    SyncSignals.instance.tallyConfiguration.removeListener(_load);
    _settings.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      final settings = await repos.tally.salesRules(widget.connectionId);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _settings.value = settings;
        _error = null;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _error = ApiClient.mapError(error).message);
    }
  }

  Future<void> _save(Map<String, dynamic> data,
      {String? id, bool preferences = false}) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await repos.tally.saveSalesRule(widget.connectionId, data,
          ruleId: id, preferences: preferences);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) setState(() => _error = ApiClient.mapError(error).message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit(Map catalog, [Map? rule]) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => ValueListenableBuilder<Map<String, dynamic>?>(
        valueListenable: _settings,
        builder: (context, settings, _) =>
            _RuleEditor(catalog: settings?['catalog'] as Map? ?? catalog, rule: rule),
      ),
    );
    if (mounted && result != null) {
      await _save(result, id: rule?['id'] as String?);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _settings.value?['catalog'] as Map?;
    if (catalog == null) {
      return _error == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              TallyErrorBox(_error!),
              TextButton(
                  onPressed: _load, child: const Text('Retry Sales rules')),
            ]);
    }
    final registrations = _rows(catalog['registrations']);
    final selected = _settings.value?['default_registration_id'] as int?;
    final rules = _rows(_settings.value?['rules']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TallyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const TallySectionTitle('General preferences'),
              DropdownButtonFormField<int>(
                key: ValueKey(selected),
                value: registrations.any((row) => row['id'] == selected)
                    ? selected
                    : null,
                decoration:
                    const InputDecoration(labelText: 'GST registration'),
                isExpanded: true,
                items: [
                  for (final row in registrations)
                    DropdownMenuItem(
                      value: row['id'] as int,
                      child: Text(_registrationLabel(row),
                          overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (id) {
                        if (id != null)
                          _save({'registration_id': id}, preferences: true);
                      },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Automatic Optional import'),
                subtitle: const Text(
                    'Send eligible invoices after StockFlow approval.'),
                value: _settings.value?['automatic'] == true,
                onChanged: _saving
                    ? null
                    : (value) => _save({'automatic': value}, preferences: true),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TallyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TallySectionTitle('Sales rules',
                  trailing: TextButton.icon(
                    onPressed: _saving ? null : () => _edit(catalog),
                    icon: const Icon(Icons.add),
                    label: const Text('Add Sales rule'),
                  )),
              if (rules.isEmpty)
                const Text(
                    'Add a rule for each supply type you invoice. The saved setup remains available until you add a rule.'),
              for (final rule in rules)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(rule['name'].toString()),
                  subtitle: Text(
                    "${rule['supply'] == 'INTRASTATE' ? 'Intrastate' : 'Interstate'} · "
                    "${rule['treatment'] == 'NON_GST' ? 'Non-GST' : '${rule['rate']}% GST'}\n"
                    "${rule['verification'] == 'VERIFIED' ? 'Verified' : rule['enabled'] == true ? 'Checks on invoice' : 'Disabled'}",
                  ),
                  onTap: _saving ? null : () => _edit(catalog, rule),
                  trailing: PopupMenuButton<String>(
                    enabled: !_saving,
                    tooltip: 'Sales rule actions',
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                          value: 'edit', child: Text('Edit rule')),
                      if (rule['enabled'] == true)
                        const PopupMenuItem(
                            value: 'disable', child: Text('Disable rule')),
                    ],
                    onSelected: (value) {
                      if (value == 'disable') {
                        _save({'enabled': false}, id: rule['id'] as String);
                      } else {
                        _edit(catalog, rule);
                      }
                    },
                  ),
                ),
            ],
          ),
        ),
        if (_saving) const LinearProgressIndicator(),
        if (_error case final error?) TallyErrorBox(error),
      ],
    );
  }
}

List<Map> _rows(Object? value) =>
    (value as List? ?? const []).whereType<Map>().toList();
String _registrationLabel(Map row) => "${row['name']} · ${row['gstin']}";

class _RuleEditor extends StatefulWidget {
  const _RuleEditor({required this.catalog, this.rule});

  final Map catalog;
  final Map? rule;

  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  final _form = GlobalKey<FormState>();
  late final _name =
      TextEditingController(text: widget.rule?['name'] as String?);
  late final _rate =
      TextEditingController(text: widget.rule?['rate']?.toString());
  late String _supply = widget.rule?['supply'] as String? ?? 'INTRASTATE';
  late String _treatment = widget.rule?['treatment'] as String? ?? 'TAXABLE';
  late int? _registration = widget.rule?['registration_id'] as int?;
  late int? _voucher = widget.rule?['voucher_type_id'] as int?;
  late int? _ledger = widget.rule?['sales_ledger_id'] as int?;
  late String _class = widget.rule?['voucher_class'] as String? ?? '';
  late String _mode = widget.rule?['invoice_representation'] as String? ?? '';
  late bool _enabled = widget.rule?['enabled'] as bool? ?? true;
  late String? _start = widget.rule?['starts_on'] as String?;
  late String? _end = widget.rule?['ends_on'] as String?;
  late final Map<String, int> _taxIds = {
    for (final tax in _rows(widget.rule?['taxes']))
      tax['kind'] as String: tax['ledger_id'] as int,
  };
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _rate.dispose();
    super.dispose();
  }

  List<Map> get _classes => _rows(_rows(widget.catalog['voucher_types'])
      .where((row) => row['id'] == _voucher)
      .firstOrNull?['classes']);

  bool get _zeroTax => const {'EXEMPT', 'NIL', 'NON_GST'}.contains(_treatment);

  List<String> get _taxKinds => _zeroTax || (double.tryParse(_rate.text) ?? 0) <= 0
      ? const []
      : _supply == 'INTRASTATE'
          ? const ['CGST', 'SGST']
          : const ['IGST'];

  void _chooseClass(String value) {
    _class = value;
    final allocation =
        _classes.where((row) => row['name'] == value).firstOrNull;
    if (allocation == null) return;
    final ledger = _rows(widget.catalog['sales_ledgers'])
        .where((row) => row['name'] == allocation['sales_ledger'])
        .toList();
    if (ledger.length == 1) _ledger = ledger.single['id'] as int;
    for (final kind in _taxKinds) {
      final choices = _rows(widget.catalog['tax_ledgers'])
          .where((row) =>
              (allocation['tax_ledgers'] as List).contains(row['name']) &&
              row['name'].toString().toUpperCase().contains(kind))
          .toList();
      if (choices.length == 1) _taxIds[kind] = choices.single['id'] as int;
    }
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final kinds = _taxKinds;
    if (_voucher == null ||
        _ledger == null ||
        kinds.any((kind) => _taxIds[kind] == null)) {
      setState(() => _error =
          'Choose the imported voucher type, Sales ledger and required GST ledgers.');
      return;
    }
    final rate = _zeroTax ? 0.0 : double.parse(_rate.text);
    final each = kinds.isEmpty ? '0' : (rate / kinds.length).toStringAsFixed(2);
    Navigator.pop(context, <String, dynamic>{
      'name': _name.text.trim(),
      'supply': _supply,
      'treatment': _treatment,
      'rate': rate.toStringAsFixed(2),
      'sales_ledger_id': _ledger,
      'voucher_type_id': _voucher,
      'voucher_class': _class,
      'invoice_representation': _mode.isEmpty ? null : _mode,
      'taxes': [
        for (final kind in kinds)
          {'ledger_id': _taxIds[kind], 'kind': kind, 'rate': each},
      ],
      'registration_id': _registration,
      'starts_on': _start,
      'ends_on': _end,
      'enabled': _enabled,
    });
  }

  Future<void> _date(bool start) async {
    final stored = start ? _start : _end;
    final date = await showDatePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
        initialDate: DateTime.tryParse(stored ?? '') ?? DateTime.now());
    if (!mounted || date == null) return;
    setState(() {
      final day = date.toIso8601String().split('T').first;
      if (start) {
        _start = day;
      } else {
        _end = day;
      }
    });
  }

  Widget _select<T>(String label, T? value, Map<T, String> options,
          ValueChanged<T?> changed) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<T>(
          key: ValueKey((label, value)),
          value: options.containsKey(value) ? value : null,
          decoration: InputDecoration(labelText: label),
          isExpanded: true,
          items: [
            for (final choice in options.entries)
              DropdownMenuItem<T>(
                  value: choice.key,
                  child: Text(choice.value, overflow: TextOverflow.ellipsis))
          ],
          onChanged: changed,
        ),
      );

  Map<int, String> _names(String key) => {
        for (final row in _rows(widget.catalog[key]))
          row['id'] as int: row['name'].toString(),
      };

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.rule == null ? 'Add Sales rule' : 'Edit Sales rule'),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Rule name'),
                  validator: (value) => (value ?? '').trim().isEmpty
                      ? 'Enter a rule name'
                      : null),
              _select(
                  'Supply type',
                  _supply,
                  const {
                    'INTRASTATE': 'Intrastate',
                    'INTERSTATE': 'Interstate'
                  },
                  (value) => setState(() {
                        if (value != null) _supply = value;
                      })),
              _select(
                  'GST treatment',
                  _treatment,
                  const {
                    'TAXABLE': 'Taxable',
                    'UNREGISTERED': 'Unregistered',
                    'COMPOSITION': 'Composition',
                    'EXEMPT': 'Exempt',
                    'NIL': 'Nil rated',
                    'NON_GST': 'Non-GST',
                  },
                  (value) => setState(() {
                        if (value != null) _treatment = value;
                      })),
              if (!_zeroTax)
                TextFormField(
                    controller: _rate,
                    decoration:
                        const InputDecoration(labelText: 'Total GST rate (%)'),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setState(() {}),
                    validator: (value) =>
                        RegExp(r'^\d{1,3}(\.\d{1,2})?$').hasMatch(value ?? '') &&
                                double.parse(value!) <= 100
                            ? null
                            : 'Enter a rate from 0 to 100'),
              _select(
                  'GST registration scope',
                  _registration ?? 0,
                  {
                    0: 'Company default',
                    for (final row in _rows(widget.catalog['registrations']))
                      row['id'] as int: _registrationLabel(row),
                  },
                  (value) => setState(
                      () => _registration = value == 0 ? null : value)),
              _select(
                  'Invoice mode',
                  _mode,
                  const {'': 'Company default', 'ACCOUNTING': 'Accounting Invoice', 'INVENTORY': 'Item Invoice'},
                  (value) => setState(() {
                        _mode = value ?? '';
                        if (_mode == 'ACCOUNTING') _class = '';
                      })),
              _select(
                  'Sales voucher type (automatic numbering)',
                  _voucher,
                  _names('voucher_types'),
                  (value) => setState(() {
                        _voucher = value;
                        _class = '';
                      })),
              if (_mode != 'ACCOUNTING') _select(
                  'Voucher class',
                  _class,
                  {
                    '': 'No class',
                    for (final row in _classes)
                      row['name'].toString(): row['name'].toString(),
                  },
                  (value) => setState(() => _chooseClass(value ?? ''))),
              _select('Sales ledger', _ledger, _names('sales_ledgers'),
                  (value) => setState(() => _ledger = value)),
              for (final kind in _taxKinds)
                _select(
                    '$kind ledger',
                    _taxIds[kind],
                    _names('tax_ledgers'),
                    (value) => setState(() {
                          if (value != null) _taxIds[kind] = value;
                        })),
              ListTile(
                  title: Text(_start ?? 'Effective from'),
                  onTap: () => _date(true),
                  trailing: _start == null
                      ? null
                      : IconButton(
                          tooltip: 'Clear start date',
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(() => _start = null))),
              ListTile(
                  title: Text(_end ?? 'Effective until'),
                  onTap: () => _date(false),
                  trailing: _end == null
                      ? null
                      : IconButton(
                          tooltip: 'Clear end date',
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(() => _end = null))),
              SwitchListTile(
                  title: const Text('Enabled'),
                  value: _enabled,
                  onChanged: (value) => setState(() => _enabled = value)),
              if (_error case final error?) TallyErrorBox(error),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(onPressed: _save, child: const Text('Save rule')),
        ],
      );
}
