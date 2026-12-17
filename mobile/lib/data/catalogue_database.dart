import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

import '../core/cache/app_cache.dart';
import '../core/sync/offline_entitlement.dart';

typedef CatalogueRow = Map<String, dynamic>;

class CatalogueDatabase {
  CatalogueDatabase._({this.encrypted = false});

  static final instance = CatalogueDatabase._();
  static final directory = CatalogueDatabase._(encrypted: true);
  final bool encrypted;
  Future<Database>? _opening;

  static Future<Database> openProtectedStore() => directory._db();

  Future<Database> _db() async {
    try {
      return await (_opening ??= _open());
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  Future<Database> _open() async {
    if (!encrypted) {
      return openDatabase('${await getDatabasesPath()}/stockflow-catalogue.db',
          version: 1, onConfigure: _configure, onCreate: _create);
    }
    const secure = FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true));
    const keyName = 'stockflow.customer-directory-key';
    var key = await secure.read(key: keyName);
    final path = '${await cipher.getDatabasesPath()}/stockflow-directory.db';
    if (key == null) {
      if (await cipher.databaseExists(path)) {
        throw StateError('The local directory key is unavailable.');
      }
      final random = Random.secure();
      key = base64UrlEncode(List<int>.generate(32, (_) => random.nextInt(256)));
      await secure.write(key: keyName, value: key);
    }
    return cipher.openDatabase(path,
        password: key,
        version: 6,
        onConfigure: _configure,
        onCreate: _create, onUpgrade: (db, from, to) async {
      if (from < 2) await _createOrderDetails(db);
      if (from < 3) await _createLocalOrderDrafts(db);
      if (from < 4) await _createFinancialBills(db);
      if (from < 5) await _indexVoucherSummaries(db);
      if (from < 6) await _addOfflineGrant(db);
    });
  }

