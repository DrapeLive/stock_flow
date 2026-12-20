import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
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
    final connectionId = widget.connectionId;
    final workspace = ApiClient.workspace;
    final revision = ApiClient.commercialReadRevision.value;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => _RuleEditor(
          settings: _settings,
          catalog: catalog,
          rule: rule,
          revision: revision,
          onSave: (data) => repos.tally.saveSalesRule(
            connectionId,
            data,
            ruleId: rule?['id'] as String?,
            workspace: workspace,
          ),
        ),
      ),
    );
    if (mounted &&
        saved == true &&
        revision == ApiClient.commercialReadRevision.value) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Sales rule saved')));
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _settings.value?['catalog'] as Map?;
    if (catalog == null) {
      return _error == null
          ? const LoadingSkeleton(layout: LoadingSkeletonLayout.salesRules, inline: true, count: 2)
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
              const TallySectionTitle('General preferences',
                  icon: Icons.settings_outlined),
              DropdownButtonFormField<int>(
                key: ValueKey(selected),
                initialValue: registrations.any((row) => row['id'] == selected)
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
                        if (id != null) {
                          _save({'registration_id': id}, preferences: true);
                        }
                      },
              ),
              const SizedBox(height: 8),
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
                  icon: Icons.article_outlined,
                  trailing: TextButton.icon(
                    onPressed: _saving ? null : () => _edit(catalog),
                    icon: const Icon(Icons.add),
                    label: const Text('Add rule',
                        semanticsLabel: 'Add sales rule'),
                  )),
              if (rules.isEmpty)
                const Text(
                    'Add a rule for each supply type you invoice. The saved setup remains available until you add a rule.'),
              for (final (index, rule) in rules.indexed) ...[
                if (index > 0) const Divider(height: 1),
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
  const _RuleEditor({
    required this.settings,
    required this.catalog,
    required this.revision,
    required this.onSave,
    this.rule,
  });

  final ValueNotifier<Map<String, dynamic>?> settings;
  final Map catalog;
  final Map? rule;
  final int revision;
  final Future<void> Function(Map<String, dynamic>) onSave;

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
  bool _saving = false;

  Map get _catalog =>
      widget.settings.value?['catalog'] as Map? ?? widget.catalog;
  bool get _current =>
      widget.revision == ApiClient.commercialReadRevision.value &&
      !ApiClient.commercialRefreshPending;

  @override
  void dispose() {
    _name.dispose();
    _rate.dispose();
    super.dispose();
  }

  List<Map> get _classes => _rows(_rows(_catalog['voucher_types'])
      .where((row) => row['id'] == _voucher)
      .firstOrNull?['classes']);

  bool get _zeroTax => const {'EXEMPT', 'NIL', 'NON_GST'}.contains(_treatment);

  List<String> get _taxKinds =>
      _zeroTax || (double.tryParse(_rate.text) ?? 0) <= 0
          ? const []
          : _supply == 'INTRASTATE'
              ? const ['CGST', 'SGST']
              : const ['IGST'];

  void _chooseClass(String value) {
    _class = value;
    final allocation =
        _classes.where((row) => row['name'] == value).firstOrNull;
    if (allocation == null) return;
    final ledger = _rows(_catalog['sales_ledgers'])
        .where((row) => row['name'] == allocation['sales_ledger'])
        .toList();
    if (ledger.length == 1) _ledger = ledger.single['id'] as int;
    for (final kind in _taxKinds) {
      final choices = _rows(_catalog['tax_ledgers'])
          .where((row) =>
              (allocation['tax_ledgers'] as List? ?? const [])
                  .contains(row['name']) &&
              row['name'].toString().toUpperCase().contains(kind))
          .toList();
      if (choices.length == 1) _taxIds[kind] = choices.single['id'] as int;
    }
  }

  Future<void> _save() async {
    if (_saving || !_current) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      if (_error != null) setState(() => _error = null);
      await Scrollable.ensureVisible(invalid.first.context,
          alignment: 0.15, duration: const Duration(milliseconds: 200));
      return;
    }
    final kinds = _taxKinds;
    final rate = _zeroTax ? 0.0 : double.parse(_rate.text);
    final invalidDates =
        _start != null && _end != null && _end!.compareTo(_start!) < 0;
    final unevenRate = kinds.length == 2 && (rate * 100).round().isOdd;
    final sharedLedger =
        kinds.map((kind) => _taxIds[kind]).toSet().length != kinds.length;
    if (invalidDates || unevenRate || sharedLedger) {
      setState(() => _error = invalidDates
          ? 'The end date must be on or after the start date.'
          : sharedLedger
              ? 'Select a different ledger for each GST component.'
              : 'Enter a rate that splits evenly between CGST and SGST.');
      return;
    }
    final each = kinds.isEmpty ? '0' : (rate / kinds.length).toStringAsFixed(2);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave({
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
      if (mounted && _current) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted && _current) {
        setState(() => _error = ApiClient.mapError(error).message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _date(bool start) async {
    final stored = start ? _start : _end;
    final date = await showDatePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
        initialDate: DateTime.tryParse(stored ?? '') ?? DateTime.now());
    if (!mounted || !_current || date == null) return;
    setState(() {
      final day = date.toIso8601String().split('T').first;
      if (start) {
        _start = day;
      } else {
        _end = day;
      }
    });
  }

  Widget _field(String label, Widget input) => Padding(
        key: ValueKey(label),
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 6),
            input,
          ],
        ),
      );

  Widget _select<T>(
    String label,
    T? value,
    Map<T, String> options,
    ValueChanged<T?> changed, {
    String? hint,
    bool required = false,
  }) =>
      _field(
        label,
        DropdownButtonFormField<T>(
          key: ValueKey((label, value, options.containsKey(value))),
          initialValue: options.containsKey(value) ? value : null,
          decoration: const InputDecoration(isDense: true),
          hint: hint == null ? null : Text(hint),
          isExpanded: true,
          items: [
            for (final choice in options.entries)
              DropdownMenuItem<T>(
                value: choice.key,
                child: Text(choice.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _saving || options.isEmpty ? null : changed,
          validator: required
              ? (selection) => options.containsKey(selection)
                  ? null
                  : hint ?? 'Select an available option'
              : (selection) => value != null && !options.containsKey(value)
                  ? 'Select an available option'
                  : null,
        ),
      );

  Map<int, String> _names(String key) => {
        for (final row in _rows(_catalog[key]))
          row['id'] as int: row['name'].toString(),
      };

  Widget _section(String title, IconData icon, List<Widget> children) =>
      TallyCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(icon, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(title,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800)),
              ),
            ]),
            const SizedBox(height: 14),
            ...children,
          ],
        ),
      );

  Widget _supplyOption(String value, String label) {
    final selected = _supply == value;
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: selected ? const Color(0xFFFFEFE0) : null,
          side: BorderSide(
              color: selected ? AppColors.primary : AppColors.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        ),
        onPressed: _saving ? null : () => setState(() => _supply = value),
        child: Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.center,
          children: [
            if (selected)
              const Icon(Icons.check_circle,
                  size: 19, color: AppColors.primary),
            Text(label,
                style: TextStyle(
                    color: AppColors.heading,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
          ],
        ),
      ),
    );
  }

  Widget _dateField(bool start) {
    final stored = start ? _start : _end;
    return _field(
      start ? 'Effective from' : 'Effective until',
      Row(children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: _saving ? null : () => _date(start),
            child: InputDecorator(
              decoration: InputDecoration(
                isDense: true,
                enabled: !_saving,
                suffixIcon: const Icon(Icons.calendar_today_outlined, size: 18),
              ),
              child: Text(stored == null ? 'Select date' : tallyDate(stored)),
            ),
          ),
        ),
        if (stored != null)
          IconButton(
            tooltip: start ? 'Clear start date' : 'Clear end date',
            icon: const Icon(Icons.clear),
            onPressed: _saving
                ? null
                : () => setState(() {
                      if (start) {
                        _start = null;
                      } else {
                        _end = null;
                      }
                    }),
          ),
      ]),
    );
  }

  Widget _gstFields() {
    final treatment = _select(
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
      (value) {
        if (value != null) setState(() => _treatment = value);
      },
    );
    if (_zeroTax) return treatment;
    final rate = _field(
      'Total GST rate (%)',
      TextFormField(
        controller: _rate,
        enabled: !_saving,
        decoration:
            const InputDecoration(hintText: 'Enter rate', isDense: true),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (_) => setState(() {}),
        validator: (value) {
          final text = value ?? '';
          if (!RegExp(r'^\d{1,3}(\.\d{1,2})?$').hasMatch(text)) {
            return 'Enter a rate above 0 and up to 100';
          }
          final rate = double.parse(text);
          return rate > 0 && rate <= 100
              ? null
              : 'Enter a rate above 0 and up to 100';
        },
      ),
    );
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < MediaQuery.textScalerOf(context).scale(270)) {
        return Column(children: [treatment, rate]);
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: treatment),
          const SizedBox(width: 12),
          Expanded(child: rate)
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: ApiClient.commercialReadRevision,
        builder: (context, _, child) => ListenableBuilder(
          listenable: widget.settings,
          builder: (context, _) => _buildPage(context),
        ),
      );

  Widget _buildPage(BuildContext context) {
    final current = _current;
    return PopScope(
      canPop: !_saving,
      child: TallyPage(
        title: widget.rule == null ? 'Add sales rule' : 'Edit sales rule',
        backgroundColor: AppColors.grayBg,
        leading: BackButton(onPressed: () {
          if (!_saving) Navigator.of(context).maybePop();
        }),
        footer: current
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error case final error?) ...[
                    TallyErrorBox(error),
                    const SizedBox(height: 8),
                  ],
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: Text(_saving ? 'Saving…' : 'Save rule'),
                    ),
                  ),
                ],
              )
            : null,
        body: !current
            ? const TallyEmpty(
                'The active workspace changed. Reopen the rule from Invoice Setup.')
            : Form(
                key: _form,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _section('Rule details', Icons.article_outlined, [
                        _field(
                            'Rule name',
                            TextFormField(
                              controller: _name,
                              enabled: !_saving,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                  hintText: 'Enter rule name', isDense: true),
                              validator: (value) {
                                final name = (value ?? '').trim();
                                if (name.isEmpty) return 'Enter a rule name';
                                return name.length > 100
                                    ? 'Use up to 100 characters'
                                    : null;
                              },
                            )),
                        _field(
                            'Supply type',
                            Row(children: [
                              Expanded(
                                  child: _supplyOption(
                                      'INTRASTATE', 'Intrastate')),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: _supplyOption(
                                      'INTERSTATE', 'Interstate')),
                            ])),
                      ]),
                      const SizedBox(height: 12),
                      _section('GST settings', Icons.percent, [
                        _gstFields(),
                        _select(
                          'GST registration scope',
                          _registration ?? 0,
                          {
                            0: 'Company default',
                            for (final row in _rows(_catalog['registrations']))
                              row['id'] as int: _registrationLabel(row),
                          },
                          (value) => setState(
                              () => _registration = value == 0 ? null : value),
                        ),
                        for (final kind in _taxKinds)
                          _select(
                            '$kind ledger',
                            _taxIds[kind],
                            _names('tax_ledgers'),
                            (value) => setState(() {
                              if (value == null) {
                                _taxIds.remove(kind);
                              } else {
                                _taxIds[kind] = value;
                              }
                            }),
                            hint: 'Select $kind ledger',
                            required: true,
                          ),
                      ]),
                      const SizedBox(height: 12),
                      _section('Tally configuration', Icons.tune, [
                        _select(
                          'Invoice mode',
                          _mode,
                          const {
                            '': 'Company default',
                            'ACCOUNTING': 'Accounting Invoice',
                            'INVENTORY': 'Item Invoice'
                          },
                          (value) => setState(() {
                            _mode = value ?? '';
                            if (_mode == 'ACCOUNTING') _class = '';
                          }),
                        ),
                        _select(
                          'Sales voucher type',
                          _voucher,
                          _names('voucher_types'),
                          (value) => setState(() {
                            _voucher = value;
                            _class = '';
                          }),
                          hint: 'Select an automatic voucher type',
                          required: true,
                        ),
                        if (_mode != 'ACCOUNTING')
                          _select(
                            'Voucher class',
                            _class,
                            {
                              '': 'No class',
                              for (final row in _classes)
                                row['name'].toString(): row['name'].toString(),
                            },
                            (value) =>
                                setState(() => _chooseClass(value ?? '')),
                          ),
                        _select(
                          'Sales ledger',
                          _ledger,
                          _names('sales_ledgers'),
                          (value) => setState(() => _ledger = value),
                          hint: 'Select sales ledger',
                          required: true,
                        ),
                        _dateField(true),
                        _dateField(false),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Enabled'),
                          value: _enabled,
                          onChanged: _saving
                              ? null
                              : (value) => setState(() => _enabled = value),
                        ),
                      ]),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
