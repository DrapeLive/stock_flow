import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/cache/app_cache.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/order_packing.dart';
import '../../core/utils/perf.dart';
import '../../core/utils/status_maps.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../providers.dart';
import '../../shared/admin_shell.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/widgets.dart';
import '../orders/local_order_draft.dart';
import '../orders/order_submission_queue_screen.dart';
import '../orders/order_flow_utils.dart';
import '../items/catalogue_sync.dart';

enum AdminTab { all, pending, packed, dispatched, drafts }

/// The status a tab filters on, or `null` for the All tab.
///
/// Single source of truth for BOTH the badge-count derivation and the list
/// query, so the two can never disagree about what "Dispatched" means.
///
/// Drafts combine the signed-in admin's own drafts from `/api/orders/` and
/// recent agent drafts from `/api/orders/admin-drafts/`. The order-id snapshot
/// does not include DRAFT rows, so this tab counts its own results.
String? orderStatusForTab(AdminTab tab) => switch (tab) {
      AdminTab.all => null,
      AdminTab.pending => 'PENDING',
      AdminTab.packed => 'PACKED',
      AdminTab.dispatched => 'DISPATCHED',
      AdminTab.drafts => 'DRAFT',
    };

/// Orders a tab covers, taken from the same `{id, status}` snapshot
/// (`/api/orders/order-ids/`) that every tab counts from — including
/// [AdminTab.dispatched], which the backend does return.
List<({int id, String status})> orderRecordsForTab(
  List<({int id, String status})> allIds,
  AdminTab tab,
) {
  final status = orderStatusForTab(tab);
  return allIds.where((o) => status == null || o.status == status).toList();
}

/// Dispatched orders are always treated as viewed (see `_syncPulse` and the
/// order card's `viewed` flag), so they are never unread.
bool isUnreadOrder(({int id, String status}) o, Set<int> viewedIds) =>
    o.status != 'DISPATCHED' && !viewedIds.contains(o.id);

