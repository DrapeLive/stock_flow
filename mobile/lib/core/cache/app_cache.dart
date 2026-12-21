import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_ce/hive.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/perf.dart';
import '../config/app_config.dart';

/// Hive-backed cache replicating the web app's client-side "don't refetch every
/// time" behaviour (module-level size-range cache, sessionStorage filters,
/// viewed-order-ids, transport/brand/customer lists).
///
/// Boxes:
///  - `session` — migration markers (credentials use platform secure storage)
///  - `prefs`   — persisted UI state (dashboard tab/filters, viewed order ids)
///  - `cache`   — process-local TTL cache keyed by `namespace::key`
class AppCache {
  AppCache._();

  static const String sessionBoxName = 'session';
  static const String prefsBoxName = 'prefs';
  static const String cacheBoxName = 'cache';
  static const String itemSyncBoxName = 'itemSync';
  static const String syncBoxName = 'sync';
  static const String syncRowsBoxName = 'syncRows';

  static late Box<dynamic> sessionBox;
  static late Box<dynamic> prefsBox;
  static late Box<dynamic> cacheBox;
  static late Box<dynamic> itemSyncBox;
  static late Box<dynamic> syncBox;
  static late Box<dynamic> syncRowsBox;
  static int _commercialGeneration = 0;
  static const _secureSessionKey = 'stockflow.active-session';
  static const _signedOutKey = 'secure-session-signed-out';
  static const _legacySessionCleanedKey = 'secure-session-legacy-cleaned';
  static const _legacyCacheCleanedKey = 'protected-cache-legacy-cleaned';
  static const _sessionFields = ['access', 'refresh', 'user'];
  static const _secureStorage = FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static Map<String, dynamic> _secureSession = {};
  static Future<void> _sessionWrite = Future.value();
  static int _sessionEpoch = 0;
  static bool commercialWorkspaceConfirmed = true;
  static const commercialNamespaces = {
    'customers',
    'customer',
    'orders',
    'order-views',
    'order',
    'logs',
    'unpacked',
    'dashboard',
    'dash',
    'dash-v4',
    'outstanding',
    'invoice',
    'invoices',
  };

  static bool isNetworkFailure(Object error) =>
      error is DioException &&
      error.response == null &&
      error.type != DioExceptionType.cancel;

  static Future<void> invalidateCommercial() async {
    _commercialGeneration++;
    for (final namespace in commercialNamespaces) {
      await invalidate(namespace);
    }
  }

  /// On-disk image cache used by every [CachedNetworkImage] in the app.
  ///
  /// Overrides the library default (only ~100 files / 30-day retention) so
  /// product photos stay local across restarts and are not refetched on
  /// revisits. Bounded by a 2000-file LRU cap, images expire after a year.
  /// Wiped on logout for privacy.
  static const imageCacheCapacity = 2000;
  static const imageCacheLifetime = Duration(days: 365);
  static final CacheManager imageCacheManager = CacheManager(
    Config(
      'app_images',
      stalePeriod: imageCacheLifetime,
      maxNrOfCacheObjects: imageCacheCapacity,
    ),
  );

  /// Drop pending, decoded and live images at an authentication boundary.
  static void clearDecodedImages() {
    imageCache.clear();
    imageCache.clearLiveImages();
  }

  static Future<void> clearImageFiles() async {
    try {
      await Future.wait([
        prefsBox.delete('catalogue_images'),
        imageCacheManager.emptyCache(),
      ]);
    } catch (_) {
      // A failed temporary-file cleanup must not prevent signing out.
    }
  }

  static Future<void> init({VoidCallback? warmRetainedStore}) async {
    commercialWorkspaceConfirmed = false;
    final dir = await getApplicationDocumentsDirectory();
    Hive.init(dir.path);
    sessionBox = await Hive.openBox(sessionBoxName);
    if (sessionBox.get(_signedOutKey) != true) warmRetainedStore?.call();
    prefsBox = await Hive.openBox(prefsBoxName);
    itemSyncBox = await Hive.openBox(itemSyncBoxName);
    syncBox = await Hive.openBox(syncBoxName);
    await _discardLegacyResponseCache();
    cacheBox = await Hive.openBox(cacheBoxName, bytes: Uint8List(0));
    syncRowsBox = await Hive.openBox(syncRowsBoxName, bytes: Uint8List(0));

    Perf.start('startup:secure-session');
    await _restoreSecureSession();
    Perf.end('startup:secure-session', 'secure session read');
  }

  static Future<void> _discardLegacyResponseCache() async {
    // Old responses have no durable authorization proof. Reuse only the signed
    // SQLite projections and the existing realtime metadata after an upgrade.
    try {
      await Hive.deleteBoxFromDisk(cacheBoxName);
      final rows = syncBox.keys.where((key) => key != 'meta').toList();
      if (rows.isNotEmpty || sessionBox.get(_legacyCacheCleanedKey) != true) {
        await syncBox.deleteAll(rows);
        await syncBox.compact();
        await sessionBox.put(_legacyCacheCleanedKey, true);
      }
    } catch (_) {
      // Retry cleanup at the next startup. Neither legacy response source is read.
    }
  }

