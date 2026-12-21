import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../data/catalogue_database.dart';
import '../../features/items/catalogue_sync.dart';
import '../api/api_client.dart';
import '../cache/app_cache.dart';
import '../config/app_config.dart';
import 'ledger_document_store.dart';
import 'offline_entitlement.dart';
import 'sync_store.dart';

typedef LedgerData = Map<String, dynamic>;
typedef LedgerMirrorFetch = Future<LedgerData> Function(LedgerData query);
typedef LedgerDocumentFetch = Future<LedgerData> Function(LedgerData row);
typedef LedgerBackfillCoverage = ({
  int rows,
  int documents,
  bool sourceComplete
});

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
    ...LedgerDocumentStore.tables,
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
      '${ledgerScope(session, ledger, customer)}history:${CatalogueSync.retainedOwner()}|';

  static String _documentKey(String scope, LedgerData row) =>
      "$scope${row['kind']}:${row['id']}:${row['version']}";

  static bool _agentSession(String session) => (jsonDecode(session) as List)[2] == 'AGENT';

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
      await LedgerDocumentStore.create(db);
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

  Future<int?> _shortLeaseDeadline(LedgerData data) async {
    if (CatalogueSync.owner() == null) return null;
    final time = await OfflineEntitlement.sample();
    final anchor = data['_retained_elapsed'];
    final duration = data['_retained_duration'];
    final session = OfflineEntitlement.session(AppCache.sessionGet('access'));
    if (time == null || data['_retained_boot'] != time.boot ||
        anchor is! int || anchor < 0 || time.elapsed < anchor ||
        duration is! int || duration > const Duration(minutes: 15).inMilliseconds ||
        session == null || data['_retained_session'] != session) {
      return null;
    }
    final remaining = duration - (time.elapsed - anchor);
    return remaining > 0 ? DateTime.now().millisecondsSinceEpoch + remaining : null;
  }

  Future<LedgerData> _withLease(LedgerData payload, OfflineTime? started) async {
    final now = DateTime.now();
    final time = started ?? await OfflineEntitlement.sample();
    final session = OfflineEntitlement.session(AppCache.sessionGet('access'));
    return {
      ...payload,
      '_retained_at': now.millisecondsSinceEpoch,
      if (time != null && session != null) ...{
        '_retained_boot': time.boot,
        '_retained_elapsed': time.elapsed,
        '_retained_session': session,
        '_retained_duration': min(const Duration(minutes: 15).inMilliseconds,
            CatalogueSync.sessionExpiry() - now.millisecondsSinceEpoch),
      },
    };
  }

  Future<LedgerData?> read(
      String scope, int page, String category, String search,
      {RetainedLedgerTarget? history, DatabaseExecutor? transaction}) async {
    Future<LedgerData?> readPage(DatabaseExecutor txn) async {
      final meta = await txn
          .query('ledger_meta', where: 'scope = ?', whereArgs: [scope]);
      if (meta.isEmpty) return null;
      final summary = _json(meta.single['payload']);
      final session = sessionScope();
      final expiresAt =
          history?.expiresAt ?? await _shortLeaseDeadline(summary);
      if (session == null ||
          !scope.startsWith('$session|') ||
          expiresAt == null ||
          expiresAt <= DateTime.now().millisecondsSinceEpoch ||
          (history != null &&
              summary['_history_revision'] != history.revision)) {
        return null;
      }
      final expected = summary['_retained_row_count'];
      final completeCount = expected is int ? await _rowCount(txn, scope) : null;
      if (completeCount != null && completeCount != expected) {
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
      final count = categories.isEmpty && search.isEmpty && completeCount != null
          ? completeCount
          : (Sqflite.firstIntValue(await txn.rawQuery(
                'SELECT COUNT(*) FROM ledger_rows WHERE $filter', args)) ?? 0);
      final rows = await txn.query('ledger_rows',
          columns: ['payload'],
          where: filter,
          whereArgs: args,
          orderBy: 'day DESC, voucher_id DESC, row_key',
          limit: pageSize,
          offset: (page - 1) * pageSize);
      return {
        ...summary,
        '_retained_until': expiresAt,
        'count': count,
        'next': count > page * pageSize ? page + 1 : null,
        'previous': page > 1 ? page - 1 : null,
        'results': rows.map((row) => _json(row['payload'])).toList(),
      };
    }
    if (transaction != null) return readPage(transaction);
    return (await _open()).transaction(readPage);
  }

  Future<LedgerData?> readHistory(int ledger, int customer, int page,
      String category, String search) async {
    final session = sessionScope();
    if (session == null || !enabled) return null;
    await _open();
    // Read the grant-bound directory record and ledger version in the same
    // protected snapshot. The directory revision cannot change between reads.
    final data = await CatalogueSync.finance
        .withRetainedLedger(customer, (target, tx) async {
          if (target.ledger != ledger || sessionScope() != session) return null;
          return read(_historyScope(session, ledger, customer), page, category,
              search, history: target, transaction: tx);
        });
    return sessionScope() == session ? data : null;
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

  Future<bool> _download(
      String scope, String session, int generation, LedgerMirrorFetch fetch,
      {String? historyRevision}) async {
    void requireScope() {
      if (generation != _generation || sessionScope() != session) {
        throw StateError('The active workspace changed during ledger sync.');
      }
    }

    final db = await _open();
    final meta = await db.query('ledger_meta',
        columns: ['marker', 'payload'], where: 'scope = ?', whereArgs: [scope]);
    final baseline = meta.firstOrNull?['marker'];
    final expected = meta.isEmpty
        ? null
        : _json(meta.single['payload'])['_retained_row_count'];
    final known = expected is int && await _rowCount(db, scope) == expected
        ? baseline
        : null;
    final header =
        await fetch({'mirror': 'index', if (known != null) 'known': known});
    requireScope();
    final marker = header['marker'];
    if (marker is! String) return false;
    final unchanged = header['unchanged'] == true && marker == known;
    final removed = <String>{};
    final newDocuments = <String, String>{};
    var total = expected is int ? expected : 0;
    if (!unchanged) {
      final index = _revisions(header['index']);
      total = index.length;
      if (historyRevision == null && index.length > 2000) return false;
      final saved = {
        for (final row in await db.query('ledger_rows',
            columns: ['row_key', 'revision'],
            where: 'scope = ?',
            whereArgs: [scope]))
          row['row_key'] as String: row['revision']
      };
      removed.addAll(saved.keys.where((key) => !index.containsKey(key)));
      final staged = await _reuseStagedRows(db, scope, index, saved,
          historyRevision == null ? null : newDocuments, requireScope);
      final changed = index.keys
          .where((key) => index[key] != saved[key] && !staged.contains(key))
          .toList();
      for (var start = 0; start < changed.length; start += pageSize) {
        final keys = changed
            .sublist(start, min(start + pageSize, changed.length))
            .toSet();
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
        await db.transaction((txn) async {
          requireScope();
          final batch = txn.batch();
          for (final item in received.cast<Map>()) {
            final key = item['key'];
            if (!keys.remove(key) || item['revision'] != index[key]) {
              throw const FormatException(
                  'Ledger changed during sync. Refresh to retry.');
            }
            final row = (item['record'] as Map).cast<String, dynamic>();
            if (historyRevision != null) {
              newDocuments[key as String] = _documentKey(scope, row);
            }
            batch.insert(
                'ledger_pending',
                {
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
                },
                conflictAlgorithm: ConflictAlgorithm.replace);
          }
          await batch.commit(noResult: true);
          requireScope();
        });
      }
    }
    final metadata = Map<String, dynamic>.of(header)..remove('index');
    metadata['_retained_row_count'] = total;
    final sameHistory = unchanged &&
        historyRevision != null &&
        _json(meta.single['payload'])['_history_revision'] == historyRevision;
    if (sameHistory) {
      final old = _json(meta.single['payload']);
      metadata.addAll({
        for (final key in [
          '_voucher_history_coverage',
          '_voucher_history_checked_limit'
        ])
          if (old.containsKey(key)) key: old[key]
      });
    }
    if (historyRevision != null)
      metadata['_history_revision'] = historyRevision;
    await db.transaction((txn) async {
      requireScope();
      final current = await txn.query('ledger_meta',
          columns: ['marker'], where: 'scope = ?', whereArgs: [scope]);
      if (current.firstOrNull?['marker'] != baseline) {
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
            for (final table in LedgerDocumentStore.tables) {
              batch.delete(table,
                  where: 'scope >= ? AND scope < ? AND scope <> ?',
                  whereArgs: [
                    prefix,
                    '$scope$rowKey;',
                    newDocuments[rowKey] ?? ''
                  ]);
            }
          }
        }
        await batch.commit(noResult: true);
        await txn.rawInsert(
            'INSERT OR REPLACE INTO ledger_rows SELECT * FROM ledger_pending WHERE scope = ?',
            [scope]);
        await txn
            .delete('ledger_pending', where: 'scope = ?', whereArgs: [scope]);
      }
      if (await _rowCount(txn, scope) != total) {
        throw const FormatException('The retained statement is incomplete.');
      }
      await txn.insert(
          'ledger_meta',
          {
            'scope': scope,
            'marker': marker,
            'payload': jsonEncode(await _withLease(metadata, null))
          },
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

  static Future<int> _rowCount(DatabaseExecutor db, String scope) async =>
      Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM ledger_rows WHERE scope = ?', [scope]))!;

  Future<Set<String>> _reuseStagedRows(
      Database db,
      String scope,
      Map<String, String> index,
      Map<String, Object?> saved,
      Map<String, String>? documents,
      void Function() requireScope) async {
    final staged = <String>{};
    var after = '';
    while (true) {
      final rows = await db.query('ledger_pending',
          columns: ['row_key', 'revision', if (documents != null) 'payload'],
          where: 'scope = ? AND row_key > ?',
          whereArgs: [scope, after],
          orderBy: 'row_key',
          limit: pageSize);
      if (rows.isEmpty) return staged;
      await db.transaction((tx) async {
        requireScope();
        final batch = tx.batch();
        for (final row in rows) {
          final key = row['row_key'] as String;
          if (index[key] == row['revision'] && index[key] != saved[key]) {
            staged.add(key);
            if (documents != null) {
              documents[key] = _documentKey(scope, _json(row['payload']));
            }
          } else {
            batch.delete('ledger_pending',
                where: 'scope = ? AND row_key = ?', whereArgs: [scope, key]);
          }
        }
        await batch.commit(noResult: true);
      });
      after = rows.last['row_key'] as String;
    }
  }

  Future<LedgerBackfillCoverage?> prefetch(
      int customer,
      RetainedLedgerTarget target,
      LedgerMirrorFetch statement,
      LedgerDocumentFetch voucher,
      {void Function()? onStatementReady}) async {
    final session = sessionScope();
    final generation = _generation;
    if (session == null || ApiClient.workspace == null) return null;
    final agent = _agentSession(session);
    final scope = _historyScope(session, target.ledger, customer);
    final db = await _open();
    bool current() =>
        generation == _generation &&
        sessionScope() == session &&
        ApiClient.workspace != null &&
        _historyScope(session, target.ledger, customer) == scope;
    Future<bool> authorized() async {
      final now = await CatalogueSync.finance.retainedLedger(customer);
      return current() &&
          now?.revision == target.revision &&
          now?.ledger == target.ledger;
    }

    final metadata = await db.query('ledger_meta',
        columns: ['payload'], where: 'scope = ?', whereArgs: [scope]);
    final saved = metadata.isEmpty ? null : _json(metadata.single['payload']);
    if (!await authorized()) return null;
    if (saved?['_history_revision'] != target.revision ||
        saved?['_retained_row_count'] != await _rowCount(db, scope)) {
      if (!await refresh(scope, session, statement,
          historyRevision: target.revision)) {
        return null;
      }
      if (!await authorized()) return null;
      onStatementReady?.call();
    } else if ((!agent ||
            (saved?['_agent_invoice_documents'] == true &&
                saved?['_agent_unclassified_invoice_documents'] == true)) &&
        saved?['_voucher_history_checked_limit'] ==
        LedgerDocumentStore.maxBytes) {
      final coverage = saved?['_voucher_history_coverage'] as Map?;
      final total = coverage?['total'];
      if (total is int &&
          coverage?['retained'] is int &&
          await LedgerDocumentStore.countHistory(db, scope) == total &&
          await authorized()) {
        return (
          rows: total,
          documents: coverage!['retained'] as int,
          sourceComplete: saved?['complete'] == true
        );
      }
    }
    var total = 0;
    var retained = 0;
    var oversized = 0;
    var after = '';
    while (true) {
      if (!await authorized()) return null;
      final rows = await db.query('ledger_rows',
          columns: ['row_key', 'payload'],
          where: 'scope = ? AND row_key > ?',
          whereArgs: [scope, after],
          orderBy: 'row_key',
          limit: pageSize);
      if (rows.isEmpty) break;
      final vouchers = rows.map((row) => _json(row['payload'])).toList();
      final keys = vouchers.map((row) => _documentKey(scope, row)).toList();
      final stored = await LedgerDocumentStore.availability(db, keys);
      total += vouchers.length;
      for (var i = 0; i < vouchers.length; i++) {
        if (!current()) return null;
        final key = keys[i];
        final category = vouchers[i]['category'];
        final (documentFlag, historyFlag) = switch (category) {
          'sales' => ('_agent_invoice_document', '_agent_invoice_documents'),
          'other' => (
              '_agent_unclassified_invoice_document',
              '_agent_unclassified_invoice_documents'
            ),
          _ => (null, null),
        };
        final upgrade = agent &&
            historyFlag != null &&
            saved?[historyFlag] != true &&
            stored[key] == true;
        final currentDocument = !upgrade ||
            (await LedgerDocumentStore.read(db, key))?[documentFlag] == true;
        if (stored[key] == true && currentDocument) {
          retained++;
          continue;
        }
        if (stored[key] == false && currentDocument) {
          oversized++;
          continue;
        }
        final document = await voucher(vouchers[i]);
        if (!await authorized()) return null;
        if (document.isEmpty) continue;
        final payload = LedgerDocumentStore.encode({
          ...document,
          if (agent && documentFlag != null) documentFlag: true,
        });
        final storedCurrent = await db.transaction((tx) async {
          if (!current()) return false;
          await LedgerDocumentStore.replace(tx, key, payload);
          return current();
        });
        if (!storedCurrent) return null;
        if (payload == null) {
          oversized++;
        } else {
          retained++;
        }
      }
      if (rows.length < pageSize) break;
      after = rows.last['row_key'] as String;
    }
    if (!await authorized()) return null;
    return db.transaction((tx) async {
      if (!current()) return null;
      final rows = await tx.query('ledger_meta',
          columns: ['payload'], where: 'scope = ?', whereArgs: [scope]);
      if (rows.isEmpty) return null;
      final record = _json(rows.single['payload']);
      if (record['_history_revision'] != target.revision) return null;
      final rowCount = Sqflite.firstIntValue(await tx.rawQuery(
          'SELECT COUNT(*) FROM ledger_rows WHERE scope = ?', [scope]));
      if (rowCount != total || record['_retained_row_count'] != total)
        return null;
      final pending = total - retained - oversized;
      await tx.update(
          'ledger_meta',
          {
            'payload': jsonEncode({
              ...record,
              if (agent) '_agent_invoice_documents': pending == 0,
              if (agent) '_agent_unclassified_invoice_documents': pending == 0,
              '_voucher_history_ready': retained == total,
              if (pending == 0)
                '_voucher_history_checked_limit': LedgerDocumentStore.maxBytes,
              '_voucher_history_coverage': {
                'total': total,
                'retained': retained,
                'oversized': oversized,
                'pending': pending,
              },
            })
          },
          where: 'scope = ?',
          whereArgs: [scope]);
      return current()
          ? (
              rows: total,
              documents: retained,
              sourceComplete: record['complete'] == true
            )
          : null;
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
      final doc = await LedgerDocumentStore.read(
          tx, '$scope$kind:$voucher:$currentVersion');
      return doc == null ? null : {
        ...doc,
        '_retained_at': history['_retained_at'],
      };
    });
    final current = await CatalogueSync.finance.retainedLedger(customer);
    if (result == null || sessionScope() != session ||
        current?.ledger != ledger || current?.revision != target.revision) {
      return null;
    }
    return {
      ...result,
      'available_offline': true,
      '_retained_until': target.expiresAt,
    };
  }

  Future<void> forgetLedger(String session, int ledger, int? customer) async {
    final scope = ledgerScope(session, ledger, customer);
    final scopeEnd = '${scope.substring(0, scope.length - 1)}}';
    final db = await _open();
    await db.transaction((txn) async {
      for (final table in _tables) {
        await txn.delete(table,
            where: 'scope >= ? AND scope < ?',
            whereArgs: [scope, scopeEnd]);
      }
    });
  }

  Future<void> forgetCustomer(String session, int customer) async {
    _generation++;
    final prefix = '$session|';
    final tail = 'substr(scope, length(?) + 1)';
    await (await _open()).transaction((tx) async {
      for (final table in _tables) {
        await tx.delete(table,
            where: 'scope >= ? AND scope < ? AND '
                'substr($tail, instr($tail, ?)) GLOB ?',
            whereArgs: [
              prefix,
              '$session}',
              prefix,
              prefix,
              '|',
              '|$customer|*'
            ]);
      }
    });
  }

  Future<LedgerData?> readDocument(String scope, String session) async {
    final generation = _generation;
    if (!scope.startsWith('$session|') || sessionScope() != session) return null;
    final saved = await (await _open())
        .transaction((txn) => LedgerDocumentStore.read(txn, scope));
    final deadline = saved == null ? null : await _shortLeaseDeadline(saved);
    return saved != null && deadline != null &&
        generation == _generation &&
        sessionScope() == session
        ? {...saved, '_retained_until': deadline}
        : null;
  }

  Future<void> forgetDocument(String scope) async {
    await (await _open()).transaction((txn) async {
      for (final table in LedgerDocumentStore.tables) {
        await txn.delete(table, where: 'scope = ?', whereArgs: [scope]);
      }
    });
  }

  Future<void> saveDocument(
      String scope, String session, LedgerData data) async {
    final generation = _generation;
    if (!scope.startsWith('$session|') || sessionScope() != session) return;
    final encoded = LedgerDocumentStore.encode(await _withLease(data, null));
    await (await _open()).transaction((txn) async {
      if (_generation != generation || sessionScope() != session) return;
      if (encoded == null) {
        // An older cached response for this query must not outlive a current
        // response that could not be stored within the local size limit.
        for (final table in LedgerDocumentStore.tables) {
          await txn.delete(table, where: 'scope = ?', whereArgs: [scope]);
        }
        return;
      }
      await LedgerDocumentStore.replace(txn, scope, encoded, manual: true);
      await LedgerDocumentStore.pruneManual(txn, _background);
    });
  }

  static Future<void> discardLegacyDatabase() async {
    final directory = await getDatabasesPath();
    final plainCache = '$directory/tally-ledgers.db';
    if (await databaseExists(plainCache)) await deleteDatabase(plainCache);
  }

  Future<void> clear() async {
    _generation++;
    await discardLegacyDatabase();
    if (!await CatalogueDatabase.protectedStoreExists()) return;
    final db = await CatalogueDatabase.openProtectedStore();
    await db.transaction((txn) async {
      final existing = (await txn.query('sqlite_master',
              columns: ['name'], where: "type = 'table'"))
          .map((row) => row['name'])
          .toSet();
      for (final table in _tables.where(existing.contains)) {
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
