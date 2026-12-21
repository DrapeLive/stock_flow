import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import '../items/catalogue_sync.dart';
import 'tally_customer_mapping_screen.dart';
import 'tally_financial_panel.dart';
import 'tally_sync_control.dart';
import 'tally_ui.dart';
import 'tally_stock_master_configuration_screen.dart';

class TallyDataViewerScreen extends ConsumerStatefulWidget {
  const TallyDataViewerScreen({super.key});
  @override
  ConsumerState<TallyDataViewerScreen> createState() =>
      _TallyDataViewerScreenState();
}

class _TallyDataViewerScreenState extends ConsumerState<TallyDataViewerScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _searchController = TextEditingController();
  int _selectedConnection = 0;
  bool? _ledgerMapped;
  int? _selectedGroup;
  int? _selectedAgent;
  List<dynamic> _connections = [];
  List<dynamic> _agents = [];

  Map<String, dynamic> _groupsData = {};
  Map<String, dynamic> _ledgersData = {};
  Map<String, dynamic> _syncRunsData = {};
  Map<String, dynamic> _outstandingData = {};
  Map<String, dynamic> _outstandingCustomersData = {};
  Map<String, dynamic> _vouchersData = {};
  Map<String, dynamic> _invoiceJobsData = {};
  Map<String, dynamic> _overviewData = {};
  bool _loading = true;
  String? _error;

  final int _pageSize = 50;
  int _loadRevision = 0;
  int _ledgerPage = 1;
  int _ledgerRequest = 0;
  bool _ledgerLoading = false;
  String _ledgerSearch = '';
  Timer? _ledgerRefresh;
  Timer? _retainedExpiry;
  bool _checkingLedgerPublication = false;
  String? _ledgerPublication;
  bool _vouchersDirty = false;
  int _voucherRead = 0;
  int _voucherPage = 1;
  bool _voucherLoading = false;
  String _voucherSearch = '';
  Timer? _voucherRefresh;
  bool _outstandingDirty = false;
  int _outstandingRead = 0;
  Timer? _outstandingRefresh;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 8, vsync: this);
    _tabController.addListener(_watchLedgerPublications);
    _tabController.addListener(_refreshVisibleVouchers);
    _tabController.addListener(_refreshVisibleOutstanding);
    SyncSignals.instance.vouchers.addListener(_onVoucherPublication);
    SyncSignals.instance.financial.addListener(_onOutstandingPublication);
    ApiClient.commercialReadRevision.addListener(_scopeChanged);
    CatalogueSync.ledgerGroups.directoryRevision.addListener(_loadGroups);
    CatalogueSync.ledgerMasters.directoryRevision
        .addListener(_onLedgerProjection);
    _loadConnections();
    _loadAllTabs();
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_scopeChanged);
    CatalogueSync.ledgerGroups.directoryRevision.removeListener(_loadGroups);
    CatalogueSync.ledgerMasters.directoryRevision
        .removeListener(_onLedgerProjection);
    SyncSignals.instance.vouchers.removeListener(_onVoucherPublication);
    SyncSignals.instance.financial.removeListener(_onOutstandingPublication);
    _ledgerRefresh?.cancel();
    _voucherRefresh?.cancel();
    _outstandingRefresh?.cancel();
    _retainedExpiry?.cancel();
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadConnections() async {
    final scope = ApiClient.commercialReadRevision.value;
    try {
      final res = await repos.tally.connections();
      if (!mounted || scope != ApiClient.commercialReadRevision.value) return;
      setState(() {
        _connections = res;
      });
      _watchLedgerPublications();
    } catch (e) {
      // ignore
    }
  }

  void _watchLedgerPublications() {
    if (_tabController.index != 1 || _connections.isEmpty) {
      _ledgerRefresh?.cancel();
      _ledgerRefresh = null;
      return;
    }
    _ledgerRefresh ??= Timer.periodic(
        const Duration(seconds: 15), (_) => _checkLedgerPublication());
  }

  void _onLedgerProjection() {
    if (!_loading && _ledgerPage == 1) {
      unawaited(_loadLedgers(retainOnFailure: true));
    }
  }

  Future<void> _checkLedgerPublication() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        !ApiClient.hasToken ||
        _checkingLedgerPublication ||
        _loading ||
        _ledgerLoading ||
        ApiClient.commercialRefreshPending ||
        (state != null && state != AppLifecycleState.resumed) ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    _checkingLedgerPublication = true;
    final revision = _loadRevision;
    try {
      final status = await repos.tally.syncRuns(
        connectionId: _selectedConnection > 0 ? _selectedConnection : null,
        status: 'COMPLETED',
        pageSize: 1,
      );
      if (!mounted || revision != _loadRevision || _tabController.index != 1) {
        return;
      }
      final rows = status['results'] as List?;
      final latest = rows != null && rows.isNotEmpty && rows.first is Map
          ? (rows.first as Map)['sync_id']
          : null;
      if (latest is String && latest != _ledgerPublication) {
        final refreshed = await _loadLedgers(retainOnFailure: true);
        if (mounted && revision == _loadRevision && refreshed) {
          _ledgerPublication = latest;
        }
      }
    } catch (_) {
      // The current list stays usable while a background status check fails.
    } finally {
      _checkingLedgerPublication = false;
    }
  }

  Future<void> _loadAllTabs() async {
    final revision = ++_loadRevision;
    final scope = ApiClient.commercialReadRevision.value;
    bool current() =>
        mounted &&
        revision == _loadRevision &&
        scope == ApiClient.commercialReadRevision.value;
    setState(() {
      _loading = true;
      _error = null;
      _ledgerPage = 1;
      _ledgerLoading = false;
      _ledgerSearch = '';
      _voucherLoading = false;
    });
    final connectionId = _selectedConnection > 0 ? _selectedConnection : null;
    final errors = <String>[];
    String? networkError;
    void loadError(String label, Object error) {
      final problem = ApiClient.mapError(error);
      if (problem.isNetwork) {
        networkError ??= problem.message;
      } else {
        errors.add('$label: ${problem.message}');
      }
    }

    Future<void> load(
      String label,
      Future<Map<String, dynamic>> Function() fetch,
      void Function(Map<String, dynamic>) store,
    ) async {
      try {
        final data = await fetch();
        if (current()) store(data);
      } catch (e) {
        loadError(label, e);
      }
    }

    // A failed endpoint must not hide data returned by the other endpoints.
    await Future.wait([
      load('Overview', () => repos.tally.overview(),
          (data) => _overviewData = data),
      load(
          'Groups',
          () => repos.tally.groups(
              connectionId: connectionId, pageSize: 500, preferRetained: true),
          (data) => _groupsData = data),
      (() async {
        try {
          final agents = await repos.tally.agents();
          if (current()) _agents = agents;
        } catch (e) {
          loadError('Agents', e);
        }
      })(),
      load(
          'Ledgers',
          () => repos.tally.ledgers(
              connectionId: connectionId,
              pageSize: _pageSize,
              preferRetained: true),
          (data) => _ledgersData = data),
      load(
          'Sync history',
          () => repos.tally.syncRuns(connectionId: connectionId, pageSize: 500),
          (data) => _syncRunsData = data),
      load(
          'Outstanding totals',
          () => repos.tally.outstandingSummary(connectionId: connectionId),
          (data) => _outstandingData = data),
      load(
          'Outstanding customers',
          () => repos.tally
              .outstandingCustomers(connectionId: connectionId, pageSize: 500),
          (data) => _outstandingCustomersData = data),
      load(
          'Vouchers',
          () => repos.tally.vouchers(connectionId: connectionId,
              search: _voucherSearch, pageSize: _pageSize),
          (data) {
            _voucherPage = 1;
            _vouchersData = data;
          }),
      load('Invoice sync', () => repos.tally.invoiceSyncJobs(pageSize: 500),
          (data) => _invoiceJobsData = data),
    ]);
    if (!current()) return;
    setState(() {
      final retained = [_groupsData, _ledgersData, _vouchersData]
          .any((data) => data.containsKey('_retained_until'));
      _error = errors.isNotEmpty
          ? errors.join('\n')
          : retained
              ? null
              : networkError;
      _loading = false;
    });
    _watchRetainedExpiry();
    _refreshVisibleOutstanding();
    _refreshVisibleVouchers();
  }

  void _watchRetainedExpiry() {
    _retainedExpiry?.cancel();
    final expiries = [_groupsData, _ledgersData, _vouchersData]
        .map((data) => data['_retained_until'])
        .whereType<int>()
        .toList()
      ..sort();
    if (expiries.isEmpty) return;
    final delay = expiries.first - DateTime.now().millisecondsSinceEpoch;
    _retainedExpiry = Timer(Duration(milliseconds: delay < 0 ? 0 : delay), () {
      if (!mounted) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      bool expired(Map<String, dynamic> data) =>
          (data['_retained_until'] as int? ?? now + 1) <= now;
      setState(() {
        if (expired(_groupsData)) _groupsData = {};
        if (expired(_ledgersData)) _ledgersData = {};
        if (expired(_vouchersData)) _vouchersData = {};
      });
      _watchRetainedExpiry();
    });
  }

  Future<void> _loadGroups() async {
    final revision = _loadRevision;
    try {
      final query = _searchController.text.trim();
      final res = await repos.tally.groups(
        connectionId: _selectedConnection > 0 ? _selectedConnection : null,
        search: query.isEmpty ? null : query,
        pageSize: _pageSize,
        preferRetained: true,
      );
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _groupsData = res;
      });
      _watchRetainedExpiry();
    } catch (e) {
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _error = e.toString();
      });
    }
  }

  Future<bool> _loadLedgers(
      {bool append = false, bool retainOnFailure = false}) async {
    if (append && (_ledgerLoading || _ledgersData['next'] == null))
      return false;
    final revision = _loadRevision;
    final request = ++_ledgerRequest;
    final page = append ? _ledgerPage + 1 : 1;
    bool current() =>
        mounted && revision == _loadRevision && request == _ledgerRequest;
    setState(() {
      _ledgerLoading = true;
      if (!append && !retainOnFailure) {
        _ledgersData = {};
        _ledgerSearch = _searchController.text.trim();
      }
    });
    try {
      final res = await repos.tally.ledgers(
        connectionId: _selectedConnection > 0 ? _selectedConnection : null,
        search: _ledgerSearch.isEmpty ? null : _ledgerSearch,
        page: page,
        pageSize: _pageSize,
        mapped: _ledgerMapped,
        groupId: _selectedGroup,
        agentId: _selectedAgent,
        preferRetained: true,
      );
      if (!current()) return false;
      setState(() {
        _ledgerPage = page;
        _ledgersData = append
            ? {
                ...res,
                'results': [
                  ...(_ledgersData['results'] as List? ?? []),
                  ...?(res['results'] as List?),
                ],
              }
            : res;
      });
      _watchRetainedExpiry();
      return true;
    } catch (e) {
      if (current() && !retainOnFailure) {
        setState(() => _error = ApiClient.mapError(e).message);
      }
      return false;
    } finally {
      if (current()) setState(() => _ledgerLoading = false);
    }
  }

  void _onVoucherPublication() {
    _vouchersDirty = true;
    _refreshVisibleVouchers();
  }

  void _refreshVisibleVouchers() {
    if (!_vouchersDirty ||
        _loading ||
        _tabController.index != 2 ||
        _voucherRefresh != null ||
        ApiClient.commercialRefreshPending) {
      return;
    }
    _voucherRefresh = Timer(const Duration(milliseconds: 125), () {
      _voucherRefresh = null;
      if (!mounted ||
          _loading ||
          _tabController.index != 2 ||
          ApiClient.commercialRefreshPending) {
        return;
      }
      _vouchersDirty = false;
      unawaited(_loadVouchers(background: true));
    });
  }

  Future<void> _loadVouchers({bool background = false, bool append = false}) async {
    if (append && (_loading || _voucherLoading || _vouchersData['next'] == null)) {
      return;
    }
    final revision = _loadRevision;
    final read = ++_voucherRead;
    final page = append ? _voucherPage + 1 : 1;
    final query = !append && !background
        ? _searchController.text.trim()
        : _voucherSearch;
    bool current() => mounted && revision == _loadRevision && read == _voucherRead;
    setState(() {
      _voucherLoading = true;
      if (query != _voucherSearch) {
        _voucherSearch = query;
        _voucherPage = 1;
        _vouchersData = {};
      }
    });
    try {
      final res = await repos.tally.vouchers(
        connectionId: _selectedConnection > 0 ? _selectedConnection : null,
        search: query.isEmpty ? null : query,
        page: page,
        pageSize: _pageSize,
      );
      if (!current()) return;
      if (append && res['count'] != _vouchersData['count']) {
        await _loadVouchers(background: true);
        return;
      }
      setState(() {
        _voucherPage = page;
        _vouchersData = append ? {
          ...res,
          'results': [
            ...(_vouchersData['results'] as List? ?? []),
            ...?(res['results'] as List?),
          ],
        } : res;
      });
      _watchRetainedExpiry();
    } catch (e) {
      if (!current()) return;
      final problem = ApiClient.mapError(e);
      final denied = problem.statusCode == 401 || problem.statusCode == 403 ||
          problem.statusCode == 409;
      if (background && !denied) return;
      setState(() {
        if (denied) _vouchersData = {};
        _error = problem.message;
      });
    } finally {
      if (current()) setState(() => _voucherLoading = false);
    }
  }

  void _scopeChanged() {
    final revision = ++_loadRevision;
    scheduleMicrotask(() {
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _selectedConnection = 0;
        _connections = [];
        _agents = [];
        _invoiceJobsData = {};
        _clearFilteredData();
        _loading = false;
        _error = null;
      });
      _watchLedgerPublications();
      if (ApiClient.hasToken && !ApiClient.commercialRefreshPending) {
        _loadConnections();
        _loadAllTabs();
      }
    });
  }

  void _clearFilteredData() {
    _voucherRefresh?.cancel();
    _voucherRefresh = null;
    _vouchersDirty = false;
    _retainedExpiry?.cancel();
    _searchController.clear();
    _selectedGroup = null;
    _selectedAgent = null;
    _ledgerMapped = null;
    _groupsData = {};
    _ledgersData = {};
    _ledgerPage = 1;
    _ledgerLoading = false;
    _syncRunsData = {};
    _outstandingData = {};
    _outstandingCustomersData = {};
    _vouchersData = {};
    _voucherPage = 1;
    _voucherLoading = false;
    _voucherSearch = '';
    _overviewData = {};
    _ledgerPublication = null;
  }

  void _selectConnection(int? value) {
    setState(() => _selectedConnection = value ?? 0);
    _clearFilteredData();
    _loadAllTabs();
  }

  Widget _buildConnectionSelector() {
    return DropdownButtonFormField<int>(
      value: _selectedConnection,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Tally company',
        isDense: true,
      ),
      items: [
        const DropdownMenuItem(value: 0, child: Text('All Connections')),
        ..._connections.map(
          (connection) => DropdownMenuItem(
            value: connection['id'] as int,
            child: Text(connection['name']?.toString() ??
                'Connection ${connection['id']}'),
          ),
        ),
      ],
      onChanged: _selectConnection,
    );
  }

  Map<String, dynamic>? _outstandingForLedger(dynamic ledgerId) {
    final results =
        _outstandingCustomersData['results'] as List<dynamic>? ?? [];
    for (final item in results) {
      final line = item as Map<String, dynamic>;
      if (line['ledger'] == ledgerId) return line;
    }
    return null;
  }

  Widget _buildGroupsTab() {
    final results = _groupsData['results'] as List<dynamic>? ?? [];
    final count = _groupsData['count'] as int? ?? 0;

    return Column(
      children: [
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: 'Search groups...',
            prefixIcon: const Icon(Icons.search, size: 18),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () {
                      _searchController.clear();
                      _loadGroups();
                    },
                  )
                : null,
          ),
          onSubmitted: (_) => _loadGroups(),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: results.isEmpty
              ? const Center(child: Text('No groups found'))
              : ListView.separated(
                  itemCount: results.length,
                  separatorBuilder: (c, i) => const Divider(height: 1),
                  itemBuilder: (c, i) {
                    final g = results[i] as Map<String, dynamic>;
                    return ListTile(
                      onTap: () => context.push(
                        '/admin/tally/group/${g['id']}',
                      ),
                      leading: Icon(Icons.folder, color: Colors.blue[900]),
                      title: Text(g['name']?.toString() ?? '',
                          style: const TextStyle(fontWeight: FontWeight.w500)),
                      subtitle: Text(
                          'Path: ${g['path'] ?? ''} • ${g['connection_name'] ?? ''}',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey)),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.person_outline, size: 14),
                              const SizedBox(width: 2),
                              Text('${g['assignment_count'] ?? 0}',
                                  style: const TextStyle(fontSize: 12)),
                            ],
                          ),
                          Text('depth ${g['depth'] ?? 0}',
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    );
                  },
                ),
        ),
        if (count > results.length)
          Padding(
            padding: const EdgeInsets.all(16),
            child: ElevatedButton(
              onPressed: () {
                _loadGroups();
              },
              child: const Text('Load more'),
            ),
          ),
      ],
    );
  }

  Widget _buildLedgersTab() {
    final results = _ledgersData['results'] as List<dynamic>? ?? [];
    final count = _ledgersData['count'] as int? ?? 0;

    return Column(
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            SizedBox(
              width: 188,
              child: DropdownButton<bool?>(
                isExpanded: true,
                value: _ledgerMapped,
                hint: const Text('Mapping'),
                items: const [
                  DropdownMenuItem<bool?>(value: null, child: Text('All')),
                  DropdownMenuItem(value: true, child: Text('Linked')),
                  DropdownMenuItem(value: false, child: Text('Unlinked')),
                ],
                onChanged: (value) {
                  setState(() => _ledgerMapped = value);
                  _loadLedgers();
                },
              ),
            ),
            SizedBox(
              width: 188,
              child: DropdownButton<int?>(
                isExpanded: true,
                value: _selectedGroup,
                hint: const Text('Group'),
                items: [
                  const DropdownMenuItem<int?>(
                      value: null, child: Text('All groups')),
                  ...((_groupsData['results'] as List<dynamic>? ?? [])
                      .map((raw) => DropdownMenuItem<int?>(
                            value: raw['id'] as int,
                            child: Text(raw['name'].toString(),
                                overflow: TextOverflow.ellipsis),
                          ))),
                ],
                onChanged: (value) {
                  setState(() => _selectedGroup = value);
                  _loadLedgers();
                },
              ),
            ),
            SizedBox(
              width: 188,
              child: DropdownButton<int?>(
                isExpanded: true,
                value: _selectedAgent,
                hint: const Text('Agent'),
                items: [
                  const DropdownMenuItem<int?>(
                      value: null, child: Text('All agents')),
                  ..._agents.map((raw) => DropdownMenuItem<int?>(
                        value: raw['id'] as int,
                        child: Text(
                            raw['display_name']?.toString() ??
                                raw['username'].toString(),
                            overflow: TextOverflow.ellipsis),
                      )),
                ],
                onChanged: (value) {
                  setState(() => _selectedAgent = value);
                  _loadLedgers();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: 'Search ledgers...',
            prefixIcon: const Icon(Icons.search, size: 18),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () {
                      _searchController.clear();
                      _loadLedgers();
                    },
                  )
                : null,
          ),
          onSubmitted: (_) => _loadLedgers(),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _ledgerLoading && results.isEmpty
              ? const LoadingSkeleton(layout: LoadingSkeletonLayout.ledger)
              : results.isEmpty
                  ? const Center(child: Text('No ledgers found'))
                  : ListView.separated(
                      itemCount: results.length,
                      separatorBuilder: (c, i) => const Divider(height: 1),
                      itemBuilder: (c, i) {
                        final l = results[i] as Map<String, dynamic>;
                        final customer = l['customer_name'] as String?;
                        return ListTile(
                          onTap: () => context.push(
                            '/admin/tally/ledger',
                            extra: {
                              'ledger': l,
                              'outstanding': _outstandingForLedger(l['id']),
                            },
                          ),
                          leading: Icon(Icons.account_tree,
                              color: Colors.green[900]),
                          title: Text(l['name']?.toString() ?? '',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w500)),
                          subtitle: Text(
                              'Group: ${l['group_path'] ?? ''} ${customer != null ? '→ Customer: $customer' : ''}',
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.grey)),
                          trailing: Icon(
                            l['is_customer'] == true
                                ? Icons.check_circle
                                : Icons.circle,
                            color: l['is_customer'] == true
                                ? Colors.green
                                : Colors.grey,
                            size: 20,
                          ),
                        );
                      },
                    ),
        ),
        if (count > 0)
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.center,
            children: [
              Text('${results.length} of $count ledgers'),
              if (_ledgersData['next'] != null)
                TextButton(
                  onPressed:
                      _ledgerLoading ? null : () => _loadLedgers(append: true),
                  child: Text(_ledgerLoading ? 'Loading…' : 'Load more'),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildVouchersTab() {
    final results = _vouchersData['results'] as List<dynamic>? ?? [];
    final count = _vouchersData['count'] as int? ?? 0;
    final attempt =
        _vouchersData['latest_voucher_capture'] as Map<String, dynamic>?;
    final message =
        switch (attempt?['diagnostic'] ?? attempt?['completeness']) {
      'voucher_identity_unverified' ||
      'bill_identity_unverified' ||
      'ledger_attribution_unverified' =>
        'Verify the source voucher, ledger, and bill identities.',
      'currency_unverified' =>
        'Verify the currency on each posting and allocation.',
      'allocation_unverified' =>
        'Verify the allocation evidence and party posting amount.',
      'UNSUPPORTED' => 'Voucher verification requires a supported XML capture.',
      _ when attempt?['status'] == 'FAILED' =>
        'The latest voucher capture failed. Previously published history is retained.',
      _ when attempt?['status'] == 'RUNNING' =>
        'The latest voucher capture is still staging.',
      _ when (attempt?['held_count'] as int? ?? 0) > 0 =>
        'Some voucher evidence requires review.',
      _ => null,
    };

    return Column(
      children: [
        if (message != null)
          ListTile(
              leading: const Icon(Icons.info_outline), title: Text(message)),
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: 'Search vouchers...',
            prefixIcon: const Icon(Icons.search, size: 18),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () {
                      _searchController.clear();
                      _loadVouchers();
                    },
                  )
                : null,
          ),
          onSubmitted: (_) => _loadVouchers(),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: results.isEmpty
              ? Center(child: Text(_voucherLoading
                  ? 'Loading vouchers…'
                  : _vouchersData.containsKey('count')
                      ? 'No vouchers found'
                      : 'Voucher history is unavailable'))
              : ListView.separated(
                  itemCount: results.length,
                  separatorBuilder: (c, i) => const Divider(height: 1),
                  itemBuilder: (c, i) {
                    final v = results[i] as Map<String, dynamic>;
                    final voucherNum =
                        v['voucher_number']?.toString().isNotEmpty == true
                            ? v['voucher_number'].toString()
                            : v['external_id']?.toString() ?? 'Voucher';
                    return ListTile(
                      onTap: () => context.push(
                        '/admin/tally/voucher/${v['id']}',
                        extra: v,
                      ),
                      leading: Icon(
                        v['is_cancelled'] == true
                            ? Icons.cancel
                            : Icons.receipt_long,
                        color: v['is_cancelled'] == true
                            ? Colors.red
                            : Colors.indigo[900],
                      ),
                      title: Text(voucherNum,
                          style: const TextStyle(fontWeight: FontWeight.w500)),
                      subtitle: Text(
                          '${v['voucher_type'] ?? ''} • ${v['party_ledger_name'] ?? ''} • ${v['voucher_date'] ?? ''}',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey)),
                      trailing: const Icon(Icons.chevron_right),
                    );
                  },
                ),
        ),
        if (count > 0)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${results.length} of $count vouchers'),
                if (_vouchersData['next'] != null)
                  ElevatedButton(
                    onPressed: _voucherLoading ? null : () => _loadVouchers(append: true),
                    child: Text(_voucherLoading ? 'Loading…' : 'Load more'),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSyncRunsTab() {
    final results = _syncRunsData['results'] as List<dynamic>? ?? [];
    final count = _syncRunsData['count'] as int? ?? 0;

    return Column(
      children: [
        const SizedBox(height: 8),
        Expanded(
          child: results.isEmpty
              ? const Center(child: Text('No sync runs'))
              : ListView.separated(
                  itemCount: results.length,
                  separatorBuilder: (c, i) => const Divider(height: 1),
                  itemBuilder: (c, i) {
                    final r = results[i] as Map<String, dynamic>;
                    final status = r['status'] as String?;
                    final color = status == 'COMPLETED'
                        ? Colors.green
                        : status == 'FAILED'
                            ? Colors.red
                            : Colors.orange;
                    return ListTile(
                      leading: Icon(Icons.sync, color: color),
                      title: Text(
                          r['sync_id']?.toString().substring(0, 8) ?? 'Sync',
                          style: const TextStyle(fontWeight: FontWeight.w500)),
                      subtitle: Text(
                          'Started: ${r['started_at'] ?? ''} • Ledgers: ${r['received_ledger_count'] ?? 0}/${r['total_ledger_count'] ?? 0}'),
                      trailing: Chip(
                        label: Text(status ?? 'Unknown',
                            style: const TextStyle(color: Colors.white)),
                        backgroundColor: color,
                      ),
                    );
                  },
                ),
        ),
        if (count > results.length)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('$count total records'),
          ),
      ],
    );
  }

  Widget _buildOverview() {
    final cards = <TallyMetricCard>[
      TallyMetricCard(
          label: 'Total groups',
          value:
              '${_overviewData['group_count'] ?? _groupsData['count'] ?? '—'}'),
      TallyMetricCard(
          label: 'Total ledgers',
          value:
              '${_overviewData['ledger_count'] ?? _ledgersData['count'] ?? '—'}'),
      TallyMetricCard(
          label: 'Linked customers',
          value: '${_overviewData['linked_customer_count'] ?? '—'}'),
      TallyMetricCard(
          label: 'Unmatched ledgers',
          value: '${_overviewData['unmatched_customer_count'] ?? '—'}'),
      TallyMetricCard(
          label: 'Total vouchers',
          value:
              '${_overviewData['voucher_count'] ?? _vouchersData['count'] ?? '—'}'),
      TallyMetricCard(
          label: 'Outstanding', value: _financialRollup(_overviewData)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_overviewData['is_stale'] == true)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Sync data is stale',
                style: TextStyle(color: Colors.orange)),
          ),
        TallyMetricGrid(children: cards),
        const SizedBox(height: 12),
        if (_connections.isNotEmpty)
          DropdownButtonFormField<int>(
              value: _selectedConnection,
              isExpanded: true,
              decoration:
                  const InputDecoration(labelText: 'Tally company for sync'),
              items: [
                const DropdownMenuItem(
                    value: 0, child: Text('Select a company to sync')),
                ..._connections.map((c) => DropdownMenuItem<int>(
                    value: c['id'] as int,
                    child: Text(c['name'].toString(),
                        overflow: TextOverflow.ellipsis)))
              ],
              onChanged: (id) {
                setState(() => _selectedConnection = id ?? 0);
                _clearFilteredData();
                _loadAllTabs();
              }),
        if (_selectedConnection > 0)
          TallySyncControl(
              key: ValueKey(_selectedConnection),
              connection: Map<String, dynamic>.from(_connections
                  .firstWhere((c) => c['id'] == _selectedConnection) as Map),
              onCompleted: _loadAllTabs),
      ],
    );
  }

  Widget _buildInvoiceSyncTab() {
    final jobs = _invoiceJobsData['results'] as List<dynamic>? ?? const [];
    if (jobs.isEmpty) {
      return const Center(child: Text('No invoice sync jobs'));
    }
    return ListView.builder(
      itemCount: jobs.length,
      itemBuilder: (context, index) {
        final job = jobs[index] as Map<String, dynamic>;
        final status = job['outbound_writes_enabled'] == false
            ? 'OUTBOUND_WRITES_DISABLED'
            : (job['status']?.toString() ?? 'UNKNOWN');
        final retryable = status == 'FAILED' || status == 'NEEDS_REVIEW';
        return TallyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TallySectionTitle(job['invoice_number']?.toString() ?? 'Invoice'),
              Text(
                  '${job['customer_name'] ?? ''} · ${job['ledger_name'] ?? 'Mapping Required'}'),
              const SizedBox(height: 4),
              TallyStatusPill(status),
              Wrap(
                spacing: 4,
                children: [
                  IconButton(
                    tooltip: 'Validate for Tally',
                    icon: const Icon(Icons.fact_check_outlined),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        final result = await repos.tally
                            .validateInvoiceSync(job['id'] as int);
                        if (!mounted) return;
                        messenger.showSnackBar(
                          SnackBar(
                              content: Text(
                            result['status'] == 'VALID'
                                ? 'Validation passed. No voucher was created.'
                                : 'Validation failed: ${(result['missing'] as List<dynamic>? ?? []).join(', ')}',
                          )),
                        );
                      } catch (e) {
                        if (!mounted) return;
                        messenger.showSnackBar(
                          SnackBar(
                              content: Text(ApiClient.mapError(e).message)),
                        );
                      }
                    },
                  ),
                  if (retryable)
                    IconButton(
                      tooltip: 'Retry',
                      icon: const Icon(Icons.refresh),
                      onPressed: () async {
                        await repos.tally.retryInvoiceSync(job['id'] as int);
                        _loadAllTabs();
                      },
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  String _financialRollup(Map<String, dynamic> data) {
    final coverage = tallyReceivablesCoverageText(data['receivables_coverage']);
    if (coverage != null) return coverage;
    final totals = data['totals_by_currency'] as List<dynamic>? ?? [];
    if (totals.isEmpty) {
      return data['availability'] == 'VERIFIED_EMPTY'
          ? 'Verified capture contains no records'
          : 'Financial data unavailable';
    }
    return totals
        .map((entry) =>
            "${entry['currency']} ${entry['receivable']} receivable · ${entry['credit']} credit")
        .join('\n');
  }

  void _onOutstandingPublication() {
    _outstandingDirty = true;
    _refreshVisibleOutstanding();
  }

  void _refreshVisibleOutstanding() {
    if (!_outstandingDirty || _loading || _tabController.index != 4) return;
    _outstandingRefresh?.cancel();
    _outstandingRefresh = Timer(const Duration(milliseconds: 250), () async {
      if (!mounted ||
          _loading ||
          _tabController.index != 4 ||
          ApiClient.commercialRefreshPending) {
        return;
      }
      final revision = _loadRevision;
      final request = ++_outstandingRead;
      _outstandingDirty = false;
      try {
        final summary = await repos.tally.outstandingSummary(
          connectionId: _selectedConnection > 0 ? _selectedConnection : null,
        );
        if (mounted &&
            revision == _loadRevision &&
            request == _outstandingRead &&
            !_outstandingDirty) {
          setState(() => _outstandingData = summary);
        }
      } catch (_) {
        if (mounted && revision == _loadRevision && request == _outstandingRead) {
          _outstandingDirty = true;
        }
      }
    });
  }

  Widget _buildOutstandingTab() {
    final results =
        _outstandingCustomersData['results'] as List<dynamic>? ?? [];
    final count = _outstandingCustomersData['count'] as int? ?? 0;
    final isStale = _outstandingData['is_stale'] as bool? ?? false;
    final attempt = _outstandingData['latest_attempt'] as Map<String, dynamic>?;
    final diagnostic =
        switch (attempt?['diagnostic'] ?? attempt?['completeness']) {
      'currency_unverified' =>
        'Verify the accounting currency before publishing.',
      'sign_unverified' => 'Verify the source sign and balance classification.',
      'invalid_financial_batch' =>
        'The latest capture contains missing or invalid amounts.',
      'ledger_attribution_unverified' =>
        'Verify the customer and source ledger association.',
      'unverified_company' => 'Verify the company identity for this capture.',
      'UNSUPPORTED' =>
        'This transport cannot verify financial data. Use verified XML.',
      'INCOMPLETE' ||
      'AMBIGUOUS' =>
        'The latest capture requires complete provider evidence.',
      'FAILED' => 'The latest financial capture failed.',
      _ when attempt?['status'] == 'FAILED' =>
        'The latest financial synchronization failed.',
      _ when attempt?['transport_complete'] == false =>
        'The latest capture has missing batches.',
      _ => null,
    };

    return Column(
      children: [
        TallyFinancialPanel(
            connectionId: _selectedConnection > 0 ? _selectedConnection : null),
        ListTile(
          leading: Icon(Icons.account_balance_wallet, color: Colors.blue[900]),
          title: const Text('Totals',
              style: TextStyle(fontWeight: FontWeight.w900)),
          subtitle: Text(_financialRollup(_outstandingData),
              style: const TextStyle(fontSize: 14)),
        ),
        if (diagnostic != null)
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(diagnostic),
            subtitle: _outstandingData['has_current_snapshot'] == true
                ? const Text('Showing the last verified snapshot.')
                : null,
          ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Bill-wise information unavailable'),
        ),
        const Divider(height: 1),
        if (isStale)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ListTile(
              tileColor: Colors.red[50],
              leading: const Icon(Icons.warning, color: Colors.red),
              title: const Text('Data is stale - last sync overdue',
                  style: TextStyle(color: Colors.red)),
            ),
          ),
        if (_outstandingData['has_current_snapshot'] == true &&
            _outstandingData['is_stale'] == null)
          const ListTile(title: Text('Financial freshness is unknown')),
        const SizedBox(height: 8),
        Expanded(
          child: results.isEmpty
              ? const Center(
                  child: Text('No verified customer balances to display'))
              : ListView.separated(
                  itemCount: results.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final line = results[index] as Map<String, dynamic>;
                    final customerName = line['customer_name'] as String?;
                    return ListTile(
                      leading: Icon(
                        line['customer'] != null
                            ? Icons.person
                            : Icons.description,
                        color: Colors.blueGrey[700],
                      ),
                      title: Text(line['ledger_name']?.toString() ?? 'Ledger',
                          style: const TextStyle(fontWeight: FontWeight.w500)),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${line['group_path'] ?? ''}'
                            '${customerName != null ? ' · Mapped: $customerName' : ''}'
                            ' · Synced: ${line['last_synced_at'] ?? line['snapshot_at'] ?? ''}',
                          ),
                          const SizedBox(height: 4),
                          Text(
                              "Receivable · ${line['currency']} ${line['receivable_amount'] ?? '—'}"),
                          Text(
                              "Credit · ${line['currency']} ${line['credit_amount'] ?? '—'}"),
                        ],
                      ),
                    );
                  },
                ),
        ),
        if (count > results.length)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('Showing ${results.length} of $count records'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return TallyPage(
      title: 'Tally Data Browser',
      leading: BackButton(
        onPressed: () => context.canPop()
            ? context.pop()
            : context.go('/admin/profile/tally'),
      ),
      actions: [
        IconButton(
          tooltip: 'Refresh Tally data',
          icon: const Icon(Icons.refresh),
          onPressed: _loading
              ? null
              : () {
                  _loadConnections();
                  _loadAllTabs();
                },
        ),
      ],
      body: _loading &&
              _overviewData.isEmpty &&
              _groupsData.isEmpty &&
              _ledgersData.isEmpty &&
              _vouchersData.isEmpty &&
              _outstandingData.isEmpty
          ? const LoadingSkeleton(layout: LoadingSkeletonLayout.dashboard)
          : NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildConnectionSelector(),
                        const SizedBox(height: 12),
                        _buildOverview(),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          TallyErrorBox(_error!),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              body: Column(children: [
                TabBar(
                  controller: _tabController,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelStyle: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 13),
                  indicatorSize: TabBarIndicatorSize.label,
                  tabs: const [
                    Tab(text: 'Groups'),
                    Tab(text: 'Ledgers'),
                    Tab(text: 'Vouchers'),
                    Tab(text: 'Sync History'),
                    Tab(text: 'Outstanding'),
                    Tab(text: 'Mapping'),
                    Tab(text: 'Invoice Sync'),
                    Tab(text: 'Stock Masters'),
                  ],
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildGroupsTab(),
                        _buildLedgersTab(),
                        _buildVouchersTab(),
                        _buildSyncRunsTab(),
                        _buildOutstandingTab(),
                        TallyCustomerMappingScreen(
                          connectionId: _selectedConnection > 0
                              ? _selectedConnection
                              : null,
                        ),
                        _buildInvoiceSyncTab(),
                        TallyStockMasterConfigurationScreen(
                          connectionId: _selectedConnection > 0
                              ? _selectedConnection
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ]),
            ),
    );
  }
}