  // -- session ------------------------------------------------------------

  @visibleForTesting
  static void seedSessionForTest(Map<String, dynamic> data) =>
      _secureSession = Map.of(data);

  static dynamic sessionGet(String key) => _secureSession[key];

  static Future<void> _discardLegacySession() async {
    if (_sessionFields.any(sessionBox.containsKey) ||
        sessionBox.get(_legacySessionCleanedKey) != true) {
      await sessionBox.deleteAll(_sessionFields);
      await sessionBox.compact();
      await sessionBox.put(_legacySessionCleanedKey, true);
    }
  }

  static Future<void> _restoreSecureSession() async {
    _secureSession = {};
    if (sessionBox.get(_signedOutKey) == true) {
      await _deleteSecureSession();
    } else {
      try {
        final saved = await _secureStorage.read(key: _secureSessionKey);
        if (saved != null) {
          final stored = jsonDecode(saved) as Map<String, dynamic>;
          if (stored['origin'] == null ||
              stored['origin'] == AppConfig.baseUrl) {
            _secureSession = {
              for (final key in _sessionFields) key: stored[key],
            };
          }
        } else if (sessionBox.get(_legacySessionCleanedKey) != true &&
            sessionBox.get('access') is String &&
            sessionBox.get('user') is Map) {
          await saveSession({
            for (final key in _sessionFields) key: sessionBox.get(key),
          });
        }
      } catch (_) {
        // Authorization remains closed if platform secure storage cannot open.
      }
    }
    try {
      await _discardLegacySession();
    } catch (_) {
      _secureSession = {};
    }
  }

  static Future<void> saveSession(Map<String, dynamic> data) {
    final epoch = _sessionEpoch;
    final write = _sessionWrite.then((_) async {
      if (epoch != _sessionEpoch) return;
      await _secureStorage.write(
        key: _secureSessionKey,
        value: jsonEncode({...data, 'origin': AppConfig.baseUrl}),
      );
      if (epoch != _sessionEpoch) return;
      await sessionBox.put(_signedOutKey, false);
      if (epoch == _sessionEpoch) _secureSession = Map.of(data);
    });
    _sessionWrite = write.catchError((Object _) {});
    return write;
  }

  static Future<void> clearSession() async {
    _sessionEpoch++;
    _commercialGeneration++;
    commercialWorkspaceConfirmed = false;
    _secureSession = {};
    final clear = _sessionWrite.then((_) async {
      try {
        await sessionBox.put(_signedOutKey, true);
        await sessionBox.flush();
        await _discardLegacySession();
      } finally {
        await _deleteSecureSession();
      }
    });
    _sessionWrite = clear.catchError((Object _) {});
    await clear;
  }

  static Future<void> _deleteSecureSession() async {
    try {
      await _secureStorage.delete(key: _secureSessionKey);
    } catch (_) {
      // The on-disk marker prevents restoring a key awaiting removal.
    }
  }

  // -- item sync store ------------------------------------------------------
  //
  // Persisted inventory mirror used by the Stock screen. Items live under
  // `i:<id>` raw JSON keys; sync bookkeeping under `meta`. Cleared on logout
  // so one user's business never leaks into the next session.

  static Future<void> clearItemSync() async {
    await itemSyncBox.clear();
    await itemSyncBox.put(
      'meta',
      {
        'schema': 0,
        'cursor': null,
        'lastFullSync': null,
        'archiveAfterDays': 30
      },
    );
  }

  static Future<void> clearSync() async {
    await syncRowsBox.clear();
    await syncBox.clear();
  }

  // -- prefs --------------------------------------------------------------

  static Box<dynamic> get prefs => prefsBox;

  static String pref(String key, [String fallback = '']) =>
      (prefsBox.get(key) ?? fallback).toString();

  static void setPref(String key, String value) => prefsBox.put(key, value);

  static bool prefBool(String key, [bool fallback = false]) =>
      prefsBox.get(key, defaultValue: fallback) as bool;

  static void setPrefBool(String key, bool value) => prefsBox.put(key, value);

  static dynamic prefJson(String key) => prefsBox.get(key);

  static void setPrefJson(String key, dynamic value) =>
      prefsBox.put(key, value);

  static void removePref(String key) => prefsBox.delete(key);

  // -- cache --------------------------------------------------------------

  static String _key(String namespace, String key) => '$namespace::$key';

  static Future<dynamic> read(String namespace, String key) async {
    final entry = cacheBox.get(_key(namespace, key));
    if (entry == null) return null;
    try {
      return jsonDecode(jsonEncode(entry['data']));
    } catch (_) {
      return entry['data'];
    }
  }

