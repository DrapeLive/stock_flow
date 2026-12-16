import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../data/catalogue_database.dart';
import '../../features/items/catalogue_sync.dart';
import '../api/api_client.dart';
import '../cache/app_cache.dart';
import '../config/app_config.dart';
import 'sync_store.dart';

typedef LedgerData = Map<String, dynamic>;
typedef LedgerMirrorFetch = Future<LedgerData> Function(LedgerData query);
typedef LedgerInvoiceFetch = Future<LedgerData> Function(LedgerData row);

class LedgerMirror {
  LedgerMirror._();

  static final instance = LedgerMirror._();
  static bool get enabled => AppConfig.localFinancial && CatalogueSync.directoryEnabled;
  static const pageSize = 50;
  static const _background = '|history:';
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
      if (user['brand_id'] is int && !workspace.startsWith("${user['brand_id']}:")) {
        return null;
      }
      return jsonEncode(
          [ApiClient.dio.options.baseUrl, user['id'], user['role'], workspace]);
    } catch (_) {
      return null;
    }
  }

  static String ledgerScope(String session, int ledger, int? customer) =>
      '$session|$ledger|$customer|';

  static String _historyScope(String session, int ledger, int customer) =>
      '${ledgerScope(session, ledger, customer)}history:${CatalogueSync.owner()}|';

  static String _invoiceKey(String scope, LedgerData row) =>
      "$scope${row['kind']}:${row['id']}:${row['version']}";

  static String reportScope(String session, List<Object?> query) =>
      '$session|report|${jsonEncode(query)}';

  Future<Database> _open() async {
    try {
      return await (_database ??= _openDatabase());
    } catch (_) {
      _database = null;
      rethrow;
    }
  }

  Future<Database> _openDatabase() async {
    if (!enabled) throw StateError('Protected ledger storage is unavailable.');
    final store = await CatalogueDatabase.openProtectedStore();
    await store.transaction((db) async {
      await db.execute(
          'CREATE TABLE IF NOT EXISTS ledger_meta (scope TEXT PRIMARY KEY, marker TEXT NOT NULL, payload TEXT NOT NULL)');
      await db.execute(
          'CREATE TABLE IF NOT EXISTS ledger_documents (scope TEXT PRIMARY KEY, payload TEXT NOT NULL)');
      for (final table in ['ledger_rows', 'ledger_pending']) {
        await db.execute('CREATE TABLE IF NOT EXISTS $table ('
            'scope TEXT NOT NULL, row_key TEXT NOT NULL, revision TEXT NOT NULL, '
            'day TEXT NOT NULL, voucher_id INTEGER NOT NULL, category TEXT NOT NULL, '
            'number TEXT NOT NULL, type TEXT NOT NULL, reference TEXT NOT NULL, '
            'payload TEXT NOT NULL, PRIMARY KEY (scope, row_key))');
      }
      await db.execute(
          'CREATE INDEX IF NOT EXISTS ledger_rows_date ON ledger_rows (scope, day DESC, voucher_id DESC)');
    });
    return store;
  }

  bool _withinLease(LedgerData data) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final saved = data['_retained_at'];
    final expires = data['_retained_until'];
    return CatalogueSync.owner() != null &&
        saved is int && expires is int && saved <= now && now < expires;
  }

  LedgerData _withLease(LedgerData payload) {
    final now = DateTime.now();
    return {
      ...payload,
      '_retained_at': now.millisecondsSinceEpoch,
      '_retained_until': min(now.add(const Duration(minutes: 15)).millisecondsSinceEpoch,
          CatalogueSync.sessionExpiry()),
    };
  }

  Future<LedgerData?> read(String scope, int page, String category, String search,
      {RetainedLedgerTarget? history}) async {
    final db = await _open();
    return db.transaction((txn) async {
      final meta = await txn
          .query('ledger_meta', where: 'scope = ?', whereArgs: [scope]);
      if (meta.isEmpty) return null;
      final summary = _json(meta.single['payload']);
      final session = sessionScope();
      if (session == null ||
          !scope.startsWith('$session|') ||
          (history == null
              ? !_withinLease(summary)
              : summary['_history_revision'] != history.revision ||
                  history.expiresAt <= DateTime.now().millisecondsSinceEpoch)) {
        return null;
      }
      final categories = switch (category) {
        'all' => const <String>[],
        'payment_activity' => const ['receipts', 'payments'],
        _ => [category],
      };
      final filter = [
        'scope = ?',
        if (categories.isNotEmpty)
          'category IN (${List.filled(categories.length, '?').join(',')})',
        if (search.isNotEmpty)
          '(instr(number, ?) > 0 OR instr(type, ?) > 0 OR instr(reference, ?) > 0)',
      ].join(' AND ');
      final args = [
        scope,
        ...categories,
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
        ...summary,
        if (history != null)
          '_retained_until': min(history.expiresAt, CatalogueSync.sessionExpiry()),
        'count': count,
        'next': count > page * pageSize ? page + 1 : null,
        'previous': page > 1 ? page - 1 : null,
        'results': rows.map((row) => _json(row['payload'])).toList(),
      };
    });
  }

  Future<LedgerData?> readHistory(int ledger, int customer, int page,
      String category, String search) async {
    final session = sessionScope();
    if (session == null || !enabled) return null;
    final target = await CatalogueSync.finance.retainedLedger(customer);
    if (target == null || target.ledger != ledger || sessionScope() != session) {
      return null;
    }
    final data = await read(_historyScope(session, ledger, customer), page,
        category, search, history: target);
    return sessionScope() == session &&
            await CatalogueSync.finance.retainedLedger(customer) == target
        ? data
        : null;
  }

  Future<bool> refresh(String scope, String session, LedgerMirrorFetch fetch,
      {String? historyRevision}) {
    return _refreshes.putIfAbsent(scope, () async {
      try {
        return await _download(scope, session, _generation, fetch,
            historyRevision: historyRevision);
      } finally {
        _refreshes.remove(scope);
      }
    });
  }

  Future<bool> _download(String scope, String session, int generation,
      LedgerMirrorFetch fetch, {String? historyRevision}) async {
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
    final newDocuments = <String, String>{};
    if (!unchanged) {
      final index = _revisions(header['index']);
      if (historyRevision == null && index.length > 2000) return false;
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
            if (historyRevision != null) {
              newDocuments[key as String] = _invoiceKey(scope, row);
            }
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
    if (historyRevision != null) metadata['_history_revision'] = historyRevision;
    await db.transaction((txn) async {
      requireScope();
      final current = await txn.query('ledger_meta',
          columns: ['marker'], where: 'scope = ?', whereArgs: [scope]);
      if ((current.firstOrNull?['marker']) != known) {
        throw StateError('The saved ledger changed during refresh.');
      }
      if (!unchanged) {
        final batch = txn.batch();
        for (final key in removed) {
          batch.delete('ledger_rows',
              where: 'scope = ? AND row_key = ?', whereArgs: [scope, key]);
        }
        if (historyRevision != null) {
          for (final rowKey in {...removed, ...newDocuments.keys}) {
            final prefix = '$scope$rowKey:';
            batch.delete('ledger_documents',
                where: 'substr(scope, 1, length(?)) = ? AND scope <> ?',
                whereArgs: [prefix, prefix, newDocuments[rowKey] ?? '']);
          }
        }
        await batch.commit(noResult: true);
        await txn.rawInsert(
            'INSERT OR REPLACE INTO ledger_rows SELECT * FROM ledger_pending WHERE scope = ?',
            [scope]);
        await txn
            .delete('ledger_pending', where: 'scope = ?', whereArgs: [scope]);
      }
      await txn.insert('ledger_meta',
          {'scope': scope, 'marker': marker, 'payload': jsonEncode(_withLease(metadata))},
          conflictAlgorithm: ConflictAlgorithm.replace);
      if (historyRevision == null) {
        const manual = 'FROM ledger_meta WHERE instr(scope, ?) = 0 '
            'ORDER BY rowid DESC LIMIT -1 OFFSET 12';
        await txn.rawDelete(
            'DELETE FROM ledger_rows WHERE scope IN (SELECT scope $manual)',
            [_background]);
        await txn.rawDelete(
            'DELETE FROM ledger_meta WHERE rowid IN (SELECT rowid $manual)',
            [_background]);
      }
    });
    return true;
  }

  Future<void> prefetch(int customer, RetainedLedgerTarget target,
      LedgerMirrorFetch statement, LedgerInvoiceFetch invoice) async {
    final session = sessionScope();
    final generation = _generation;
    if (session == null || ApiClient.workspace == null) return;
    final scope = _historyScope(session, target.ledger, customer);
    final db = await _open();
    bool current() => generation == _generation &&
        sessionScope() == session && ApiClient.workspace != null &&
        _historyScope(session, target.ledger, customer) == scope;
    Future<bool> authorized() async {
      final now = await CatalogueSync.finance.retainedLedger(customer);
      return current() && now?.revision == target.revision &&
          now?.ledger == target.ledger;
    }
    final metadata = await db.query('ledger_meta',
        columns: ['payload'], where: 'scope = ?', whereArgs: [scope]);
    final saved = metadata.isEmpty ? null : _json(metadata.single['payload']);
    if (!await authorized()) return;
    if (saved?['_history_revision'] != target.revision) {
      if (!await refresh(scope, session, statement,
          historyRevision: target.revision)) return;
    } else if (saved?['_invoice_history_ready'] == true) {
      return;
    }
    var missing = false;
    for (var offset = 0; await authorized(); offset += pageSize) {
      final rows = await db.query('ledger_rows',
          columns: ['payload'],
          where: "scope = ? AND category IN ('sales','credit_notes','debit_notes')",
          whereArgs: [scope],
          orderBy: 'day DESC, voucher_id DESC, row_key',
          offset: offset,
          limit: pageSize);
      if (rows.isEmpty) break;
      final invoices = rows.map((row) => _json(row['payload'])).toList();
      final keys = invoices.map((row) => _invoiceKey(scope, row)).toList();
      final stored = await db.query('ledger_documents', columns: ['scope'],
          where: 'scope IN (${List.filled(keys.length, '?').join(',')})',
          whereArgs: keys);
      final retained = stored.map((row) => row['scope']).toSet();
      for (var i = 0; i < invoices.length; i++) {
        if (!current()) return;
        if (retained.contains(keys[i])) continue;
        final document = await invoice(invoices[i]);
        if (!await authorized()) return;
        final encoded = jsonEncode(document);
        if (document.isEmpty || utf8.encode(encoded).length > 200 * 1024) {
          missing = true;
          continue;
        }
        await db.transaction((tx) async {
          if (current()) {
            await tx.insert('ledger_documents', {'scope': keys[i], 'payload': encoded},
                conflictAlgorithm: ConflictAlgorithm.replace);
          }
        });
      }
      if (rows.length < pageSize) break;
    }
    if (missing || !await authorized()) return;
    await db.transaction((tx) async {
      if (!current()) return;
      final rows = await tx.query('ledger_meta', columns: ['payload'],
          where: 'scope = ?', whereArgs: [scope]);
      if (rows.isEmpty) return;
      final record = _json(rows.single['payload']);
      if (record['_history_revision'] != target.revision) return;
      await tx.update('ledger_meta',
          {'payload': jsonEncode({...record, '_invoice_history_ready': true})},
          where: 'scope = ?', whereArgs: [scope]);
    });
  }

  Future<LedgerData?> readHistoryDocument(
      int ledger, int customer, int voucher, int version, String kind,
      {bool latest = false}) async {
    final session = sessionScope();
    if (session == null || !enabled) return null;
    final target = await CatalogueSync.finance.retainedLedger(customer);
    if (target == null || target.ledger != ledger || sessionScope() != session) {
      return null;
    }
    final scope = _historyScope(session, ledger, customer);
    final db = await _open();
    final result = await db.transaction((tx) async {
      final meta = await tx.query('ledger_meta', columns: ['payload'],
          where: 'scope = ?', whereArgs: [scope]);
      if (meta.isEmpty) return null;
      final history = _json(meta.single['payload']);
      if (history['_history_revision'] != target.revision) {
        return null;
      }
      final row = await tx.query('ledger_rows', columns: ['payload'],
          where: 'scope = ? AND row_key = ?', whereArgs: [scope, '$kind:$voucher']);
      if (row.isEmpty) return null;
      final currentVersion = _json(row.single['payload'])['version'];
      if (!latest && currentVersion != version) return null;
      final doc = await tx.query('ledger_documents', columns: ['payload'],
          where: 'scope = ?', whereArgs: ['$scope$kind:$voucher:$currentVersion']);
      return doc.isEmpty ? null : {
        ..._json(doc.single['payload']),
        '_retained_at': history['_retained_at'],
      };
    });
    if (result == null || sessionScope() != session ||
        await CatalogueSync.finance.retainedLedger(customer) != target) return null;
    return {
      ...result,
      'available_offline': true,
      '_retained_until': min(target.expiresAt, CatalogueSync.sessionExpiry()),
    };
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
    if (rows.isEmpty || sessionScope() != session) return null;
    final saved = _json(rows.single['payload']);
    return _withinLease(saved) ? saved : null;
  }

  Future<void> forgetDocument(String scope) async {
    await (await _open()).delete('ledger_documents', where: 'scope = ?', whereArgs: [scope]);
  }

  Future<void> saveDocument(
      String scope, String session, LedgerData data) async {
    final generation = _generation;
    final encoded = jsonEncode(_withLease(data));
    if (utf8.encode(encoded).length > 200 * 1024) return;
    await (await _open()).transaction((txn) async {
      if (_generation != generation || sessionScope() != session) return;
      await txn.insert(
          'ledger_documents', {'scope': scope, 'payload': encoded},
          conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.rawDelete('DELETE FROM ledger_documents WHERE rowid IN '
          '(SELECT rowid FROM ledger_documents WHERE instr(scope, ?) = 0 '
          'ORDER BY rowid DESC LIMIT -1 OFFSET 100)', [_background]);
    });
  }

  Future<void> clear() async {
    _generation++;
    final directory = await getDatabasesPath();
    final plainCache = '$directory/tally-ledgers.db';
    if (await databaseExists(plainCache)) await deleteDatabase(plainCache);
    if (!enabled) return;
    final db = await _open();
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
