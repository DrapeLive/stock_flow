import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

/// Stores financial documents in bounded rows of the existing SQLCipher database.
/// The original text rows remain readable after an in-place upgrade.
class LedgerDocumentStore {
  static const maxBytes = 8 * 1024 * 1024;
  static const chunkBytes = 64 * 1024;
  static const _chunksPerRead = 4;
  static const _tooLarge = -1;
  static const _limitMarkerText = '$maxBytes';
  static final _limitMarker = Uint8List.fromList(ascii.encode(_limitMarkerText));
  static const _chunks = 'ledger_document_chunks';
  static const _legacy = 'ledger_documents';
  static const tables = [_legacy, _chunks];

  static Future<void> create(DatabaseExecutor db) async {
    await db.execute(
        'CREATE TABLE IF NOT EXISTS $_legacy (scope TEXT PRIMARY KEY, payload TEXT NOT NULL)');
    await db.execute('CREATE TABLE IF NOT EXISTS $_chunks ('
        'scope TEXT NOT NULL, ordinal INTEGER NOT NULL, payload BLOB NOT NULL, '
        'manual INTEGER NOT NULL, PRIMARY KEY (scope, ordinal))');
    await db.execute('CREATE INDEX IF NOT EXISTS ledger_manual_document '
        'ON $_chunks (manual, ordinal)');
  }

  static List<Uint8List>? encode(Map<String, dynamic> document) {
    final chunks = _BoundedChunks();
    try {
      JsonUtf8Encoder(null, null, chunkBytes)
          .startChunkedConversion(chunks)
          .add(document);
      return chunks.parts;
    } on _DocumentTooLarge {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> decode(Stream<List<int>> chunks) async {
    var bytes = 0;
    final bounded = chunks.map((part) {
      bytes += part.length;
      if (part.isEmpty || part.length > chunkBytes || bytes > maxBytes) {
        throw const FormatException('Invalid retained document size.');
      }
      return part;
    });
    try {
      final decoded =
          await bounded.transform(utf8.decoder.fuse(json.decoder)).toList();
      final document = decoded.length == 1 ? decoded.single : null;
      return document is Map<String, dynamic> ? document : null;
    } on FormatException {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> read(
      DatabaseExecutor db, String scope) async {
    final legacy = await db.query(_legacy,
        columns: ['payload'], where: 'scope = ?', whereArgs: [scope], limit: 1);
    if (legacy.isNotEmpty) {
      try {
        final document = jsonDecode(legacy.single['payload'] as String);
        return document is Map<String, dynamic> ? document : null;
      } on FormatException {
        return null;
      }
    }

    Stream<List<int>> loadChunks() async* {
      var ordinal = 0;
      while (true) {
        final rows = await db.query(_chunks,
            columns: ['ordinal', 'payload'],
            where: 'scope = ? AND ordinal >= ?',
            whereArgs: [scope, ordinal],
            orderBy: 'ordinal',
            limit: _chunksPerRead);
        for (final row in rows) {
          if (row['ordinal'] != ordinal++) {
            throw const FormatException(
                'A retained document chunk is missing.');
          }
          final payload = row['payload'];
          if (payload is! Uint8List) {
            throw const FormatException(
                'A retained document chunk is invalid.');
          }
          yield payload;
        }
        if (rows.length < _chunksPerRead) return;
      }
    }

    return decode(loadChunks());
  }

  /// The caller supplies an open transaction so replacement is atomic.
  /// A null payload records an immutable voucher version over the local limit.
  static Future<void> replace(
      DatabaseExecutor db, String scope, List<Uint8List>? payload,
      {bool manual = false}) async {
    final removal = db.batch();
    for (final table in tables) {
      removal.delete(table, where: 'scope = ?', whereArgs: [scope]);
    }
    if (payload == null) {
      removal.insert(_chunks, {
        'scope': scope,
        'ordinal': _tooLarge,
        'payload': _limitMarker,
        'manual': 0
      });
      await removal.commit(noResult: true);
      return;
    }
    await removal.commit(noResult: true);
    for (var offset = 0; offset < payload.length; offset += _chunksPerRead) {
      final batch = db.batch();
      for (var index = offset;
          index < offset + _chunksPerRead && index < payload.length;
          index++) {
        batch.insert(_chunks, {
          'scope': scope,
          'ordinal': index,
          'payload': payload[index],
          'manual': manual ? 1 : 0,
        });
      }
      await batch.commit(noResult: true);
    }
  }

  /// True represents a retained document. False represents a known size limit.
  /// A missing key can still be downloaded when the next refresh runs.
  static Future<Map<String, bool>> availability(
      DatabaseExecutor db, List<String> scopes) async {
    if (scopes.isEmpty) return {};
    final keys = List.filled(scopes.length, '?').join(',');
    final rows = await db.rawQuery(
        'SELECT scope, 1 AS retained FROM $_legacy WHERE scope IN ($keys) '
        'UNION ALL SELECT scope, ordinal = 0 AS retained FROM $_chunks '
        'WHERE scope IN ($keys) AND '
        '(ordinal = 0 OR (ordinal = $_tooLarge AND CAST(payload AS TEXT) = ?))',
        [...scopes, ...scopes, _limitMarkerText]);
    return {
      for (final row in rows) row['scope'] as String: row['retained'] == 1
    };
  }

  static Future<int> countHistory(DatabaseExecutor db, String prefix) async {
    // A history scope ends in '|'. '}' sorts after every key in that scope.
    final end = '${prefix.substring(0, prefix.length - 1)}}';
    final rows = await db.rawQuery(
        'SELECT COUNT(*) FROM ('
        'SELECT scope FROM $_legacy WHERE scope >= ? AND scope < ? '
        'UNION SELECT scope FROM $_chunks WHERE scope >= ? AND scope < ? '
        'AND (ordinal = 0 OR (ordinal = $_tooLarge AND CAST(payload AS TEXT) = ?)))',
        [prefix, end, prefix, end, _limitMarkerText]);
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  static Future<void> pruneManual(
      DatabaseExecutor db, String background) async {
    await db.rawDelete('DELETE FROM $_chunks WHERE scope IN '
        '(SELECT scope FROM $_chunks WHERE manual = 1 AND ordinal = 0 '
        'ORDER BY rowid DESC LIMIT -1 OFFSET 100)');
    await db.rawDelete(
        'DELETE FROM $_legacy WHERE rowid IN '
        '(SELECT rowid FROM $_legacy WHERE instr(scope, ?) = 0 '
        'ORDER BY rowid DESC LIMIT -1 OFFSET '
        '(100 - (SELECT COUNT(*) FROM $_chunks WHERE manual = 1 AND ordinal = 0)))',
        [background]);
  }
}

class _DocumentTooLarge implements Exception {}

class _BoundedChunks implements Sink<List<int>> {
  final parts = <Uint8List>[];
  var _bytes = 0;

  @override
  void add(List<int> bytes) {
    _bytes += bytes.length;
    if (_bytes > LedgerDocumentStore.maxBytes) throw _DocumentTooLarge();
    parts.add(Uint8List.fromList(bytes));
  }

  @override
  void close() {}
}
