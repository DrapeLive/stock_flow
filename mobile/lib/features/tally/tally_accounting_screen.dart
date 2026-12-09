import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import 'tally_ui.dart';

class TallyAccountingScreen extends StatefulWidget {
  const TallyAccountingScreen({super.key});

  @override
  State<TallyAccountingScreen> createState() => _TallyAccountingScreenState();
}

class _TaxRow {
  _TaxRow({this.ledgerId, String rate = '0', this.kind = ''}) {
    this.rate.text = rate;
  }

  String kind;
  int? ledgerId;
  final rate = TextEditingController();

  void dispose() {
    rate.dispose();
  }
}

bool _customerLedger(Map ledger) =>
    ledger['is_customer'] == true || ledger['party_type'] == 'CUSTOMER';

bool _eligibleSalesLedger(Map ledger) {
  final group =
      '${ledger['group_path'] ?? ''} ${ledger['parent_group_name'] ?? ''}'
          .toUpperCase();
  return !_customerLedger(ledger) &&
      (group.contains('SALES') || group.contains('INCOME'));
}

bool _taxLedger(Map ledger) {
  final group =
      '${ledger['group_path'] ?? ''} ${ledger['parent_group_name'] ?? ''}'
          .toUpperCase();
  return !_customerLedger(ledger) &&
      (group.contains('DUTIES & TAXES') || group.contains('DUTIES AND TAXES'));
}

class _TallyAccountingScreenState extends State<TallyAccountingScreen> {
  final _voucherType = TextEditingController();
  final _salesLedger = TextEditingController();
  final _unit = TextEditingController();
  final _supplierState = TextEditingController();
  final _supplierStateCode = TextEditingController();
  final _supplierGstin = TextEditingController();
  final _taxRows = <_TaxRow>[];
  List<dynamic> _connections = [];
  List<dynamic> _voucherTypes = [];
  List<dynamic> _stockMasters = [];
  List<Map> _catalogStock = [];
  List<dynamic> _units = [];
  List<dynamic> _registrations = [];
  int? _invoiceStockMasterId;
  String? _invoiceStockCatalogId;
  int? _voucherTypeId;
  int? _salesLedgerId;
  int? _unitId;
  String _invoiceRepresentation = '';
  List<dynamic> _ledgers = [];
  List<dynamic> _states = [];
  Map<String, dynamic> _overview = {};
  Map<String, dynamic>? _readiness;
  bool _readinessLoading = false;
  String? _readinessError;
  int _readinessRequest = 0;
  int? _connectionId;
  bool _loading = true;
  bool _saving = false;
  bool _autoConfiguring = false;
  bool _optionalSales = false;
  bool _canConfigureOptional = false;
  bool _installedOptional = false;
  bool _installedGstSetup = false;
  bool _hostedDraftEnabled = false;
  bool _automaticApproval = false;
  bool _automaticPreparation = false;
  bool _tallyStockDeductionAllowed = false;
  bool _formatDraft = false;
  String? _error;

