import 'dart:async';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../../core/api/api_client.dart';
import '../../core/cache/app_cache.dart';
import '../../core/config/app_config.dart';
import '../../data/catalogue_database.dart';
import '../../data/item_store.dart';
import '../../models/models.dart';
import 'catalogue_sync.dart';

/// Orchestrates incremental inventory sync into [ItemStore].
///
/// Contract:
/// - Bootstrap download of `/api/items/sync/` pages, rendered as they land.
/// - Delta syncs keyed by the server cursor (a commit-ordered sequence), with a
///   30s overlap kept only for legacy ISO cursors so overlaps are idempotently
///   replayed and no change is missed between rounds.
/// - The server's `check` fingerprint is compared to the local store; on
///   mismatch a full reconcile is scheduled, rate-limited to once/60s.
/// - Single-flight: only one network round runs at a time; a `force` request
///   during a round is remembered and replayed after it finishes.
/// - `force` (pull-to-refresh, own writes) bypasses the 10s min interval.
/// - Network failure keeps the store intact; the reason is surfaced to the
///   screen via [lastError].
class ItemSyncService with WidgetsBindingObserver {
  ItemSyncService._();

  static final ItemSyncService instance = ItemSyncService._();

  static const Duration minInterval = Duration(seconds: 10);
  static const Duration overlapWindow = Duration(seconds: 30);
  static const Duration reconcileDelay = Duration(seconds: 60);

  /// Bumped on every store mutation so screens can rebuild.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Timestamp of the last successful sync.
  final ValueNotifier<DateTime?> lastSynced = ValueNotifier<DateTime?>(null);

  /// True while a sync round is in flight.
  final ValueNotifier<bool> syncing = ValueNotifier<bool>(false);

  /// Human-readable reason for the last sync failure (null when healthy).
  final ValueNotifier<String?> lastError = ValueNotifier<String?>(null);

  DateTime? _lastRun;
  Completer<void>? _inFlight;
  bool _pending = false;
  bool _pendingForce = false;
  DateTime? _reconcileAt;

  bool _attached = false;
  Timer? _poll;
  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  final snapshotItems = ValueNotifier<int?>(null);
  Future<void>? _imageWork;
  CancelToken? _imageCancel;
  (String, String)? _checkedImages;
  DateTime? _imageCheckTime;