/// Badge count for a tab.
///
/// Every tab — including Dispatched — counts from the one shared snapshot via
/// [orderRecordsForTab]. With [unreadOnly] the count narrows to unread records,
/// which is legitimately 0 for Dispatched because dispatched orders are always
/// viewed.
int orderCountForTab(
  List<({int id, String status})> allIds,
  AdminTab tab, {
  bool unreadOnly = false,
  Set<int> viewedIds = const {},
}) {
  final records = orderRecordsForTab(allIds, tab);
  if (!unreadOnly) return records.length;
  return records.where((o) => isUnreadOrder(o, viewedIds)).length;
}

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with SingleTickerProviderStateMixin {
  AdminTab _tab = AdminTab.pending;
  final Map<AdminTab, int> _pageByTab = {};
  List<Agent> _agents = const [];
  Set<int> _viewedIds = const {};
  List<({int id, String status})> _allIds = const [];
  bool _showUnreadOnly = false;
  bool _showFilters = false;
  String _search = '';
  String _debouncedSearch = '';
  FirstContentTiming? _searchContent;
  final _firstOrders = FirstContentTiming();
  String _from = '';
  String _to = '';
  int? _agentFilter;
  int? _customerFilter;
  String _draftFrom = '';
  String _draftTo = '';
  int? _draftAgentFilter;
  int? _draftCustomerFilter;
  bool _applyingFilters = false;
  List<SimpleCustomer> _customers = [];
  Timer? _searchDebounce;

  /// Recent agent drafts awaiting admin review. Shared by the banner and the
  /// Drafts tab. Never cached because the review window is short.
  List<Order> _drafts = const [];
  List<Order> _ownDrafts = const [];
  int _draftCount = 0;
  int _ownDraftCount = 0;
  List<Order> _localDrafts = const [];
  int _localDraftRead = 0;
  Timer? _localDraftLease;
  bool _bannerDismissed = false;

  /// Draft ids with an accept/reject in flight, to disable their buttons.
  final Set<int> _actingDrafts = {};

  /// One ticker shared by every unread card's [PulsingDot] instead of one
  /// controller per card. Only runs while the list has unread rows, so it
  /// costs nothing (and schedules no frames) otherwise.
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  bool _loading = true;
  String? _error;
  int _loadOrdersGen = 0;
  int _loadCountsGen = 0;
  int _loadDraftsGen = 0;
  List<Order> _orders = const [];
  int _totalPages = 1;
  final int _pageSize = 50;
  ({List<Order> rows, int count, Map<String, int> counts, int savedAt})?
      _retainedOrders;
  String? _retainedOrderQuery;
  int _retainedRead = 0;
  String? _loadedOrderQuery;
  Timer? _retainedExpiry;
  Timer? _liveExpiry;

  @override
  void initState() {
    super.initState();
    final tabIdx = AppCache.prefs.get('adminOrdersActiveTab') as int? ??
        AdminTab.pending.index;
    _tab = AdminTab.values[tabIdx.clamp(0, AdminTab.values.length - 1)];
    final f = AppCache.prefs.get('admin_filters') as String? ?? '';
    if (f.isNotEmpty) {
      final fields = f.split('&').where((x) => x.isNotEmpty);
      for (final field in fields) {
        final kv = field.split('=');
        if (kv.length != 2) continue;
        if (kv[0] == 'from') _from = kv[1];
        if (kv[0] == 'to') _to = kv[1];
        if (kv[0] == 'agent') _agentFilter = int.tryParse(kv[1]);
        if (kv[0] == 'customer') _customerFilter = int.tryParse(kv[1]);
      }
    }
    _search = AppCache.prefs.get('admin_search') as String? ?? '';
    _debouncedSearch = _search;
    _showUnreadOnly =
        AppCache.prefs.get('admin_showUnreadOnly') as bool? ?? false;
    _draftFrom = _from;
    _draftTo = _to;
    _draftAgentFilter = _agentFilter;
    _draftCustomerFilter = _customerFilter;
    Perf.start('dash:counts');
    Perf.start('dash:orders');
    _loadCounts();
    _loadOrders();
    if (_tab != AdminTab.drafts) _loadDrafts();
    SyncSignals.instance.orders.addListener(_onOrdersChanged);
    SyncSignals.instance.viewedOrders.addListener(_reloadViewedOrders);
    SyncSignals.instance.customers.addListener(_onCustomersChanged);
    ApiClient.commercialReadRevision.addListener(_onRetainedScopeChanged);
    ref.listenManual(connectivityProvider, (previous, next) {
      if (previous?.valueOrNull == false && next.valueOrNull == true) {
        _loadOrders();
        _loadCounts();
        if (_tab != AdminTab.drafts) _loadDrafts();
      }
    });
    if (CatalogueSync.ordersEnabled) {
      CatalogueSync.orders.directoryRevision.addListener(_readRetainedOrders);
      CatalogueSync.directory.directoryRevision.addListener(_readLocalDrafts);
      LocalOrderDraft.revision.addListener(_readLocalDrafts);
      _readLocalDrafts();
    }
  }

  void _onRetainedScopeChanged() {
    final revision = ApiClient.commercialReadRevision.value;
    _loadOrdersGen++;
    _loadCountsGen++;
    _loadDraftsGen++;
    _retainedRead++;
    _retainedExpiry?.cancel();
    _liveExpiry?.cancel();
    scheduleMicrotask(() {
      if (!mounted || revision != ApiClient.commercialReadRevision.value)
        return;
      setState(() {
        _retainedOrders = null;
        _retainedOrderQuery = null;
        _orders = [];
        _loadedOrderQuery = null;
        _allIds = const [];
        _viewedIds = const {};
        _agents = const [];
        _customers = const [];
        _drafts = const [];
        _ownDrafts = const [];
        _draftCount = 0;
        _ownDraftCount = 0;
        _localDrafts = const [];
        _loading = true;
        _error = null;
      });
      _syncPulse();
      if (ApiClient.hasToken && !ApiClient.commercialRefreshPending) {
        if (CatalogueSync.ordersEnabled) {
          _readLocalDrafts();
        }
        _loadOrders();
        _loadCounts();
        if (_showFilters) _loadFilterOptions();
        if (_tab != AdminTab.drafts) _loadDrafts();
      }
    });
  }

  Future<void> _readRetainedOrders() async {
    if (_tab == AdminTab.drafts) return;
    final read = ++_retainedRead;
    final revision = ApiClient.commercialReadRevision.value;
    final query = _orderQuery;
    final key = query.cacheKey();
    bool current() => mounted &&
        read == _retainedRead &&
        key == _orderQuery.cacheKey() &&
        revision == ApiClient.commercialReadRevision.value;
    final watch = Perf.enabled ? (Stopwatch()..start()) : null;
    try {
      final retained = await CatalogueSync.orders.readOrders(
        page: query.page, pageSize: query.pageSize, search: query.search ?? '', statuses: query.statuses,
        from: query.fromDate, to: query.toDate, agent: query.agent, customer: query.customer,
        current: current,
      );
      if (!current()) return;
      if (watch != null) {
        Perf.log('orders:local', 'retained=${retained != null} read=${watch.elapsedMicroseconds}us');
      }
      final page = retained == null
          ? null
          : (
              rows: retained.rows.map(Order.fromJson).toList(growable: false),
              count: retained.count,
              counts: retained.counts,
              savedAt: retained.savedAt,
            );
      _retainedExpiry?.cancel();
      setState(() {
        if (retained != null && !_showUnreadOnly) {
          _orders = const [];
          _loadedOrderQuery = null;
          _liveExpiry?.cancel();
        }
        _retainedOrders = page;
        _retainedOrderQuery = key;
      });
      if (retained != null) {
        final remaining =
            retained.expiresAt - DateTime.now().millisecondsSinceEpoch;
        _retainedExpiry =
            Timer(Duration(milliseconds: remaining > 0 ? remaining : 0), () {
          if (mounted) setState(() {
            _retainedOrders = null;
            if (!_hasLiveOrderPage) _error = 'Reconnect to verify access to order history.';
          });
        });
      }
    } catch (_) {} // Keep the last authorized projection until its lease expires.
  }

  Future<void> _readLocalDrafts() async {
    final generation = ++_localDraftRead;
    final scope = ApiClient.commercialReadRevision.value;
    try {
      final drafts = await LocalOrderDraft.summaries();
      if (!mounted ||
          generation != _localDraftRead ||
          scope != ApiClient.commercialReadRevision.value) return;
      _localDraftLease?.cancel();
      if (drafts.expiresAt case final int expiry) {
        final delay = expiry - DateTime.now().millisecondsSinceEpoch;
        _localDraftLease = Timer(
            Duration(milliseconds: delay > 0 ? delay : 0), _readLocalDrafts);
      }
      setState(() => _localDrafts = drafts.orders);
    } catch (_) {
      if (mounted && generation == _localDraftRead)
        setState(() => _localDrafts = const []);
    }
  }

  /// A local write or a realtime sync event touched orders: reload just the
  /// order list and the tab counts, not agents/customers/drafts.
  void _onOrdersChanged() {
    if (!mounted) return;
    _loadOrders();
    _loadCounts();
  }

  void _onCustomersChanged() {
    if (mounted && _showFilters) _loadCustomers();
  }

  @override
  void dispose() {
    SyncSignals.instance.orders.removeListener(_onOrdersChanged);
    SyncSignals.instance.viewedOrders.removeListener(_reloadViewedOrders);
    SyncSignals.instance.customers.removeListener(_onCustomersChanged);
    CatalogueSync.orders.directoryRevision.removeListener(_readRetainedOrders);
    CatalogueSync.directory.directoryRevision.removeListener(_readLocalDrafts);
    LocalOrderDraft.revision.removeListener(_readLocalDrafts);
    _localDraftLease?.cancel();
    ApiClient.commercialReadRevision.removeListener(_onRetainedScopeChanged);
    _retainedExpiry?.cancel();
    _liveExpiry?.cancel();
    _searchDebounce?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  /// Starts the shared pulse ticker only while some row in the loaded list is
  /// unread and animations are enabled; stops it otherwise.
  void _syncPulse() {
    final disabled = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final anyUnread = _orders.any(
      (o) => o.status != 'DISPATCHED' && !_viewedIds.contains(o.id),
    );
    if (anyUnread && !disabled) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else if (_pulse.isAnimating) {
      _pulse.stop();
    }
  }

  void _saveTab() => AppCache.prefs.put('adminOrdersActiveTab', _tab.index);

  void _saveSearch(String v) => AppCache.prefs.put('admin_search', v);

  void _saveUnread(bool v) => AppCache.prefs.put('admin_showUnreadOnly', v);

  void _saveFilters() {
    final parts = <String>[
      if (_from.isNotEmpty) 'from=$_from',
      if (_to.isNotEmpty) 'to=$_to',
      if (_agentFilter != null) 'agent=$_agentFilter',
      if (_customerFilter != null) 'customer=$_customerFilter',
    ];
    AppCache.prefs.put('admin_filters', parts.join('&'));
  }

  void _loadFilterOptions() {
    if (!CatalogueSync.ordersEnabled || !CatalogueSync.isAgent) _loadAgents();
    _loadCustomers();
  }

  Future<void> _loadAgents() async {
    final revision = ApiClient.commercialReadRevision.value;
    try {
      final agents = await repos.agent.list(options: true);
      if (mounted && revision == ApiClient.commercialReadRevision.value) {
        setState(() => _agents = agents);
      }
    } catch (_) {}
  }

  Future<void> _loadCustomers() async {
    final revision = ApiClient.commercialReadRevision.value;
    try {
      final customers = await repos.customer.list(pageSize: 50);
      final mapped = customers.results
          .map(
              (c) => SimpleCustomer(id: c.id, name: c.name, contact: c.contact))
          .toList();
      if (mounted && revision == ApiClient.commercialReadRevision.value) {
        setState(() => _customers = mapped);
      }
    } catch (_) {}
  }

  Future<void> _loadCounts() async {
    final gen = ++_loadCountsGen;
    try {
      final results = await Future.wait([
        repos.order.getViewedIds(),
        repos.order.allIds(),
      ]);
      final viewed = results[0] as List<int>;
      final allIds = results[1] as List<({int id, String status})>;
      if (mounted && gen == _loadCountsGen) {
        setState(() {
          _viewedIds = viewed.toSet();
          _allIds = allIds;
        });
        Perf.end('dash:counts', 'TTC');
        _syncPulse();
      }
    } catch (_) {}
  }

  Future<void> _reloadViewedOrders() async {
    final revision = ApiClient.commercialReadRevision.value;
    final counts = _loadCountsGen;
    try {
      final ids = await repos.order.getViewedIds();
      if (mounted &&
          ApiClient.commercialReadRevision.value == revision &&
          counts == _loadCountsGen) {
        setState(() => _viewedIds = ids.toSet());
        _syncPulse();
      }
    } catch (_) {
      // Keep the visible unread state when connectivity is interrupted.
    }
  }

  int _unreadCountFor(AdminTab tab) {
    // Drafts are never "unread" — the banner + Drafts tab carry them.
    if (tab == AdminTab.drafts) return 0;
    return orderCountForTab(
      _allIds,
      tab,
      unreadOnly: true,
      viewedIds: _viewedIds,
    );
  }

  int _countFor(AdminTab tab) {
    // The abandoned-drafts count comes from its own endpoint (server-side
    // 30-minute window + non-empty filter), not the order-ids snapshot.
    if (tab == AdminTab.drafts)
      return _draftCount + _ownDraftCount + _localDrafts.length;
    if (!_showUnreadOnly) {
      final retained = _retainedOrders;
      if (retained != null) {
        final status = orderStatusForTab(tab);
        return status == null ? retained.counts.values.fold(0, (total, count) => total + count)
            : retained.counts[status] ?? 0;
      }
    }
    return orderCountForTab(
      _allIds,
      tab,
      unreadOnly: _showUnreadOnly,
      viewedIds: _viewedIds,
    );
  }

  String? get _statusParam => orderStatusForTab(_tab);

  OrderFilters get _orderQuery => OrderFilters(
        page: _pageByTab[_tab] ?? 1,
        pageSize: _pageSize,
        search: _debouncedSearch,
        statuses: [_statusParam].whereType<String>().toList(),
        fromDate: _from.isEmpty ? null : _from,
        toDate: _to.isEmpty ? null : _to,
        agent: CatalogueSync.isAgent ? null : _agentFilter,
        customer: _customerFilter,
      );

  Future<bool> _loadOrders({
    bool force = false,
    bool retainedSearch = false,
  }) async {
    final gen = ++_loadOrdersGen;
    // Drafts are loaded separately because they combine admin-owned drafts
    // with the dedicated recent-agent-drafts endpoint.
    if (_tab == AdminTab.drafts) {
      await _loadDrafts();
      return _error == null;
    }
    final revision = ApiClient.commercialReadRevision.value;
    final query = _orderQuery;
    final key = query.cacheKey();
    final reading = CatalogueSync.ordersEnabled ? _readRetainedOrders() : Future<void>.value();
    setState(() {
      _loading = !_hasLiveOrderPage && !_hasRetainedOrderPage;
      _checkingRetainedOrders = CatalogueSync.ordersEnabled;
      _error = null;
    });
    try {
      if (CatalogueSync.ordersEnabled) {
        await reading;
        if (!mounted || gen != _loadOrdersGen ||
            revision != ApiClient.commercialReadRevision.value) return false;
        setState(() => _checkingRetainedOrders = false);
        final offline = ref.read(connectivityProvider).valueOrNull == false;
        final canUseRetained = !_showUnreadOnly && _retainedOrders != null &&
            _retainedOrderQuery == key;
        if (offline || canUseRetained) {
          if (!offline && force) {
            await CatalogueSync.orders.refreshDirectory();
            if (!mounted || gen != _loadOrdersGen ||
                revision != ApiClient.commercialReadRevision.value) return false;
            await _readRetainedOrders();
            if (!mounted || gen != _loadOrdersGen ||
                revision != ApiClient.commercialReadRevision.value) return false;
          }
          setState(() {
            _orders = const [];
            _loadedOrderQuery = null;
            _loading = false;
            _error = _hasRetainedOrderPage ? null : 'Offline order history has not finished syncing.';
          });
          if (_hasRetainedOrderPage && query.search == _search) {
            _searchContent?.submit('order-search-retained', context);
            _searchContent = null;
          }
          _syncPulse();
          return _hasRetainedOrderPage;
        }
      }
      if (retainedSearch) {
        _searchDebounce = Timer(const Duration(milliseconds: 400), () {
          if (mounted &&
              gen == _loadOrdersGen &&
              revision == ApiClient.commercialReadRevision.value) {
            _loadOrders();
          }
        });
        return false;
      }
      final res = await repos.order.getAll(query, forceRefresh: force);
      if (mounted &&
          gen == _loadOrdersGen &&
          revision == ApiClient.commercialReadRevision.value) {
        setState(() {
          _orders = res.results.where((o) => o.status != 'DRAFT').toList();
          _loadedOrderQuery = key;
          _totalPages = (res.count / _pageSize).ceil();
          if (_totalPages < 1) _totalPages = 1;
          _loading = false;
        });
        _expireLivePage();
        if (query.search == _search) {
          _searchContent?.submit('order-search-live', context);
          _searchContent = null;
        }
        Perf.end('dash:orders', 'TTC');
        _syncPulse();
        return true;
      }
    } catch (e) {
      await reading;
      if (mounted &&
          gen == _loadOrdersGen &&
          revision == ApiClient.commercialReadRevision.value) {
        setState(() {
          if (!ApiClient.mapError(e).isNetwork) {
            _orders = const [];
            _loadedOrderQuery = null;
            _retainedOrders = null;
          }
          _error = e.toString();
          _loading = false;
        });
      }
    }
    return _hasRetainedOrderPage;
  }

  bool _checkingRetainedOrders = CatalogueSync.ordersEnabled;

  bool get _hasLiveOrderPage => _loadedOrderQuery == _orderQuery.cacheKey();
  bool get _hasRetainedOrderPage => _tab != AdminTab.drafts &&
      !_showUnreadOnly && _retainedOrders != null && _retainedOrderQuery == _orderQuery.cacheKey();

  void _expireLivePage() {
    _liveExpiry?.cancel();
    if (!CatalogueSync.ordersEnabled) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final session = CatalogueSync.sessionExpiry();
    final lease = const Duration(minutes: 15).inMilliseconds;
    final delay = session > now ? (session - now).clamp(0, lease) : 0;
    _liveExpiry = Timer(Duration(milliseconds: delay), () {
      if (!mounted) return;
      setState(() {
        _orders = const [];
        _loadedOrderQuery = null;
      });
      _syncPulse();
      if (delay > 0 &&
          ApiClient.hasToken &&
          !ApiClient.commercialRefreshPending &&
          _tab != AdminTab.drafts) _loadOrders();
    });
  }

  List<Order> get _savedOrderRows =>
      _hasRetainedOrderPage ? _retainedOrders!.rows : const [];

  /// Loads recent agent drafts and the admin's own drafts. Runs on startup and
  /// after accept/reject so the banner and Drafts tab stay current. Has its own
  /// generation counter so it cannot cancel a regular order-list load.
  Future<void> _loadDrafts() async {
    final gen = ++_loadDraftsGen;
    final showProgress = _tab == AdminTab.drafts;
    if (showProgress) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    Paginated<Order>? agentDrafts;
    Paginated<Order>? ownDrafts;
    Object? loadError;
    if (!CatalogueSync.isAgent) {
      try {
        agentDrafts = await repos.order.getAdminDrafts();
      } catch (e) {
        loadError = e;
      }
    }
    try {
      ownDrafts = await repos.order.getOwnDrafts();
    } catch (e) {
      loadError ??= e;
    }
    if (mounted && gen == _loadDraftsGen) {
      final loadedAgentDrafts = agentDrafts;
      final loadedOwnDrafts = ownDrafts;
      setState(() {
        if (loadedAgentDrafts != null) {
          _drafts = loadedAgentDrafts.results;
          _draftCount = loadedAgentDrafts.count;
        }
        if (loadedOwnDrafts != null) {
          _ownDrafts = loadedOwnDrafts.results;
          _ownDraftCount = loadedOwnDrafts.count;
        }
        if (_tab == AdminTab.drafts) {
          _error = loadedAgentDrafts == null && loadedOwnDrafts == null
              ? loadError.toString()
              : null;
          _loading = false;
        }
      });
    }
  }

  Future<void> _continueDraft(Order draft) async {
    if (draft.id < 0) {
      final customer =
          await CatalogueSync.directory.retainedCustomer(draft.customer.id);
      final local = customer == null
          ? null
          : await LocalOrderDraft.open(
              CustomerRepo.fromSelection(customer.row));
      if (!mounted) return;
      if (local == null) {
        AppToast.error(
            context, 'Reconnect to refresh access to this customer.');
        return;
      }
      OrderDraftSession.startLocal(local);
      context.push('/admin/order/new/${draft.customer.id}');
      return;
    }
    OrderDraftSession.start(
      orderId: draft.id,
      customerId: draft.customer.id,
    );
    context.push('/admin/order/new/${draft.customer.id}');
  }

  /// Accepts an abandoned draft after admin PIN confirmation.
  Future<void> _acceptDraft(Order draft) async {
    if (_actingDrafts.contains(draft.id)) return;
    final pin = await PinDialog.show(
      context,
      title: 'Accept Draft',
      message:
          'Draft #${draft.id} for ${draft.customer.name} will be placed as a pending order.',
    );
    if (pin == null || !mounted) return;
    setState(() => _actingDrafts.add(draft.id));
    try {
      await repos.order.acceptDraft(draft.id, pin);
      if (!mounted) return;
      setState(() {
        _actingDrafts.remove(draft.id);
        _drafts = [
          for (final d in _drafts)
            if (d.id != draft.id) d
        ];
        if (_draftCount > 0) _draftCount--;
      });
      AppToast.success(context, 'Order placed for ${draft.customer.name}');
      _loadCounts();
    } catch (e) {
      if (!mounted) return;
      setState(() => _actingDrafts.remove(draft.id));
      // 400 expired / 403 scope / 404 already actioned elsewhere: show the
      // server's message, then re-sync so the card reflects reality.
      AppToast.error(context, e.toString());
      _loadDrafts();
    }
  }

  /// Rejects an abandoned draft. The PIN is asked BEFORE any request (the
  /// backend rejects without a valid admin PIN; superusers pass trivially).
  Future<void> _rejectDraft(Order draft) async {
    if (_actingDrafts.contains(draft.id)) return;
    final pin = await PinDialog.show(
      context,
      title: 'Discard Draft',
      message:
          'Draft #${draft.id} for ${draft.customer.name} will be deleted. This cannot be undone.',
    );
    if (pin == null || !mounted) return;
    setState(() => _actingDrafts.add(draft.id));
    try {
      await repos.order.rejectDraft(draft.id, pin);
      if (!mounted) return;
      setState(() {
        _actingDrafts.remove(draft.id);
        _drafts = [
          for (final d in _drafts)
            if (d.id != draft.id) d
        ];
        if (_draftCount > 0) _draftCount--;
      });
      AppToast.success(context, 'Draft #${draft.id} discarded');
      _loadCounts();
    } catch (e) {
      if (!mounted) return;
      setState(() => _actingDrafts.remove(draft.id));
      AppToast.error(context, e.toString());
      _loadDrafts();
    }
  }

  void _switchTab(AdminTab tab) {
    setState(() => _tab = tab);
    _saveTab();
    _loadOrders();
    if (CatalogueSync.ordersEnabled && tab == AdminTab.drafts)
      _readLocalDrafts();
  }

  void _onSearchChanged(String v) {
    setState(() => _search = v);
    _saveSearch(v);
    _searchDebounce?.cancel();
    _searchContent = FirstContentTiming();
    if (CatalogueSync.ordersEnabled &&
        _tab != AdminTab.drafts &&
        !_showUnreadOnly) {
      _debouncedSearch = v;
      _pageByTab[_tab] = 1;
      _loadOrders(retainedSearch: true);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      _debouncedSearch = v;
      _pageByTab[_tab] = 1;
      _loadOrders();
    });
  }

  void _toggleFilters() {
    setState(() {
      _showFilters = !_showFilters;
      if (_showFilters) {
        _draftFrom = _from;
        _draftTo = _to;
        _draftAgentFilter = _agentFilter;
        _draftCustomerFilter = _customerFilter;
      }
    });
    if (_showFilters) _loadFilterOptions();
  }

  void _clearFilters() {
    setState(() {
      _showFilters = false;
      _applyingFilters = false;
      _from = '';
      _to = '';
      _agentFilter = null;
      _customerFilter = null;
      _draftFrom = '';
      _draftTo = '';
      _draftAgentFilter = null;
      _draftCustomerFilter = null;
      _search = '';
      _debouncedSearch = '';
    });
    _pageByTab[_tab] = 1;
    _searchDebounce?.cancel();
    _saveSearch('');
    _saveFilters();
    _loadOrders();
    _loadCounts();
  }

  Future<void> _applyFilters() async {
    if (_applyingFilters) return;
    if (_draftFrom.isNotEmpty &&
        _draftTo.isNotEmpty &&
        _draftFrom.compareTo(_draftTo) > 0) {
      AppToast.error(context, 'From date must be on or before To date');
      return;
    }
    setState(() {
      _applyingFilters = true;
      _from = _draftFrom;
      _to = _draftTo;
      _agentFilter = _draftAgentFilter;
      _customerFilter = _draftCustomerFilter;
    });
    _saveFilters();
    _pageByTab[_tab] = 1;
    final ok = await _loadOrders();
    if (!mounted || !_applyingFilters) return;
    setState(() {
      _applyingFilters = false;
      if (ok) _showFilters = false;
    });
    if (ok) {
      _loadCounts();
    } else {
      AppToast.error(context, 'Could not apply filters. Please try again.');
    }
  }

  Future<void> _pickDate(bool isFrom) async {
    final now = DateTime.now();
    final draft = DateTime.tryParse(isFrom ? _draftFrom : _draftTo);
    final initial = draft != null &&
            !draft.isBefore(DateTime(2020)) &&
            !draft.isAfter(DateTime(2030))
        ? draft
        : now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (picked == null) return;
    setState(() {
      if (isFrom) {
        _draftFrom = DateFormat('yyyy-MM-dd').format(picked);
      } else {
        _draftTo = DateFormat('yyyy-MM-dd').format(picked);
      }
    });
  }

  Future<void> _pickCustomer() async {
    if (_customers.isEmpty) await _loadCustomers();
    if (!mounted) return;
    final selected = await showModalBottomSheet<SimpleCustomer>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _CustomerPickerSheet(
        customers: _customers,
        onSearch: (q) async {
          try {
            final res = q.isEmpty
                ? await repos.customer.list(pageSize: 50)
                : await repos.customer.list(pageSize: 50, search: q);
            if (ctx.mounted) {
              return res.results
                  .map((c) => SimpleCustomer(
                      id: c.id, name: c.name, contact: c.contact))
                  .toList();
            }
          } catch (_) {}
          return const <SimpleCustomer>[];
        },
      ),
    );
    if (selected == null) return;
    setState(() => _draftCustomerFilter = selected.id);
  }

  void _markViewed(Order o) {
    if (o.status == 'DISPATCHED') return;
    repos.order.markViewed(o.id).catchError((_) {});
    setState(() => _viewedIds = {..._viewedIds, o.id});
    AppCache.invalidate('orders');
    _syncPulse();
  }

  @override
  Widget build(BuildContext context) {
    final unread = _countFor(_tab);
    final savedRows = _savedOrderRows;
    final live = !_hasRetainedOrderPage && _hasLiveOrderPage ? _orders : const <Order>[];
    final filteredOrders = savedRows.isNotEmpty
        ? savedRows
        : _showUnreadOnly
            ? live
                .where((o) =>
                    o.status != 'DISPATCHED' && !_viewedIds.contains(o.id))
                .toList()
            : live;
    final activeTabName = switch (_tab) {
      AdminTab.all => 'All',
      AdminTab.pending => 'Pending',
      AdminTab.packed => 'Packed',
      AdminTab.dispatched => 'Dispatched',
      AdminTab.drafts => 'Drafts',
    };
    final isDrafts = _tab == AdminTab.drafts;
    if (!isDrafts && filteredOrders.isNotEmpty) {
      _firstOrders.submit('orders', context);
    }
    if (Perf.isRunning('startup:orders') &&
        !isDrafts &&
        filteredOrders.isNotEmpty) {
      final workspace = ApiClient.commercialReadRevision.value;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            workspace == ApiClient.commercialReadRevision.value &&
            ModalRoute.of(context)?.isCurrent != false) {
          Perf.end('startup:orders', 'first populated Orders frame submitted');
        }
      });
    }
    final bottomPad = 62 + MediaQuery.of(context).padding.bottom + 16;

    return AdminScaffold(
      activePath: '/admin',
      title: 'Orders',
      titleTrailing: CatalogueSync.ordersEnabled
          ? IconButton(
              tooltip: 'Create order',
              onPressed: () => context.push('/admin/order/new'),
              icon: const Icon(Icons.add),
            )
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_draftCount > 0 && !_bannerDismissed) _draftBanner(),
          _tabBar(),
          if (isDrafts && CatalogueSync.ordersEnabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
              child: Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                color: Theme.of(context).colorScheme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(Icons.cloud_upload_outlined,
                      color: AppColors.primary),
                  title: const Text('Submission queue',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Review order submission results'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => const OrderSubmissionQueueScreen()),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    isDrafts
                        ? 'Draft orders'
                        : '$activeTabName${_showUnreadOnly ? ' unread' : ''} orders',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF9CA3AF),
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '$unread',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.unread,
                  ),
                ),
                const SizedBox(width: 8),
                if (!isDrafts)
                  _UnreadFilterChip(
                    selected: _showUnreadOnly,
                    count: _unreadCountFor(_tab),
                    onTap: () {
                      final v = !_showUnreadOnly;
                      setState(() => _showUnreadOnly = v);
                      _saveUnread(v);
                    },
                  ),
              ],
            ),
          ),
          // Search and order filters apply to `/api/orders/` only; the
          // abandoned-drafts endpoint takes neither, so they are hidden on
          // the Drafts tab rather than shown as no-ops.
          if (!isDrafts)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: _SearchField(
                        value: _search,
                        onChanged: _onSearchChanged,
                        hint: 'Search orders',
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _FilterToggleChip(
                    isOpen: _showFilters,
                    activeCount: activeFilterCount(
                      from: _from,
                      to: _to,
                      agent: _agentFilter,
                      customer: _customerFilter,
                    ),
                    onTap: _toggleFilters,
                  ),
                ],
              ),
            ),
          if (!isDrafts && _showFilters)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _filterPanel(),
            ),
          const SizedBox(height: 4),
          if (_loading && isDrafts && _drafts.isNotEmpty)
            const LinearProgressIndicator(minHeight: 2),
          if (_hasRetainedOrderPage)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text(
                  'Last synced orders · ${DateFormat.yMMMd().add_jm().format(DateTime.fromMillisecondsSinceEpoch(_retainedOrders!.savedAt))}'),
            ),
          if (CatalogueSync.ordersEnabled && !isDrafts && _retainedOrders == null && _hasLiveOrderPage)
            const Padding(padding: EdgeInsets.symmetric(horizontal: 12),
              child: Text('Order history is still being saved for offline use.')),
          Expanded(
            child: isDrafts
                ? _draftsBody(bottomPad)
                : (_loading && !_hasLiveOrderPage && !_hasRetainedOrderPage
                    ? (_checkingRetainedOrders
                        ? const SizedBox.expand()
                        : const LoadingSkeleton(
                        layout: LoadingSkeletonLayout.cards,
                        label: 'Loading orders',
                      ))
                    : _error != null && filteredOrders.isEmpty && !_hasRetainedOrderPage
                        ? SingleChildScrollView(
                            child: EmptyState(
                              icon: Icons.cloud_off,
                              title: 'Could not load orders',
                              subtitle: _error,
                              action: Align(
                                child: StockFlowButton(
                                  label: 'Retry',
                                  onPressed: _loadOrders,
                                  expand: false,
                                ),
                              ),
                            ),
                          )
                        : filteredOrders.isEmpty
                            ? EmptyState(
                                icon: Icons.info_outline,
                                title: _showUnreadOnly
                                    ? 'No unread orders'
                                    : _debouncedSearch.isNotEmpty
                                        ? 'No matching orders'
                                        : switch (_tab) {
                                            AdminTab.all => 'No Data Found',
                                            AdminTab.pending =>
                                              'No Pending Orders',
                                            AdminTab.packed =>
                                              'No Packed Orders',
                                            AdminTab.dispatched =>
                                              'No Dispatched Orders',
                                            AdminTab.drafts =>
                                              'No Draft Orders',
                                          },
                              )
                            : RefreshIndicator(
                                onRefresh: () async => _loadOrders(force: true),
                                child: ListView.builder(
                                  key: PageStorageKey((
                                    'orders',
                                    ApiClient.commercialReadRevision.value,
                                    _tab,
                                    _pageByTab[_tab] ?? 1,
                                    _debouncedSearch,
                                    _from,
                                    _to,
                                    _agentFilter,
                                    _customerFilter,
                                    _showUnreadOnly
                                  )),
                                  findChildIndexCallback: (key) {
                                    if (key is! ValueKey<int>) return null;
                                    final id = key.value;
                                    final index = filteredOrders
                                        .indexWhere((order) => order.id == id);
                                    return index == -1 ? null : index;
                                  },
                                  padding:
                                      EdgeInsets.fromLTRB(8, 8, 8, bottomPad),
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  itemCount: filteredOrders.length + 1,
                                  itemBuilder: (context, i) {
                                    if (i == filteredOrders.length) {
                                      return _PaginationBar(
                                        currentPage: _pageByTab[_tab] ?? 1,
                                        totalPages: !_hasRetainedOrderPage && _hasLiveOrderPage ? _totalPages :
                                            max(1, ((_retainedOrders?.count ?? 0) / _pageSize).ceil()),
                                        onPage: (p) {
                                          setState(() => _pageByTab[_tab] = p);
                                          _loadOrders();
                                        },
                                      );
                                    }
                                    final o = filteredOrders[i];
                                    return Padding(
                                      key: ValueKey(o.id),
                                      padding:
                                          const EdgeInsets.only(bottom: 12),
                                      child: _OrderCardView(
                                        order: o,
                                        retained: savedRows.isNotEmpty,
                                        viewed: o.status == 'DISPATCHED' ||
                                            _viewedIds.contains(o.id),
                                        pulse: _pulse,
                                        onTap: () async {
                                          Perf.start('tap:order-detail',
                                              restart: true);
                                          if (savedRows.isEmpty) _markViewed(o);
                                          await context.push(
                                              '/admin/order/status/${o.id}');
                                          // Refresh so pack/dispatch changes
                                          // made on the status screen show up
                                          // on return.
                                          if (!mounted) return;
                                          _loadOrders();
                                          _loadCounts();
                                        },
                                      ),
                                    );
                                  },
                                ),
                              )),
          ),
        ],
      ),
    );
  }

  /// The Drafts tab combines resumable admin drafts and agent drafts awaiting
  /// inline accept/reject review.
  Widget _draftsBody(double bottomPad) {
    final drafts = <({Order order, bool isOwnDraft})>[
      for (final draft in _drafts) (order: draft, isOwnDraft: false),
      for (final draft in _ownDrafts) (order: draft, isOwnDraft: true),
      for (final draft in _localDrafts) (order: draft, isOwnDraft: true),
    ]..sort((a, b) => a.order.createdAt.compareTo(b.order.createdAt));
    if (_loading && drafts.isEmpty) {
      return const LoadingSkeleton(
        layout: LoadingSkeletonLayout.cards,
        label: 'Loading draft orders',
      );
    }
    if (_error != null && drafts.isEmpty) {
      return SingleChildScrollView(
        child: EmptyState(
          icon: Icons.cloud_off,
          title: 'Could not load drafts',
          subtitle: _error,
          action: Align(
            child: StockFlowButton(
              label: 'Retry',
              onPressed: _loadDrafts,
              expand: false,
            ),
          ),
        ),
      );
    }
    if (drafts.isEmpty) {
      return const EmptyState(
        icon: Icons.description_outlined,
        title: 'No draft orders',
        subtitle: 'Saved drafts and recent agent drafts appear here.',
      );
    }
    return RefreshIndicator(
      onRefresh: _loadDrafts,
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(8, 8, 8, bottomPad),
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: drafts.length,
        itemBuilder: (context, i) {
          final entry = drafts[i];
          final draft = entry.order;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _DraftCardView(
              key: ValueKey(draft.id),
              order: draft,
              isOwnDraft: entry.isOwnDraft,
              busy: _actingDrafts.contains(draft.id),
              onAccept: () => _acceptDraft(draft),
              onReject: () => _rejectDraft(draft),
              onContinue: () => _continueDraft(draft),
            ),
          );
        },
      ),
    );
  }

  /// Dismissible strip above the tab strip: how many drafts are waiting and
  /// when the oldest one expires (the server list is oldest-first, so the
  /// first row is the closest to expiring). Tapping it opens the Drafts tab.
  Widget _draftBanner() {
    final remaining =
        _drafts.isEmpty ? null : draftRemainingLabel(_drafts.first.expiresAt);
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        border: Border.all(color: const Color(0xFFFCD34D)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _switchTab(AdminTab.drafts),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            children: [
              const Icon(Icons.edit_note, size: 20, color: Color(0xFFB45309)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$_draftCount abandoned draft${_draftCount == 1 ? '' : 's'} to review',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF92400E),
                      ),
                    ),
                    if (remaining != null)
                      Text(
                        remaining == 'Expired'
                            ? 'Oldest already expired'
                            : 'Oldest expires in $remaining',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFB45309),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                icon:
                    const Icon(Icons.close, size: 18, color: Color(0xFFB45309)),
                tooltip: 'Dismiss',
                onPressed: () => setState(() => _bannerDismissed = true),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabBar() {
    const tabs = [
      AdminTab.all,
      AdminTab.pending,
      AdminTab.packed,
      AdminTab.dispatched,
      AdminTab.drafts
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        children: [
          for (final t in tabs)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _switchTab(t),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    decoration: BoxDecoration(
                      color: _tab == t ? AppColors.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Center(
                      child: Text(
                        switch (t) {
                          AdminTab.all => 'All',
                          AdminTab.pending => 'Pending',
                          AdminTab.packed => 'Packed',
                          AdminTab.dispatched => 'Dispatched',
                          AdminTab.drafts => 'Drafts',
                        },
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _tab == t
                              ? Colors.white
                              : const Color(0xFF6B7280),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _filterPanel() {
    final hasFilters = activeFilterCount(
              from: _from,
              to: _to,
              agent: _agentFilter,
              customer: _customerFilter,
            ) >
            0 ||
        activeFilterCount(
              from: _draftFrom,
              to: _draftTo,
              agent: _draftAgentFilter,
              customer: _draftCustomerFilter,
            ) >
            0;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _filterField(
                  'From Date',
                  _dateChip(
                    label: _draftFrom,
                    hint: 'From date',
                    onTap: () => _pickDate(true),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _filterField(
                  'To Date',
                  _dateChip(
                    label: _draftTo,
                    hint: 'To date',
                    onTap: () => _pickDate(false),
                  ),
                ),
              ),
            ],
          ),
          if (!CatalogueSync.ordersEnabled || !CatalogueSync.isAgent) ...[
            const SizedBox(height: 10),
            _filterField('Agent', _agentDropdown()),
          ],
          const SizedBox(height: 10),
          _filterField('Customer', _customerChip()),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: OutlinedButton(
                    onPressed:
                        hasFilters && !_applyingFilters ? _clearFilters : null,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF374151),
                      side: const BorderSide(color: Color(0xFFE5E7EB)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text('Clear'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: StockFlowButton(
                    label: 'Apply',
                    loading: _applyingFilters,
                    enabled: !_applyingFilters,
                    onPressed: _applyFilters,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filterField(String label, Widget child) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Color(0xFF6B7280),
          ),
        ),
        const SizedBox(height: 4),
        child,
      ],
    );
  }

  Widget _dateChip(
      {required String label,
      required String hint,
      required VoidCallback onTap}) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        height: 44,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFE5E7EB)),
          borderRadius: BorderRadius.circular(10),
          color: Colors.white,
        ),
        child: Text(
          label.isEmpty ? hint : label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            color: label.isEmpty
                ? const Color(0xFF9CA3AF)
                : const Color(0xFF374151),
          ),
        ),
      ),
    );
  }

  Widget _agentDropdown() {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(10),
        color: Colors.white,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          value: _agents.any((agent) => agent.id == _draftAgentFilter)
              ? _draftAgentFilter
              : null,
          isExpanded: true,
          hint: const Text('All Agents',
              style: TextStyle(fontSize: 13, color: Color(0xFF9CA3AF))),
          items: [
            const DropdownMenuItem<int?>(
                value: null, child: Text('All Agents')),
            for (final a in _agents)
              DropdownMenuItem<int?>(
                  value: a.id, child: Text(a.user.username ?? 'Agent ${a.id}')),
          ],
          onChanged: (v) => setState(() => _draftAgentFilter = v),
        ),
      ),
    );
  }

  Widget _customerChip() {
    final selected = _customers.firstWhere(
      (c) => c.id == _draftCustomerFilter,
      orElse: () => const SimpleCustomer(id: 0, name: ''),
    );
    final label = _draftCustomerFilter == null
        ? 'All Customers'
        : (selected.id == 0 ? '#$_draftCustomerFilter' : selected.name);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: _pickCustomer,
      child: Container(
        height: 44,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFE5E7EB)),
          borderRadius: BorderRadius.circular(10),
          color: Colors.white,
        ),
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            color: _draftCustomerFilter == null
                ? const Color(0xFF9CA3AF)
                : const Color(0xFF374151),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Search field