  List<Map> get _itemInvoiceSetups =>
      (_readiness?['verified_item_invoice_setups'] as List? ?? const [])
          .whereType<Map>()
          .toList();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _voucherType.dispose();
    _salesLedger.dispose();
    _unit.dispose();
    _supplierState.dispose();
    _supplierStateCode.dispose();
    _supplierGstin.dispose();
    for (final row in _taxRows) {
      row.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final overview = await repos.tally.overview();
      final connections = overview['connections'] as List<dynamic>? ??
          await repos.tally.connections();
      final selected = _connectionId ??
          (connections.isNotEmpty ? connections.first['id'] as int : null);
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _connections = connections;
        _connectionId = selected;
        _loading = false;
      });
      _apply(selected);
      await _loadLookups(selected);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiClient.mapError(e).message;
        _loading = false;
      });
    }
  }

  Future<void> _loadLookups(int? connectionId) async {
    if (connectionId == null) return;
    try {
      final results = await Future.wait([
        repos.tally.voucherTypes(connectionId: connectionId),
        repos.tally.ledgers(
          connectionId: connectionId,
          purpose: 'invoice_setup',
          pageSize: 500,
        ),
        repos.tally.indianStates(),
        repos.tally.stockMasters(connectionId: connectionId, pageSize: 500),
        repos.tally.units(connectionId: connectionId),
        repos.tally.gstRegistrations(connectionId: connectionId),
      ]);
      if (!mounted || _connectionId != connectionId) return;
      final stockMasters =
          (results[3] as Map)['results'] as List<dynamic>? ?? const [];
      final catalog = _hostedDraftEnabled && stockMasters.isEmpty
          ? await repos.tally.stockMasters(
              connectionId: connectionId, pageSize: 500, catalog: true)
          : null;
      if (!mounted || _connectionId != connectionId) return;
      setState(() {
        _stockMasters = stockMasters;
        _catalogStock = (catalog?['results'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .where((row) =>
                row['catalog_only'] == true && row['external_id'] is String)
            .toList();
        _voucherTypes =
            (results[0] as Map)['results'] as List<dynamic>? ?? const [];
        _ledgers = (results[1] as Map)['results'] as List<dynamic>? ?? const [];
        _states = results[2] as List<dynamic>;
        _units = (results[4] as Map)['results'] as List<dynamic>? ?? const [];
        _registrations =
            (results[5] as Map)['results'] as List<dynamic>? ?? const [];
      });
    } catch (e) {
      if (!mounted || _connectionId != connectionId) return;
      setState(() {
        _error = ApiClient.mapError(e).message;
      });
    }
  }

  Future<void> _loadReadiness(int? connectionId, {bool preview = false}) async {
    if (connectionId == null) return;
    final request = ++_readinessRequest;
    bool current() =>
        mounted &&
        _connectionId == connectionId &&
        request == _readinessRequest;
    setState(() {
      _readinessLoading = true;
      _readinessError = null;
    });
    try {
      final readiness = await repos.tally.accountingReadiness(
        connectionId,
        preview: preview,
      );
      if (current()) setState(() => _readiness = readiness);
    } catch (e) {
      if (current())
        setState(() {
          _readiness = null;
          _readinessError = ApiClient.mapError(e).message;
        });
    } finally {
      if (current()) setState(() => _readinessLoading = false);
    }
  }

  void _apply(int? id) {
    _readiness = null;
    _readinessError = null;
    _formatDraft = false;
    Map? connection;
    for (final raw in _connections) {
      if (raw is Map && raw['id'] == id) {
        connection = raw;
        break;
      }
    }
    final config = connection?['accounting_config'];
    final map = config is Map ? config : const {};
    _installedOptional = connection?['installed_optional_preparation'] == true;
    _installedGstSetup = connection?['installed_gst_item_setup'] == true;
    _hostedDraftEnabled = connection?['hosted_invoice_draft_enabled'] == true;
    _canConfigureOptional = _installedOptional ||
        (connection?['is_test_company'] == true &&
            connection?['dataset_id'] is int);
    _optionalSales = map['optional_voucher_enabled'] == true;
    _automaticApproval = map['invoice_approval_policy'] == 'AUTO';
    _automaticPreparation = connection?['auto_invoice_sync_enabled'] == true;
    _voucherType.text = (map['voucher_type'] ?? '').toString();
    _salesLedger.text = (map['sales_ledger'] ?? '').toString();
    _unit.text = (map['unit'] ?? '').toString();
    _supplierState.text = (map['supplier_state'] ?? '').toString();
    _supplierStateCode.text = (map['supplier_state_code'] ?? '').toString();
    _supplierGstin.text = (map['supplier_gstin'] ?? '').toString();
    _invoiceRepresentation =
        (map['invoice_representation'] ?? map['voucher_mode'] ?? '').toString();
    _tallyStockDeductionAllowed = map['tally_stock_deduction_allowed'] == true;
    _invoiceStockMasterId = map['invoice_stock_master_id'] as int?;
    _invoiceStockCatalogId = map['invoice_stock_catalog_id'] as String?;
    _stockMasters = [];
    _catalogStock = [];
    _voucherTypeId = map['voucher_type_id'] as int?;
    _salesLedgerId = map['sales_ledger_id'] as int?;
    _unitId = map['unit_id'] as int?;
    for (final row in _taxRows) {
      row.dispose();
    }
    _taxRows.clear();
    for (final raw in (map['tax_ledgers'] as List<dynamic>? ?? [])) {
      final tax = raw is Map ? raw : const {};
      _taxRows.add(
        _TaxRow(
          ledgerId: tax['ledger_id'] as int?,
          kind: (tax['kind'] ?? '').toString(),
          rate: (tax['rate'] ?? '0').toString(),
        ),
      );
    }
    if (mounted) {
      setState(() {});
    }
    _loadReadiness(id, preview: true);
  }

  void _selectInvoiceFormat(String? format) {
    if (format == null || format == _invoiceRepresentation) return;
    final setups = _itemInvoiceSetups;
    setState(() {
      _invoiceRepresentation = format;
      _formatDraft = true;
      if (format == 'INVENTORY' && setups.isNotEmpty) {
        _applyItemInvoiceSetup(setups.firstWhere(
          (row) =>
              row['voucher_type_id'] == _voucherTypeId &&
              row['sales_ledger_id'] == _salesLedgerId &&
              row['invoice_stock_catalog_id'] == _invoiceStockCatalogId,
          orElse: () => setups.first,
        ));
      }
    });
  }

  void _applyItemInvoiceSetup(Map setup) {
    _formatDraft = true;
    _optionalSales = true;
    _voucherTypeId = setup['voucher_type_id'] as int;
    _voucherType.text = setup['voucher_type'] as String;
    _salesLedgerId = setup['sales_ledger_id'] as int;
    _salesLedger.text = setup['sales_ledger'] as String;
    _invoiceStockMasterId = null;
    _invoiceStockCatalogId = setup['invoice_stock_catalog_id'] as String;
    _unit.text = setup['unit'] as String;
    final units =
        _units.whereType<Map>().where((row) => row['name'] == _unit.text);
    _unitId = units.length == 1 ? units.single['id'] as int : null;
    for (final row in _taxRows) {
      row.dispose();
    }
    _taxRows
      ..clear()
      ..addAll((setup['tax_ledgers'] as List).whereType<Map>().map((row) =>
          _TaxRow(
              ledgerId: row['ledger_id'] as int,
              kind: row['kind'] as String,
              rate: row['rate'].toString())));
  }

  Future<void> _autoConfigure() async {
    final id = _connectionId;
    if (id == null) return;
    setState(() => _autoConfiguring = true);
    try {
      final res = await repos.tally.autoConfigureAccounting(id);
      if (!mounted) return;
      final issues = res['issues'] as List<dynamic>? ?? [];
      final errors = issues.where((i) => i['severity'] == 'error').length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            errors > 0
                ? 'Auto-configuration finished with $errors errors.'
                : 'Auto-configuration successful.',
          ),
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    } finally {
      if (mounted) setState(() => _autoConfiguring = false);
    }
  }

  Future<void> _save() async {
    final id = _connectionId;
    if (id == null || (_installedOptional && !_hostedDraftEnabled)) return;
    final taxLedgers = <Map<String, dynamic>>[];
    for (final row in _taxRows) {
      final ledgerId = row.ledgerId;
      if (ledgerId == null) continue;
      if (row.kind.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Choose the GST type for each tax ledger.')),
        );
        return;
      }
      final rate = double.tryParse(row.rate.text.trim());
      if (rate == null || !rate.isFinite || rate <= 0 || rate > 100) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text('Enter a tax rate greater than 0 and at most 100.')),
        );
        return;
      }
      taxLedgers.add({'ledger_id': ledgerId, 'rate': rate, 'kind': row.kind});
    }
    Map? selected(List<dynamic> values, int? id) {
      for (final value in values.whereType<Map>()) {
        if (value['id'] == id) return value;
      }
      return null;
    }

    final selectedVoucher = selected(_voucherTypes, _voucherTypeId);
    final selectedSales = selected(_ledgers, _salesLedgerId);
    final selectedUnit = selected(_units, _unitId);
    if ((_voucherTypeId != null && selectedVoucher == null) ||
        (_salesLedgerId != null && selectedSales == null) ||
        (_unitId != null && selectedUnit == null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'One or more selected imported masters are no longer available. Refresh and select them again.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final res = await repos.tally.updateAccountingConfig(id, {
        'invoice_representation': _invoiceRepresentation,
        'voucher_mode': _invoiceRepresentation,
        if (_voucherTypeId != null) 'voucher_type_id': _voucherTypeId,
        'voucher_type': selectedVoucher?['name']?.toString() ?? '',
        if (_salesLedgerId != null) 'sales_ledger_id': _salesLedgerId,
        'sales_ledger': selectedSales?['name']?.toString() ?? '',
        if (_unitId != null) 'unit_id': _unitId,
        'unit': selectedUnit?['name']?.toString() ?? _unit.text.trim(),
        'party_ledger_required': true,
        if (_invoiceStockMasterId != null)
          'invoice_stock_master_id': _invoiceStockMasterId,
        if (_hostedDraftEnabled)
          'invoice_stock_catalog_id': _invoiceStockCatalogId,
        'supplier_state': _supplierState.text.trim(),
        'supplier_state_code': _supplierStateCode.text.trim().isEmpty
            ? ''
            : _supplierStateCode.text.trim().padLeft(2, '0'),
        'supplier_gstin': _supplierGstin.text.trim().toUpperCase(),
        if (_canConfigureOptional) ...{
          'optional_voucher_enabled': _optionalSales,
          if (_installedGstSetup)
            'invoice_tax_mode': _invoiceRepresentation == 'INVENTORY'
                ? 'NORMAL_GST'
                : 'NO_GST_TEST',
          if (!_installedOptional) ...{
            if (_optionalSales) 'optional_voucher_type_id': _voucherTypeId,
            'sync_intent': 'OPTIONAL',
            'invoice_approval_policy':
                _optionalSales && _automaticApproval ? 'AUTO' : 'MANUAL',
            'auto_invoice_sync_enabled':
                _optionalSales && _automaticPreparation,
          },
        },
        if (!_installedOptional || _installedGstSetup)
          'tally_stock_deduction_allowed':
              (!_installedOptional || _invoiceRepresentation == 'INVENTORY') &&
                  _tallyStockDeductionAllowed,
        'tax_ledgers': taxLedgers,
      });
      if (!mounted) return;
      final blocking = (res['blocking'] as List<dynamic>? ?? const []);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(blocking.isEmpty
              ? 'Invoice setup saved.'
              : 'Invoice setup saved. Review the remaining checks.'),
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testConnection() async {
    final id = _connectionId;
    if (id == null) return;
    try {
      final auth = await repos.tally.testCompanyAuthorization(id);
      if (!mounted) return;
      final authorized = auth['test_import_enabled'] == true;
      final reasons = <String>[
        if (auth['is_test_company'] != true) 'not marked as test company',
        if (auth['verified_identity_matches'] != true)
          'company identity not verified',
        if (!authorized &&
            auth['is_test_company'] == true &&
            auth['verified_identity_matches'] == true)
          'backend write gate is off or connector not allowlisted',
      ];
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(authorized
              ? 'Test authorization OK: controlled test import is allowed.'
              : 'Writes blocked: ${reasons.join('; ')}'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    }
  }

  Widget _issueTile(BuildContext context, dynamic issue) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            issue['severity'] == 'error'
                ? Icons.error_outline
                : Icons.warning_amber,
            color: issue['severity'] == 'error' ? Colors.red : Colors.orange,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  issue['message']?.toString() ?? '',
                  style: const TextStyle(fontSize: 13),
                ),
                if (issue['action'] != null)
                  Text(
                    issue['action'].toString(),
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _setupChecks(BuildContext context) {
    final error = _readinessError;
    if (_readinessLoading) return const LinearProgressIndicator();
    if (error != null) return TallyErrorBox(error);
    final result = _readiness;
    if (result == null)
      return const Text('Select a Tally company to check setup.');
    if (_formatDraft) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Save to check the new invoice setup.'),
          TextButton(
              onPressed: _load, child: const Text('Discard setup changes')),
        ],
      );
    }
    final optionalSetup = result['optional_sales_setup'] as Map?;
    final item = optionalSetup?['stock_item'] as Map?;
    final manualSend = optionalSetup?['manual_send_configured'] == true;
    final testReference = optionalSetup?['test_reference'] as Map?;
    final referenceDate =
        DateTime.tryParse(testReference?['date']?.toString() ?? '');
    final usesCreationDate =
        optionalSetup?['uses_invoice_creation_date'] == true;
    final date = DateTime.tryParse(item?['voucher_date']?.toString() ?? '');
    final groups = <String, List<Map>>{};
    var blockers = 0;
    for (final issue
        in (result['issues'] as List? ?? const []).whereType<Map>()) {
      final code = issue['code']?.toString() ?? '';
      final label = code.startsWith('sales_ledger')
          ? 'Sales ledger'
          : code.startsWith('supplier_') ||
                  code.startsWith('gst') ||
                  code.startsWith('tax_')
              ? 'GST and tax ledgers'
              : code.contains('stock') || code.contains('unit')
                  ? 'Stock items and units'
                  : code.startsWith('voucher_') ||
                          code.startsWith('invoice_') ||
                          code.startsWith('optional_')
                      ? 'Voucher type and invoice format'
                      : 'Company and policies';
      groups.putIfAbsent(label, () => []).add(issue);
      if (_blocksInvoice(issue)) blockers++;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
            testReference != null
                ? 'Saved setup matches a verified test invoice.'
                : blockers > 0
                    ? '${blockers == 1 ? 'One check needs' : '$blockers checks need'} attention before invoice sync.'
                    : result['ready'] == true
                        ? manualSend
                            ? 'Saved setup is ready for manual Optional invoices.'
                            : 'Accounting setup checks passed.'
                        : 'Setup verification is pending.',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        if (testReference != null && referenceDate != null)
          Text('Class ${testReference['voucher_class']} on '
              '${DateFormat('d MMMM y').format(referenceDate)}'),
        if (manualSend && result['ready'] == true) ...[
          const SizedBox(height: 8),
          if (usesCreationDate || date != null)
            Text(
              '${optionalSetup?['invoice_tax_mode'] == 'NO_GST_TEST' ? 'No-GST test' : 'GST test'}'
              ' · ${usesCreationDate ? 'Uses the invoice creation date' : DateFormat('d MMMM y').format(date!)}',
            ),
          const Text(
            'Approve the invoice, then select Send Optional Invoice to Tally.',
          ),
        ],
        for (final group in groups.entries)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(group.key),
            subtitle: Text(group.value.any(_blocksInvoice)
                ? 'Needs attention'
                : 'For review'),
            children: [
              for (final issue in group.value) _issueTile(context, issue)
            ],
          ),
      ],
    );
  }

  bool _blocksInvoice(Map issue) =>
      issue['invoice_blocking'] == true ||
      (issue['invoice_blocking'] == null && issue['severity'] == 'error');

  @override
  Widget build(BuildContext context) {
    final outbound = tallyBool(_overview['outbound_writes_enabled']);
    final savedSetup = _readiness?['optional_sales_setup'] as Map?;
    final verifiedItem = savedSetup?['stock_item'] as Map?;
    final itemMatchesSavedSetup = verifiedItem != null &&
        verifiedItem['external_id'] == _invoiceStockCatalogId &&
        savedSetup?['invoice_representation'] == _invoiceRepresentation;
    final selectedVoucher =
        _voucherTypes.where((v) => v['id'] == _voucherTypeId);
    final verifiedItemVoucher = _invoiceRepresentation == 'INVENTORY' &&
        _itemInvoiceSetups
            .any((setup) => setup['voucher_type_id'] == _voucherTypeId);
    final numbering = selectedVoucher.isEmpty
        ? ''
        : (selectedVoucher.first['numbering_method']?.toString() ?? '').trim();
    final numberingCanBeConfirmed = {
      '',
      'default',
      'none',
      'not found',
      'not applicable'
    }.contains(numbering.toLowerCase());
    return TallyPage(
      title: 'Accounting Controls',
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () => context.canPop()
            ? context.pop()
            : context.go('/admin/profile/tally'),
      ),
      actions: [
        IconButton(
          tooltip: 'Configure invoice rules',
          onPressed: _connectionId == null
              ? null
              : () => context
                  .push('/admin/profile/tally/rules?connection=$_connectionId'),
          icon: const Icon(Icons.rule),
        ),
        TextButton(
          onPressed: _loading || _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null) TallyErrorBox(_error!),
                TallyConnectionDropdown(
                  connections: _connections,
                  value: _connectionId,
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _connectionId = value);
                    _apply(value);
                    _loadLookups(value);
                  },
                ),
                if (_connectionId != null) ...[
                  const SizedBox(height: 8),
                  Builder(
                    builder: (context) {
                      Map? conn;
                      for (final c in _connections) {
                        if (c['id'] == _connectionId) {
                          conn = c;
                          break;
                        }
                      }
                      final liveReady = _readiness?['ready'];
                      final setup = _readiness?['optional_sales_setup'] as Map?;
                      final state = setup?['test_reference'] is Map
                          ? 'DRAFT'
                          : _installedOptional && liveReady is bool
                              ? (liveReady ? 'VERIFIED' : 'NEEDS_REVIEW')
                              : (conn?['accounting_config_state']?.toString() ??
                                  '');
                      if (state.isEmpty) return const SizedBox.shrink();
                      return Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text('Saved setup ',
                              style: TextStyle(fontSize: 12)),
                          TallyStatusPill(state),
                        ],
                      );
                    },
                  ),
                ],
                const SizedBox(height: 12),
                if (_installedOptional && !_hostedDraftEnabled)
                  const TallyCard(
                    child: Text(
                        'Invoice setup editing is on hold for this test company.'),
                  ),
                if (!_installedOptional)
                  TallyCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const TallySectionTitle('Outbound writes'),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                outbound
                                    ? 'Tally writes are enabled.'
                                    : 'Tally writes are disabled by the backend. Configuration can be saved, but invoices cannot be written.',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TallyStatusPill(
                          outbound ? 'ENABLED' : 'DISABLED',
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: _loading || _connectionId == null
                                ? null
                                : _testConnection,
                            icon: const Icon(Icons.wifi_tethering, size: 18),
                            label: const Text('Check test authorization'),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                TallyCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TallySectionTitle(
                        'Invoice setup checks',
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            if (!_installedOptional)
                              TextButton.icon(
                                onPressed: _autoConfiguring || _loading
                                    ? null
                                    : _autoConfigure,
                                icon: _autoConfiguring
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    : const Icon(Icons.auto_fix_high, size: 18),
                                label: const Text('Auto-configure'),
                              ),
                            TextButton.icon(
                              onPressed: _readinessLoading
                                  ? null
                                  : () => _loadReadiness(_connectionId,
                                      preview: true),
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Refresh'),
                            ),
                          ],
                        ),
                      ),
                      _setupChecks(context),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TallyCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const TallySectionTitle('Voucher settings'),
                      if (_canConfigureOptional) ...[
                        SwitchListTile(
                          title: Text(_installedOptional
                              ? 'Use Optional invoices'
                              : 'Prepare Optional Sales'),
                          value: _optionalSales,
                          onChanged: (value) =>
                              setState(() => _optionalSales = value),
                        ),
                        if (_optionalSales && !_installedOptional) ...[
                          SwitchListTile(
                            title: const Text('Approve invoices automatically'),
                            value: _automaticApproval,
                            onChanged: (value) =>
                                setState(() => _automaticApproval = value),
                          ),
                          SwitchListTile(
                            title: const Text(
                                'Prepare approved invoices automatically'),
                            value: _automaticPreparation,
                            onChanged: (value) =>
                                setState(() => _automaticPreparation = value),
                          ),
                        ],
                      ],
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        key: ValueKey((
                          'representation',
                          _connectionId,
                          _invoiceRepresentation
                        )),
                        value: {'ACCOUNTING', 'INVENTORY'}
                                .contains(_invoiceRepresentation)
                            ? _invoiceRepresentation
                            : null,
                        decoration:
                            const InputDecoration(labelText: 'Invoice format'),
                        items: const [
                          DropdownMenuItem(
                              value: 'ACCOUNTING',
                              child: Text('Accounting Invoice')),
                          DropdownMenuItem(
                              value: 'INVENTORY', child: Text('Item Invoice')),
                        ],
                        onChanged: _selectInvoiceFormat,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _invoiceRepresentation == 'INVENTORY'
                            ? 'Tally shows the configured stock item, quantities and rates. Posting can reduce Tally stock.'
                            : 'Tally shows ledger entries only. Choose Item Invoice to show the item name, quantities and rates.',
                      ),
                      if (_invoiceRepresentation == 'INVENTORY' &&
                          _itemInvoiceSetups.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        const Text('Verified GST setups'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final setup in _itemInvoiceSetups)
                              ActionChip(
                                label: Text(
                                    '${setup['voucher_type']} · ${setup['voucher_class']}'),
                                onPressed: () => setState(
                                    () => _applyItemInvoiceSetup(setup)),
                              ),
                          ],
                        ),
                      ],
                      if (_invoiceRepresentation == 'INVENTORY' &&
                          (!_installedOptional || _installedGstSetup)) ...[
                        const SizedBox(height: 10),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _tallyStockDeductionAllowed,
                          onChanged: (value) => setState(() =>
                              _tallyStockDeductionAllowed = value ?? false),
                          title: Text(_installedGstSetup
                              ? 'Allow Optional GST stock-effect testing'
                              : 'Allow Tally stock deduction'),
                          subtitle: Text(_installedGstSetup
                              ? 'A test may change stock. The connector compares closing stock before and after each send.'
                              : 'A posted inventory invoice can reduce Tally stock below zero.'),
                          controlAffinity: ListTileControlAffinity.leading,
                        ),
                      ],
                      const SizedBox(height: 10),
                      if (_catalogStock.isNotEmpty) ...[
                        DropdownMenu<String>(
                          key: ValueKey((
                            'catalog-stock',
                            _connectionId,
                            _invoiceStockCatalogId
                          )),
                          expandedInsets: EdgeInsets.zero,
                          enableFilter: true,
                          requestFocusOnTap: true,
                          label: const Text('Invoice stock item (from Tally)'),
                          initialSelection: _catalogStock.any((row) =>
                                  row['external_id'] == _invoiceStockCatalogId)
                              ? _invoiceStockCatalogId
                              : null,
                          dropdownMenuEntries: _catalogStock.map((row) {
                            final unit = (row['unit'] ?? '').toString();
                            return DropdownMenuEntry(
                              value: row['external_id'] as String,
                              label: unit.isEmpty
                                  ? '${row['name']}'
                                  : '${row['name']} · $unit',
                            );
                          }).toList(),
                          onSelected: (value) => setState(() {
                            _invoiceStockCatalogId = value;
                            _invoiceStockMasterId = null;
                          }),
                        ),
                        const SizedBox(height: 8),
                        if (itemMatchesSavedSetup)
                          Text(
                              'Verified in saved setup · ${verifiedItem['unit']}')
                        else
                          const Text(
                            'Save to check whether this item is verified for the selected invoice format.',
                          ),
                        if (_invoiceStockCatalogId != null)
                          TextButton(
                            onPressed: () =>
                                setState(() => _invoiceStockCatalogId = null),
                            child: const Text('Clear stock item'),
                          ),
                      ] else
                        DropdownButtonFormField<int>(
                          isExpanded: true,
                          value: _stockMasters
                                  .any((m) => m['id'] == _invoiceStockMasterId)
                              ? _invoiceStockMasterId
                              : null,
                          decoration: const InputDecoration(
                              labelText: 'Invoice stock item (from Tally)'),
                          items: _stockMasters
                              .map((m) => DropdownMenuItem<int>(
                                    value: m['id'] as int,
                                    child: Text(
                                        [m['name'], m['hsn'], m['unit']]
                                            .whereType<String>()
                                            .where((value) => value.isNotEmpty)
                                            .join(' · '),
                                        overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: _stockMasters.isEmpty
                              ? null
                              : (value) {
                                  if (value == null) return;
                                  final master = _stockMasters
                                      .firstWhere((m) => m['id'] == value);
                                  setState(() {
                                    _invoiceStockMasterId = value;
                                    _invoiceStockCatalogId = null;
                                    _unit.text =
                                        (master['unit'] ?? '').toString();
                                    final unit = _units
                                        .whereType<Map>()
                                        .where((u) =>
                                            (u['name']?.toString() ?? '') ==
                                            _unit.text)
                                        .toList();
                                    _unitId = unit.length == 1
                                        ? unit.single['id'] as int
                                        : null;
                                  });
                                },
                        ),
                      if (_invoiceStockMasterId != null &&
                          !_stockMasters
                              .any((m) => m['id'] == _invoiceStockMasterId))
                        Text(
                            'Saved stock master ID $_invoiceStockMasterId is not present in this connection\'s imported masters.'),
                      if (_invoiceStockCatalogId != null &&
                          !_catalogStock.any((row) =>
                              row['external_id'] == _invoiceStockCatalogId))
                        const Text(
                            'The saved draft item is unavailable in the current catalog.'),
                      const SizedBox(height: 10),
                      if (_voucherTypes.isNotEmpty)
                        DropdownButtonFormField<int>(
                          key: ValueKey(
                              ('voucher', _connectionId, _voucherTypeId)),
                          isExpanded: true,
                          value: _voucherTypes
                                  .any((vt) => vt['id'] == _voucherTypeId)
                              ? _voucherTypeId
                              : null,
                          decoration: const InputDecoration(
                            labelText:
                                'Voucher type (from imported Tally masters)',
                          ),
                          items: _voucherTypes
                              .map(
                                (vt) => DropdownMenuItem<int>(
                                  value: vt['id'] as int,
                                  child: Text(
                                      '${vt['name']} · numbering ${vt['numbering_method'] ?? 'unknown'}',
                                      overflow: TextOverflow.ellipsis),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val != null) {
                              final selected = _voucherTypes
                                  .firstWhere((vt) => vt['id'] == val);
                              setState(() {
                                _voucherTypeId = val;
                                _voucherType.text =
                                    selected['name']?.toString() ?? '';
                              });
                            }
                          },
                        )
                      else
                        const Text(
                          'No imported voucher types. Sync Tally masters before configuring invoice writes.',
                        ),
                      if (_voucherType.text.isNotEmpty &&
                          !_voucherTypes
                              .any((vt) => vt['name'] == _voucherType.text))
                        Text(
                            'Saved voucher type "${_voucherType.text}" is not in the imported voucher types.'),
                      if (selectedVoucher.isNotEmpty && numberingCanBeConfirmed)
                        Text(
                            'XML reports ${numbering.isEmpty ? 'no method' : numbering}. Confirm Automatic and Renumber Vouchers in the current TallyPrime settings.'),
                      if (selectedVoucher.isNotEmpty &&
                          numbering.toLowerCase() == 'automatic')
                        const Text('Tally reports automatic numbering.'),
                      if (verifiedItemVoucher)
                        const Text(
                            'Verified for Item Invoice in this company.'),
                      const SizedBox(height: 10),
                      if (_ledgers.isNotEmpty)
                        DropdownButtonFormField<int>(
                          isExpanded: true,
                          key: ValueKey(
                              ('sales', _connectionId, _salesLedgerId)),
                          value: _ledgers.whereType<Map>().any((l) =>
                                  l['id'] == _salesLedgerId &&
                                  _eligibleSalesLedger(l))
                              ? _salesLedgerId
                              : null,
                          decoration: InputDecoration(
                            labelText:
                                'Sales ledger (from imported Tally ledgers)',
                            helperText: _installedOptional
                                ? 'Optional default. Choose the customer’s ledger at dispatch.'
                                : null,
                            helperMaxLines: 2,
                          ),
                          items: _ledgers
                              .whereType<Map>()
                              .where(_eligibleSalesLedger)
                              .map(
                                (l) => DropdownMenuItem<int>(
                                  value: l['id'] as int,
                                  child: Text(l['name']?.toString() ?? ''),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val != null) {
                              final selected =
                                  _ledgers.firstWhere((l) => l['id'] == val);
                              setState(() {
                                _salesLedgerId = val;
                                _salesLedger.text =
                                    selected['name']?.toString() ?? '';
                              });
                            }
                          },
                        )
                      else
                        const Text(
                          'No imported ledgers. Sync Tally masters before configuring sales accounts.',
                        ),
                      if (_salesLedger.text.isNotEmpty &&
                          !_ledgers.whereType<Map>().any((l) =>
                              l['name'] == _salesLedger.text &&
                              _eligibleSalesLedger(l)))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Saved sales ledger "${_salesLedger.text}" is not eligible. Select a non-customer Sales Accounts or Income ledger.',
                            style: const TextStyle(color: Colors.red),
                          ),
                        ),
                      if (_ledgers.whereType<Map>().any(_customerLedger))
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'Customer ledgers (not eligible as sales ledgers): ${_ledgers.whereType<Map>().where(_customerLedger).map((l) => l['name']).join(', ')}',
                            style: const TextStyle(
                                fontSize: 12, color: AppColors.textMuted),
                          ),
                        ),
                      const SizedBox(height: 10),
                      if (_states.isNotEmpty)
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          key: ValueKey((
                            'state',
                            _connectionId,
                            _supplierStateCode.text
                          )),
                          value: _states.any(
                                  (s) => s['code'] == _supplierStateCode.text)
                              ? _supplierStateCode.text
                              : null,
                          decoration: const InputDecoration(
                            labelText: 'Supplier GST state',
                          ),
                          items: _states
                              .map(
                                (s) => DropdownMenuItem<String>(
                                  value: s['code']?.toString() ?? '',
                                  child: Text('${s['code']} - ${s['name']}'),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val != null) {
                              final st = _states.firstWhere(
                                (s) => s['code'] == val,
                                orElse: () => {'name': '', 'code': val},
                              );
                              setState(() {
                                _supplierStateCode.text = val;
                                _supplierState.text =
                                    st['name']?.toString() ?? '';
                              });
                            }
                          },
                        )
                      else ...[
                        TextField(
                          controller: _supplierState,
                          decoration: const InputDecoration(
                            labelText: 'Supplier state',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _supplierStateCode,
                          keyboardType: TextInputType.number,
                          maxLength: 2,
                          decoration: const InputDecoration(
                            labelText: 'Supplier GST state code',
                          ),
                        ),
                      ],
                      if (_states.isNotEmpty &&
                          _supplierStateCode.text.isNotEmpty &&
                          !_states
                              .any((s) => s['code'] == _supplierStateCode.text))
                        Text(
                            'Saved supplier GST state code "${_supplierStateCode.text}" is not recognized.'),
                      const SizedBox(height: 10),
                      if (_registrations.isNotEmpty)
                        _RegistrationSection(registrations: _registrations)
                      else if (_supplierGstin.text.isNotEmpty)
                        const Text(
                            'The supplier registration is set in this draft.')
                      else
                        const Text(
                          'No GST registration was imported from Tally.',
                          style: TextStyle(fontStyle: FontStyle.italic),
                        ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _supplierGstin,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                            labelText:
                                'Supplier GSTIN (verified from test company)'),
                      ),
                      const SizedBox(height: 10),
                      if (_units.isNotEmpty)
                        DropdownButtonFormField<int>(
                          isExpanded: true,
                          key: ValueKey(('unit', _connectionId, _unitId)),
                          value: _units.any((u) => u['id'] == _unitId)
                              ? _unitId
                              : null,
                          decoration: const InputDecoration(
                              labelText: 'Default imported unit'),
                          items: _units
                              .map((u) => DropdownMenuItem<int>(
                                    value: u['id'] as int,
                                    child: Text(u['name']?.toString() ?? ''),
                                  ))
                              .toList(),
                          onChanged: (value) {
                            if (value == null) return;
                            final selected =
                                _units.firstWhere((u) => u['id'] == value);
                            setState(() {
                              _unitId = value;
                              _unit.text = selected['name']?.toString() ?? '';
                            });
                          },
                        )
                      else
                        const Text(
                            'No imported units. Sync Tally units before configuring invoice writes.'),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TallyCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TallySectionTitle(
                        'Tax ledgers',
                        trailing: TextButton.icon(
                          onPressed: () =>
                              setState(() => _taxRows.add(_TaxRow())),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add'),
                        ),
                      ),
                      const Text(
                        'The Sales ledger records revenue. Set up GST ledgers separately. StockFlow uses the place of supply to choose the configured local taxes or IGST.',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                      const SizedBox(height: 8),
                      if (_taxRows.isEmpty)
                        const Text(
                          'No tax ledgers configured. Add at least one when invoices carry tax.',
                          style: TextStyle(color: AppColors.textMuted),
                        ),
                      for (final row in _taxRows)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  SizedBox(
                                    width: 100,
                                    child: DropdownButtonFormField<String>(
                                      isExpanded: true,
                                      value: row.kind.isEmpty ? null : row.kind,
                                      decoration: const InputDecoration(
                                          labelText: 'GST type'),
                                      items: const [
                                        'CGST',
                                        'SGST',
                                        'UTGST',
                                        'IGST',
                                        'CESS'
                                      ]
                                          .map((kind) => DropdownMenuItem(
                                              value: kind, child: Text(kind)))
                                          .toList(),
                                      onChanged: (kind) {
                                        if (kind != null) {
                                          setState(() => row.kind = kind);
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _ledgers
                                            .whereType<Map>()
                                            .where(_taxLedger)
                                            .isNotEmpty
                                        ? DropdownButtonFormField<int>(
                                            isExpanded: true,
                                            key: ValueKey((
                                              'tax',
                                              _connectionId,
                                              row.ledgerId
                                            )),
                                            value: _ledgers
                                                    .whereType<Map>()
                                                    .any((l) =>
                                                        l['id'] ==
                                                            row.ledgerId &&
                                                        _taxLedger(l))
                                                ? row.ledgerId
                                                : null,
                                            decoration: InputDecoration(
                                              labelText:
                                                  'GST ledger (Duties & Taxes)',
                                              helperText: row.ledgerId == null
                                                  ? null
                                                  : 'Imported ledger ID: ${row.ledgerId}',
                                            ),
                                            items: _ledgers
                                                .whereType<Map>()
                                                .where(_taxLedger)
                                                .map(
                                                  (l) => DropdownMenuItem<int>(
                                                    value: l['id'] as int,
                                                    child: Text(
                                                        '${l['name']} · ${l['group_path'] ?? ''}',
                                                        overflow: TextOverflow
                                                            .ellipsis),
                                                  ),
                                                )
                                                .toList(),
                                            onChanged: (val) => setState(
                                                () => row.ledgerId = val),
                                          )
                                        : const Text(
                                            'No imported Duties & Taxes ledgers. Sync masters before configuring tax.'),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  SizedBox(
                                    width: 100,
                                    child: TextField(
                                      controller: row.rate,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                              decimal: true),
                                      decoration: const InputDecoration(
                                        labelText: 'Rate %',
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Remove',
                                    onPressed: () {
                                      setState(() {
                                        _taxRows.remove(row);
                                        row.dispose();
                                      });
                                    },
                                    icon: const Icon(Icons.close, size: 18),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed:
                      _saving || (_installedOptional && !_hostedDraftEnabled)
                          ? null
                          : _save,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: Text(_saving ? 'Saving…' : 'Save invoice setup'),
                ),
              ],
            ),
    );
  }
}

class _RegistrationSection extends StatelessWidget {
  const _RegistrationSection({required this.registrations});

  final List<dynamic> registrations;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Imported GST registrations',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            for (final row in registrations)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  '${row['gstin']} · ${row['state'] ?? ''} · '
                  '${row['registration_type'] ?? ''} · '
                  '${row['effective_from'] ?? ''} · '
                  '${row['is_active'] == true ? 'Active' : 'Inactive'}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
