import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_ui.dart';

class TallyStockMasterConfigurationScreen extends StatefulWidget {
  const TallyStockMasterConfigurationScreen({super.key, this.connectionId});
  final int? connectionId;

  @override
  State<TallyStockMasterConfigurationScreen> createState() =>
      _TallyStockMasterConfigurationScreenState();
}

class _TallyStockMasterConfigurationScreenState
    extends State<TallyStockMasterConfigurationScreen> {
  final _search = TextEditingController();
  List<dynamic> _rows = const [];
  List<dynamic> _masters = const [];
  List<dynamic> _connections = const [];
  List<ItemCategory> _categories = const [];
  final Map<int, String> _items = {};
  int? _connectionId;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _connectionId = widget.connectionId;
    _load();
  }

  Future<void> _load() async {
    try {
      if (_connectionId == null) {
        final connections = await repos.tally.connections();
        _connections = connections;
        if (connections.isNotEmpty) {
          _connectionId = connections.first['id'] as int;
        }
      }
      final connection = _connectionId;
      final data = connection == null
          ? <String, dynamic>{}
          : await repos.tally.stockMasterConfigurations(
              connectionId: connection,
              search: _search.text.trim(),
            );
      final masters = connection == null
          ? <String, dynamic>{}
          : await repos.tally.stockMasters(
              connectionId: connection,
              search: _search.text.trim(),
              pageSize: 500,
            );
      if (!mounted) return;
      setState(() {
        _rows = data['results'] as List<dynamic>? ?? const [];
        _masters = masters['results'] as List<dynamic>? ?? const [];
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = ApiClient.mapError(e).message;
      });
    }
  }

  Future<void> _ensureLookups() async {
    if (_categories.isNotEmpty || _items.isNotEmpty) return;
    try {
      final results = await Future.wait([
        repos.item.categories(),
        repos.item.allVariants(),
      ]);
      final categories = results[0] as List<ItemCategory>;
      final variants = results[1] as List<VariantAllItem>;
      for (final variant in variants) {
        _items[variant.itemId] = variant.itemName;
      }
      _categories = categories;
    } catch (_) {
      // Lookups are optional; free-text mapping still works.
    }
  }

  Future<void> _edit([Map<String, dynamic>? existing]) async {
    final connection = _connectionId;
    if (connection == null) return;
    await _ensureLookups();
    if (!mounted) return;
    final description = TextEditingController();
    final hsn = TextEditingController();
    final unit = TextEditingController(text: 'pcs');
    final gstRate = TextEditingController();
    final cessRate = TextEditingController();
    int? selectedItem = existing?['item'] as int?;
    String? selectedCategory = existing?['category']?.toString();
    int? selectedMaster;
    if (existing != null) {
      description.text = existing['description']?.toString() ?? '';
      hsn.text = existing['hsn']?.toString() ?? '';
      unit.text = existing['unit']?.toString() ?? '';
      gstRate.text = existing['gst_rate']?.toString() ?? '';
      cessRate.text = existing['cess_rate']?.toString() ?? '';
      selectedMaster = existing['verified_stock_master'] as int?;
    }
    if (selectedCategory != null && selectedCategory.isEmpty) {
      selectedCategory = null;
    }
    final masterItems = _masters.whereType<Map>().toList();
    final categoryNames = _categories.map((c) => c.name).toSet();
    if (selectedCategory != null && !categoryNames.contains(selectedCategory)) {
      categoryNames.add(selectedCategory);
    }
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            existing == null
                ? 'Add Stock Master Mapping'
                : 'Edit Stock Master Mapping',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (existing == null && masterItems.isNotEmpty)
                  DropdownButtonFormField<int>(
                    value: selectedMaster,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Imported Tally stock item',
                    ),
                    items: masterItems
                        .map(
                          (m) => DropdownMenuItem<int>(
                            value: m['id'] as int,
                            child: Text(
                              (m['name'] ?? '').toString(),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      setDialogState(() => selectedMaster = value);
                      Map? master;
                      for (final item in masterItems) {
                        if (item['id'] == value) {
                          master = item;
                          break;
                        }
                      }
                      if (master != null) {
                        description.text = master['name']?.toString() ?? '';
                        hsn.text = master['hsn']?.toString() ?? '';
                        unit.text = master['unit']?.toString() ?? '';
                      }
                    },
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: description,
                  decoration: const InputDecoration(
                    labelText: 'Description',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: hsn,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'HSN/SAC (4, 6 or 8 digits)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: unit,
                  decoration: const InputDecoration(labelText: 'Unit'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: gstRate,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Explicit GST rate (blank until verified)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: cessRate,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText:
                        'Explicit Cess rate (enter 0 when not applicable)',
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: selectedCategory,
                  isExpanded: true,
                  hint: const Text('Company default'),
                  decoration: const InputDecoration(
                    labelText: 'StockFlow category',
                  ),
                  items: categoryNames
                      .map(
                        (name) => DropdownMenuItem<String>(
                          value: name,
                          child: Text(name, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setDialogState(() => selectedCategory = value),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  value: selectedItem,
                  isExpanded: true,
                  hint: const Text('No specific item'),
                  decoration: const InputDecoration(
                    labelText: 'Optional StockFlow item',
                  ),
                  items: _items.entries
                      .map(
                        (entry) => DropdownMenuItem<int>(
                          value: entry.key,
                          child: Text(
                            entry.value,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setDialogState(() => selectedItem = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final hsnText = hsn.text.trim();
                if (description.text.trim().isEmpty ||
                    unit.text.trim().isEmpty ||
                    !RegExp(r'^(\d{4}|\d{6}|\d{8})$').hasMatch(hsnText)) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Enter a description, unit and a 4, 6 or 8 digit HSN/SAC.',
                      ),
                    ),
                  );
                  return;
                }
                for (final value in [
                  gstRate.text.trim(),
                  cessRate.text.trim()
                ]) {
                  if (value.isNotEmpty) {
                    final rate = double.tryParse(value);
                    if (rate == null ||
                        !rate.isFinite ||
                        rate < 0 ||
                        rate > 100) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text(
                                'GST and Cess rates must be explicit values from 0 to 100.')),
                      );
                      return;
                    }
                  }
                }
                Navigator.pop(context, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (result != true) {
      description.dispose();
      hsn.dispose();
      unit.dispose();
      gstRate.dispose();
      cessRate.dispose();
      return;
    }
    try {
      final payload = <String, dynamic>{
        'connection': connection,
        'description': description.text.trim(),
        'hsn': hsn.text.trim(),
        'unit': unit.text.trim(),
        'gst_rate': gstRate.text.trim().isEmpty ? null : gstRate.text.trim(),
        'cess_rate': cessRate.text.trim().isEmpty ? null : cessRate.text.trim(),
        if (selectedCategory != null) 'category': selectedCategory,
        if (selectedItem != null) 'item': selectedItem,
      };
      if (existing == null) {
        final created =
            await repos.tally.createStockMasterConfiguration(payload);
        if (selectedMaster != null && created['id'] is int) {
          await repos.tally.verifyStockMasterConfiguration(
            configurationId: created['id'] as int,
            stockMasterId: selectedMaster!,
          );
        }
      } else {
        await repos.tally.updateStockMasterConfiguration(
          existing['id'] as int,
          payload,
        );
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    } finally {
      description.dispose();
      hsn.dispose();
      unit.dispose();
      gstRate.dispose();
      cessRate.dispose();
    }
  }

  Future<void> _verify(Map<String, dynamic> row) async {
    if (_masters.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sync Tally stock masters before verifying a mapping.'),
        ),
      );
      return;
    }
    final selected = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => ListView(
        children: _masters.map((master) {
          final value = master as Map<String, dynamic>;
          final hsn = value['hsn']?.toString() ?? '';
          final unit = value['unit']?.toString() ?? '';
          final stale = value['is_stale'] == true;
          return ListTile(
            title: Text(value['name']?.toString() ?? ''),
            subtitle: Text(
              '${hsn.isEmpty ? 'HSN missing' : hsn} · '
              '${unit.isEmpty ? 'Unit missing' : unit}'
              '${stale ? ' · Stock sync stale' : ''}',
            ),
            enabled: hsn.isNotEmpty && unit.isNotEmpty,
            onTap: () => Navigator.pop(context, value['id'] as int),
          );
        }).toList(),
      ),
    );
    if (selected == null) return;
    try {
      await repos.tally.verifyStockMasterConfiguration(
        configurationId: row['id'] as int,
        stockMasterId: selected,
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    }
  }

  Future<void> _autoMatch() async {
    final connection = _connectionId;
    if (connection == null) return;
    final shouldApply = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Auto-match stock masters'),
        content: const Text(
          'Find exact-name matches for unverified configurations. '
          'Only unambiguous matches with compatible HSN/unit will be suggested. '
          'Apply them as unverified mappings (requires manual verification)?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (shouldApply != true) return;
    try {
      final result = await repos.tally.autoMatchStockMasterConfigurations(
        connection,
        apply: true,
      );
      if (!mounted) return;
      final suggested = (result['suggested'] as int?) ?? 0;
      final applied = (result['applied'] as int?) ?? 0;
      final ambiguous = (result['ambiguous'] as int?) ?? 0;
      final hsnConflict = (result['hsn_conflict'] as int?) ?? 0;
      final unitConflict = (result['unit_conflict'] as int?) ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Auto-match: $suggested suggested, $applied applied, '
            '$ambiguous ambiguous, $hsnConflict HSN conflicts, $unitConflict unit conflicts',
          ),
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingSkeleton(layout: LoadingSkeletonLayout.settings);
    if (_error != null) return Center(child: Text(_error!));
    return Column(
      children: [
        if (widget.connectionId == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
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
        TextField(
          controller: _search,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search stock mappings',
          ),
          onSubmitted: (_) => _load(),
        ),
        Wrap(
          children: [
            IconButton(
                onPressed: () => _edit(),
                icon: const Icon(Icons.add),
                tooltip: 'Add configuration'),
            IconButton(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                tooltip: 'Refresh'),
            if (_connectionId != null)
              IconButton(
                  onPressed: _autoMatch,
                  icon: const Icon(Icons.auto_awesome),
                  tooltip: 'Find & apply exact-name stock master matches'),
          ],
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Imported Tally stock masters: ${_masters.length}',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        Expanded(
          child: _rows.isEmpty
              ? const Center(child: Text('No stock master configurations'))
              : ListView.builder(
                  itemCount: _rows.length,
                  itemBuilder: (context, index) {
                    final row = _rows[index] as Map<String, dynamic>;
                    final retired = row['mapping_status'] == 'DISABLED';
                    final stale = row['verified_stock_master'] != null &&
                        _masters.any((master) =>
                            master['id'] == row['verified_stock_master'] &&
                            master['is_stale'] == true);
                    final status = row['mapping_status'] ?? 'MAPPING_REQUIRED';
                    return Card(
                      child: ListTile(
                        title: Text(row['description']?.toString() ?? ''),
                        subtitle: Text(
                          '${row['category'] ?? 'Company default'} · HSN ${row['hsn'] ?? ''} · ${row['unit'] ?? ''}\n'
                          '${row['connection_name'] ?? ''} · $status'
                          '${stale && !retired ? ' · Stock sync stale' : ''}\n'
                          'Updated ${row['updated_at'] ?? 'never'}',
                        ),
                        isThreeLine: true,
                        leading: Icon(
                          row['mapping_status'] == 'VERIFIED'
                              ? Icons.verified
                              : Icons.warning_amber,
                          color: row['mapping_status'] == 'VERIFIED'
                              ? Colors.green
                              : Colors.orange,
                        ),
                        trailing: retired
                            ? null
                            : PopupMenuButton<String>(
                                onSelected: (action) async {
                                  if (action == 'edit') await _edit(row);
                                  if (action == 'verify') await _verify(row);
                                  if (action == 'delete') {
                                    try {
                                      await repos.tally
                                          .deleteStockMasterConfiguration(
                                              row['id'] as int);
                                      await _load();
                                    } catch (e) {
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(this.context)
                                          .showSnackBar(
                                        SnackBar(
                                            content: Text(
                                                ApiClient.mapError(e).message)),
                                      );
                                    }
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                      value: 'edit', child: Text('Edit')),
                                  PopupMenuItem(
                                      value: 'verify',
                                      child: Text('Verify stock master')),
                                  PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Retire mapping')),
                                ],
                              ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
