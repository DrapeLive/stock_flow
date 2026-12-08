import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import 'tally_ui.dart';

class TallyImportedMastersScreen extends StatefulWidget {
  const TallyImportedMastersScreen({super.key});

  @override
  State<TallyImportedMastersScreen> createState() =>
      _TallyImportedMastersScreenState();
}

class _TallyImportedMastersScreenState
    extends State<TallyImportedMastersScreen> {
  static const _catalogProfiles = {
    'TALLY_XML_CUSTOMER_CATALOG_V1',
    'TALLY_XML_INVOICE_SETUP_V1',
  };
  final _search = TextEditingController();
  List<dynamic> _connections = [];
  List<dynamic> _stock = [];
  List<dynamic> _units = [];
  List<dynamic> _groups = [];
  List<dynamic> _customers = [];
  int? _connectionId;
  int _stockTotal = 0;
  int _groupTotal = 0;
  bool _loading = true;
  String? _error;
  bool get _ledgerOnly => _connections.whereType<Map>().any((row) =>
      row['id'] == _connectionId &&
      row['master_profile'] == 'TALLY_XML_CUSTOMERS_V1');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final connections = await repos.tally.connections();
      final selected = _connectionId ??
          (connections.isNotEmpty ? connections.first['id'] as int : null);
      if (selected == null) {
        if (!mounted) return;
        setState(() {
          _connections = connections;
          _stock = [];
          _units = [];
          _groups = [];
          _customers = [];
          _loading = false;
        });
        return;
      }
      final catalog = connections.any((row) =>
          row['id'] == selected &&
          _catalogProfiles.contains(row['master_profile']));
      final results = await Future.wait([
        repos.tally.customerGroups(connectionId: selected),
        repos.tally.stockMasters(
            connectionId: selected, pageSize: 500, catalog: catalog),
        repos.tally.groups(connectionId: selected, pageSize: 500),
        repos.tally.units(connectionId: selected, catalog: catalog),
      ]);
      if (!mounted) return;
      final customerGroups = results[0];
      final stock = results[1];
      final groups = results[2];
      final customers = <int, Map<String, dynamic>>{};
      for (final group in (customerGroups['results'] as List<dynamic>? ?? [])) {
        final map = group as Map;
        for (final customer in (map['customers'] as List<dynamic>? ?? [])) {
          final row = Map<String, dynamic>.from(customer as Map);
          final id = tallyInt(row['id']);
          if (!customers.containsKey(id) || row['group'] == map['id']) {
            customers[id] = {...row, 'group_name': map['name']};
          }
        }
      }
      setState(() {
        _connections = connections;
        _connectionId = selected;
        _customers = customers.values.toList();
        _stock = stock['results'] as List<dynamic>? ?? [];
        _units = results[3]['results'] as List<dynamic>? ?? [];
        _groups = groups['results'] as List<dynamic>? ?? [];
        _stockTotal = tallyInt(stock['count'] ?? _stock.length);
        _groupTotal = tallyInt(groups['count'] ?? _groups.length);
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

  bool _matches(Map item, List<String> fields) {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return true;
    return fields.any(
      (field) => (item[field] ?? '').toString().toLowerCase().contains(query),
    );
  }

  @override
  Widget build(BuildContext context) {
    final customers = _customers
        .whereType<Map>()
        .where(
            (c) => _matches(c, ['name', 'gst', 'group_name', 'import_status']))
        .toList();
    final stock = _stock
        .whereType<Map>()
        .where((s) => _matches(s, ['name', 'hsn', 'unit', 'parent_group']))
        .toList();
    final groups = _groups.whereType<Map>().where((g) {
      return _matches(g, ['name', 'path', 'parent_external_id']) ||
          (g['assigned_agents'] as List<dynamic>? ?? []).any(
            (a) => (a['agent_display_name'] ?? a['agent_name'] ?? '')
                .toString()
                .toLowerCase()
                .contains(_search.text.trim().toLowerCase()),
          );
    }).toList();
    final units = _units
        .whereType<Map>()
        .where((row) => _matches(row, ['name', 'formal_name']))
        .toList();
    return DefaultTabController(
      length: 4,
      child: TallyPage(
        title: 'Imported Masters',
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop()
              ? context.pop()
              : context.go('/admin/profile/tally'),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
        tabs: const TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: 'Customers'),
            Tab(text: 'Stock Items'),
            Tab(text: 'Groups'),
            Tab(text: 'Units'),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
                      children: [
                        if (_error != null) TallyErrorBox(_error!),
                        TallyConnectionDropdown(
                          connections: _connections,
                          value: _connectionId,
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() => _connectionId = value);
                            _load();
                          },
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: 'Search imported masters',
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _search.text.isEmpty
                                ? null
                                : IconButton(
                                    onPressed: () {
                                      _search.clear();
                                      setState(() {});
                                    },
                                    icon: const Icon(Icons.close),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _customerList(customers),
                        _stockList(stock),
                        _groupList(groups),
                        _unitList(units),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _customerList(List<Map> rows) {
    if (rows.isEmpty) {
      return const TallyEmpty(
        'No imported customers match this filter.',
        icon: Icons.people_outline,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          final ledgerId = tallyInt(row['ledger']);
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            child: TallyCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                title: Text(tallyText(row['name'])),
                subtitle: Text([
                  'GSTIN ${tallyText(row['gst'])} • ${tallyText(row['group_name'])}',
                  tallyText(row['import_status'], 'Unknown'),
                  if (row['is_active'] == false) 'Inactive',
                ].join(' · ')),
                trailing: ledgerId > 0
                    ? const Tooltip(
                        message: 'Open Tally ledger',
                        child: Icon(Icons.chevron_right))
                    : null,
                onTap: ledgerId > 0
                    ? () => context.push('/admin/tally/ledger', extra: {
                          'ledger': {
                            'id': ledgerId,
                            'name': row['name'],
                            'expected_customer_id': row['id'],
                          },
                        })
                    : null,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _stockList(List<Map> rows) {
    if (rows.isEmpty) {
      return TallyEmpty(
        _ledgerOnly && _stock.isEmpty
            ? 'This connection syncs customers and ledgers. Stock items require a verified full master import.'
            : 'No imported stock items match this filter.',
        icon: Icons.inventory_2_outlined,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        children: [
          if (_stockTotal > _stock.length)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Showing the first 500 imported items. Use search to narrow the list.',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
          for (final row in rows)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              child: TallyCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tallyText(row['name']),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (row['verified_at'] != null)
                          const TallyStatusPill('VERIFIED'),
                      ],
                    ),
                    Text(
                      row['catalog_only'] == true
                          ? 'Unit ${tallyText(row['unit'])}'
                          : 'HSN ${tallyText(row['hsn'])} • Unit ${tallyText(row['unit'])}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                    ),
                    Text(
                      row['catalog_only'] == true
                          ? 'Group ${tallyText(row['parent_group'])} • Catalog only'
                          : 'Group ${tallyText(row['parent_group'])} • GST ${tallyText(row['gst_classification'])}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _groupList(List<Map> rows) {
    if (rows.isEmpty) {
      return const TallyEmpty(
        'No imported groups match this filter.',
        icon: Icons.account_tree_outlined,
      );
    }
    final sorted = [...rows]..sort(
        (a, b) => tallyText(a['path'], tallyText(a['name']))
            .compareTo(tallyText(b['path'], tallyText(b['name']))),
      );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        children: [
          if (_groupTotal > _groups.length)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Showing the first 500 imported groups. Use search to narrow the list.',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
          for (final row in sorted)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              child: TallyCard(
                padding: const EdgeInsets.all(12),
                child: InkWell(
                  onTap: () => context.push('/admin/tally/group/${row['id']}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              tallyText(row['path'], tallyText(row['name'])),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            '${row['customer_count'] ?? 0} customers',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final agent
                              in (row['assigned_agents'] as List<dynamic>? ??
                                  []))
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                (agent['agent_display_name'] ??
                                        agent['agent_name'] ??
                                        'Agent')
                                    .toString(),
                                style: const TextStyle(fontSize: 10),
                              ),
                            ),
                          if ((row['assigned_agents'] as List<dynamic>? ?? [])
                              .isEmpty)
                            const Text(
                              'Unassigned',
                              style: TextStyle(
                                fontSize: 10,
                                color: AppColors.textMuted,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _unitList(List<Map> rows) {
    if (rows.isEmpty) {
      return TallyEmpty(
        _ledgerOnly && _units.isEmpty
            ? 'This connection syncs customers and ledgers. Units require a verified full master import.'
            : 'No imported units match this filter.',
        icon: Icons.straighten,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            child: TallyCard(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Icon(Icons.straighten, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      tallyText(row['name']),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    tallyText(row['formal_name'], ''),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