  static Future<void> write(String namespace, String key, dynamic data) async {
    await cacheBox.put(_key(namespace, key),
        {'data': data, 'savedAt': DateTime.now().millisecondsSinceEpoch});
    await _evictOldest(namespace);
  }

  /// Keeps any namespace (e.g. per-filter orders or per-search customers) from
  /// growing the Hive box without bound by dropping the oldest entries.
  static const int maxKeysPerNamespace = 30;

  static Future<void> _evictOldest(String namespace) async {
    final prefix = '$namespace::';
    final keys =
        cacheBox.keys.where((k) => k.toString().startsWith(prefix)).toList();
    if (keys.length <= maxKeysPerNamespace) return;
    final savedAtByKey = <String, int>{};
    for (final k in keys) {
      final entry = cacheBox.get(k);
      savedAtByKey[k.toString()] =
          entry is Map ? (entry['savedAt'] as num?)?.toInt() ?? 0 : 0;
    }
    final sorted = savedAtByKey.keys.toList()
      ..sort((a, b) => savedAtByKey[a]!.compareTo(savedAtByKey[b]!));
    while (sorted.length > maxKeysPerNamespace) {
      final oldest = sorted.removeAt(0);
      await cacheBox.delete(oldest);
    }
  }

  static int? savedAt(String namespace, String key) {
    final entry = cacheBox.get(_key(namespace, key));
    if (entry == null) return null;
    return (entry['savedAt'] as num?)?.toInt();
  }

  /// Returns the cached value if it is younger than [ttl], otherwise runs
  /// [fetch] and stores the result. Falls back to a stale cached value when
  /// the network call fails.
  static Future<dynamic> staleWhileRevalidate(
    String namespace,
    String key,
    Future<dynamic> Function() fetch, {
    required Duration ttl,
  }) async {
    if (commercialNamespaces.contains(namespace)) {
      return networkFirst(namespace, key, fetch);
    }
    final generation = _commercialGeneration;
    final ts = savedAt(namespace, key);
    final fresh = ts != null &&
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ts)) <
            ttl;
    final cached = await read(namespace, key);
    if (generation != _commercialGeneration) {
      throw StateError('Cache scope changed.');
    }
    if (fresh && cached != null) {
      _cacheLog('HIT', namespace, key);
      return cached;
    }
    if (cached != null) {
      _cacheLog('STALE-REVALIDATE', namespace, key);
    } else {
      _cacheLog('MISS', namespace, key);
    }
    try {
      final data = await fetch();
      if (generation != _commercialGeneration) {
        throw StateError('Cache scope changed.');
      }
      await write(namespace, key, data);
      if (generation != _commercialGeneration) {
        throw StateError('Cache scope changed.');
      }
      return data;
    } catch (_) {
      if (generation == _commercialGeneration && cached != null) {
        _cacheLog('FALLBACK-ON-ERROR', namespace, key);
        return cached;
      }
      rethrow;
    }
  }

  /// Always hits the network (live data), falling back to the last-known cache
  /// on failure so the app stays browsable offline.
  static Future<dynamic> networkFirst(
    String namespace,
    String key,
    Future<dynamic> Function() fetch,
  ) async {
    final generation = _commercialGeneration;
    final commercial = commercialNamespaces.contains(namespace);
    try {
      final data = await fetch();
      if (generation != _commercialGeneration) {
        throw StateError('Cache scope changed.');
      }
      await write(namespace, key, data);
      if (generation != _commercialGeneration) {
        throw StateError('Cache scope changed.');
      }
      return data;
    } catch (error) {
      if (generation != _commercialGeneration ||
          commercial &&
              (!isNetworkFailure(error) ||
                  !commercialWorkspaceConfirmed ||
                  (syncBox.get('meta') as Map?)?['refreshing'] == true)) {
        rethrow;
      }
      final cached = await read(namespace, key);
      if (generation == _commercialGeneration && cached != null) {
        _cacheLog('FALLBACK-ON-ERROR', namespace, key);
        return cached;
      }
      rethrow;
    }
  }

  static void _cacheLog(String kind, String namespace, String key) {
    if (!Perf.enabled) return;
    debugPrint('[perf] CACHE $kind $namespace::$key');
  }

  static Future<void> invalidate(String namespace) async {
    final prefix = '$namespace::';
    final keys =
        cacheBox.keys.where((k) => k.toString().startsWith(prefix)).toList();
    for (final k in keys) {
      await cacheBox.delete(k);
    }
  }

  static Future<void> clearCompatibilityData() async {
    _commercialGeneration++;
    commercialWorkspaceConfirmed = false;
    await cacheBox.clear();
  }

  static Future<void> clearAll() async {
    await clearCompatibilityData();
    await prefsBox.clear();
  }
}
