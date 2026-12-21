import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';

import '../api/api_client.dart';
import '../../features/items/catalogue_sync.dart';
import '../../features/items/item_sync_service.dart';
import '../../features/items/catalogue_image_cache.dart';
import '../../features/orders/local_order_draft.dart';
import '../../data/repositories.dart';
import '../cache/app_cache.dart';
import '../config/app_config.dart';
import 'sync_event.dart';
import 'ledger_mirror.dart';
import 'sync_signals.dart';
import 'sync_store.dart';

/// Realtime delta transport. Disabled unless built with
/// `--dart-define=REALTIME_SYNC=true`.
class SyncClient with WidgetsBindingObserver {
  SyncClient._(this._openSocket) {
    CatalogueSync.finance.onHistoryReady =
        () => unawaited(repos.tally.syncLedgerHistory());
    CatalogueSync.finance.onProjectionAvailable =
        () => SyncSignals.instance.financial.value++;
    CatalogueSync.finance.onAuthorizationChanged = () {
      SyncSignals.instance.financial.value++;
      repos.tally.clearLedgerHistoryStatus();
      unawaited(LedgerMirror.instance.clear().catchError((Object _) {}));
    };
  }

  static final SyncClient instance = SyncClient._(WebSocket.connect);

  @visibleForTesting
  SyncClient.withSocket(Future<WebSocket> Function(String) openSocket)
      : this._(openSocket);

  static const bool enabled =
      bool.fromEnvironment('REALTIME_SYNC', defaultValue: false);

  final SyncStore _store = SyncStore.instance;
  final Random _random = Random();
  final Future<WebSocket> Function(String) _openSocket;

  WebSocket? _socket;
  Timer? _reconnect;
  Timer? _itemFlush;
  Timer? _catchUpTimer;
  Timer? _fallback;
  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  Future<void>? _catchUpWork;
  int _pendingTail = 0;
  int _feedFailures = 0;
  bool _running = false;
  CancelToken? _ticketRequest;
  int _attempt = 0;
  String? _workspace;
  int? _company;
  String? _operatingMode;
  int _generation = 0;
  Future<void>? _workspaceConfirmation;

  bool get isRunning => _running;
  bool get isConnected => _socket != null;

  Iterable<CatalogueSync> get _projections => _operatingMode == 'STANDALONE'
      ? CatalogueSync.protectedProjections
          .where((projection) => !CatalogueSync.tallyProjections.contains(projection))
      : CatalogueSync.protectedProjections;

