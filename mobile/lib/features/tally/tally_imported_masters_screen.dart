import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/perf.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import '../items/catalogue_sync.dart';
import 'tally_sync_control.dart';
import 'tally_ui.dart';
import 'tally_workspace_screen.dart';

class TallyImportedMastersScreen extends StatefulWidget {
  const TallyImportedMastersScreen({super.key});

  @override
  State<TallyImportedMastersScreen> createState() =>
      _TallyImportedMastersScreenState();
}

class _TallyImportedMastersScreenState
    extends State<TallyImportedMastersScreen> {
  final _firstContent = FirstContentTiming();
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
  int _request = 0;
  bool _loading = true;
  String? _error;
  int? _section;
  Timer? _retainedExpiry;
  int? _retainedUntil;
  bool get _ledgerOnly => _connections.whereType<Map>().any((row) =>
      row['id'] == _connectionId &&
      row['master_profile'] == 'TALLY_XML_CUSTOMERS_V1');

  @override
  void initState() {
    super.initState();
    SyncSignals.instance.customers.addListener(_refreshCustomers);
    CatalogueSync.ledgerGroups.directoryRevision.addListener(_refreshGroups);
    CatalogueSync.stockItems.directoryRevision.addListener(_refreshStockAndUnits);
    CatalogueSync.units.directoryRevision.addListener(_refreshStockAndUnits);
    ApiClient.commercialReadRevision.addListener(_clearReferences);
    _load();
  }

  @override
  void dispose() {
    SyncSignals.instance.customers.removeListener(_refreshCustomers);
    CatalogueSync.ledgerGroups.directoryRevision.removeListener(_refreshGroups);
    CatalogueSync.stockItems.directoryRevision.removeListener(_refreshStockAndUnits);
    CatalogueSync.units.directoryRevision.removeListener(_refreshStockAndUnits);
    ApiClient.commercialReadRevision.removeListener(_clearReferences);
    _retainedExpiry?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _refreshCustomers() => _load(background: true);

  void _clearReferences() {
    final clear = ++_request;
    _retainedExpiry?.cancel();
    _retainedUntil = null;
    _connectionId = null;
    _connections = [];
    _customers = [];
    _groups = [];
    _stock = [];
    _units = [];
    _stockTotal = 0;
    _groupTotal = 0;
    _loading = false;
    _error = 'Reconnect to verify access to the active company’s masters.';
    // Session restoration can notify from another route's build.
    scheduleMicrotask(() {
      if (!mounted || clear != _request) return;
      setState(() {});
      if (ApiClient.workspace != null && !ApiClient.commercialRefreshPending) {
        unawaited(_load(background: true));
      }
    });
  }

  void _watchRetainedExpiry(Iterable<Map?> pages, {bool replace = false}) {
    if (replace) _retainedUntil = null;
    for (final page in pages) {
      if (page?['_retained_until'] case final int expiresAt) {
        if (_retainedUntil == null || expiresAt < _retainedUntil!) _retainedUntil = expiresAt;
      }
    }
    _retainedExpiry?.cancel();
    if (_retainedUntil case final int expiresAt) {
      final delay = expiresAt - DateTime.now().millisecondsSinceEpoch;
      _retainedExpiry = Timer(Duration(milliseconds: delay < 0 ? 0 : delay), _clearReferences);
    }
  }

  Future<void> _refreshStockAndUnits() async {
    final connection = _connectionId;
    if (connection == null || _loading) return;
    final revision = ApiClient.commercialReadRevision.value;
    final [stock, units] = await Future.wait([
      CatalogueSync.stockItems.accountingPage(connectionId: connection, page: 1, pageSize: 500),
      CatalogueSync.units.accountingPage(connectionId: connection, page: 1, pageSize: 500),
    ]);
    if (!mounted || connection != _connectionId || revision != ApiClient.commercialReadRevision.value) return;
    setState(() {
      if (stock != null) {
        _stock = stock['results'] as List;
        _stockTotal = stock['count'] as int;
      }
      if (units != null) _units = units['results'] as List;
    });
    _watchRetainedExpiry([stock, units]);
  }

  Future<void> _refreshGroups() async {
    final connection = _connectionId;
    final revision = ApiClient.commercialReadRevision.value;
    if (connection == null || _loading) return;
    final rows = await CatalogueSync.ledgerGroups
        .accountingPage(connectionId: connection, page: 1, pageSize: 500);
    if (!mounted ||
        rows == null ||
        connection != _connectionId ||
        revision != ApiClient.commercialReadRevision.value) return;
    setState(() {
      _groups = rows['results'] as List;
      _groupTotal = rows['count'] as int;
    });
    _watchRetainedExpiry([rows]);
  }

  Future<void> _load({bool background = false}) async {
    final request = ++_request;
    if (!background) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final connections = await repos.tally.connections(allowRetained: true);
      if (!mounted || request != _request) return;
      final selected = connections.whereType<Map>().firstOrNull?['id'] as int?;
      if (selected == null) {
        setState(() {
          _connections = connections;
          _connectionId = null;
          _stock = [];
          _units = [];
          _groups = [];
          _customers = [];
          _stockTotal = 0;
          _groupTotal = 0;
          _error = null;
          _loading = false;
        });
        return;
      }
      final catalog = connections.any((row) =>
          row['id'] == selected &&
          _catalogProfiles.contains(row['master_profile']));
      final results = await Future.wait([
        repos.tally.customerGroups(connectionId: selected, allowRetained: true),
        repos.tally.stockMasters(
            connectionId: selected, pageSize: 500, catalog: catalog, preferRetained: true),
        repos.tally.groups(
            connectionId: selected, pageSize: 500, preferRetained: true),
        repos.tally.units(connectionId: selected, catalog: catalog, preferRetained: true),
      ]);
      if (!mounted || request != _request) return;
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
        _error = null;
        _loading = false;
      });
      _watchRetainedExpiry(results, replace: true);
    } catch (e) {
      if (!mounted || request != _request) return;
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

  Future<void> _switchCompany() async {
    final switched = await context.push<bool>(tallyWorkspacesPath);
    if (!mounted || switched != true) return;
    setState(() {
      _section = null;
      _search.clear();
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loading && _error == null && _connectionId != null) {
      _firstContent.submit('imported-masters', context);
    }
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
    final company = _connections.whereType<Map>().firstOrNull ?? {};
    final sections = [
      (
        Icons.people_outline,
        'Customers',
        'View imported customers and their ledgers',
        customers.length,
        _customers.length
      ),
      (
        Icons.inventory_2_outlined,
        'Stock Items',
        'View imported stock items',
        stock.length,
        _stockTotal
      ),
      (
        Icons.account_tree_outlined,
        'Groups',
        'View and manage ledger groups',
        groups.length,
        _groupTotal
      ),
      (
        Icons.straighten,
        'Units',
        'View imported units of measure',
        units.length,
        _units.length
      ),
    ];
    final section = _section;
    final searching = _search.text.trim().isNotEmpty;
    final search = TextField(
      controller: _search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: section == null
            ? 'Search master data…'
            : switch (section) {
                0 => 'Search customers, GSTIN or group',
                1 => 'Search stock items, unit or group',
                2 => 'Search groups or assignments',
                _ => 'Search units',
              },
        prefixIcon: const Icon(Icons.search),
        suffixIcon: searching
            ? IconButton(
                tooltip: 'Clear search',
                onPressed: () => setState(_search.clear),
                icon: const Icon(Icons.close),
              )
            : null,
      ),
    );
    void back() {
      if (_section != null) {
        setState(() => _section = null);
      } else if (context.canPop()) {
        context.pop();
      } else {
        context.go('/admin/profile/tally');
      }
    }

    return PopScope(
      canPop: _section == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _section != null) back();
      },
      child: TallyPage(
        title: section == null ? 'Imported Masters' : sections[section].$2,
        leading: BackButton(onPressed: back),
        backgroundColor: section == null ? null : const Color(0xFFFFF8F4),
        actions: [
          IconButton(
              tooltip: 'Refresh',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh)),
        ],
        body: _loading && _connectionId == null
            ? LoadingSkeleton(
                layout: section == null
                    ? LoadingSkeletonLayout.masters
                    : LoadingSkeletonLayout.ledger,
                label: 'Loading imported masters',
              )
            : _error != null
                ? Padding(padding: const EdgeInsets.all(16), child: TallyErrorBox(_error!))
                : section != null
                ? Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                        child: _companyBanner(company),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: search,
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: _sectionSummary(section),
                      ),
                      Expanded(
                        child: switch (section) {
                          0 => _customerList(customers),
                          1 => _stockList(stock),
                          2 => _groupList(groups),
                          _ => _unitList(units),
                        },
                      ),
                    ],
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: [
                        TallyCompanyCard(
                            company: company, onTap: _switchCompany),
                        if (company.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          TallyCard(
                              child: TallySyncControl(
                            key: ValueKey(company['id']),
                            connection: Map<String, dynamic>.from(company),
                            compact: true,
                            onCompleted: _load,
                          )),
                        ],
                        const SizedBox(height: 12),
                        search,
                        const SizedBox(height: 12),
                        TallyMetricGrid(maxColumns: 2, children: [
                          for (final (index, (icon, title, _, matches, total))
                              in sections.indexed)
                            TallyMetricCard(
                              icon: icon,
                              horizontal: MediaQuery.sizeOf(context).width /
                                      MediaQuery.textScalerOf(context)
                                          .scale(1) >=
                                  340,
                              label: title,
                              value: tallyCount(searching ? matches : total),
                              onTap: () => setState(() => _section = index),
                            ),
                        ]),
                        const SizedBox(height: 12),
                        TallyCard(
                            padding: EdgeInsets.zero,
                            child: Column(children: [
                              for (final (
                                    index,
                                    (icon, title, caption, matches, _)
                                  ) in sections.indexed) ...[
                                if (index > 0)
                                  const Divider(
                                      height: 1, indent: 16, endIndent: 16),
                                TallyHubRow(
                                  icon: icon,
                                  title: title,
                                  subtitle:
                                      searching ? '$matches matches' : caption,
                                  onTap: () => setState(() => _section = index),
                                ),
                              ],
                            ])),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _companyBanner(Map company) {
    final year = tallyFinancialYear(company);
    return TallyCard(
      color: const Color(0xFFFFF0E3),
      padding: EdgeInsets.zero,
      child: ListTile(
        minVerticalPadding: 10,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        leading: const TallyHubIcon(Icons.storage_outlined, size: 44),
        title: Text(
          tallyText(company['name'], 'Choose a Tally company'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: year == null
            ? null
            : Text(year, style: Theme.of(context).textTheme.bodySmall),
        trailing: const Icon(Icons.expand_more),
        onTap: _switchCompany,
      ),
    );
  }

  Widget _sectionSummary(int section) {
    final unassignedCustomers = _customers.whereType<Map>().where((customer) {
      final groupName = customer['group_name']?.toString();
      final groupId = customer['group']?.toString();
      return (groupName == null || groupName.isEmpty) &&
          (groupId == null || groupId.isEmpty || groupId == '0');
    }).length;
    final metrics = switch (section) {
      0 => [
          (
            Icons.people_outline,
            tallyCount(_customers.length),
            'customers',
            AppColors.primary
          ),
          (Icons.layers_outlined, 'All', 'imported', AppColors.primary),
          (Icons.check_circle_outline, 'Active', null, AppColors.dispatched),
        ],
      1 => [
          (
            Icons.inventory_2_outlined,
            tallyCount(_stockTotal),
            'items',
            AppColors.primary
          ),
          (Icons.layers_outlined, 'Catalog', 'only', AppColors.primary),
          (
            Icons.people_outline,
            tallyCount(_groupTotal),
            'groups',
            AppColors.primary
          ),
        ],
      2 => [
          (
            Icons.account_tree_outlined,
            tallyCount(_groupTotal),
            'groups',
            AppColors.primary
          ),
          (
            Icons.person_off_outlined,
            tallyCount(unassignedCustomers),
            'unassigned',
            AppColors.primary
          ),
          (Icons.layers_outlined, 'All', 'imported', AppColors.primary),
        ],
      _ => [
          (
            Icons.straighten,
            tallyCount(_units.length),
            'units',
            AppColors.primary
          ),
          (Icons.layers_outlined, 'Imported', null, AppColors.primary),
          (Icons.check_circle_outline, 'Available', null, AppColors.dispatched),
        ],
    };

    return Row(
      children: [
        for (final (index, (icon, value, label, color)) in metrics.indexed) ...[
          if (index > 0) const SizedBox(width: 8),
          Expanded(
            child: TallyCard(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
              child: Row(
                children: [
                  Icon(icon, size: 19, color: color),
                  const SizedBox(width: 7),
                  Container(width: 1, height: 30, color: AppColors.cardBorder),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: color == AppColors.dispatched
                                ? color
                                : AppColors.heading,
                          ),
                        ),
                        if (label != null)
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppColors.grayFg,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _statusPill(String label, {bool active = false}) {
    final foreground = active ? const Color(0xFF168027) : AppColors.primary;
    final background =
        active ? const Color(0xFFE5F7E5) : const Color(0xFFFFEFE0);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: foreground,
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
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          final ledgerId = tallyInt(row['ledger']);
          final importStatus = tallyText(row['import_status']).toUpperCase();
          final active = row['is_active'] == true || importStatus == 'ACTIVE';
          final inactive =
              row['is_active'] == false || importStatus == 'INACTIVE';
          final status = active
              ? 'Active'
              : inactive
                  ? 'Inactive'
                  : tallyText(row['import_status'], 'Imported');
          return Container(
            margin: const EdgeInsets.only(bottom: 9),
            child: TallyCard(
              padding: EdgeInsets.zero,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: ledgerId > 0
                    ? () => context.push('/admin/tally/ledger', extra: {
                          'ledger': {
                            'id': ledgerId,
                            'name': row['name'],
                            'expected_customer_id': row['id'],
                          },
                        })
                    : null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tallyText(row['name']),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'GSTIN ${tallyText(row['gst'], 'Not provided')} • ${tallyText(row['group_name'], 'Unassigned')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.grayFg,
                              ),
                            ),
                            const SizedBox(height: 5),
                            _statusPill(status, active: active),
                          ],
                        ),
                      ),
                      const Tooltip(
                        message: 'Open Tally ledger',
                        child:
                            Icon(Icons.chevron_right, color: AppColors.grayFg),
                      ),
                    ],
                  ),
                ),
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
    final showLimit = _stockTotal > _stock.length;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        key: PageStorageKey(('imported-stock', _connectionId)),
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
        itemCount: rows.length + (showLimit ? 1 : 0),
        itemBuilder: (context, index) {
          if (showLimit && index == 0) {
            return const Padding(
              padding: EdgeInsets.only(bottom: 9),
              child: Text(
                'Showing the first 500 imported items. Use search to narrow the list.',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            );
          }
          final row = rows[showLimit ? index - 1 : index];
          return Container(
            margin: const EdgeInsets.only(bottom: 9),
            child: TallyCard(
              padding: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tallyText(row['name']),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            row['catalog_only'] == true
                                ? 'Unit ${tallyText(row['unit'], 'Not provided')}'
                                : 'Unit ${tallyText(row['unit'], 'Not provided')} • HSN ${tallyText(row['hsn'], 'Not provided')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.grayFg,
                            ),
                          ),
                          Text(
                            'Group ${tallyText(row['parent_group'], 'Not provided')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.grayFg,
                            ),
                          ),
                          const SizedBox(height: 4),
                          if (row['catalog_only'] == true)
                            _statusPill('Catalog only')
                          else if (row['verified_at'] != null)
                            const TallyStatusPill('VERIFIED'),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.chevron_right, color: AppColors.grayFg),
                  ],
                ),
              ),
            ),
          );
        },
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
    final hasMore = _groupTotal > _groups.length;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        itemCount: sorted.length + (hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (hasMore && index == 0) {
            return const Padding(
              padding: EdgeInsets.only(bottom: 9),
              child: Text(
                'Showing the first 500 imported groups. Use search to narrow the list.',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            );
          }
          final row = sorted[index - (hasMore ? 1 : 0)];
          final assigned = (row['assigned_agents'] as List<dynamic>? ?? [])
              .map((agent) => (agent['agent_display_name'] ??
                      agent['agent_name'] ??
                      'Agent')
                  .toString())
              .toList();
          return Container(
            margin: const EdgeInsets.only(bottom: 9),
            child: TallyCard(
              padding: EdgeInsets.zero,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => context.push('/admin/tally/group/${row['id']}'),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tallyText(row['path'], tallyText(row['name'])),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              assigned.isEmpty
                                  ? 'Unassigned'
                                  : assigned.join(', '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.grayFg,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      _countPill('${row['customer_count'] ?? 0} customers'),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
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
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          return Container(
            margin: const EdgeInsets.only(bottom: 9),
            child: TallyCard(
              padding: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                child: Row(
                  children: [
                    const TallyHubIcon(Icons.straighten, size: 42),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tallyText(row['name']),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (tallyText(row['formal_name']).isNotEmpty &&
                              tallyText(row['formal_name']) !=
                                  tallyText(row['name']))
                            Text(
                              tallyText(row['formal_name']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.grayFg,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: AppColors.grayFg),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _countPill(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFF4EFED),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 11, color: AppColors.grayFg),
      ),
    );
  }
}
