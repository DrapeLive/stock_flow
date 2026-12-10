import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../data/repositories.dart';
import '../tally/tally_ui.dart';
import '../tally/tally_invoice_setup_screen.dart';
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
  String? _error;
  String? _verificationError;
  bool _customerLedgerConflict = false;
  bool _loading = true;
  bool _checking = false;
  bool _preparing = false;
  int _refresh = 0;

  Map get _options => _preview?['options'] as Map? ?? const {};
  List<Map> get _vouchers => _rows(_options['voucher_types'])
      .where((row) => row['selectable'] != false)
      .toList();
  List<Map> get _ledgers => _rows(_options['ledgers']);
  List<Map> get _classes => _options['voucher_classes_ready'] == true
      ? _rows(_vouchers
          .where((row) => row['id'] == _voucher)
          .firstOrNull?['classes'])
      : const [];

  static List<Map> _rows(Object? value) =>
      (value as List? ?? const []).whereType<Map>().toList();

  @override
  void initState() {
    super.initState();
    _fetch(initial: true);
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

  Future<void> _fetch({bool initial = false, bool verify = true}) async {
    final refresh = ++_refresh;
    setState(() {
      _loading = true;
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
        salesLedgerId: _ledger,
        voucherTypeId: _voucher,
        voucherClass: _voucherClass,
      );
      if (!_current(refresh)) return;
      if (result['invoice_id'] case final int invoiceId) {
        Navigator.pop(context, invoiceId);
        return;
      }
      setState(() {
        _preview = result;
        _loading = false;
        if (initial) {
          _ledger = (_options['saved_ledger'] as Map?)?['id'] as int? ??
              _options['default_ledger_id'] as int?;
          _voucher = (_options['saved_voucher_type'] as Map?)?['id'] as int? ??
              _options['default_voucher_type_id'] as int?;
          final preferred = _options['default_voucher_class'] ??
              _options['configured_voucher_class'];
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
      } else if (verify &&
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

  Future<void> _verify(int refresh) async {
    final ledger = _ledger;
    final voucher = _voucher;
    final voucherClass = _voucherClass;
    if (ledger == null || voucher == null || voucherClass == null) return;
    setState(() => _checking = true);
    try {
      var result = await repos.order.verifyTallyInvoiceSetup(
        widget.orderId,
        ledger,
        voucher,
        voucherClass,
        widget.workspace,
      );
      for (var poll = 0;
          poll < 30 &&
              _current(refresh) &&
              ['QUEUED', 'READING'].contains(result['status']);
          poll++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!_current(refresh) || ApiClient.workspace != widget.workspace)
          return;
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
    if (_preparing || digest is! String || _ledger == null || _voucher == null)
      return;
    setState(() => _preparing = true);
    try {
      final invoice = await repos.order.prepareDispatchedInvoice(
        widget.orderId,
        salesLedgerId: _ledger!,
        voucherTypeId: _voucher!,
        voucherClass: _voucherClass,
        previewDigest: digest,
        workspace: widget.workspace,
      );
      if (mounted) Navigator.pop(context, invoice);
    } catch (error) {
      if (!mounted) return;
      final message = ApiClient.mapError(error).message;
      await _fetch(verify: false);
      if (mounted) setState(() => _error = message);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _openSetup() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => const TallyInvoiceSetupScreen(),
    ));
    if (mounted) await _fetch(initial: true);
  }

  Widget _selector<T>(String label, T? value, List<Map> entries, String key,
      String name, ValueChanged<T?> changed) {
    return InputDecorator(
      decoration: InputDecoration(labelText: label, isDense: true),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          isDense: true,
          hint: Text(entries.isEmpty ? 'Unavailable' : 'Select'),
          items: [
            for (final entry in entries)
              DropdownMenuItem<T>(
                value: entry[key] as T,
                child: Text('${entry[name]}', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: entries.isEmpty || _preparing ? null : changed,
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
    final available = data?['ready'] == true &&
        !_loading &&
        !_checking &&
        !_preparing &&
        _error == null;
    final selectionNeeded = _ledger == null ||
        _voucher == null ||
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
    final rule = _options['sales_rule'] as Map?;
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
          onSelected: (setup) => setup ? _openSetup() : _fetch(initial: true),
          itemBuilder: (_) => const [
            PopupMenuItem(value: false, child: Text('Refresh invoice')),
            PopupMenuItem(value: true, child: Text('Open Invoice Setup')),
          ],
        )
      ],
      body: data == null
          ? Center(
              child: _loading
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(_error ?? 'Invoice preview unavailable.')))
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
                    InvoiceDetailRow(
                        'Sales rule',
                        rule == null
                            ? 'Unavailable'
                            : '${rule['name']}${ruleRate == null ? '' : ' · ${NumberFormat('0.##').format(ruleRate)}%'}'),
                    const Divider(height: 1),
                    InvoiceDetailRow(
                        'Sales ledger', '${ledger?['name'] ?? 'Pending'}'),
                    const Divider(height: 1),
                    InvoiceDetailRow(
                        'Voucher type', '${voucher?['name'] ?? 'Pending'}'),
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
                if (_checking)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Checking invoice details in Tally…'),
                  )
                else if (!_loading &&
                    (_error != null || data['ready'] != true) &&
                    (issue != null || selectionNeeded)) ...[
                  _section('Action needed', [
                    Text(issue ?? 'Select the Sales ledger and voucher type.'),
                    if (!_customerLedgerConflict &&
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
                      calculation == null ? 'Shipped items' : 'Invoice items', [
                    InvoiceItemsTable(preview: true, lines: [
                      if (calculation == null)
                        for (final line in _rows(data['shipment_items']))
                          {
                            'description': line['item_name'],
                            'rate': line['item_price'],
                            'quantity_pieces': (line['quantity'] as int) *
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
                    _amount(calculation == null ? 'Subtotal' : 'Taxable amount',
                        calculation?['taxable'] ?? data['subtotal']),
                    if (calculation != null) ...[
                      if (num.tryParse('${calculation['discount']}') != 0)
                        _amount('Discount', calculation['discount']),
                      const Divider(),
                      _amount('GST', calculation['tax']),
                      const Divider(),
                      _amount('Grand total', calculation['total'], bold: true),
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