  Future<void> start() async {
    if (!enabled) {
      await confirmCommercialWorkspace();
      return;
    }
    if (_running) return;
    _running = true;
    WidgetsBinding.instance.addObserver(this);
    CatalogueSync.directory.directoryRevision.addListener(LocalOrderDraft.wakeQueue);
    _connectivity = Connectivity().onConnectivityChanged.listen((networks) {
      if (networks.any((network) => network != ConnectivityResult.none)) {
        _wake();
      }
    });
    _fallback = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_socket == null &&
          _workspace != null &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_catchUp());
      }
      if (_workspace != null &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        // Check the projection even when a committed publication hint was lost.
        _refreshProtectedProjections();
      }
    });
    await _connect();
  }

  Future<void> stop() async {
    _running = false;
    WidgetsBinding.instance.removeObserver(this);
    CatalogueSync.directory.directoryRevision.removeListener(LocalOrderDraft.wakeQueue);
    LocalOrderDraft.stopQueue();
    _generation++;
    _ticketRequest?.cancel();
    _ticketRequest = null;
    _attempt = 0;
    _workspaceConfirmation = null;
    _workspace = null;
    _company = null;
    _operatingMode = null;
    _reconnect?.cancel();
    _fallback?.cancel();
    unawaited(_connectivity?.cancel());
    _itemFlush?.cancel();
    _catchUpTimer?.cancel();
    _catchUpTimer = null;
    _pendingTail = 0;
    _feedFailures = 0;
    final socket = _socket;
    _socket = null;
    await socket?.close();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _wake();
  }

  void _wake() {
    if (!_running) return;
    LocalOrderDraft.wakeQueue();
    if (_socket == null) {
      _reconnect?.cancel();
      unawaited(_connect());
      return;
    }
    if (_workspace != null) {
      unawaited(_catchUp());
      _refreshProtectedProjections();
    }
  }

  Future<void> _connect() async {
    if (!_running || _ticketRequest != null || _socket != null) return;
    final attempt = CancelToken();
    _ticketRequest = attempt;
    final generation = _generation;
    try {
      final res = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/sync/ws-ticket/',
        options: Options(sendTimeout: const Duration(seconds: 15)),
        cancelToken: attempt,
      );
      if (generation != _generation || !_running) return;
      final ticket = (res.data?['ticket'] ?? '').toString();
      if (ticket.isEmpty) throw StateError('missing ticket');
      await _adoptWorkspace(res.data);
      if (!_running || generation != _generation) return;

      // The ticket already confirmed the workspace. Catch up while the
      // WebSocket handshakes so a slow or blocked upgrade cannot stall HTTP.
      if (_workspace != null) _catchUpTo(res.data?['cursor']);
      final socket = await _openSocket(_socketUrl(ticket).toString())
          .timeout(const Duration(seconds: 20));
      if (!_running || generation != _generation) {
        await socket.close();
        return;
      }
      _socket = socket;
      _attempt = 0;
      if (_workspace != null) _refreshProtectedProjections(reconnected: true);
      socket.listen(
        _onMessage,
        onDone: () => _onDisconnect(socket),
        onError: (_) => _onDisconnect(socket),
        cancelOnError: true,
      );
    } on DioException catch (e) {
      if (!_running || generation != _generation) return;
      if (e.response?.statusCode == 503) {
        // The WebSocket kill switch must not disable authorized HTTP recovery.
        // A first connection may not have confirmed a workspace yet.
        await _recoverWithoutSocket(generation);
        if (!_running || generation != _generation) return;
        _scheduleReconnect(minimumDelay: const Duration(seconds: 30));
      } else {
        _scheduleReconnect();
      }
    } catch (_) {
      if (_running && generation == _generation) {
        if (_workspace != null) unawaited(_catchUp());
        _scheduleReconnect();
      }
    } finally {
      if (identical(_ticketRequest, attempt)) _ticketRequest = null;
    }
  }

  Future<void> _recoverWithoutSocket(int generation) async {
    try {
      if (_workspace == null ||
          _store.refreshing ||
          ApiClient.commercialRefreshPending) {
        final state =
            await ApiClient.dio.get<Map<String, dynamic>>('/api/sync/state/');
        if (!_running || generation != _generation) return;
        await _adoptWorkspace(state.data);
      }
      if (!_running || generation != _generation || _workspace == null) return;
      await _catchUp();
    } catch (_) {
      // Keep the lifecycle active. The next bounded retry can verify the
      // workspace, and the existing HTTP timer recovers an established one.
    }
  }

  void _refreshProtectedProjections({bool force = false, bool reconnected = false}) {
    if (force || reconnected) LocalOrderDraft.wakeQueue();
    for (final projection in _projections) {
      unawaited(force
          ? projection.refreshDirectory()
          : projection.refreshIfDue(reconnected: reconnected));
    }
  }

  Uri _socketUrl(String ticket) {
    final base = Uri.parse(AppConfig.baseUrl);
    return base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '/ws/v1/sync/',
      queryParameters: {'ticket': ticket, 'mode': 'hint'},
      fragment: '',
    );
  }

  void _onDisconnect(WebSocket socket) {
    if (!identical(_socket, socket)) return;
    _socket = null;
    if (_workspace != null) unawaited(_catchUp());
    _scheduleReconnect();
  }

  void _scheduleReconnect({Duration minimumDelay = Duration.zero}) {
    if (!_running) return;
    _reconnect?.cancel();
    final seconds = min(30, 1 << min(_attempt, 5));
    _attempt++;
    final jitter = _random.nextInt(1000);
    _reconnect = Timer(
      Duration(
          milliseconds: max(seconds * 1000, minimumDelay.inMilliseconds) + jitter),
      _connect,
    );
  }

  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is! Map) return;
    final json = decoded.cast<String, dynamic>();
    switch (json['type']) {
      case 'sync.ready':
        unawaited(_ready(json));
        break;
      case 'ping':
        _send({'type': 'pong'});
        _requestCatchUp(json['cursor']);
        break;
      case 'sync.hint':
        _requestCatchUp(json['cursor']);
        break;
      case 'sync.event':
        _requestCatchUp(json['cursor'] ?? json['sequence']);
        break;
    }
  }

  Future<void> _ready(Map<String, dynamic> data) async {
    final generation = _generation;
    final socket = _socket;
    try {
      await _adoptWorkspace(data);
      if (generation == _generation && _workspace != null) {
        _catchUpTo(data['cursor']);
      }
    } catch (_) {
      // Retry via the next reconnect if refreshing the snapshot fails.
      if (generation == _generation && identical(socket, _socket)) {
        await socket?.close();
      }
    }
  }

  Future<void> _adoptWorkspace(Map<String, dynamic>? data) async {
    final workspace = data?['workspace'];
    final company = data?['company_id'];
    if (workspace is! String || company is! num) return;
    final generation = _generation;
    await _workspaceConfirmation;
    if (generation != _generation) return;
    final key = '$company:$workspace';
    final alreadyConfirmed = _workspace == workspace &&
        _company == company &&
        ApiClient.workspace == key &&
        AppCache.commercialWorkspaceConfirmed;
    final mode = data?['operating_mode'];
    if (mode is String || _workspace != workspace || _company != company) {
      _operatingMode = mode is String ? mode : null;
    }
    _workspace = workspace;
    _company = company.toInt();
    if (_store.workspace == key && !_store.refreshing) {
      ApiClient.setWorkspace(key);
      AppCache.commercialWorkspaceConfirmed = true;
      if (!alreadyConfirmed) {
        _refreshProtectedProjections();
        LocalOrderDraft.wakeQueue();
      }
      return;
    }
    ApiClient.commercialRefreshPending = true;
    await _catchUpWork;
    if (generation != _generation) return;
    _pendingTail = 0;
    await _resync();
  }

  Future<void> confirmCommercialWorkspace() async {
    if (!ApiClient.hasToken ||
        ApiClient.commercialRefreshPending ||
        (ApiClient.workspace != null &&
            AppCache.commercialWorkspaceConfirmed)) {
      return;
    }
    final pending = _workspaceConfirmation;
    if (pending != null) return pending;
    final confirmation = _confirmWithoutRealtime();
    _workspaceConfirmation = confirmation;
    try {
      await confirmation;
    } finally {
      if (identical(_workspaceConfirmation, confirmation)) {
        _workspaceConfirmation = null;
      }
    }
  }

  Future<void> refreshAfterWorkspaceSwitch() async {
    ApiClient.commercialRefreshPending = true;
    await _store.beginRefresh();
    await stop();
    final generation = _generation;
    await _catchUpWork;
    if (generation != _generation) {
      throw StateError('Could not verify the active workspace.');
    }
    await _resync(refreshItems: false, adoptCurrentWorkspace: true);
    SyncSignals.instance.customers.value++;
    SyncSignals.instance.orders.value++;
    if (enabled) unawaited(start());
  }

  Future<void> _confirmWithoutRealtime() async {
    final generation = _generation;
    try {
      final state =
          await ApiClient.dio.get<Map<String, dynamic>>('/api/sync/state/');
      if (generation != _generation) return;
      final workspace = state.data?['workspace'];
      final company = state.data?['company_id'];
      if (workspace is! String || company is! num) return;
      final key = '$company:$workspace';
      if (_store.workspace != key || _store.refreshing) {
        await _store.beginRefresh();
        await _store.clearBusinessData();
        await AppCache.invalidateCommercial();
      }
      if (generation != _generation) return;
      await _store.setWorkspace(key);
      if (generation == _generation) ApiClient.setWorkspace(key);
      final mode = state.data?['operating_mode'];
      _operatingMode = mode is String ? mode : null;
      _refreshProtectedProjections(force: true);
    } catch (_) {
      // Existing rows stay quarantined until a workspace can be verified.
    }
  }

  void _send(Map<String, dynamic> message) {
    try {
      _socket?.add(jsonEncode(message));
    } catch (_) {}
  }

  Future<void> _apply(
      SyncEvent event, void Function(ValueNotifier<int>) notify,
      void Function(CatalogueSync) refresh) async {
    if (_store.hasSeen(event.eventId)) return;
    final generation = _generation;
    final workspace = _workspace;

    if (event.touchesItems) {
      if (CatalogueImageCache.enabled &&
          (event.entity == 'catalogue_access' || event.entity == 'agent_item' ||
              event.isRemoval && event.entity != 'inventory')) {
        CatalogueImageCache.instance.suspendAuthorization();
      }
      _scheduleItemSync();
    } else if (event.entity == 'customer' && event.entityId != null) {
      if (event.isRemoval) {
        final session = LedgerMirror.sessionScope();
        final invalidateFinance =
            CatalogueSync.finance.invalidateCustomerFinance(event.entityId!);
        final invalidateProfile = CatalogueSync.directoryEnabled
            ? CatalogueSync.directory.forgetCustomerDetail(event.entityId!)
            : Future<void>.value();
        SyncSignals.instance.customerAccessRemoved.value = event;
        await Future.wait([invalidateFinance, invalidateProfile]);
        if (LedgerMirror.enabled) {
          repos.tally.clearLedgerHistoryStatus();
          if (session != null) {
            await LedgerMirror.instance.forgetCustomer(session, event.entityId!);
          }
          notify(SyncSignals.instance.financial);
          if (CatalogueSync.isAgent) {
            await CatalogueSync.ledgerMasters.invalidateMasterEntitlement();
            await CatalogueSync.ledgerGroups.invalidateMasterEntitlement();
          }
        }
      }
      if (CatalogueSync.ordersEnabled && event.isRemoval) {
        await CatalogueSync.orders.invalidateOrderDetail();
        SyncSignals.instance.orderDetails.value = {};
      }
      if (CatalogueSync.directoryEnabled) {
        refresh(CatalogueSync.directory);
      } else {
        await _refresh(
          entity: 'customer',
          id: event.entityId!,
          removal: event.isRemoval,
          cacheNamespaces: const ['customers', 'customer'],
        );
      }
      notify(SyncSignals.instance.customers);
      refresh(CatalogueSync.finance);
      if (CatalogueSync.isAgent) {
        refresh(CatalogueSync.ledgerMasters);
        refresh(CatalogueSync.ledgerGroups);
      }
    } else if ((event.entity == 'order' || event.entity == 'order_history_revoked') && event.entityId != null) {
      if (CatalogueSync.ordersEnabled) {
        await CatalogueSync.orders.invalidateOrderDetail(event.entityId,
            event.action == 'deleted' || event.entity == 'order_history_revoked' ||
                (CatalogueSync.isAgent && event.isRemoval));
        for (final namespace in const [
          'orders',
          'order',
          'unpacked',
          'dash',
          'dash-v4'
        ]) {
          await AppCache.invalidate(namespace);
        }
      } else {
        await _refresh(
          entity: 'order',
          id: event.entityId!,
          removal: event.isRemoval,
          cacheNamespaces: const [
            'orders',
            'order',
            'unpacked',
            'dash',
            'dash-v4'
          ],
        );
      }
      notify(SyncSignals.instance.orders);
    } else if (event.entity == 'order_customer_label' ||
        event.entity == 'agent_label') {
      if (CatalogueSync.ordersEnabled) {
        await CatalogueSync.orders.invalidateOrderDetail();
        refresh(CatalogueSync.orders);
      }
      for (final namespace in const ['orders', 'order', 'unpacked']) {
        await AppCache.invalidate(namespace);
      }
      notify(SyncSignals.instance.orders);
      if (event.entity == 'agent_label') {
        await AppCache.invalidate('customers');
        if (CatalogueSync.directoryEnabled) {
          refresh(CatalogueSync.directory);
        }
        notify(SyncSignals.instance.customers);
      }
    } else if (event.entity == 'agent') {
      await AppCache.invalidate('agents');
      refresh(CatalogueSync.agents);
      notify(SyncSignals.instance.agents);
    } else if (event.entity == 'order_read') {
      notify(SyncSignals.instance.viewedOrders);
    } else if (event.entity == 'financial') {
      notify(SyncSignals.instance.financial);
      refresh(CatalogueSync.finance);
      if (event.entityId == 0) {
        refresh(CatalogueSync.supplierFinance);
      }
    } else if (event.entity == 'supplier') {
      refresh(CatalogueSync.supplierFinance);
    } else if (event.entity == 'voucher_summary') {
      refresh(CatalogueSync.voucherSummaries);
    } else if (event.entity == 'ledger_master') {
      refresh(CatalogueSync.ledgerMasters);
      notify(SyncSignals.instance.tallyConfiguration);
    } else if (event.entity == 'ledger_group') {
      refresh(CatalogueSync.ledgerGroups);
    } else if (CatalogueSync.masterReferences[event.entity] case final projection?) {
      refresh(projection);
      notify(SyncSignals.instance.tallyConfiguration);
    } else if (event.entity == 'tally_status' || event.entity == 'invoice') {
      notify(SyncSignals.instance.tallyStatus);
      if (event.entity == 'invoice') {
        SyncSignals.instance.invoice.value = event;
      }
    } else if (event.entity == 'tally_configuration') {
      notify(SyncSignals.instance.tallyConfiguration);
      refresh(CatalogueSync.voucherTypes);
    } else if (event.entity == 'transport') {
      await AppCache.invalidate('transports');
      refresh(CatalogueSync.transports);
      notify(SyncSignals.instance.transports);
    } else if (event.entity == 'item_category') {
      await AppCache.invalidate('item-categories');
      refresh(CatalogueSync.itemCategories);
      notify(SyncSignals.instance.categories);
    }

    if (generation == _generation && workspace == _workspace) {
      await _store.markSeen(event.eventId);
    }
  }

  Future<void> _refresh({
    required String entity,
    required int id,
    required bool removal,
    required List<String> cacheNamespaces,
  }) async {
    final generation = _generation;
    final workspace = _workspace;
    for (final namespace in cacheNamespaces) {
      await AppCache.invalidate(namespace);
    }
    if (removal) {
      await _store.remove(entity, id);
      return;
    }
    try {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/${entity}s/$id/',
      );
      final data = res.data;
      if (data != null &&
          generation == _generation &&
          workspace == _workspace &&
          !_store.refreshing) {
        await _store.save(entity, id, data);
      }
    } on DioException catch (error) {
      if (generation != _generation || workspace != _workspace) return;
      if (error.response?.statusCode == 403 ||
          error.response?.statusCode == 404) {
        await _store.remove(entity, id);
        return;
      }
      rethrow;
    }
  }

  Future<void> _catchUp() async {
    if (!_running || _store.refreshing) return;
    final current = _catchUpWork;
    if (current != null) return current;
    _catchUpTimer?.cancel();
    _catchUpTimer = null;
    final requestedTail = _pendingTail;
    _pendingTail = 0;
    final work = _fetchChanges();
    _catchUpWork = work;
    try {
      await work;
    } finally {
      if (identical(_catchUpWork, work)) _catchUpWork = null;
      if (_pendingTail > requestedTail) _requestCatchUp(_pendingTail);
    }
  }

  Future<void> _fetchChanges() async {
    final generation = _generation;
    final expectedWorkspace = _workspace;
    final notifications = <ValueNotifier<int>>{};
    final orderDetails = <int>{};
    final vouchers = <int>{};
    final projections = <CatalogueSync>{};
    final catalogue = <SyncEvent>[];
    void notifyPage() {
      if (generation != _generation || expectedWorkspace != _workspace) return;
      for (final signal in notifications) {
        signal.value++;
      }
      notifications.clear();
      for (final projection in projections) {
        unawaited(projection.refreshDirectory());
      }
      projections.clear();
      if (orderDetails.isNotEmpty) {
        SyncSignals.instance.orderDetails.value = Set.of(orderDetails);
        orderDetails.clear();
      }
      if (vouchers.isNotEmpty) {
        SyncSignals.instance.vouchers.value = Set.of(vouchers);
        vouchers.clear();
      }
      if (catalogue.isNotEmpty) {
        SyncSignals.instance.catalogue.value = List.of(catalogue);
        catalogue.clear();
      }
    }

    try {
      var cursor = _store.cursor;
      for (var page = 0; page < 50; page++) {
        final res = await ApiClient.dio.get<Map<String, dynamic>>(
          '/api/sync/changes/',
          queryParameters: {
            'cursor': cursor,
            'limit': 200,
            if (_workspace != null) 'workspace': _workspace,
          },
        );
        if (generation != _generation || expectedWorkspace != _workspace) {
          return;
        }
        final data = res.data ?? const <String, dynamic>{};
        if (data['resync_required'] == true) {
          final workspace = data['workspace'];
          if (workspace is String) _workspace = workspace;
          await _resync();
          return;
        }
        final changes = data['changes'];
        if (changes is List) {
          final latest = <String, SyncEvent>{};
          for (final raw in changes) {
            if (raw is! Map) continue;
            final event = SyncEvent.tryParse(raw.cast<String, dynamic>());
            if (event != null) {
              latest['${event.entity}:${event.entityId}'] = event;
            }
          }
          for (final event in latest.values) {
            if (generation != _generation || expectedWorkspace != _workspace) {
              return;
            }
            if (_store.refreshing || _store.hasSeen(event.eventId)) continue;
            await _apply(event, notifications.add, projections.add);
            if ((event.entity == 'order' || event.entity == 'order_history_revoked') && event.entityId != null) {
              projections.add(CatalogueSync.orders);
              orderDetails.add(event.entityId!);
            }
            if (event.entity == 'invoice') projections.add(CatalogueSync.orders);
            if (event.entity == 'voucher_summary' && event.entityId != null) {
              vouchers.add(event.entityId!);
            }
            if (event.touchesItems) catalogue.add(event);
          }
        }
        if (generation != _generation || expectedWorkspace != _workspace) {
          return;
        }
        final next = (data['next_cursor'] as num?)?.toInt() ?? cursor;
        if (data['has_more'] == true && next <= cursor) return;
        cursor = next;
        await _store.setCursor(cursor);
        if (generation != _generation || expectedWorkspace != _workspace) return;
        _feedFailures = 0;
        notifyPage();
        if (data['has_more'] != true) return;
      }
      // Yield after a bounded pass without losing the server's has_more signal.
      _scheduleFeedContinuation(generation, expectedWorkspace, Duration.zero);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (generation == _generation && expectedWorkspace == _workspace &&
          (AppCache.isNetworkFailure(error) || status == 429 ||
              (status != null && status >= 500))) {
        final delay = Duration(seconds: 1 << min(_feedFailures, 5));
        _feedFailures++;
        _scheduleFeedContinuation(generation, expectedWorkspace, delay);
      }
    } catch (_) {
      // A later authorized wake can retry a failed local apply.
    } finally {
      notifyPage();
    }
  }

  void _scheduleFeedContinuation(int generation, String? workspace, Duration delay) {
    if (!_running || _catchUpTimer != null) return;
    _catchUpTimer = Timer(delay, () {
      _catchUpTimer = null;
      if (generation == _generation && _running && workspace == _workspace &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_catchUp());
      }
    });
  }

  void _catchUpTo(Object? tail) {
    if (tail is! int || tail < _store.cursor) {
      // Let the authorized HTTP feed detect a reset or a legacy ticket.
      unawaited(_catchUp());
    } else if (tail > _store.cursor) {
      _pendingTail = max(_pendingTail, tail);
      unawaited(_catchUp());
    }
  }

  void _requestCatchUp(Object? tail) {
    if (!_running || tail is! int || tail <= _store.cursor) return;
    _pendingTail = max(_pendingTail, tail);
    if (_catchUpWork != null || _catchUpTimer != null) return;
    _catchUpTimer = Timer(const Duration(milliseconds: 75), () {
      _catchUpTimer = null;
      unawaited(_catchUp());
    });
  }

  void _scheduleItemSync() {
    if (_itemFlush?.isActive == true) return;
    _itemFlush = Timer(const Duration(milliseconds: 100), () {
      unawaited(ItemSyncService.instance.trigger(force: true));
    });
  }

  Future<void> _resync({
    bool refreshItems = true,
    bool adoptCurrentWorkspace = false,
  }) async {
    final generation = _generation;
    final expectedWorkspace = _workspace;
    final expectedCompany = _company;
    ApiClient.commercialRefreshPending = true;
    await _store.beginRefresh();
    await _store.clearBusinessData();
    await AppCache.invalidateCommercial();
    SyncSignals.instance.customers.value++;
    SyncSignals.instance.orders.value++;
    SyncSignals.instance.orderDetails.value = {};
    if (refreshItems) await ItemSyncService.instance.trigger(force: true);
    final state =
        await ApiClient.dio.get<Map<String, dynamic>>('/api/sync/state/');
    final workspace = state.data?['workspace'];
    final company = state.data?['company_id'];
    if (generation != _generation ||
        expectedWorkspace != _workspace ||
        expectedCompany != _company ||
        workspace is! String ||
        company is! int ||
        (!adoptCurrentWorkspace &&
            (workspace != expectedWorkspace || company != expectedCompany))) {
      throw StateError('Commercial workspace changed.');
    }
    _workspace = workspace;
    _company = company;
    final cursor = (state.data?['cursor'] as num?)?.toInt();
    final mode = state.data?['operating_mode'];
    _operatingMode = mode is String ? mode : null;
    if (!CatalogueSync.directoryEnabled) {
      await _pullSnapshot('customers', generation, workspace);
    }
    if (!CatalogueSync.ordersEnabled) {
      await _pullSnapshot('orders', generation, workspace);
    }
    if (generation != _generation || workspace != _workspace) {
      throw StateError('Commercial workspace changed.');
    }
    if (cursor != null) await _store.setCursor(cursor);
    final key = '$company:$workspace';
    await _store.setWorkspace(key);
    ApiClient.setWorkspace(key);
    ApiClient.commercialRefreshPending = false;
    _refreshProtectedProjections(force: true);
    await AppCache.invalidate('transports');
    SyncSignals.instance.transports.value++;
    SyncSignals.instance.categories.value++;
    SyncSignals.instance.tallyStatus.value++;
    SyncSignals.instance.tallyConfiguration.value++;
    SyncSignals.instance.orderDetails.value = {};
    SyncSignals.instance.catalogue.value = [];
  }

  Future<void> _pullSnapshot(
      String entity, int generation, String? workspace) async {
    final singular = entity == 'customers' ? 'customer' : 'order';
    var cursor = 0;
    for (var page = 0; page < 50; page++) {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/sync/snapshot/',
        queryParameters: {
          'entity': entity,
          'cursor': cursor,
          'limit': 500,
          if (workspace != null) 'workspace': workspace,
        },
      );
      if (generation != _generation || workspace != _workspace) {
        throw StateError('Commercial workspace changed.');
      }
      final rows = res.data?['results'];
      if (rows is List) {
        for (final raw in rows) {
          if (raw is! Map) continue;
          final json = raw.cast<String, dynamic>();
          final id = (json['id'] as num?)?.toInt();
          if (id != null) await _store.save(singular, id, json);
        }
      }
      cursor = (res.data?['cursor'] as num?)?.toInt() ?? cursor;
      if (res.data?['has_more'] != true) return;
    }
    throw StateError('Commercial snapshot exceeds the refresh limit.');
  }
}
