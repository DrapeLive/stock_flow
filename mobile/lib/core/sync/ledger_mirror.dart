import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../api/api_client.dart';
import '../cache/app_cache.dart';
import 'sync_store.dart';

typedef LedgerData = Map<String, dynamic>;
typedef LedgerMirrorFetch = Future<LedgerData> Function(LedgerData query);

class LedgerMirror {
  LedgerMirror._();

  static final instance = LedgerMirror._();
  static const pageSize = 50;
  static const _tables = [
    'ledger_meta',
    'ledger_rows',
    'ledger_pending',
    'ledger_documents'
  ];
  Future<Database>? _database;
  final _refreshes = <String, Future<bool>>{};
  int _generation = 0;

  static String? sessionScope() {
    if (!ApiClient.hasToken || ApiClient.commercialRefreshPending) return null;
    try {
      final user = AppCache.sessionGet('user');
      final store = SyncStore.instance;
      if (user is! Map || user['id'] is! int || store.refreshing) return null;
      final workspace = ApiClient.workspace ?? store.workspace;
      if (workspace == null) return null;
      return jsonEncode(
          [ApiClient.dio.options.baseUrl, user['id'], user['role'], workspace]);
    } catch (_) {
      return null;
    }
  }

  static String ledgerScope(String session, int ledger, int? customer) =>
      '$session|$ledger|$customer|';

  Future<Database> _open() => _database ??= _openDatabase();

  Future<Database> _openDatabase() async {
    final directory = await getDatabasesPath();
    return openDatabase('$directory/tally-ledgers.db', version: 1,
        onCreate: (db, _) async {
      await db.execute(
          'CREATE TABLE ledger_meta (scope TEXT PRIMARY KEY, marker TEXT NOT NULL, payload TEXT NOT NULL)');
      await db.execute(
          'CREATE TABLE ledger_documents (scope TEXT PRIMARY KEY, payload TEXT NOT NULL)');
      for (final table in ['ledger_rows', 'ledger_pending']) {
        await db.execute('CREATE TABLE $table ('
            'scope TEXT NOT NULL, row_key TEXT NOT NULL, revision TEXT NOT NULL, '
            'day TEXT NOT NULL, voucher_id INTEGER NOT NULL, category TEXT NOT NULL, '
            'number TEXT NOT NULL, type TEXT NOT NULL, reference TEXT NOT NULL, '
            'payload TEXT NOT NULL, PRIMARY KEY (scope, row_key))');
      }
      await db.execute(
          'CREATE INDEX ledger_rows_date ON ledger_rows (scope, day DESC, voucher_id DESC)');
    });
  }

  Future<LedgerData?> read(
      String scope, int page, String category, String search) async {
    final db = await _open();
    return db.transaction((txn) async {
      final meta = await txn
          .query('ledger_meta', where: 'scope = ?', whereArgs: [scope]);
      if (meta.isEmpty) return null;
      final filter = [
        'scope = ?',
        if (category != 'all') 'category = ?',
        if (search.isNotEmpty)
          '(instr(number, ?) > 0 OR instr(type, ?) > 0 OR instr(reference, ?) > 0)',
      ].join(' AND ');
      final args = [
        scope,
        if (category != 'all') category,
        if (search.isNotEmpty) ...[search, search, search]
      ];
      final count = Sqflite.firstIntValue(await txn.rawQuery(
              'SELECT COUNT(*) FROM ledger_rows WHERE $filter', args)) ??
          0;
      final rows = await txn.query('ledger_rows',
          columns: ['payload'],
          where: filter,
          whereArgs: args,
          orderBy: 'day DESC, voucher_id DESC, row_key',
          limit: pageSize,
          offset: (page - 1) * pageSize);
      return {
        ..._json(meta.single['payload']),
        'count': count,
        'next': count > page * pageSize ? page + 1 : null,
        'previous': page > 1 ? page - 1 : null,
        'results': rows.map((row) => _json(row['payload'])).toList(),
      };
    });
  }

  Future<bool> refresh(String scope, String session, LedgerMirrorFetch fetch) {
    return _refreshes.putIfAbsent(scope, () async {
      try {
        return await _download(scope, session, _generation, fetch);
      } finally {
        _refreshes.remove(scope);
      }
    });
  }