// ---------------------------------------------------------------------------

class _SearchField extends StatefulWidget {
  const _SearchField(
      {required this.value, required this.onChanged, required this.hint});
  final String value;
  final ValueChanged<String> onChanged;
  final String hint;

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
  }

  @override
  void didUpdateWidget(_SearchField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      _controller.text = widget.value;
      if (!_controller.text.isNotEmpty && widget.value.isEmpty) {
        _controller.clear();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        hintText: widget.hint,
        hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF9CA3AF)),
        prefixIcon:
            const Icon(Icons.search, size: 17, color: Color(0xFF9CA3AF)),
        suffixIcon: widget.value.isEmpty
            ? null
            : IconButton(
                icon:
                    const Icon(Icons.close, size: 16, color: Color(0xFF9CA3AF)),
                onPressed: () {
                  _controller.clear();
                  widget.onChanged('');
                },
              ),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide:
              BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
        ),
      ),
    );
  }
}

class _FilterToggleChip extends StatelessWidget {
  const _FilterToggleChip(
      {required this.isOpen, required this.activeCount, required this.onTap});
  final bool isOpen;
  final int activeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFE5E7EB)),
            borderRadius: BorderRadius.circular(10),
            color: Colors.white,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isOpen ? 'Hide filters' : 'Show filters',
                maxLines: 1,
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.filter_alt_outlined,
                  size: 16, color: Color(0xFF9CA3AF)),
              if (activeCount > 0) ...[
                const SizedBox(width: 5),
                Container(
                  width: 16,
                  height: 16,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: Color(0xFFD97706),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$activeCount',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UnreadFilterChip extends StatelessWidget {
  const _UnreadFilterChip(
      {required this.selected, required this.count, required this.onTap});
  final bool selected;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : const Color(0xFF6B7280);
    const green = AppColors.unread;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? green : Colors.white,
          border: Border.all(color: selected ? green : const Color(0xFFE5E7EB)),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected
                  ? Icons.mark_email_unread
                  : Icons.mark_email_unread_outlined,
              size: 15,
              color: fg,
            ),
            const SizedBox(width: 5),
            Text(
              'Unread',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: 0.25)
                      : AppColors.unreadTint,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: selected ? Colors.white : green,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CustomerPickerSheet extends StatefulWidget {
  const _CustomerPickerSheet({required this.customers, required this.onSearch});
  final List<SimpleCustomer> customers;
  final Future<List<SimpleCustomer>> Function(String q) onSearch;

  @override
  State<_CustomerPickerSheet> createState() => _CustomerPickerSheetState();
}

class _CustomerPickerSheetState extends State<_CustomerPickerSheet> {
  List<SimpleCustomer> _items = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _items = widget.customers;
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SafeArea(
        child: SizedBox(
          height: 420,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  autofocus: true,
                  onChanged: (q) async {
                    setState(() => _loading = true);
                    final res = await widget.onSearch(q);
                    if (mounted) {
                      setState(() {
                        _items = res;
                        _loading = false;
                      });
                    }
                  },
                  decoration: InputDecoration(
                    hintText: 'Search customers...',
                    prefixIcon: const Icon(Icons.search,
                        size: 18, color: Color(0xFF9CA3AF)),
                    filled: true,
                    fillColor: const Color(0xFFF9FAFB),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: _loading
                    ? const LoadingSkeleton(
                        layout: LoadingSkeletonLayout.list,
                        label: 'Loading customers',
                      )
                    : ListView.builder(
                        itemCount: _items.length + 1,
                        itemBuilder: (ctx, i) {
                          if (i == 0) {
                            return ListTile(
                              title: const Text('All Customers',
                                  style: TextStyle(fontSize: 14)),
                              onTap: () => Navigator.pop(ctx, null),
                            );
                          }
                          final c = _items[i - 1];
                          return ListTile(
                            title: Text(c.name,
                                style: const TextStyle(fontSize: 14)),
                            subtitle: c.contact == null
                                ? null
                                : Text(c.contact!,
                                    style: const TextStyle(fontSize: 12)),
                            onTap: () => Navigator.pop(ctx, c),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaginationBar extends StatelessWidget {
  const _PaginationBar(
      {required this.currentPage,
      required this.totalPages,
      required this.onPage});
  final int currentPage;
  final int totalPages;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          PageArrowButton(
            icon: Icons.chevron_left,
            enabled: currentPage > 1,
            onTap: () => onPage(currentPage - 1),
          ),
          const SizedBox(width: 8),
          Text(
            'Page $currentPage of $totalPages',
            style: const TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
          ),
          const SizedBox(width: 8),
          PageArrowButton(
            icon: Icons.chevron_right,
            enabled: currentPage < totalPages,
            onTap: () => onPage(currentPage + 1),
          ),
        ],
      ),
    );
  }
}

class PageArrowButton extends StatelessWidget {
  const PageArrowButton(
      {super.key,
      required this.icon,
      required this.enabled,
      required this.onTap});
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: enabled
              ? AppColors.primary.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon,
            size: 18,
            color: enabled ? AppColors.primary : const Color(0xFFD1D5DB)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Order card — mirrors components/order/OrderCard.tsx
// ---------------------------------------------------------------------------

class _OrderCardView extends StatelessWidget {
  const _OrderCardView(
      {required this.order,
      required this.viewed,
      required this.pulse,
      required this.onTap,
      this.retained = false});
  final bool retained;
  final Order order;
  final bool viewed;
  final AnimationController pulse;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final status = OrderStatus.from(order.status);
    final dateTime = formatDateTime(order.createdAt);
    final currentOrderValue = order.items.fold<num>(
        0,
        (sum, item) =>
            sum +
            (num.tryParse(item.itemPrice ?? '') ?? 0) *
                item.quantity *
                (item.pieceCount ?? 1));
    final value = order.status == 'DISPATCHED'
        ? currentOrderValue +
            order.dispatchHistory.fold<num>(
              0,
              (sum, bundle) =>
                  sum + (num.tryParse(bundle.totalPrice ?? '') ?? 0),
            )
        : currentOrderValue;
    final unpackedCount = order.cardUnpackedLines ?? unpackedLineCount(order);

    return Material(
      color: viewed ? Colors.white : AppColors.unreadTint,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: viewed
                  ? const Color(0xFFF3F4F6)
                  : AppColors.unread.withValues(alpha: 0.3),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            StockflowAvatar(
                              id: order.customer.id,
                              name: order.customer.name,
                            ),
                            if (!viewed)
                              Positioned(
                                top: -2,
                                right: -2,
                                child: PulsingDot(controller: pulse),
                              ),
                          ],
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                order.customer.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: viewed
                                      ? const Color(0xFF374151)
                                      : const Color(0xFF111827),
                                ),
                              ),
                              Row(
                                children: [
                                  const Icon(Icons.person_outline,
                                      size: 12, color: Color(0xFF9CA3AF)),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Text(
                                      order.agent.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF9CA3AF)),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      StatusBadge(status),
                      const SizedBox(height: 4),
                      Text(
                        'ID #${order.id}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF4B5563),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (unpackedCount > 0) ...[
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: AppColors.unpackedBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              const Icon(Icons.inventory_2_outlined,
                                  size: 14, color: AppColors.unpackedFg),
                              const SizedBox(width: 4),
                              Text(
                                '$unpackedCount',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.unpackedFg,
                                ),
                              ),
                              const SizedBox(width: 3),
                              const Text(
                                'Unpacked',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.4,
                                  color: AppColors.unpackedFg,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              if (order.hasPartialDispatchRemainder)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 10),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: const BoxDecoration(
                    color: Color(0xFFFFF7ED),
                    border: Border(
                      left: BorderSide(color: Color(0xFFF97316), width: 4),
                    ),
                  ),
                  child: const Text(
                    'PARTIALLY DISPATCHED',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                      color: Color(0xFF9A3412),
                    ),
                  ),
                ),
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.only(top: 10),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xFFF9FAFB))),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            dateTime,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF4B5563),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Text(
                                formatSets(order.totalSets),
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF111827),
                                ),
                              ),
                              const Text(' • ',
                                  style: TextStyle(color: Color(0xFFD1D5DB))),
                              Text(
                                formatPieces(order.totalPieces),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF4B5563),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Text(
                      retained && order.cardValue == null
                          ? '—'
                          : formatInrInt(order.cardValue ?? value),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: Colors.black,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Abandoned draft card — Drafts tab only. Review happens INLINE (expand the
// items, Accept/Reject in the footer): there is deliberately no tap-through
// to `/admin/order/status/:id`, which is built for placed orders.
// ---------------------------------------------------------------------------

/// Remaining time until [expiresAt] (the server's derived
/// `created_at + 15min`), formatted as `'12m 30s'` / `'45s'` / `'2h 5m'`,
/// `'Expired'` once past, or null when the timestamp is absent/unparseable.
///
/// Recomputed on every build — deliberately NO per-second ticker, so the
/// Drafts tab never schedules frames on its own; any rebuild (tab switch,
/// pull-to-refresh, accept/reject, banner refresh) updates the label.
String? draftRemainingLabel(String? expiresAt, {DateTime? now}) {
  final expiry = expiresAt == null ? null : DateTime.tryParse(expiresAt);
  if (expiry == null) return null;
  final left = expiry.difference(now ?? DateTime.now());
  if (left.isNegative) return 'Expired';
  final seconds = left.inSeconds;
  if (seconds < 60) return '${left.inSeconds}s';
  final minutes = left.inMinutes;
  if (minutes < 60) return '${minutes}m ${seconds % 60}s';
  return '${left.inHours}h ${minutes % 60}m';
}

class _DraftCardView extends StatefulWidget {
  const _DraftCardView({
    super.key,
    required this.order,
    required this.isOwnDraft,
    required this.busy,
    required this.onAccept,
    required this.onReject,
    required this.onContinue,
  });

  final Order order;
  final bool isOwnDraft;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onReject;
  final VoidCallback onContinue;

  @override
  State<_DraftCardView> createState() => _DraftCardViewState();
}

class _DraftCardViewState extends State<_DraftCardView> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final remaining = draftRemainingLabel(order.expiresAt);
    final expired = remaining == 'Expired';
    final itemCount = order.items.length;
    final value = order.items.fold<num>(
        0,
        (sum, item) =>
            sum +
            (num.tryParse(item.itemPrice ?? '') ?? 0) *
                item.quantity *
                (item.pieceCount ?? 1));

    return Material(
      color: const Color(0xFFFFFBEB),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap:
            widget.busy ? null : () => setState(() => _expanded = !_expanded),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color:
                  expired ? const Color(0xFFFCA5A5) : const Color(0xFFFDE68A),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StockflowAvatar(
                    id: order.customer.id,
                    name: order.customer.name,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          order.customer.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF111827),
                          ),
                        ),
                        Row(
                          children: [
                            const Icon(Icons.person_outline,
                                size: 12, color: Color(0xFF9CA3AF)),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                order.agent.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFF9CA3AF)),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _expanded
                              ? 'Tap to hide items'
                              : 'Tap to view $itemCount item${itemCount == 1 ? '' : 's'}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFB45309),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const StatusBadge(OrderStatus.draft),
                      const SizedBox(height: 4),
                      Text(
                        order.id < 0
                            ? 'Saved on this device'
                            : 'ID #${order.id}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF4B5563),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (remaining != null) ...[
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: expired
                                ? const Color(0xFFFEE2E2)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            expired ? 'Expired' : 'Expires in $remaining',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: expired
                                  ? const Color(0xFFB91C1C)
                                  : const Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              if (_expanded) ...[
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.only(top: 10),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: Color(0xFFFDE68A))),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final item in order.items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.displayNameWithColor,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF374151),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${item.displaySizeGroup ?? ''} · x${item.quantity}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF6B7280),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.only(top: 10),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xFFFDE68A))),
                ),
                child: Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                formatDateTime(order.createdAt),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF4B5563),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Text(
                                    formatSets(order.totalSets),
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF111827),
                                    ),
                                  ),
                                  const Text(' • ',
                                      style:
                                          TextStyle(color: Color(0xFFD1D5DB))),
                                  Text(
                                    formatPieces(order.totalPieces),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF4B5563),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Text(
                          formatInrInt(value),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: Colors.black,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (widget.isOwnDraft)
                      StockFlowButton(
                        label: 'Continue Draft',
                        disabled: widget.busy,
                        onPressed: widget.onContinue,
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: StockFlowButton(
                              label: 'Reject',
                              destructive: true,
                              disabled: widget.busy,
                              onPressed: widget.onReject,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: StockFlowButton(
                              label: 'Accept',
                              disabled: widget.busy,
                              onPressed: widget.onAccept,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
