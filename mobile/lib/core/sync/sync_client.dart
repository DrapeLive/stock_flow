import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';

import '../api/api_client.dart';
import '../../features/items/item_sync_service.dart';
import '../cache/app_cache.dart';
import '../config/app_config.dart';
import 'sync_event.dart';
import 'sync_signals.dart';
import 'sync_store.dart';

/// Realtime delta transport. Disabled unless built with
/// `--dart-define=REALTIME_SYNC=true`.
class SyncClient {
  SyncClient._();

  static final SyncClient instance = SyncClient._();

  static const bool enabled =
      bool.fromEnvironment('REALTIME_SYNC', defaultValue: false);

  final SyncStore _store = SyncStore.instance;
  final Random _random = Random();

  WebSocket? _socket;
  Timer? _reconnect;
  Timer? _itemFlush;
  Timer? _catchUpTimer;
  int? _catchUpFrom;
  Future<void> _queue = Future.value();
  bool _running = false;
  bool _connecting = false;
  int _attempt = 0;
  String? _workspace;
  int? _company;
  int _generation = 0;
  Future<void>? _workspaceConfirmation;

  bool get isRunning => _running;

  Future<void> start() async {
    if (!enabled) {
      await confirmCommercialWorkspace();
      return;
    }
    if (_running) return;
    _running = true;
    await _connect();
  }

  Future<void> stop() async {
    _running = false;
    _generation++;
    _workspaceConfirmation = null;
    _workspace = null;
    _company = null;
    _reconnect?.cancel();
    _itemFlush?.cancel();
    _catchUpTimer?.cancel();
    _catchUpTimer = null;
    final socket = _socket;
    _socket = null;
    await socket?.close();
  }

