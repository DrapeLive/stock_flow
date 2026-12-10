import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../data/repositories.dart';
import 'tally_sales_rules.dart';
import 'tally_ui.dart';

typedef _StockSelection = (int?, String?);

class TallyInvoiceSetupScreen extends StatefulWidget {
  const TallyInvoiceSetupScreen({super.key});

  @override
  State<TallyInvoiceSetupScreen> createState() =>
      _TallyInvoiceSetupScreenState();
}

class _TallyInvoiceSetupScreenState extends State<TallyInvoiceSetupScreen> {
  List<dynamic> _connections = [];
  List<Map> _items = [];
  int? _connectionId;
  String? _format;
  _StockSelection? _stock;
  bool _loading = true;
  bool _saving = false;
  bool _editable = false;
  bool _stockEffectSupported = false;
  bool _stockEffectApproved = false;
  bool? _stockEffectChange;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  _StockSelection _identity(Map item) => item['catalog_only'] == true
      ? (null, item['external_id'] as String?)
      : (item['id'] as int?, null);

  Future<void> _load({int? connectionId}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final overview = await repos.tally.overview();
      final connections = overview['connections'] as List<dynamic>? ??
          await repos.tally.connections();
      final requested = connectionId ?? _connectionId;
      final connection = connections.whereType<Map>().firstWhere(
            (row) => row['id'] == requested,
            orElse: () => connections.whereType<Map>().firstOrNull ?? {},
          );
      final id = connection['id'] as int?;
      final config = connection['accounting_config'] as Map? ?? {};
      final hosted = connection['hosted_invoice_draft_enabled'] == true;
      Map? stock;
      if (id != null) {
        stock = await repos.tally.stockMasters(connectionId: id, pageSize: 500);
        if ((stock['results'] as List? ?? []).isEmpty ||
            config['invoice_stock_catalog_id'] is String) {
          final catalog = await repos.tally.stockMasters(
            connectionId: id,
            pageSize: 500,
            catalog: true,
          );
          if ((catalog['results'] as List? ?? []).isNotEmpty) stock = catalog;
        }
      }
      if (!mounted) return;
      setState(() {
        _connections = connections;
        _connectionId = id;
        _format = switch (
            config['invoice_representation'] ?? config['voucher_mode']) {
          'INVENTORY' => 'INVENTORY',
          'ACCOUNTING' => 'ACCOUNTING',
          _ => null,
        };
        _stock = (
          config['invoice_stock_master_id'] as int?,
          config['invoice_stock_catalog_id'] as String?,
        );
        if (_stock == (null, null)) _stock = null;
        _items = (stock?['results'] as List? ?? [])
            .whereType<Map>()
            .where((item) => _identity(item) != (null, null))
            .toList();
        _editable = id != null &&
            (connection['installed_optional_preparation'] != true || hosted);
        _stockEffectSupported =
            hosted && connection['installed_gst_item_setup'] == true;
        _stockEffectApproved =
            connection['optional_stock_effect_approved'] == true;
        _stockEffectChange = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = ApiClient.mapError(error).message;
        _loading = false;
      });
    }
  }

  bool get _canSave =>
      !_loading &&
      !_saving &&
      _error == null &&
      _editable &&
      _format != null &&
      (_stock == null
          ? _format == 'ACCOUNTING'
          : _items.any((item) => _identity(item) == _stock));

  bool get _showStockEffect => _stockEffectSupported && _format == 'INVENTORY';

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() => _saving = true);
    try {
      final saved = await repos.tally.updateAccountingConfig(_connectionId!, {
        'invoice_representation': _format,
        'invoice_stock_master_id': _stock?.$1,
        'invoice_stock_catalog_id': _stock?.$2,
        if (_showStockEffect && _stockEffectChange != null)
          'tally_stock_deduction_allowed': _stockEffectChange,
      });
      if (!mounted) return;
      setState(() {
        _stockEffectApproved = saved['optional_stock_effect_approved'] == true;
        _stockEffectChange = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invoice setup saved.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(error).message)),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = _editable && !_saving;
    return TallyPage(
      title: 'Invoice Setup',
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () => context.canPop()
            ? context.pop()
            : context.go('/admin/profile/tally'),
      ),
      actions: [
        TextButton(
          onPressed: _canSave ? _save : null,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error case final error?) ...[
                  TallyErrorBox(error),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ] else if (_connectionId == null)
                  const Text('Connect a Tally company to set up invoices.')
                else ...[
                  if (_connections.length > 1)
                    TallyConnectionDropdown(
                      connections: _connections,
                      value: _connectionId,
                      onChanged: (id) {
                        if (!_saving && id != null && id != _connectionId) {
                          _load(connectionId: id);
                        }
                      },
                    ),
                  if (!_editable)
                    const Text(
                        'Invoice setup editing is on hold for this company.'),
                  TallySalesRules(
                      key: ValueKey(_connectionId),
                      connectionId: _connectionId!),
                  const SizedBox(height: 12),
                  TallyCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButtonFormField<String>(
                          value: _format,
                          isExpanded: true,
                          decoration: const InputDecoration(
                              labelText: 'Invoice format'),
                          items: const [
                            DropdownMenuItem(
                                value: 'ACCOUNTING',
                                child: Text('Accounting Invoice')),
                            DropdownMenuItem(
                                value: 'INVENTORY',
                                child: Text('Item Invoice')),
                          ],
                          onChanged: editable
                              ? (value) => setState(() => _format = value)
                              : null,
                        ),
                        if (_format == 'INVENTORY') ...[
                          const SizedBox(height: 16),
                          const TallySectionTitle('Stock mapping'),
                          LayoutBuilder(
                            builder: (context, constraints) =>
                                DropdownMenu<_StockSelection>(
                              key: ValueKey((_connectionId, _stock)),
                              enabled: editable && _items.isNotEmpty,
                              width: constraints.maxWidth,
                              menuHeight: 320,
                              enableFilter: true,
                              requestFocusOnTap: true,
                              label:
                                  const Text('Invoice stock item (from Tally)'),
                              initialSelection: _stock,
                              dropdownMenuEntries: [
                                for (final item in _items)
                                  DropdownMenuEntry(
                                    value: _identity(item),
                                    label:
                                        "${item['name']}${item['unit'] == null ? '' : " · ${item['unit']}"}",
                                  ),
                              ],
                              onSelected: (value) {
                                if (value != null)
                                  setState(() => _stock = value);
                              },
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => context.push(
                                '/admin/profile/tally/stock-mappings?connection=$_connectionId'),
                            icon: const Icon(Icons.inventory_2_outlined),
                            label: const Text('Product and category mappings'),
                          ),
                          if (_items.isEmpty)
                            const Text(
                                'Sync stock items in Tally Connector to populate this list.'),
                          if (_stock != null && editable)
                            TextButton(
                              onPressed: () => setState(() => _stock = null),
                              child: const Text('Clear stock item'),
                            ),
                        ],
                        if (_showStockEffect)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: const Text(
                                'Allow Optional GST stock-effect testing'),
                            subtitle: const Text(
                                'Sending a test invoice may change stock in this Tally company. The connector checks stock before and after each send.'),
                            value: _stockEffectChange ?? _stockEffectApproved,
                            onChanged: editable
                                ? (value) => setState(() {
                                      _stockEffectChange =
                                          value == _stockEffectApproved
                                              ? null
                                              : value;
                                    })
                                : null,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TallyCard(
                    child: Column(children: [
                      ListTile(
                        title: const Text('Advanced settings'),
                        subtitle: const Text(
                            'Inventory and additional accounting rules'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push(
                            '/admin/profile/tally/rules?connection=$_connectionId'),
                      ),
                      ListTile(
                        title: const Text('Diagnostics'),
                        subtitle: const Text(
                            'Company verification and accounting checks'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context
                            .push('/admin/profile/tally/accounting-controls'),
                      ),
                    ]),
                  ),
                ],
              ],
            ),
    );
  }
}