  /// Registers the app-lifecycle observer so resuming re-syncs in the
  /// background. Safe to call repeatedly.
  void attach() {
    if (_attached) return;
    _attached = true;
    WidgetsBinding.instance.addObserver(this);
    if (AppConfig.localCatalogue) {
      _poll = Timer.periodic(const Duration(seconds: 60), (_) {
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          trigger();
        }
      });
      _connectivity = Connectivity().onConnectivityChanged.listen((networks) {
        if (networks.any((network) => network != ConnectivityResult.none)) {
          trigger(force: true);
        }
      });
    }
  }

  void detach() {
    if (!_attached) return;
    _attached = false;
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    unawaited(_connectivity?.cancel());
    _lastRun = null;
    unawaited(stopImagePrefetch());
  }

  Future<void> stopImagePrefetch() async {
    _checkedImages = null;
    _imageCheckTime = null;
    _imageCancel?.cancel();
    await _imageWork;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      trigger();
    }
  }

  /// Starts a sync round. Never throws; failures land in [lastError].
  Future<void> trigger({bool force = false}) async {
    final inFlight = _inFlight;
    if (inFlight != null) {
      if (force) {
        _pending = true;
        _pendingForce = true;
      }
      return inFlight.future;
    }
    final now = DateTime.now();
    if (!force && _lastRun != null && now.difference(_lastRun!) < minInterval) {
      return;
    }
    _lastRun = now;
    syncing.value = true;
    lastError.value = null;
    final completer = Completer<void>();
    _inFlight = completer;
    try {
      await _run(now, force: force);
      completer.complete();
    } catch (e) {
      _handleFailure(e);
      completer.complete();
    } finally {
      _inFlight = null;
      syncing.value = false;
      snapshotItems.value = null;
    }
    if (_pending) {
      final wasForce = _pendingForce;
      _pending = false;
      _pendingForce = false;
      await trigger(force: wasForce);
    }
  }

  Future<void> _run(DateTime started, {required bool force}) async {
    if (AppConfig.localCatalogue) {
      final owner = CatalogueSync.owner();
      if (owner == null) return;
      try {
        await CatalogueSync.instance
            .synchronize(owner, (count) => snapshotItems.value = count);
        if (CatalogueSync.owner() == owner) {
          lastSynced.value = DateTime.now();
          _startImagePrefetch(owner);
        }
      } finally {
        revision.value++;
      }
      return;
    }
    final store = ItemStore.instance;
    final reconcileDue = _reconcileAt != null && started.isAfter(_reconcileAt!);
    if (reconcileDue) _reconcileAt = null;

    if (!store.hasBootstrapped || reconcileDue) {
      await _bootstrap();
    } else {
      final cursor = store.cursor;
      if (cursor == null) {
        await _bootstrap();
        return;
      }
      await _delta(store, _overlap(cursor));
    }
    lastSynced.value = DateTime.now();
  }

  void _startImagePrefetch(String owner) {
    if (kIsWeb || !_attached || _imageWork != null) return;
    final cancel = CancelToken();
    _imageCancel = cancel;
    _imageWork = _prefetchImages(owner, cancel).catchError((Object _) {
      // Media failures do not invalidate the committed catalogue.
    }).whenComplete(() {
      _imageCancel = null;
      _imageWork = null;
    });
  }

  Future<void> _prefetchImages(String owner, CancelToken cancel) async {
    final store = CatalogueDatabase.instance;
    final cursor = (await store.state(owner))?['cursor'] as String?;
    final lastChecked = _imageCheckTime;
    if (cursor == null ||
        (_checkedImages == (owner, cursor) && lastChecked != null &&
            DateTime.now().difference(lastChecked) < const Duration(days: 1))) {
      return;
    }
    bool current() => !cancel.isCancelled && _attached && CatalogueSync.owner() == owner;
    final urls = <String>{};
    var before = 1 << 62;
    while (current() && urls.length < AppCache.imageCacheCapacity) {
      final page = await store.read(owner, limit: 100, before: before);
      if (page == null || page.state['cursor'] != cursor || !current()) return;
      for (final item in page.rows) {
        for (final image in [
          item['thumb'],
          for (final variant in asList(item['variants'], (row) => row)) variant['image'],
        ]) {
          final url = productPrefetchUrl(image);
          if (url != null && urls.length < AppCache.imageCacheCapacity) urls.add(url);
        }
      }
      if (!page.more || page.rows.isEmpty) break;
      before = page.rows.last['id'] as int;
    }
    if (!current()) return;
    final beforeSync = AppCache.prefsBox.get('catalogue_images');
    final previous = beforeSync is Map && beforeSync['owner'] == owner
        ? (beforeSync['urls'] as List).cast<String>().toSet() : <String>{};
    final cache = AppCache.imageCacheManager;
    for (final url in previous.difference(urls)) {
      if (!current()) return;
      await cache.removeFile(url);
    }
    if (!current()) return;
    await AppCache.prefsBox.put('catalogue_images', {'owner': owner, 'urls': urls.toList()});

    final media = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
      followRedirects: false,
    ));
    try {
      const maxRetainedBytes = 128 * 1024 * 1024;
      var retainedBytes = 0;
      for (final url in urls) {
        if (!current()) return;
        if (retainedBytes >= maxRetainedBytes) break;
        final cached = await cache.getFileFromCache(url);
        if (cached != null && cached.validTill.isAfter(DateTime.now()) &&
            await cached.file.exists()) {
          retainedBytes += await cached.file.length();
          continue;
        }
        if (!current()) return;
        final response = await media.get<ResponseBody>(url, cancelToken: cancel,
          options: Options(responseType: ResponseType.stream,
            validateStatus: (status) => status == 200 || status == 404 || status == 410));
        final body = response.data;
        if (body == null) continue;
        final type = response.headers.value(Headers.contentTypeHeader)?.split(';').first;
        final extension = const {'image/jpeg': 'jpg', 'image/png': 'png',
          'image/webp': 'webp', 'image/gif': 'gif'}[type];
        final bytes = BytesBuilder(copy: false);
        const maxImageBytes = 5 * 1024 * 1024;
        var usable = response.statusCode == 200 && extension != null;
        await for (final chunk in body.stream) {
          if (!usable || !current() ||
              bytes.length + chunk.length > maxImageBytes ||
              retainedBytes + bytes.length + chunk.length > maxRetainedBytes) {
            usable = false;
            break;
          }
          bytes.add(chunk);
        }
        if (usable && bytes.isNotEmpty && current()) {
          retainedBytes += bytes.length;
          await cache.putFile(url, bytes.takeBytes(),
            fileExtension: extension!, maxAge: AppCache.imageCacheLifetime);
        }
      }
      if (current()) {
        _checkedImages = (owner, cursor);
        _imageCheckTime = DateTime.now();
      }
    } finally {
      media.close(force: true);
    }
  }

  @visibleForTesting
  static String? productPrefetchUrl(Object? image) {
    if (image is! String || image.isEmpty) return null;
    final path = AppConfig.resolveImageUrl(image);
    final uri = Uri.tryParse(path);
    final backend = Uri.tryParse(ApiClient.dio.options.baseUrl);
    if (uri == null || !const {'https', 'http'}.contains(uri.scheme) ||
        uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.hasFragment) {
      return null;
    }
    final sameBackend = backend != null && backend.host.isNotEmpty &&
        uri.origin == backend.origin && uri.path.startsWith('/media/');
    final configuredMedia = AppConfig.mediaDomain.isNotEmpty &&
        uri.origin == 'https://${AppConfig.mediaDomain}';
    return sameBackend || configuredMedia ? path : null;
  }

  /// Full download, applied page by page so partial results are already
  /// renderable. Ends with a verify round that double-checks the store.
  Future<void> _bootstrap() async {
    final store = ItemStore.instance;
    await store.clearStore();
    revision.value++;
    var page = 1;
    String? cursor;
    int? archiveAfterDays;
    while (true) {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/items/sync/',
        queryParameters: {'page': page, 'page_size': ItemStore.pageSize},
      );
      final data = res.data ?? <String, dynamic>{};
      cursor = s(data['cursor'], '').isEmpty ? null : s(data['cursor']);
      archiveAfterDays = (data['archive_after_days'] as num?)?.toInt();
      await store.adoptServerTime(s(data['server_time'], ''));
      final items = data['items'] as List? ?? const [];
      final changed = await store.upsertItems(
        items.map((e) => (e as Map).cast<String, dynamic>()),
      );
      if (changed > 0) revision.value++;
      final next = data['next_page'];
      if (items.isEmpty || next == null) break;
      page = (next as num).toInt();
    }
    await store.commitBootstrap(
        cursor: cursor, archiveAfterDays: archiveAfterDays);
    revision.value++;
    if (cursor != null) {
      await _delta(store, cursor); // verifies via server `check`
    }
  }

  /// Applies item/stock/removed deltas, saves the new cursor and verifies the
  /// local store against the server `check`. Returns whether it matched.
  Future<bool> _delta(ItemStore store, String since) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/items/sync/',
      queryParameters: {'since': since},
    );
    final data = res.data ?? <String, dynamic>{};
    if (s(data['mode'], 'delta') == 'full') {
      await _bootstrap();
      return true;
    }
    final cursor = s(data['cursor'], '').isEmpty ? null : s(data['cursor']);
    final archiveAfterDays = (data['archive_after_days'] as num?)?.toInt();
    await store.adoptServerTime(s(data['server_time'], ''));

    final changed = await store.upsertItems((data['items'] as List? ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>()));
    if (changed > 0) revision.value++;

    final applied =
        await store.applyStockRows(data['stock'] as List? ?? const []);
    if (applied > 0) revision.value++;

    final removed =
        await store.removeItems(data['removed_item_ids'] as List? ?? const []);
    if (removed > 0) revision.value++;

    await store.commitDelta(cursor: cursor, archiveAfterDays: archiveAfterDays);

    final check = (data['check'] as Map?) ?? const <String, dynamic>{};
    final expected = (
      items: asInt(check['items']) ?? -1,
      totalStock: asInt(check['total_stock']) ?? -1,
    );
    final local = store.check();
    final ok = expected.items >= 0 && expected == local;
    if (!ok) _scheduleReconcile();
    return ok;
  }

  void _scheduleReconcile() {
    if (_reconcileAt != null) return;
    _reconcileAt = DateTime.now().add(reconcileDelay);
  }

  String _overlap(String cursor) {
    // The durable sequence cursor needs no time overlap; legacy ISO cursors do.
    if (int.tryParse(cursor) != null) return cursor;
    final t = DateTime.tryParse(cursor);
    final base = t?.toUtc() ?? DateTime.now().toUtc();
    return base.subtract(overlapWindow).toIso8601String();
  }

  void _handleFailure(Object e) {
    final offline = e is DioException &&
        e.response == null &&
        {
          DioExceptionType.connectionTimeout,
          DioExceptionType.sendTimeout,
          DioExceptionType.receiveTimeout,
          DioExceptionType.connectionError,
          DioExceptionType.unknown,
        }.contains(e.type);
    lastError.value =
        offline ? "Couldn't sync. You're offline." : "Couldn't sync. Retry.";
  }
}