  Future<void> _connect() async {
    if (!_running || _connecting) return;
    _connecting = true;
    final generation = _generation;
    try {
      final res = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/sync/ws-ticket/',
        options: Options(sendTimeout: const Duration(seconds: 15)),
      );
      if (generation != _generation || !_running) return;
      final ticket = (res.data?['ticket'] ?? '').toString();
      if (ticket.isEmpty) throw StateError('missing ticket');
      await _adoptWorkspace(res.data);

      final socket = await WebSocket.connect(_socketUrl(ticket).toString())
          .timeout(const Duration(seconds: 20));
      if (!_running || generation != _generation) {
        await socket.close();
        return;
      }
      _socket = socket;
      _attempt = 0;
      socket.listen(
        _onMessage,
        onDone: () => _onDisconnect(socket),
        onError: (_) => _onDisconnect(socket),
        cancelOnError: true,
      );
      await _catchUp();
    } on DioException catch (e) {
      if (e.response?.statusCode == 503) {
        _running = false;
      } else {
        _scheduleReconnect();
      }
    } catch (_) {
      _scheduleReconnect();
    } finally {
      _connecting = false;
    }
  }

  Uri _socketUrl(String ticket) {
    final base = Uri.parse(AppConfig.baseUrl);
    return base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '/ws/v1/sync/',
      queryParameters: {'ticket': ticket},
      fragment: '',
    );
  }

  void _onDisconnect(WebSocket socket) {
    if (!identical(_socket, socket)) return;
    _socket = null;
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (!_running) return;
    _reconnect?.cancel();
    final seconds = min(30, 1 << min(_attempt, 5));
    _attempt++;
    final jitter = _random.nextInt(1000);
    _reconnect = Timer(
      Duration(seconds: seconds, milliseconds: jitter),
      _connect,
    );
  }

  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return;
    final json = decoded.cast<String, dynamic>();
    switch (json['type']) {
      case 'sync.ready':
        unawaited(_ready(json));
        break;
      case 'ping':
        _send({'type': 'pong'});
        break;
      case 'sync.event':
        final event = SyncEvent.tryParse(json);
        if (event != null) _enqueue(event);
        break;
    }
  }

  Future<void> _ready(Map<String, dynamic> data) async {
    try {
      await _adoptWorkspace(data);
      await _catchUp();
    } catch (_) {
      // Retry via the next reconnect if refreshing the snapshot fails.
      await _socket?.close();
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
    _workspace = workspace;
    _company = company.toInt();
    if (_store.workspace == key && !_store.refreshing) {
      ApiClient.setWorkspace(key);
      AppCache.commercialWorkspaceConfirmed = true;
      return;
    }
    ApiClient.commercialRefreshPending = true;
    await _queue;
    _catchUpFrom = null;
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
    await _queue;
    final state =
        await ApiClient.dio.get<Map<String, dynamic>>('/api/sync/state/');
    final workspace = state.data?['workspace'];
    final company = state.data?['company_id'];
    if (generation != _generation || workspace is! String || company is! int) {
      throw StateError('Could not verify the active workspace.');
    }
    _workspace = workspace;
    _company = company;
    await _resync(refreshItems: false);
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
    } catch (_) {
      // Existing rows stay quarantined until a workspace can be verified.
    }
  }

  void _send(Map<String, dynamic> message) {
    try {
      _socket?.add(jsonEncode(message));
    } catch (_) {}
  }

  void _enqueue(SyncEvent event) {
    final generation = _generation;
    final workspace = _workspace;
    _queue = _queue.then((_) async {
      if (generation == _generation &&
          workspace == _workspace &&
          !_store.refreshing) {
        await _apply(event);
      }
    }).catchError((_) {});
  }

  Future<void> _apply(SyncEvent event) async {
    if (_store.hasSeen(event.eventId)) return;
    final previous = _store.cursor;
    final gap = previous > 0 && event.sequence > previous + 1;
    await _store.markSeen(event.eventId, sequence: event.sequence);

    if (event.touchesItems) {
      _scheduleItemSync();
    } else if (event.entity == 'customer' && event.entityId != null) {
      await _refresh(
        entity: 'customer',
        id: event.entityId!,
        removal: event.isRemoval,
        cacheNamespaces: const ['customers', 'customer'],
      );
      SyncSignals.instance.customers.value++;
    } else if (event.entity == 'order' && event.entityId != null) {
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
      SyncSignals.instance.orders.value++;
    } else if (event.entity == 'agent') {
      await AppCache.invalidate('agents');
      SyncSignals.instance.agents.value++;
    } else if (event.entity == 'financial') {
      SyncSignals.instance.financial.value++;
    }

    if (gap) _scheduleCatchUp(previous);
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
    } catch (_) {
      // The next successful list/get refills the mirror.
    }
  }

  Future<void> _catchUp() async {
    if (!_running || _catchUpTimer != null) return;
    _catchUpTimer = Timer(const Duration(milliseconds: 50), () {});
    final from = _catchUpFrom;
    final generation = _generation;
    final expectedWorkspace = _workspace;
    _catchUpFrom = null;
    try {
      var cursor = from ?? _store.cursor;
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
          for (final raw in changes) {
            if (raw is! Map) continue;
            final event = SyncEvent.tryParse(raw.cast<String, dynamic>());
            if (event != null && !_store.refreshing) await _apply(event);
          }
        }
        cursor = (data['next_cursor'] as num?)?.toInt() ?? cursor;
        await _store.setCursor(cursor);
        if (data['has_more'] != true) return;
      }
    } catch (_) {
      // Reconnect or the next lifecycle event retries the catch-up.
    } finally {
      if (generation == _generation) {
        _catchUpTimer?.cancel();
        _catchUpTimer = null;
      }
    }
  }

  void _scheduleCatchUp([int? from]) {
    if (!_running) return;
    if (from != null) {
      _catchUpFrom = _catchUpFrom == null ? from : min(_catchUpFrom!, from);
    }
    _catchUpTimer?.cancel();
    _catchUpTimer = Timer(const Duration(seconds: 2), () {
      _catchUpTimer = null;
      unawaited(_catchUp());
    });
  }

  void _scheduleItemSync() {
    _itemFlush?.cancel();
    _itemFlush = Timer(const Duration(milliseconds: 400), () {
      unawaited(ItemSyncService.instance.trigger(force: true));
    });
  }

  Future<void> _resync({bool refreshItems = true}) async {
    final generation = _generation;
    final workspace = _workspace;
    final company = _company;
    ApiClient.commercialRefreshPending = true;
    await _store.beginRefresh();
    await _store.clearBusinessData();
    await AppCache.invalidateCommercial();
    SyncSignals.instance.customers.value++;
    SyncSignals.instance.orders.value++;
    if (refreshItems) await ItemSyncService.instance.trigger(force: true);
    final state =
        await ApiClient.dio.get<Map<String, dynamic>>('/api/sync/state/');
    if (generation != _generation ||
        workspace != _workspace ||
        state.data?['workspace'] != workspace ||
        state.data?['company_id'] != company) {
      throw StateError('Commercial workspace changed.');
    }
    final cursor = (state.data?['cursor'] as num?)?.toInt();
    await _pullSnapshot('customers', generation, workspace);
    await _pullSnapshot('orders', generation, workspace);
    if (generation != _generation || workspace != _workspace) {
      throw StateError('Commercial workspace changed.');
    }
    if (cursor != null) await _store.setCursor(cursor);
    final key = '$company:$workspace';
    await _store.setWorkspace(key);
    ApiClient.setWorkspace(key);
    ApiClient.commercialRefreshPending = false;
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