  Future<void> _configure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    if (encrypted) {
      if ((await db.rawQuery('PRAGMA cipher_version')).isEmpty) {
        throw StateError('Encrypted directory storage is unavailable.');
      }
      await db.execute('PRAGMA temp_store = MEMORY');
      await db.rawQuery('PRAGMA secure_delete = ON');
    }
  }

  Future<void> _create(Database db, int version) async {
    await db.execute('CREATE TABLE catalogue_state ('
        'owner TEXT PRIMARY KEY, slot INTEGER NOT NULL, scope TEXT NOT NULL, '
        'cursor TEXT NOT NULL, saved_at INTEGER NOT NULL, expires_at INTEGER NOT NULL, '
        'archive_days INTEGER NOT NULL, server_offset INTEGER NOT NULL, options TEXT NOT NULL)');
    await db.execute('CREATE TABLE catalogue_items ('
        'owner TEXT NOT NULL, slot INTEGER NOT NULL, id INTEGER NOT NULL, '
        'name TEXT NOT NULL, category TEXT NOT NULL, archived_at INTEGER, '
        'payload TEXT NOT NULL, PRIMARY KEY (owner, slot, id))');
    await db.execute(
        'CREATE INDEX catalogue_name ON catalogue_items (owner, slot, name)');
    await db.execute(
        'CREATE INDEX catalogue_category ON catalogue_items (owner, slot, category, id)');
    await db.execute('CREATE TABLE catalogue_qr ('
        'owner TEXT NOT NULL, slot INTEGER NOT NULL, qr TEXT NOT NULL, item INTEGER NOT NULL, '
        'PRIMARY KEY (owner, slot, qr), '
        'FOREIGN KEY (owner, slot, item) REFERENCES catalogue_items (owner, slot, id) ON DELETE CASCADE)');
    await db.execute(
        'CREATE INDEX catalogue_qr_item ON catalogue_qr (owner, slot, item)');
    if (encrypted) {
      await _addOfflineGrant(db);
      await _createOrderDetails(db);
      await _createLocalOrderDrafts(db);
      await _createFinancialBills(db);
      await _indexVoucherSummaries(db);
    }
  }

  Future<void> _addOfflineGrant(Database db) =>
      db.execute('ALTER TABLE catalogue_state ADD COLUMN offline_grant TEXT');

  Future<void> _createLocalOrderDrafts(Database db) => db.execute(
      'CREATE TABLE local_order_drafts (owner TEXT NOT NULL, customer INTEGER NOT NULL, '
      'payload TEXT NOT NULL, PRIMARY KEY (owner, customer))');

  Future<void> _createFinancialBills(Database db) => db.execute(
      'CREATE TABLE financial_bills (owner TEXT NOT NULL, slot INTEGER NOT NULL, '
      'customer INTEGER NOT NULL, ordinal INTEGER NOT NULL, currency TEXT NOT NULL, '
      'amount TEXT NOT NULL, due_date TEXT, payload TEXT NOT NULL, '
      'PRIMARY KEY (owner, slot, customer, ordinal), '
      'FOREIGN KEY (owner, slot, customer) REFERENCES catalogue_items (owner, slot, id) ON DELETE CASCADE)');

  Future<void> _indexVoucherSummaries(Database db) async {
    await db
        .execute('ALTER TABLE catalogue_items ADD COLUMN voucher_date TEXT');
    await db
        .execute('ALTER TABLE catalogue_items ADD COLUMN party_ledger INTEGER');
    await db.execute(
        'ALTER TABLE catalogue_items ADD COLUMN related_customer INTEGER');
    await db.execute(
        'CREATE INDEX voucher_recent ON catalogue_items (owner, slot, voucher_date DESC, id DESC) WHERE voucher_date IS NOT NULL');
    await db.execute(
        'CREATE INDEX voucher_party ON catalogue_items (owner, slot, party_ledger, voucher_date DESC, id DESC) WHERE voucher_date IS NOT NULL');
    await db.execute(
        'CREATE INDEX voucher_customer ON catalogue_items (owner, slot, related_customer, voucher_date DESC, id DESC) WHERE voucher_date IS NOT NULL');
  }

  Future<CatalogueRow?> readCustomerFinance(
      String owner, int id, String part, int page, int pageSize) async {
    final db = await _db();
    return db.transaction((tx) async {
      final active = await state(owner, tx);
      final expiresAt = await _readDeadline(active);
      if (expiresAt == null) return null;
      final args = [owner, active!['slot'], id];
      final record = await tx.query('catalogue_items',
          columns: ['payload'],
          where: 'owner = ? AND slot = ? AND id = ?',
          whereArgs: args,
          limit: 1);
      if (record.isEmpty) return null;
      final row =
          jsonDecode(record.single['payload'] as String) as CatalogueRow;
      final CatalogueRow report;
      if (part == 'overview') {
        report = row['overview'] as CatalogueRow;
      } else {
        final count = row['bill_count'] as int?;
        if (count == null) return null;
        final bills = await tx.query('financial_bills',
            columns: ['payload'],
            where: 'owner = ? AND slot = ? AND customer = ?',
            whereArgs: args,
            orderBy: 'ordinal',
            limit: pageSize,
            offset: (page - 1) * pageSize);
        report = {
          ...row['bill_summary'] as CatalogueRow,
          'count': count,
          'previous': page > 1 ? page - 1 : null,
          'next': page * pageSize < count ? page + 1 : null,
          'results': [
            for (final bill in bills) jsonDecode(bill['payload'] as String)
          ],
        };
      }
      return {
        ...report,
        'mode': 'TALLY',
        '_retained_at': active['saved_at'],
        '_retained_until': expiresAt,
      };
    });
  }

  Future<List<({String key, int customer, CatalogueRow data})>>
      readLocalOrderDrafts(String owner, String workspace,
          {int? customer}) async {
    final db = await _db();
    final exact = jsonEncode([owner, workspace]);
    final revision = RegExp(r'^(\d+:dataset:\d+@)(\d+)$').firstMatch(workspace);
    final prefix = revision == null ? null : jsonEncode([owner, revision[1]]);
    final start = prefix?.substring(0, prefix.length - 2);
    final rows = await db.query(
      'local_order_drafts',
      where: '(owner = ? OR (owner >= ? AND owner < ?))'
          '${customer == null ? '' : ' AND customer = ?'}',
      whereArgs: [
        exact,
        start,
        if (start == null) null else '$start\uffff',
        if (customer != null) customer,
      ],
      orderBy: 'rowid DESC',
    );
    final currentRevision = int.tryParse(revision?[2] ?? '');
    final selected =
        <int, ({String key, int customer, CatalogueRow data, int revision})>{};
    for (final row in rows) {
      final key = row['owner'] as String;
      final id = row['customer'] as int;
      final source = (jsonDecode(key) as List)[1] as String;
      final sourceRevision = key == exact
          ? currentRevision ?? 0
          : int.tryParse(source.substring(revision![1]!.length));
      if (sourceRevision == null ||
          (key != exact && sourceRevision >= (currentRevision ?? 0)) ||
          (selected[id]?.revision ?? -1) >= sourceRevision) {
        continue;
      }
      selected[id] = (
        key: key,
        customer: id,
        data: jsonDecode(row['payload'] as String) as CatalogueRow,
        revision: sourceRevision,
      );
    }
    return selected.values
        .take(50)
        .map((row) => (key: row.key, customer: row.customer, data: row.data))
        .toList();
  }

  Future<void> saveLocalOrderDraft(
      String owner, int customer, CatalogueRow draft) async {
    final db = await _db();
    await db.insert('local_order_drafts',
        {'owner': owner, 'customer': customer, 'payload': jsonEncode(draft)},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeLocalOrderDraft(String owner, int customer) async {
    final db = await _db();
    await db.delete('local_order_drafts',
        where: 'owner = ? AND customer = ?', whereArgs: [owner, customer]);
  }

  Future<({CatalogueRow row, int savedAt, int expiresAt})?> directoryRecord(
      String owner, int id) async {
    final db = await _db();
    return db.transaction((tx) async {
      final active = await state(owner, tx);
      final expiresAt = await _readDeadline(active);
      if (expiresAt == null) return null;
      final rows = await tx.query('catalogue_items',
          columns: ['payload'],
          where: 'owner = ? AND slot = ? AND id = ?',
          whereArgs: [owner, active!['slot'], id],
          limit: 1);
      return rows.isEmpty
          ? null
          : (
              row: jsonDecode(rows.single['payload'] as String) as CatalogueRow,
              savedAt: active['saved_at'] as int,
              expiresAt: expiresAt,
            );
    });
  }

  Future<void> forgetDirectoryRecord(String owner, int id) async {
    final db = await _db();
    await db.delete('catalogue_items',
        where: 'owner = ? AND id = ?', whereArgs: [owner, id]);
  }

  Future<void> _createOrderDetails(Database db) => db.execute(
      'CREATE TABLE order_details (owner TEXT NOT NULL, id INTEGER NOT NULL, '
      'saved_at INTEGER NOT NULL, expires_at INTEGER NOT NULL, payload TEXT NOT NULL, '
      'PRIMARY KEY (owner, id))');

  Future<({CatalogueRow payload, int savedAt, int expiresAt})?>
      readRetainedDetail(String owner, int id, int authorizedUntil) async {
    final db = await _db();
    final rows = await db.query('order_details',
        where: 'owner = ? AND id = ?',
        whereArgs: [owner, id],
        limit: 1);
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (
      payload: jsonDecode(row['payload'] as String) as CatalogueRow,
      savedAt: row['saved_at'] as int,
      expiresAt: authorizedUntil,
    );
  }

  Future<void> writeRetainedDetail(String owner, CatalogueRow payload, int savedAt,
      int expiresAt, bool Function() current) async {
    final encoded = jsonEncode(payload);
    if (utf8.encode(encoded).length > 200 * 1024) return;
    final db = await _db();
    await db.transaction((tx) async {
      if (!current()) return;
      await tx.insert(
          'order_details',
          {
            'owner': owner,
            'id': payload['id'],
            'saved_at': savedAt,
            'expires_at': expiresAt,
            'payload': encoded,
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
      await tx.rawDelete('DELETE FROM order_details WHERE rowid IN '
          '(SELECT rowid FROM order_details ORDER BY saved_at DESC, rowid DESC LIMIT -1 OFFSET 50)');
      if (!current()) throw StateError('Retained detail authorization changed.');
    });
  }

  Future<void> removeRetainedDetail(String owner, [int? id]) async {
    final db = await _db();
    await db.delete('order_details',
        where: id == null ? 'owner = ?' : 'owner = ? AND id = ?',
        whereArgs: [owner, if (id != null) id]);
  }

  Future<({List<CatalogueRow> rows, int count, int expiresAt})?> directoryPage(
      String owner,
      {required int limit,
      required int offset,
      String search = '',
      int? connectionId,
      int? afterId,
      bool vouchers = false}) async {
    final db = await _db();
    return db.transaction((tx) async {
      final meta = await state(owner, tx);
      final expiresAt = await _readDeadline(meta);
      if (expiresAt == null) return null;
      if (connectionId != null &&
          (jsonDecode(meta!['options'] as String) as Map)['connection_id'] !=
              connectionId) return null;
      final needle = search.trim().toLowerCase();
      final where =
          'owner = ? AND slot = ?${vouchers ? ' AND voucher_date IS NOT NULL' : ''}${needle.isEmpty ? '' : ' AND instr(name, ?) > 0'}';
      final args = [owner, meta!['slot'], if (needle.isNotEmpty) needle];
      final rows = await tx.query('catalogue_items',
          columns: ['payload'],
          where: '$where${afterId == null ? '' : ' AND id > ?'}',
          whereArgs: [...args, if (afterId != null) afterId],
          orderBy: afterId != null ? 'id' : vouchers ? 'voucher_date DESC, id DESC' : 'name, id',
          limit: limit,
          offset: offset);
      final count = Sqflite.firstIntValue(await tx.rawQuery(
          'SELECT COUNT(*) FROM catalogue_items WHERE $where', args))!;
      return (
        rows: rows
            .map((row) => jsonDecode(row['payload'] as String) as CatalogueRow)
            .toList(),
        count: count,
        expiresAt: expiresAt,
      );
    });
  }

  Future<Map<String, Object?>?> state(String owner,
      [DatabaseExecutor? tx]) async {
    final rows = await (tx ?? await _db()).query('catalogue_state',
        where: 'owner = ?', whereArgs: [owner], limit: 1);
    return rows.firstOrNull;
  }

  bool isReadable(Map<String, Object?>? state, int now) =>
      state != null &&
      now >= (state['saved_at'] as int) &&
      now < (state['expires_at'] as int);

  Future<int?> offlineDeadline(String owner) async =>
      _readDeadline(await state(owner));

  Future<int?> _readDeadline(Map<String, Object?>? state) async {
    if (state == null) return null;
    if (!encrypted) {
      return isReadable(state, DateTime.now().millisecondsSinceEpoch)
          ? state['expires_at'] as int
          : null;
    }
    if (state['offline_grant'] == null) return null;
    final time = await OfflineEntitlement.sample();
    if (time == null) return null;
    final remaining = OfflineEntitlement.remaining(state['offline_grant'], time,
        device: await OfflineEntitlement.device(),
        session: OfflineEntitlement.session(AppCache.sessionGet('access')));
    return remaining == null
        ? null
        : DateTime.now().millisecondsSinceEpoch + remaining;
  }

  Future<({List<CatalogueRow> rows, bool more, Map<String, Object?> state})?>
      read(String owner,
          {int limit = 80,
          int before = 1 << 62,
          int? id,
          String search = '',
          String qr = '',
          String category = ''}) async {
    final db = await _db();
    return db.transaction((tx) async {
      final meta = await state(owner, tx);
      final time = DateTime.now().millisecondsSinceEpoch;
      final expiresAt = await _readDeadline(meta);
      if (expiresAt == null) return null;
      final saved = {...meta!, 'expires_at': expiresAt};
      final cutoff = time +
          (saved['server_offset'] as int) -
          Duration(days: saved['archive_days'] as int).inMilliseconds;
      final rows = await tx.query('catalogue_items',
          columns: ['payload'],
          where:
              'owner = ? AND slot = ? AND id < ? AND (archived_at IS NULL OR archived_at > ?)'
              '${id == null ? '' : ' AND id = ?'}'
              '${search.isEmpty ? '' : ' AND instr(name, ?) > 0'}'
              '${category.isEmpty ? '' : ' AND category = ?'}'
              '${qr.isEmpty ? '' : ' AND id = (SELECT item FROM catalogue_qr WHERE owner = ? AND slot = ? AND qr = ?)'}',
          whereArgs: [
            owner,
            saved['slot'],
            before,
            cutoff,
            if (id != null) id,
            if (search.isNotEmpty) search.toLowerCase(),
            if (category.isNotEmpty) category,
            if (qr.isNotEmpty) ...[owner, saved['slot'], qr.toLowerCase()]
          ],
          orderBy: 'id DESC',
          limit: limit + 1);
      return (
        rows: rows
            .take(limit)
            .map((row) => jsonDecode(row['payload'] as String) as CatalogueRow)
            .toList(),
        more: rows.length > limit,
        state: saved
      );
    });
  }

  static String _stagingOwner(String owner) => '$owner#snapshot';

  Future<CatalogueRow?> pendingSnapshot(String owner) async {
    final saved = await state(_stagingOwner(owner));
    if (saved == null) return null;
    return jsonDecode(saved['options'] as String) as CatalogueRow;
  }

  Future<int> beginSnapshot(String owner) async {
    final db = await _db();
    return db.transaction((tx) async {
      final saved = await state(owner, tx);
      final slot = saved?['slot'] == 0 ? 1 : 0;
      await tx.delete('catalogue_items',
          where: 'owner = ? AND slot = ?', whereArgs: [owner, slot]);
      if (encrypted) {
        await tx.delete('catalogue_state', where: 'owner = ?',
            whereArgs: [_stagingOwner(owner)]);
      }
      return slot;
    });
  }

  Future<void> write(
    String owner,
    int slot,
    List<CatalogueRow> rows,
    List<int> removed, {
    required bool Function() current,
    Map<String, Object?>? checkpoint,
    CatalogueRow? snapshotProgress,
    String? previous,
    bool customerFinance = false,
    String? detailOwner,
  }) async {
    final db = await _db();
    await db.transaction((tx) async {
      if (!current()) throw StateError('Catalogue session changed.');
      final saved = await state(owner, tx);
      if (previous != null &&
          (saved?['cursor'] != previous || saved?['slot'] != slot)) {
        throw StateError('Catalogue checkpoint changed.');
      }
      final batch = tx.batch();
      if (detailOwner != null) {
        for (final id in {...removed, ...rows.map((row) => row['id'] as int)}) {
          batch.delete('order_details',
              where: 'owner = ? AND id = ?', whereArgs: [detailOwner, id]);
        }
      }
      for (final id in removed) {
        batch.delete('catalogue_items',
            where: 'owner = ? AND slot = ? AND id = ?',
            whereArgs: [owner, slot, id]);
      }
      for (final row in rows) {
        final id = row['id'] as int;
        batch.insert(
            'catalogue_items',
            {
              'owner': owner,
              'slot': slot,
              'id': id,
              'name':
                  ((row['search_key'] ?? row['name']) as String).toLowerCase(),
              'category': row['category'] as String? ?? '',
              if (encrypted && row['voucher_date'] != null) ...{
                'voucher_date': row['voucher_date'],
                'party_ledger': row['party_ledger_id'],
                'related_customer': row['customer_id'],
              },
              'archived_at':
                  DateTime.tryParse(row['out_of_stock_since'] as String? ?? '')
                      ?.millisecondsSinceEpoch,
              'payload': jsonEncode(customerFinance
                  ? (Map<String, dynamic>.of(row)..remove('bills'))
                  : row),
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
        if (customerFinance) {
          for (final (ordinal, bill) in (row['bills'] as List).indexed) {
            batch.insert('financial_bills', {
              'owner': owner,
              'slot': slot,
              'customer': id,
              'ordinal': ordinal,
              'currency': bill['currency'],
              'amount': bill['pending_amount'],
              'due_date': bill['due_date'],
              'payload': jsonEncode(bill),
            });
          }
        }
        for (final variant in row['variants'] as List? ?? const []) {
          final qr = variant['qr_code'] as String?;
          if (qr == null || qr.isEmpty) continue;
          batch.insert('catalogue_qr', {
            'owner': owner,
            'slot': slot,
            'qr': qr.toLowerCase(),
            'item': id
          });
        }
      }
      if (checkpoint != null) {
        batch.insert(
            'catalogue_state', {
              ...checkpoint,
              if (previous != null && rows.isEmpty && removed.isEmpty)
                'saved_at': saved!['saved_at'],
              'owner': owner,
              'slot': slot,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
        if (previous == null) {
          batch.delete('catalogue_items',
              where: 'owner = ? AND slot <> ?', whereArgs: [owner, slot]);
          if (encrypted) {
            batch.delete('catalogue_state', where: 'owner = ?',
                whereArgs: [_stagingOwner(owner)]);
          }
        }
      }
      if (snapshotProgress != null) {
        // The staged slot and its continuation are committed together. It has
        // no authorization grant and is never the readable projection state.
        batch.insert('catalogue_state', {
          'owner': _stagingOwner(owner), 'slot': slot,
          'scope': snapshotProgress['scope'], 'cursor': snapshotProgress['cursor'],
          'saved_at': 0, 'expires_at': 0, 'archive_days': 0, 'server_offset': 0,
          'options': jsonEncode({...snapshotProgress, 'slot': slot}),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
      if (!current()) throw StateError('Catalogue session changed.');
    });
  }

  Future<void> clear([String? owner]) => _clear(owner, purgeDrafts: false);

  Future<void> clearSession() => _clear(null, purgeDrafts: encrypted);

  Future<void> _clear(String? owner, {required bool purgeDrafts}) async {
    final db = await _db();
    await db.transaction((tx) async {
      for (final table in [
        'catalogue_items',
        'catalogue_state',
        if (encrypted) 'order_details',
        if (purgeDrafts) 'local_order_drafts',
      ]) {
        await tx.delete(table,
            where: owner == null ? null : 'owner = ?',
            whereArgs: owner == null ? null : [owner]);
      }
      if (encrypted && owner != null) {
        await tx.delete('catalogue_state', where: 'owner = ?',
            whereArgs: [_stagingOwner(owner)]);
        await tx.delete('order_details',
            where: 'owner = ?', whereArgs: ['customer:$owner']);
      }
    });
  }
}
