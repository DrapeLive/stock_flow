import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/cache/app_cache.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/perf.dart';
import '../../core/utils/text_symbols.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../providers.dart';
import '../../shared/admin_shell.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/widgets.dart';
import '../items/catalogue_sync.dart';

enum _UsersTab { customers, agents }

/// Mirrors `app/(admin)/admin/users/page.tsx` — tabbed Customers / Agents
/// lists (Admins tab omitted: superuser-only).
class UsersScreen extends ConsumerStatefulWidget {
  const UsersScreen({super.key});

  @override
  ConsumerState<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends ConsumerState<UsersScreen> {
  _UsersTab _tab = _UsersTab.customers;

  @override
  void initState() {
    super.initState();
    final saved = AppCache.prefs.get('adminUsersActiveTab') as String?;
    _tab = saved == 'Agents' ? _UsersTab.agents : _UsersTab.customers;
  }

  void _select(_UsersTab t) {
    setState(() => _tab = t);
    AppCache.prefs.put(
        'adminUsersActiveTab', t == _UsersTab.agents ? 'Agents' : 'Customers');
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(sessionProvider.select((s) => s?.user.role == 'AGENT'))) {
      return const AdminScaffold(
        activePath: '/admin/users',
        body: _CustomersTab(),
      );
    }
    return AdminScaffold(
      activePath: '/admin/users',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Row(
                children: [
                  for (final t in _UsersTab.values)
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => _select(t),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _tab == t ? AppColors.primary : Colors.transparent,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            t == _UsersTab.customers ? 'Customers' : 'Agents',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: _tab == t ? Colors.white : AppColors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _tab == _UsersTab.customers
                ? const _CustomersTab()
                : const _AgentsTab(),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Customers tab — mirrors `CustomersList.tsx`
// ---------------------------------------------------------------------------

class _CustomersTab extends ConsumerStatefulWidget {
  const _CustomersTab();

  @override
  ConsumerState<_CustomersTab> createState() => _CustomersTabState();
}

class _CustomersTabState extends ConsumerState<_CustomersTab> {
  final _firstContent = FirstContentTiming();
  FirstContentTiming? _searchContent;
  List<Customer> _customers = const [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasCustomerPage = false;
  bool _checkingRetainedCustomers = CatalogueSync.directoryEnabled;
  String _search = '';
  Timer? _debounce;
  Timer? _publicationRefresh;
  Timer? _customerLease;
  bool _retainedCustomers = false;
  int _request = 0;
  int _page = 1;
  int _total = 0;

  static const _pageSize = 50;

  @override
  void initState() {
    super.initState();
    Perf.start('users:customers');
    SyncSignals.instance.customers.addListener(_onCustomersPublished);
    if (CatalogueSync.directoryEnabled) {
      ApiClient.commercialReadRevision.addListener(_customerScopeChanged);
      CatalogueSync.directory.directoryRevision.addListener(_onCustomersPublished);
      CatalogueSync.directory.refreshIfDue();
    }
    _fetch();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _publicationRefresh?.cancel();
    _customerLease?.cancel();
    ApiClient.commercialReadRevision.removeListener(_customerScopeChanged);
    CatalogueSync.directory.directoryRevision.removeListener(_onCustomersPublished);
    SyncSignals.instance.customers.removeListener(_onCustomersPublished);
    super.dispose();
  }

  void _onCustomersPublished() {
    _publicationRefresh?.cancel();
    _publicationRefresh = Timer(const Duration(milliseconds: 200), () => _fetch());
  }

  void _customerScopeChanged() {
    _request++;
    _customerLease?.cancel();
    setState(() {
      _customers = [];
      _retainedCustomers = false;
      _loadingMore = false;
      _hasCustomerPage = false;
      _checkingRetainedCustomers = CatalogueSync.directoryEnabled;
    });
    if (!ApiClient.commercialRefreshPending) _fetch();
  }

  Future<void> _fetch({
    bool force = false,
    bool nextPage = false,
    bool searchInput = false,
  }) async {
    final request = ++_request;
    final scope = ApiClient.commercialReadRevision.value;
    bool current() => mounted && request == _request && scope == ApiClient.commercialReadRevision.value;
    if (_loadingMore != nextPage) setState(() => _loadingMore = nextPage);
    if (CatalogueSync.directoryEnabled) {
      final cached = await CatalogueSync.directory.readDirectory(limit: _pageSize,
          offset: (_page - 1) * _pageSize, search: _search).catchError((Object _) => null);
      if (!current()) return;
      if (cached != null) {
        _customerLease?.cancel();
        _customerLease = Timer(Duration(milliseconds: cached.expiresAt - DateTime.now().millisecondsSinceEpoch), () {
          if (mounted && _retainedCustomers) {
            setState(() {
              _customers = [];
              _hasCustomerPage = false;
            });
          }
        });
        setState(() {
          _retainedCustomers = true;
          _customers = cached.rows.map(CustomerRepo.fromSelection).toList();
          _total = cached.count;
          _loading = false;
          _loadingMore = false;
          _hasCustomerPage = true;
          _checkingRetainedCustomers = false;
        });
        if (!force) {
          _searchContent?.submit('customer-search-retained', context);
          _searchContent = null;
          Perf.end('users:customers', 'TTC');
          return;
        }
      }
      if (_checkingRetainedCustomers) {
        setState(() => _checkingRetainedCustomers = false);
      }
    }
    if (searchInput) {
      _debounce = Timer(const Duration(milliseconds: 400), () {
        if (current()) _fetchLive(current);
      });
      return;
    }
    await _fetchLive(current);
  }

  Future<void> _fetchLive(bool Function() current) async {
    try {
      final page = await repos.customer.list(
          page: _page, pageSize: _pageSize, search: _search);
      if (!current()) return;
      _customerLease?.cancel();
      setState(() {
        _retainedCustomers = false;
        _customers = page.results;
        _total = page.count;
        _loading = false;
        _loadingMore = false;
        _hasCustomerPage = true;
      });
      _searchContent?.submit('customer-search-live', context);
      _searchContent = null;
      Perf.end('users:customers', 'TTC');
    } catch (error) {
      if (current()) setState(() {
        if (const {401, 403, 409}.contains(ApiClient.mapError(error).statusCode)) {
          _customers = [];
          _hasCustomerPage = false;
        }
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _searchContent = FirstContentTiming();
    setState(() {
      _search = v;
      _page = 1;
    });
    _fetch(searchInput: true);
  }

  bool get _hasNext => _total > _page * _pageSize;

  @override
  Widget build(BuildContext context) {
    if (_loading && !_hasCustomerPage) {
      return _checkingRetainedCustomers
          ? const SizedBox.expand()
          : const LoadingSkeleton(
              layout: LoadingSkeletonLayout.directory,
              label: 'Loading customers',
            );
    }
    if (_customers.isNotEmpty) _firstContent.submit('customers', context);
    return RefreshIndicator(
      onRefresh: () async {
        setState(() => _loading = true);
        await _fetch(force: true);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          if (_retainedCustomers) const Text('Last synced customer list'),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                const Expanded(
                  child: Text('Customers',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF111827))),
                ),
                if (!ref.watch(sessionProvider.select((s) => s?.user.role == 'AGENT')))
                  StockFlowButton(
                  label: 'Add Customer',
                  expand: false,
                  icon: const Icon(Icons.add, size: 16),
                  onPressed: () => context.push('/admin/users/customers/new'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              onChanged: _onSearch,
              decoration: InputDecoration(
                hintText: 'Search customers...',
                hintStyle: const TextStyle(
                    fontSize: 13, color: Color(0xFF9CA3AF)),
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 12),
                filled: true,
                fillColor: const Color(0xFFF9FAFB),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: Color(0xFFE5E7EB))),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: Color(0xFFE5E7EB))),
              ),
            ),
          ),
          if (_customers.isEmpty && (!_loading || _hasCustomerPage))
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(
                child: Text(
                  _search.isNotEmpty ? 'No matching customers' : 'No Customers',
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF9CA3AF)),
                ),
              ),
            ),
          for (final c in _customers) _customerTile(c),
          if (_loadingMore)
            const LoadingSkeleton(
              layout: LoadingSkeletonLayout.directory,
              inline: true,
              count: 1,
              padding: EdgeInsets.zero,
              label: 'Loading more customers',
            )
          else if (_hasNext)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: OutlinedButton(
                  onPressed: () {
                    setState(() => _page += 1);
                    _fetch(nextPage: true);
                  },
                  child: const Text('Show More'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _customerTile(Customer c) {
    void openLedger(int id) {
      Perf.start('tap:customer-detail', restart: true);
      if (CatalogueSync.isAgent) {
        context.push('/admin/tally/ledger?ledger=$id&customer=${c.id}');
      } else {
        context.push('/admin/tally/ledger', extra: {
          'ledger': {'id': id, 'name': c.name, 'expected_customer_id': c.id},
        });
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            if (c.tallyLedgerId case final int ledgerId) {
              openLedger(ledgerId);
            } else {
              Perf.start('tap:customer-detail', restart: true);
              context.push('/admin/users/customers/${c.id}');
            }
          },
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFF3F4F6)),
            ),
            child: Row(
              children: [
                StockflowAvatar(id: c.id, name: c.name),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF111827))),
                      const SizedBox(height: 2),
                      Text(
                        (c.address?.isNotEmpty ?? false)
                            ? c.address!
                            : 'No address provided',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF9CA3AF)),
                      ),
                      if (c.ledgerStatusLabel case final String status)
                        Text(status,
                            style: const TextStyle(fontSize: 11,
                                color: AppColors.textMuted)),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF9FAFB),
                          borderRadius: BorderRadius.circular(6),
                          border:
                              Border.all(color: const Color(0xFFF3F4F6)),
                        ),
                        child: Text(
                          '${c.agentName ?? kEmDash}  •  AGENT',
                          style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: AppColors.primary),
                        ),
                      ),
                    ],
                  ),
                ),
                if (c.tallyLedgerId case final int id
                    when !CatalogueSync.isAgent)
                  IconButton(
                    tooltip: 'Open Tally ledger',
                    icon: const Icon(Icons.receipt_long_outlined),
                    onPressed: () => openLedger(id),
                  )
                else
                  const Icon(Icons.info_outline,
                      size: 18, color: Color(0xFFE5E7EB)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Agents tab — mirrors `AgentsList.tsx`
// ---------------------------------------------------------------------------

class _AgentsTab extends ConsumerStatefulWidget {
  const _AgentsTab();

  @override
  ConsumerState<_AgentsTab> createState() => _AgentsTabState();
}

class _AgentsTabState extends ConsumerState<_AgentsTab> {
  static const _pageSize = 50;
  List<Agent> _agents = const [];
  ({List<Map<String, dynamic>> rows, int count, int expiresAt})? _retained;
  bool _loading = true;
  bool _hasLivePage = false;
  bool _unavailable = false;
  String _search = '';
  int _request = 0;
  int _read = 0;
  int _page = 0;
  Timer? _lease;

  @override
  void initState() {
    super.initState();
    Perf.start('users:agents');
    SyncSignals.instance.agents.addListener(_fetch);
    if (CatalogueSync.directoryEnabled) {
      CatalogueSync.agents.directoryRevision.addListener(_readRetained);
      ApiClient.commercialReadRevision.addListener(_changedWorkspace);
      unawaited(_readRetained());
    }
    _fetch();
  }

  @override
  void dispose() {
    SyncSignals.instance.agents.removeListener(_fetch);
    CatalogueSync.agents.directoryRevision.removeListener(_readRetained);
    ApiClient.commercialReadRevision.removeListener(_changedWorkspace);
    _lease?.cancel();
    super.dispose();
  }

  void _changedWorkspace() {
    _request++;
    _read++;
    _lease?.cancel();
    setState(() {
      _agents = const [];
      _retained = null;
      _loading = true;
      _hasLivePage = false;
    });
    if (!ApiClient.commercialRefreshPending) {
      unawaited(_readRetained());
      unawaited(_fetch());
    }
  }

  Future<void> _readRetained() async {
    final read = ++_read;
    try {
      final saved = await CatalogueSync.agents.readDirectory(
          limit: _pageSize, offset: _page * _pageSize, search: _search);
      if (!mounted || read != _read) return;
      _lease?.cancel();
      setState(() => _retained = saved);
      if (saved != null) {
        _lease = Timer(
          Duration(milliseconds: saved.expiresAt - DateTime.now().millisecondsSinceEpoch),
          () {
            if (mounted) setState(() => _retained = null);
          },
        );
      }
    } catch (_) {
      if (mounted && read == _read) setState(() => _retained = null);
    }
  }

  Future<void> _fetch() async {
    final request = ++_request;
    if (!_loading) setState(() => _loading = true);
    if (CatalogueSync.directoryEnabled) {
      unawaited(CatalogueSync.agents.refreshDirectory());
    }
    try {
      final agents = await repos.agent.list(live: CatalogueSync.directoryEnabled);
      if (!mounted || request != _request) return;
      setState(() {
        _agents = agents;
        _loading = false;
        _hasLivePage = true;
        _unavailable = false;
      });
      Perf.end('users:agents', 'TTC');
    } catch (_) {
      if (mounted && request == _request) {
        setState(() {
          _agents = const [];
          _loading = false;
          _hasLivePage = false;
          _unavailable = true;
        });
      }
    }
  }

  List<Agent> get _filtered {
    final q = _search.toLowerCase();
    if (q.isEmpty) return _agents;
    return _agents
        .where((a) =>
            a.displayName.toLowerCase().contains(q) ||
            a.user.username?.toLowerCase().contains(q) == true)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_agents.isEmpty && (_loading || _unavailable) && _retained != null) {
      final retained = _retained!;
      return ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const ListTile(title: Text('Last synced agents')),
          TextField(
            onChanged: (value) {
              _search = value;
              _page = 0;
              unawaited(_readRetained());
            },
            decoration: const InputDecoration(hintText: 'Search agents...'),
          ),
          if (retained.rows.isEmpty) const ListTile(title: Text('No matching agents')),
          for (final agent in retained.rows) ListTile(title: Text('${agent['name']}')),
          Row(
            children: [
              if (_page > 0) TextButton(onPressed: () {
                _page--;
                unawaited(_readRetained());
              }, child: const Text('Previous')),
              if ((_page + 1) * _pageSize < retained.count) TextButton(onPressed: () {
                _page++;
                unawaited(_readRetained());
              }, child: const Text('Next')),
            ],
          ),
        ],
      );
    }
    if (_loading && !_hasLivePage) {
      return const LoadingSkeleton(
        layout: LoadingSkeletonLayout.directory,
        label: 'Loading agents',
      );
    }
    if (_unavailable) {
      return EmptyState(icon: Icons.cloud_off, title: 'Could not load agents',
          action: TextButton(onPressed: _fetch, child: const Text('Retry')));
    }
    if (_agents.isEmpty) {
      return EmptyState(
        icon: Icons.people_outline,
        title: 'No Agents',
        action: StockFlowButton(
          label: 'Add Agent',
          expand: false,
          icon: const Icon(Icons.add, size: 16),
          onPressed: () => context.push('/admin/users/agents/new'),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _fetch,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          if (_loading)
            const LinearProgressIndicator(minHeight: 2),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                const Expanded(
                  child: Text('Agents',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF111827))),
                ),
                StockFlowButton(
                  label: 'Add Agent',
                  expand: false,
                  icon: const Icon(Icons.add, size: 16),
                  onPressed: () => context.push('/admin/users/agents/new'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              onChanged: (v) => setState(() => _search = v),
              decoration: InputDecoration(
                hintText: 'Search agents...',
                hintStyle: const TextStyle(
                    fontSize: 13, color: Color(0xFF9CA3AF)),
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 12),
                filled: true,
                fillColor: const Color(0xFFF9FAFB),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: Color(0xFFE5E7EB))),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: Color(0xFFE5E7EB))),
              ),
            ),
          ),
          if (_filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: Center(
                child: Text('No matching agents',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF9CA3AF))),
              ),
            ),
          for (final a in _filtered) _agentTile(a),
        ],
      ),
    );
  }

  Widget _agentTile(Agent a) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => context.push('/admin/users/agents/${a.id}'),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFF3F4F6)),
            ),
            child: Row(
              children: [
                StockflowAvatar(id: a.id, name: a.displayName),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF111827))),
                      const SizedBox(height: 2),
                      Text(a.user.email ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, color: Color(0xFF9CA3AF))),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                              color: AppColors.primary
                                  .withValues(alpha: 0.15)),
                        ),
                        child: Text(
                          '+91 ${a.contact ?? ''}',
                          style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: AppColors.primary),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(
                    children: [
                      const Text('CLIENTS',
                          style: TextStyle(
                              fontSize: 8,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1,
                              color: Color(0xFFE5E7EB))),
                      const SizedBox(height: 2),
                      Text(
                        a.totalCustomers ?? '0',
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF111827)),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.info_outline,
                    size: 18, color: Color(0xFFE5E7EB)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
