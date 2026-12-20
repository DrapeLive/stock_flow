import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../shared/loading_skeleton.dart';
import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../data/repositories.dart';
import '../tally/tally_ui.dart';
import '../tally/tally_invoice_setup_screen.dart';
import '../tally/tally_sync_status_screen.dart';
import 'tally_invoice_display.dart';

class TallyInvoicePreparationScreen extends StatefulWidget {
  const TallyInvoicePreparationScreen({
    super.key,
    required this.orderId,
    required this.workspace,
  });

  final int orderId;
  final String workspace;

  @override
  State<TallyInvoicePreparationScreen> createState() =>
      _TallyInvoicePreparationScreenState();
}

class _TallyInvoicePreparationScreenState
    extends State<TallyInvoicePreparationScreen> {
  Map<String, dynamic>? _preview;
  int? _voucher;
  int? _ledger;
  String? _voucherClass;
  String? _salesRuleId;
  String? _manuallySelectedRuleId;
  String? _error;
  String? _verificationError;
  bool _customerLedgerConflict = false;
  bool _loading = true;
  bool _checking = false;
  bool _preparing = false;
  bool _updatingQuantities = false;
  int _refresh = 0;
  Timer? _quantityRefresh;
  final _quantityEdits = <int, int>{};
  final _quantityFields = <int, TextEditingController>{};
  final _refreshedMasters = <int>{};

  Map get _options => _preview?['options'] as Map? ?? const {};
  List<Map> get _vouchers => _rows(_options['voucher_types'])
      .where((row) => row['selectable'] != false)
      .toList();
  List<Map> get _ledgers => _rows(_options['ledgers']);
  List<Map> get _salesRules => _rows(_options['sales_rules']);
  bool get _explicitRules => _options['company_sales_rules'] == true && _options['sales_rules'] is List;
  Map? get _confirmedRule => _options['sales_rule'] as Map?;
  bool get _confirmedSelection =>
      !_explicitRules || (_salesRuleId != null && _confirmedRule?['id'] == _salesRuleId);
  List<Map> get _classes => _options['voucher_classes_ready'] == true
      ? _rows(_vouchers
          .where((row) => row['id'] == _voucher)
          .firstOrNull?['classes'])
      : const [];

  static List<Map> _rows(Object? value) =>
      (value as List? ?? const []).whereType<Map>().toList();

  List<Map> get _invoiceableItems => _rows(_preview?['invoiceable_items']);

  int _pieces(Map row) =>
      _quantityEdits[row['order_item_id']] ?? row['quantity_pieces'] as int;

  int _ratePaise(Map row) => (num.parse('${row['item_price']}') * 100).round();

  List<Map> get _editableRateLines {
    final groups = <(String, int, int?), List<Map>>{};
    for (final row in _invoiceableItems) {
      final mappedName = row['tally_stock_item_name'] as String? ?? '';
      final key = (mappedName, _ratePaise(row),
          mappedName.isEmpty ? row['order_item_id'] as int : null);
      groups.putIfAbsent(key, () => []).add(row);
    }
    final lines = <Map>[];
    for (final entry in groups.entries) {
      final (name, ratePaise, _) = entry.key;
      final rows = entry.value;
      final first = rows.first;
      final pieces = _rateLinePieces(rows);
      lines.add({
        'order_item_id': first['order_item_id'],
        'description': name.isNotEmpty ? name : first['item_name'],
        'rate': ratePaise / 100,
        'remaining_quantity': rows.fold<int>(
            0, (total, row) => total + (row['remaining_quantity'] as int)),
        'quantity_pieces': pieces,
        'shipment_rows': rows,
        'amount_paise': ratePaise * pieces,
        'amount': ratePaise * pieces / 100,
      });
    }
    return lines
      ..sort((a, b) {
        final byRate = (a['rate'] as num).compareTo(b['rate'] as num);
        return byRate != 0
            ? byRate
            : (a['order_item_id'] as int).compareTo(b['order_item_id'] as int);
      });
  }

  int _rateLinePieces(List<Map> rows) =>
      rows.fold<int>(0, (total, row) => total + _pieces(row));

  Map<String, int>? get _requestedQuantities => _quantityEdits.isEmpty
      ? null
      : {
          for (final row in _invoiceableItems)
            '${row['order_item_id']}': _pieces(row)
        };

  @override
  void initState() {
    super.initState();
    SyncSignals.instance.tallyConfiguration.addListener(_configurationChanged);
    _fetch(initial: true);
  }

  @override
  void dispose() {
    SyncSignals.instance.tallyConfiguration.removeListener(_configurationChanged);
    _quantityRefresh?.cancel();
    for (final controller in _quantityFields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _configurationChanged() {
    if (!_preparing && !_checking) unawaited(_fetch(verify: false));
  }

  bool _current(int refresh) => mounted && refresh == _refresh;

  void _applyClass(String? name) {
    _voucherClass = name;
    final allocation = _classes
        .where((row) => row['name'] == name)
        .firstOrNull?['sales_ledger'];
    if (allocation == null) return;
    final matches = _ledgers.where((row) => row['name'] == allocation);
    if (matches.length == 1) _ledger = matches.single['id'] as int;
  }

  Future<void> _fetch(
      {bool initial = false,
      bool verify = true,
      bool quantityOnly = false,
      bool resetQuantities = false}) async {
    _quantityRefresh?.cancel();
    final refresh = ++_refresh;
    setState(() {
      if (resetQuantities) _quantityEdits.clear();
      _loading = !quantityOnly;
      _checking = false;
      _error = null;
      if (verify) {
        _verificationError = null;
        _customerLedgerConflict = false;
      }
    });
    try {
      if (ApiClient.workspace != widget.workspace) {
        throw ApiException('The workspace changed. Reopen this shipment.');
      }
      final result = await repos.order.dispatchedInvoicePreview(
        widget.orderId,
        workspace: widget.workspace,
        salesLedgerId: _explicitRules ? null : _ledger,
        voucherTypeId: _explicitRules ? null : _voucher,
        voucherClass: _explicitRules ? null : _voucherClass,
        salesRuleId: _manuallySelectedRuleId,
        quantities: _requestedQuantities,
      );
      if (!mounted || !_current(refresh)) return;
      if (result['invoice_id'] case final int invoiceId) {
        Navigator.pop(context, invoiceId);
        return;
      }
      setState(() {
        if (quantityOnly) {
          final previousNames = {
            for (final row in _invoiceableItems)
              row['order_item_id']: row['tally_stock_item_name'],
          };
          result['invoiceable_items'] = [
            for (final row in _rows(result['invoiceable_items']))
              if (row['quantity_pieces'] == 0 &&
                  (row['tally_stock_item_name'] as String? ?? '').isEmpty &&
                  previousNames[row['order_item_id']] != null)
                {
                  ...row,
                  'tally_stock_item_name': previousNames[row['order_item_id']],
                }
              else
                row,
          ];
        }
        _preview = result;
        _loading = false;
        _updatingQuantities = false;
        for (final row in _editableRateLines) {
          final controller = _quantityFields[row['order_item_id']];
          final quantity = row['quantity_pieces'] as int;
          if (controller != null &&
              (int.tryParse(controller.text) ?? 0) != quantity) {
            controller.text = '$quantity';
          }
        }
        if (_explicitRules) {
          _salesRuleId = _manuallySelectedRuleId ??
              _confirmedRule?['id'] as String?;
        }
        if (initial || _explicitRules) {
          _ledger = (_options['saved_ledger'] as Map?)?['id'] as int? ??
              _options['default_ledger_id'] as int?;
          _voucher = (_options['saved_voucher_type'] as Map?)?['id'] as int? ??
              _options['default_voucher_type_id'] as int?;
          final preferred = _options['default_voucher_class'] ??
              _options['configured_voucher_class'];
          if (_explicitRules) _voucherClass = null;
          if (_classes.any((row) => row['name'] == preferred)) {
            _applyClass(preferred as String);
          }
        }
        if (!_vouchers.any((row) => row['id'] == _voucher)) _voucher = null;
        if (!_ledgers.any((row) => row['id'] == _ledger)) _ledger = null;
        if (!_classes.any((row) => row['name'] == _voucherClass)) {
          _voucherClass = null;
        }
      });
      if (initial &&
          _options['company_sales_rules'] != true &&
          (_ledger != null || _voucher != null)) {
        await _fetch();
      } else if ((result['class_check'] as Map?)?['refresh_connection']
          case final int connection when verify && result['ready'] != true &&
              result['connection_hold'] == null && _refreshedMasters.add(connection)) {
        await _refreshMasters(refresh, connection);
      } else if (verify &&
          result['ready'] != true &&
          _confirmedSelection &&
          result['connection_hold'] == null &&
          (result['class_check'] as Map?)?['can_refresh'] == true) {
        await _verify(refresh);
      }
    } catch (error) {
      if (_current(refresh)) {
        setState(() {
          _error = ApiClient.mapError(error).message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _refreshMasters(int refresh, int connection) async {
    setState(() => _checking = true);
    try {
      final request = await repos.tally.requestSync(
          connectionId: connection, workspace: widget.workspace);
      for (var attempt = 0; attempt < 20 && _current(refresh); attempt++) {
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!_current(refresh) || ApiClient.workspace != widget.workspace) return;
        final jobs = await repos.tally.syncRequests(
            connectionId: connection, workspace: widget.workspace);
        if (!_current(refresh)) return;
        final current = _rows(jobs['results'])
            .where((row) => row['id'] == request['id']).firstOrNull;
        if (current?['status'] == 'COMPLETED') {
          await _fetch();
          return;
        }
        if (current?['status'] == 'FAILED') break;
      }
      if (_current(refresh)) {
        setState(() => _verificationError =
            'The master refresh did not complete. Check the sync status, then refresh this invoice.');
      }
    } catch (error) {
      if (_current(refresh)) {
        setState(() => _verificationError = ApiClient.mapError(error).message);
      }
    } finally {
      if (_current(refresh)) setState(() => _checking = false);
    }
  }

  Future<void> _verify(int refresh) async {
    final ledger = _ledger;
    final voucher = _voucher;
    final voucherClass = _voucherClass;
    if (!_confirmedSelection ||
        (!_explicitRules && (ledger == null || voucher == null || voucherClass == null))) {
      return;
    }
    setState(() => _checking = true);
    try {
      var result = await repos.order.verifyTallyInvoiceSetup(
        widget.orderId,
        _explicitRules ? null : ledger,
        _explicitRules ? null : voucher,
        _explicitRules ? null : voucherClass,
        widget.workspace,
        salesRuleId: _salesRuleId,
      );
      for (var poll = 0;
          poll < 30 &&
              _current(refresh) &&
              ['QUEUED', 'READING'].contains(result['status']);
          poll++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!_current(refresh) || ApiClient.workspace != widget.workspace) {
          return;
        }
        result = await repos.order.tallyInvoiceSetupStatus(
          widget.orderId,
          result['request'] as int,
          widget.workspace,
        );
      }
      if (!_current(refresh)) return;
      if (result['status'] == 'VERIFIED') {
        await _fetch(verify: false);
      } else {
        setState(() {
          _customerLedgerConflict = result['issue'] == 'CUSTOMER_LEDGER';
          _verificationError = result['message'] as String? ??
              'The Windows connector is still checking this selection.';
        });
      }
    } catch (error) {
      if (_current(refresh)) {
        setState(() => _verificationError = ApiClient.mapError(error).message);
      }
    } finally {
      if (_current(refresh)) setState(() => _checking = false);
    }
  }

  Future<void> _prepare() async {
    final digest = _preview?['preview_digest'];
    if (_preparing ||
        _updatingQuantities ||
        digest is! String ||
        !_confirmedSelection ||
        (!_explicitRules && (_ledger == null || _voucher == null))) {
      return;
    }
    setState(() => _preparing = true);
    try {
      final invoice = await repos.order.prepareDispatchedInvoice(
        widget.orderId,
        salesLedgerId: _explicitRules ? null : _ledger,
        voucherTypeId: _explicitRules ? null : _voucher,
        voucherClass: _explicitRules ? null : _voucherClass,
        salesRuleId: _salesRuleId,
        previewDigest: digest,
        workspace: widget.workspace,
        quantities: _requestedQuantities,
      );
      if (mounted) Navigator.pop(context, invoice);
    } catch (error) {
      if (!mounted) return;
      final failure = ApiClient.mapError(error);
      if (failure.isNetwork || (failure.statusCode ?? 0) >= 500) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Could not confirm preparation. Retry the same invoice.')));
      } else {
        await _fetch(verify: false, resetQuantities: failure.statusCode == 409);
        if (mounted && _preview?['ready'] == true && _error == null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(failure.message)));
        } else if (mounted) {
          setState(() => _error = failure.message);
        }
      }
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  void _changeQuantity(Map line, int quantity) {
    final rows = line['shipment_rows'] as List<Map>;
    var change = quantity - _rateLinePieces(rows);
    if (change == 0) return;
    _quantityRefresh?.cancel();
    ++_refresh;
    setState(() {
      // Keep existing piece allocations where possible. Remove from the last
      // shipment lines first, and fill from the first lines when adding pieces.
      for (final row in change < 0 ? rows.reversed : rows) {
        if (change == 0) break;
        final current = _pieces(row);
        final updated = (current + change)
            .clamp(0, row['remaining_quantity'] as int)
            .toInt();
        if (updated != current) {
          _quantityEdits[row['order_item_id'] as int] = updated;
          change -= updated - current;
        }
      }
      _updatingQuantities = true;
      _error = null;
    });
    _quantityRefresh = Timer(const Duration(milliseconds: 200),
        () => _fetch(verify: false, quantityOnly: true));
  }

  Widget _quantityEditor(Map line) {
    final id = line['order_item_id'] as int;
    final maximum = line['remaining_quantity'] as int;
    final quantity = line['quantity_pieces'] as int;
    final enabled = !_preparing && !_loading && !_checking;
    final controller = _quantityFields.putIfAbsent(
        id, () => TextEditingController(text: '$quantity'));
    void step(int change) {
      final updated = quantity + change;
      controller.text = '$updated';
      _changeQuantity(line, updated);
    }

    Widget button(int stepBy, IconData icon, String label) => IconButton(
          tooltip: '$label quantity for ${line['description']}',
          style: IconButton.styleFrom(
            fixedSize: const Size(28, 42),
            minimumSize: Size.zero,
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: Theme.of(context).colorScheme.primary,
          ),
          iconSize: 18,
          icon: Icon(icon),
          onPressed:
              enabled && quantity + stepBy >= 0 && quantity + stepBy <= maximum
                  ? () => step(stepBy)
                  : null,
        );
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        button(-1, Icons.remove, 'Decrease'),
        Expanded(
            child: Semantics(
          label: 'Quantity for ${line['description']}, up to $maximum pieces',
          child: TextField(
            key: ValueKey('invoice-quantity-$id'),
            controller: controller,
            enabled: enabled,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            textAlign: TextAlign.center,
            decoration: const InputDecoration(
                isDense: true,
                filled: false,
                contentPadding: EdgeInsets.zero,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                border: InputBorder.none),
            inputFormatters: [
              TextInputFormatter.withFunction((old, next) {
                final entered = int.tryParse(next.text, radix: 10);
                return next.text.isEmpty ||
                        entered != null && entered >= 0 && entered <= maximum
                    ? next
                    : old;
              }),
            ],
            onChanged: (text) => _changeQuantity(line, int.tryParse(text) ?? 0),
          ),
        )),
        button(1, Icons.add, 'Increase'),
      ]),
    );
  }

  Future<void> _openSetup() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => const TallyInvoiceSetupScreen(),
    ));
    if (mounted) await _fetch(initial: true);
  }

  Future<void> _openConnectionStatus() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => const TallySyncStatusScreen(),
    ));
    if (mounted) await _fetch(verify: false);
  }

  Widget _selector<T>(String label, T? value, List<Map> entries, String key,
      String name, ValueChanged<T?> changed) {
    return InputDecorator(
      decoration: InputDecoration(labelText: label, isDense: true),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: entries.any((row) => row[key] == value) ? value : null,
          isExpanded: true,
          isDense: true,
          hint: Text(entries.isEmpty ? 'Unavailable' : 'Select'),
          items: [
            for (final entry in entries)
              DropdownMenuItem<T>(
                value: entry[key] as T,
                enabled: entry['selectable'] != false,
                child: Text('${entry[name]}', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: entries.any((row) => row['selectable'] != false) && !_preparing ? changed : null,
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children, {Widget? action}) =>
      TallyCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [TallySectionTitle(title, trailing: action), ...children],
        ),
      );

  Widget _amount(String label, Object? value, {bool bold = false}) {
    final style = bold ? const TextStyle(fontWeight: FontWeight.w700) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Expanded(child: Text(label, style: style)),
        const SizedBox(width: 8),
        Text(invoiceMoney(value), style: style),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _preview;
    final calculation = data?['invoice'] as Map?;
    final accounting = data?['invoice_format'] == 'ACCOUNTING';
    final managed = _options['company_sales_rules'] == true;
    final check = data?['class_check'] as Map?;
    final connectionHold = data?['connection_hold'];
    final rateLines = _editableRateLines;
    final editable = rateLines.isNotEmpty;
    final selectedSubtotal = editable
        ? rateLines.fold<int>(
                0, (total, row) => total + (row['amount_paise'] as int)) /
            100
        : null;
    final available = data?['ready'] == true &&
        _confirmedSelection &&
        !_loading &&
        !_checking &&
        !_updatingQuantities &&
        !_preparing &&
        _error == null;
    final selectionNeeded = _explicitRules
        ? !_confirmedSelection
        : _ledger == null || _voucher == null ||
            (_classes.isNotEmpty && _voucherClass == null);
    final blockers = {
      for (final row in _rows(data?['blockers']))
        if (row['message'] case final String message) message,
    };
    final issue = _error ??
        _verificationError ??
        (check?['status'] == 'VERIFIED'
            ? null
            : check?['message'] as String?) ??
        blockers.firstOrNull ??
        _options['invoice_hold_reason'] as String?;
    final theme = Theme.of(context);
    final rule = _confirmedRule;
    final choice = _salesRules.where((row) => row['id'] == rule?['id']).firstOrNull;
    final ruleRate = num.tryParse('${rule?['rate']}');
    final ledger = _ledgers.where((row) => row['id'] == _ledger).firstOrNull;
    final voucher = _vouchers.where((row) => row['id'] == _voucher).firstOrNull;
    final invoiceDate = DateTime.tryParse('${calculation?['invoice_date']}');
    return TallyPage(
      title: 'Prepare Tally Invoice',
      backgroundColor: invoiceCanvas,
      actions: [
        PopupMenuButton<bool>(
          tooltip: 'Invoice actions',
          enabled: !_preparing && !_checking && !_loading,
          onSelected: (secondary) => !secondary
              ? _fetch(initial: true, resetQuantities: true)
              : connectionHold == null ? _openSetup() : _openConnectionStatus(),
          itemBuilder: (_) => [
            const PopupMenuItem(value: false, child: Text('Refresh invoice')),
            PopupMenuItem(value: true, child: Text(connectionHold == null
                ? 'Open Invoice Setup' : 'View Connection Status')),
          ],
        )
      ],
      body: data == null
          ? _loading
              ? const LoadingSkeleton(layout: LoadingSkeletonLayout.invoiceDetail)
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_error ?? 'Invoice preview unavailable.'),
                  ),
                )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (_loading || _checking) const LinearProgressIndicator(),
                _section(
                    'Order #${data['order_id']}',
                    [
                      Text('${data['customer']}',
                          style: theme.textTheme.titleMedium),
                      if (data['customer_state'] case final String state
                          when state.isNotEmpty)
                        Text(state),
                    ],
                    action: const Chip(
                        label: Text('Dispatched'),
                        visualDensity: VisualDensity.compact)),
                const SizedBox(height: 8),
                if (_explicitRules) ...[
                  TallyCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _selector<String>('Sales Rule', _salesRuleId, _salesRules,
                            'id', 'name', (value) {
                          setState(() {
                            _salesRuleId = value;
                            _manuallySelectedRuleId = value;
                            _ledger = null;
                            _voucher = null;
                            _voucherClass = null;
                          });
                          _fetch();
                        }),
                        if (_salesRuleId != null &&
                            _salesRuleId == _options['preferred_sales_rule_id'])
                          const Text('Customer preference'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                TallyCard(
                    child: Column(children: [
                  InvoiceDetailRow(
                      'Invoice date',
                      invoiceDate == null
                          ? 'Pending'
                          : DateFormat('d MMMM yyyy').format(invoiceDate)),
                  const Divider(height: 1),
                  InvoiceDetailRow(
                      'Invoice format',
                      switch (data['invoice_format']) {
                        'ACCOUNTING' => 'Accounting Invoice',
                        'INVENTORY' => 'Item Invoice',
                        _ => 'Choose in Invoice Setup',
                      }),
                  if (managed) ...[
                    const Divider(height: 1),
                    if (_explicitRules) ...[
                      InvoiceDetailRow('GST ledgers', _rows(choice?['tax_ledgers'])
                          .map((row) => '${row['ledger']}').join(', ')),
                    ] else InvoiceDetailRow(
                        'Sales rule',
                        rule == null
                            ? 'Unavailable'
                            : '${rule['name']}${ruleRate == null ? '' : ' · ${NumberFormat('0.##').format(ruleRate)}%'}'),
                    const Divider(height: 1),
                    InvoiceDetailRow(
                        'Sales ledger', '${choice?['sales_ledger'] ?? ledger?['name'] ?? 'Pending'}'),
                    const Divider(height: 1),
                    InvoiceDetailRow(
                        'Voucher type', '${choice?['voucher_type'] ?? voucher?['name'] ?? 'Pending'}'),
                    const Divider(height: 1),
                    InvoiceDetailRow('Voucher class', _voucherClass ?? '—'),
                  ] else ...[
                    const SizedBox(height: 10),
                    _selector<int>(
                        'Sales voucher type', _voucher, _vouchers, 'id', 'name',
                        (value) {
                      setState(() {
                        _voucher = value;
                        _voucherClass = null;
                      });
                      _fetch();
                    }),
                    if (_classes.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _selector<String>('GST voucher class', _voucherClass,
                          _classes, 'name', 'name', (value) {
                        setState(() => _applyClass(value));
                        _fetch();
                      }),
                    ],
                    const SizedBox(height: 8),
                    _selector<int>(
                        'Sales ledger', _ledger, _ledgers, 'id', 'name',
                        (value) {
                      setState(() => _ledger = value);
                      _fetch();
                    }),
                  ],
                ])),
                const SizedBox(height: 8),
                if (connectionHold != null && !_loading)
                  _section('Tally connection', [
                    Text(connectionHold == 'PAUSED'
                        ? data['ready'] == true
                            ? 'Tally synchronization is paused. You can prepare and save this invoice. Resume the connection before syncing it to Tally.'
                            : 'Tally synchronization is paused. Resume the connection before syncing an invoice to Tally.'
                        : 'The Windows connector is offline. Reconnect it before syncing to Tally.'),
                    TextButton(onPressed: _openConnectionStatus, child: const Text('View Connection Status')),
                  ]),
                if (_checking)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Checking invoice details in Tally…'),
                  )
                else if (!_loading &&
                    (_error != null || data['ready'] != true) &&
                    (issue != null || selectionNeeded) &&
                    (connectionHold == null || _error != null || selectionNeeded ||
                        check?['status'] == 'CONFLICT')) ...[
                  _section('Action needed', [
                    Text(issue ?? 'Select the Sales ledger and voucher type.'),
                    if (!_customerLedgerConflict && (connectionHold == null || check?['status'] == 'CONFLICT') &&
                        (managed ||
                            selectionNeeded ||
                            check?['status'] == 'CONFLICT'))
                      TextButton(
                        onPressed: _openSetup,
                        child: const Text('Open Invoice Setup'),
                      ),
                  ]),
                  const SizedBox(height: 8),
                ],
                if (!_loading) ...[
                  _section(
                      editable || calculation == null
                          ? 'Shipped items'
                          : 'Invoice items',
                      [
                        InvoiceItemsTable(
                            preview: true,
                            quantityEditor: editable ? _quantityEditor : null,
                            lines: [
                              if (editable)
                                ...rateLines
                              else if (calculation == null)
                                for (final line
                                    in _rows(data['shipment_items']))
                                  {
                                    'description': line['item_name'],
                                    'rate': line['item_price'],
                                    'quantity_pieces':
                                        (line['quantity'] as int) *
                                            (line['piece_count'] as int),
                                    'unit': 'pcs'
                                  }
                              else
                                for (final line in _rows(calculation['lines']))
                                  {
                                    ...line,
                                    'description': accounting
                                        ? line['sales_ledger']
                                        : line['tally_stock_item_name']
                                  },
                            ]),
                      ]),
                  const SizedBox(height: 8),
                  TallyCard(
                      child: Column(children: [
                    _amount(
                        calculation == null || rule?['treatment'] == 'NON_GST'
                            ? 'Subtotal'
                            : 'Taxable amount',
                        (_updatingQuantities
                                ? selectedSubtotal
                                : calculation?['taxable']) ??
                            selectedSubtotal ??
                            data['subtotal']),
                    if (calculation != null) ...[
                      if (num.tryParse('${calculation['discount']}') != 0)
                        _amount('Discount', calculation['discount']),
                      const Divider(),
                      if (rule?['treatment'] != 'NON_GST') ...[
                        _amount('GST',
                            _updatingQuantities ? null : calculation['tax']),
                        const Divider(),
                      ],
                      if (calculation['round_off'] case final Map roundOff
                          when !_updatingQuantities)
                        _amount('${roundOff['ledger']}', roundOff['amount']),
                      _amount('Grand total',
                          _updatingQuantities ? null : calculation['total'],
                          bold: true),
                    ],
                  ])),
                  const SizedBox(height: 8),
                ],
              ],
            ),
      footer: FilledButton(
        style: invoiceActionStyle(),
        onPressed: available && !selectionNeeded ? _prepare : null,
        child: Text(_preparing ? 'Preparing invoice…' : 'Prepare Invoice',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
    );
  }
}