  Future<bool> _download(String scope, String session, int generation,
      LedgerMirrorFetch fetch) async {
    void requireScope() {
      if (generation != _generation || sessionScope() != session) {
        throw StateError('The active workspace changed during ledger sync.');
      }
    }

    final db = await _open();
    final meta = await db.query('ledger_meta',
        columns: ['marker'], where: 'scope = ?', whereArgs: [scope]);
    final known = meta.isEmpty ? null : meta.single['marker'];
    final header =
        await fetch({'mirror': 'index', if (known != null) 'known': known});
    requireScope();
    final marker = header['marker'];
    if (marker is! String) return false;
    final unchanged = header['unchanged'] == true && marker == known;
    final removed = <String>{};
    if (!unchanged) {
      final index = _revisions(header['index']);
      final saved = {
        for (final row in await db.query('ledger_rows',
            columns: ['row_key', 'revision'],
            where: 'scope = ?',
            whereArgs: [scope]))
          row['row_key'] as String: row['revision']
      };
      removed.addAll(saved.keys.where((key) => !index.containsKey(key)));
      final changed =
          index.keys.where((key) => index[key] != saved[key]).toList();
      await db.delete('ledger_pending', where: 'scope = ?', whereArgs: [scope]);
      try {
        for (var start = 0; start < changed.length; start += pageSize) {
          final keys = changed.skip(start).take(pageSize).toSet();
          final document = await fetch({
            'mirror': 'rows',
            'version': header['version'],
            'key': keys.toList()
          });
          requireScope();
          final received = document['rows'];
          if (document['version'] != header['version'] ||
              received is! List ||
              received.length != keys.length) {
            throw const FormatException(
                'Ledger changed during sync. Refresh to retry.');
          }
          final batch = db.batch();
          for (final item in received.cast<Map>()) {
            final key = item['key'];
            if (!keys.remove(key) || item['revision'] != index[key]) {
              throw const FormatException(
                  'Ledger changed during sync. Refresh to retry.');
            }
            final row = (item['record'] as Map).cast<String, dynamic>();
            batch.insert('ledger_pending', {
              'scope': scope,
              'row_key': key,
              'revision': index[key],
              'day': row['voucher_date'],
              'voucher_id': int.parse('${row['id']}'),
              'category': row['category'],
              'number': '${row['voucher_number'] ?? ''}'.toLowerCase(),
              'type': '${row['voucher_type'] ?? ''}'.toLowerCase(),
              'reference': '${row['reference_number'] ?? ''}'.toLowerCase(),
              'payload': jsonEncode(row),
            });
          }
          await batch.commit(noResult: true);
        }
      } catch (_) {
        await db
            .delete('ledger_pending', where: 'scope = ?', whereArgs: [scope]);
        rethrow;
      }
    }
    final metadata = Map<String, dynamic>.of(header)..remove('index');
    await db.transaction((txn) async {
      requireScope();
      if (!unchanged) {
        final batch = txn.batch();
        for (final key in removed) {
          batch.delete('ledger_rows',
              where: 'scope = ? AND row_key = ?', whereArgs: [scope, key]);
        }
        await batch.commit(noResult: true);
        await txn.rawInsert(
            'INSERT OR REPLACE INTO ledger_rows SELECT * FROM ledger_pending WHERE scope = ?',
            [scope]);
        await txn
            .delete('ledger_pending', where: 'scope = ?', whereArgs: [scope]);
      }
      await txn.insert('ledger_meta',
          {'scope': scope, 'marker': marker, 'payload': jsonEncode(metadata)},
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
    return true;
  }

  Future<void> forgetLedger(String session, int ledger, int? customer) async {
    final scope = ledgerScope(session, ledger, customer);
    final db = await _open();
    await db.transaction((txn) async {
      for (final table in _tables) {
        await txn.delete(table,
            where: 'substr(scope, 1, length(?)) = ?',
            whereArgs: [scope, scope]);
      }
    });
  }

  Future<LedgerData?> readDocument(String scope, String session) async {
    final rows = await (await _open())
        .query('ledger_documents', where: 'scope = ?', whereArgs: [scope]);
    return rows.isNotEmpty && sessionScope() == session
        ? _json(rows.single['payload'])
        : null;
  }

  Future<void> saveDocument(
      String scope, String session, LedgerData data) async {
    final generation = _generation;
    await (await _open()).transaction((txn) async {
      if (_generation != generation || sessionScope() != session) return;
      await txn.insert(
          'ledger_documents', {'scope': scope, 'payload': jsonEncode(data)},
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<void> clear() async {
    _generation++;
    final current = _database;
    if (current == null) {
      final directory = await getDatabasesPath();
      await deleteDatabase('$directory/tally-ledgers.db');
      return;
    }
    final db = await current;
    await db.transaction((txn) async {
      for (final table in _tables) {
        await txn.delete(table);
      }
    });
  }

  static LedgerData _json(Object? payload) =>
      (jsonDecode(payload as String) as Map).cast<String, dynamic>();

  static Map<String, String> _revisions(Object? value) {
    if (value is! List) throw const FormatException('Ledger index is missing.');
    final index = {
      for (final item in value.cast<Map>())
        item['key'] as String: item['revision'] as String
    };
    if (index.length != value.length) {
      throw const FormatException('Ledger index contains duplicate vouchers.');
    }
    return index;
  }
}
