import 'package:hive_ce/hive.dart';

import '../cache/app_cache.dart';

/// Persistent cursor and de-duplication ring for realtime sync. Compatibility
/// response mirrors stay in memory. Retained reads use the signed projections.
class SyncStore {
  SyncStore._();

  static final SyncStore instance = SyncStore._();

  static const String _metaKey = 'meta';
  static const int _seenLimit = 200;

  Box<dynamic> get _box => AppCache.syncBox;
  Box<dynamic> get _rows => AppCache.syncRowsBox;

  Map<String, dynamic> get _meta {
    final raw = _box.get(_metaKey);
    if (raw is Map) return raw.cast<String, dynamic>();
    return <String, dynamic>{};
  }

  int get cursor => (_meta['cursor'] as num?)?.toInt() ?? 0;

  String? get workspace => _meta['workspace'] as String?;
  bool get refreshing => _meta['refreshing'] == true;

  Future<void> beginRefresh() async {
    AppCache.commercialWorkspaceConfirmed = false;
    final meta = _meta;
    meta['refreshing'] = true;
    await _box.put(_metaKey, meta);
  }

  Future<void> setWorkspace(String workspace) async {
    final meta = _meta;
    meta['workspace'] = workspace;
    meta.remove('refreshing');
    await _box.put(_metaKey, meta);
    AppCache.commercialWorkspaceConfirmed = true;
  }

  DateTime? get lastEventAt {
    final raw = _meta['lastEventAt']?.toString();
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setCursor(int value) async {
    if (value <= cursor) return;
    final meta = _meta;
    meta['cursor'] = value;
    await _box.put(_metaKey, meta);
  }

  bool hasSeen(String eventId) {
    final seen = _meta['seen'];
    return seen is List && seen.contains(eventId);
  }

  Future<void> markSeen(String eventId, {int? sequence}) async {
    final meta = _meta;
    final seen = (meta['seen'] is List)
        ? (meta['seen'] as List).map((e) => e.toString()).toList()
        : <String>[];
    if (!seen.contains(eventId)) seen.add(eventId);
    while (seen.length > _seenLimit) {
      seen.removeAt(0);
    }
    meta['seen'] = seen;
    meta['lastEventAt'] = DateTime.now().toUtc().toIso8601String();
    if (sequence != null && sequence > cursor) meta['cursor'] = sequence;
    await _box.put(_metaKey, meta);
  }

  Future<void> save(String entity, int id, Map<String, dynamic> json) =>
      _rows.put('$entity:$id', json);

  Map<String, dynamic>? read(String entity, int id) {
    if (refreshing || !AppCache.commercialWorkspaceConfirmed) return null;
    final raw = _rows.get('$entity:$id');
    if (raw is Map) return raw.cast<String, dynamic>();
    return null;
  }

  Future<void> remove(String entity, int id) => _rows.delete('$entity:$id');

  List<Map<String, dynamic>> readList(String entity) {
    if (refreshing || !AppCache.commercialWorkspaceConfirmed) return [];
    final prefix = '$entity:';
    final rows = <Map<String, dynamic>>[];
    for (final key in _rows.keys) {
      if (!key.toString().startsWith(prefix)) continue;
      final raw = _rows.get(key);
      if (raw is Map) rows.add(raw.cast<String, dynamic>());
    }
    rows.sort((a, b) {
      final ai = (a['id'] as num?)?.toInt() ?? 0;
      final bi = (b['id'] as num?)?.toInt() ?? 0;
      return bi.compareTo(ai);
    });
    return rows;
  }

  Map<String, dynamic>? page(String entity) {
    final rows = readList(entity);
    if (rows.isEmpty) return null;
    return {
      'count': rows.length,
      'next': null,
      'previous': null,
      'results': rows,
    };
  }

  Future<void> clearBusinessData() async {
    await _rows.clear();
    final meta = _meta;
    meta
      ..remove('seen')
      ..remove('cursor');
    await _box.put(_metaKey, meta);
  }
}
