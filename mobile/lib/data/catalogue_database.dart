import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

import '../core/cache/app_cache.dart';
import '../core/config/app_config.dart';
import '../core/sync/offline_entitlement.dart';
import '../core/utils/perf.dart';

typedef CatalogueRow = Map<String, dynamic>;

class CatalogueDatabase {
  CatalogueDatabase._({this.encrypted = false});

  static final instance = CatalogueDatabase._();
  static final directory = CatalogueDatabase._(encrypted: true);
  final bool encrypted;
  final imageAccessRevision = ValueNotifier(0);
  Future<Database>? _opening;

  static Future<Database> openProtectedStore() => directory._db();
  static Future<String> _protectedPath() async =>
      '${await cipher.getDatabasesPath()}/stockflow-directory.db';
  static Future<bool> protectedStoreExists() async =>
      cipher.databaseExists(await _protectedPath());

  static Future<void> warmExistingProtectedStore() async {
    try {
      if (await protectedStoreExists()) await openProtectedStore();
    } catch (_) {
      // The normal read still enforces the storage and entitlement checks.
    }
  }

  static const _androidMaterial = MethodChannel('stockflow/offline-material');

  Future<Database> _db() async {
    final pending = _opening ??= _open();
    try {
      return await pending;
    } catch (_) {
      if (identical(_opening, pending)) _opening = null;
      rethrow;
    }
  }

  Future<Database> _open() async {
    if (!encrypted) {
      return openDatabase('${await getDatabasesPath()}/stockflow-catalogue.db',
          version: 3, onConfigure: _configure, onCreate: _create,
          onUpgrade: (db, from, _) async {
        if (from < 2) {
          await _createCatalogueImages(db);
          await _indexExistingImages(db);
        }
        if (from < 3) await _addOfflineGrant(db);
      });
    }
    const secure = FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true));
    const keyName = 'stockflow.customer-directory-key';
    final trace = Perf.enabled ? (Stopwatch()..start()) : null;
    String? key;
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        key = await _androidMaterial.invokeMethod<String>('readOrderStoreKey');
      } on MissingPluginException {
        // Older installs can use the existing secure storage plugin.
      } on PlatformException catch (error) {
        if (error.code != 'OFFLINE_MATERIAL_UNAVAILABLE') rethrow;
        // The plugin owns legacy key migration and does not reset on failure.
      }
    }
    key ??= await secure.read(key: keyName);
    final keyRead = trace?.elapsedMicroseconds ?? 0;
    final path = await _protectedPath();
    if (key == null) {
      if (await cipher.databaseExists(path)) {
        throw StateError('The local directory key is unavailable.');
      }
      final random = Random.secure();
      key = base64UrlEncode(List<int>.generate(32, (_) => random.nextInt(256)));
      await secure.write(key: keyName, value: key);
    }
    final fileReady = trace?.elapsedMicroseconds ?? 0;
    final db = await cipher.openDatabase(path,
        password: key,
        version: 8,
        onConfigure: _configure,
        onCreate: _create, onUpgrade: (db, from, to) async {
      if (from < 2) await _createOrderDetails(db);
      if (from < 3) await _createLocalOrderDrafts(db);
      if (from < 4) await _createFinancialBills(db);
      if (from < 5) await _indexVoucherSummaries(db);
      if (from < 6) await _addOfflineGrant(db);
      if (from < 7) await _indexFinancialBills(db);
      if (from < 8) await _indexOrderHistory(db);
    });
    if (trace != null) {
      Perf.log('retained:db', 'protected open key=${keyRead}us '
          'path=${fileReady-keyRead}us cipher=${trace.elapsedMicroseconds-fileReady}us');
    }
    return db;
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
    await _addOfflineGrant(db);
    if (encrypted) {
      await _createOrderDetails(db);
      await _createLocalOrderDrafts(db);
      await _createFinancialBills(db);
      await _indexFinancialBills(db);
      await _indexVoucherSummaries(db);
      await _indexOrderHistory(db);
    } else {
      await _createCatalogueImages(db);
    }
  }

  Future<void> _createCatalogueImages(Database db) async {
    await db.execute('ALTER TABLE catalogue_state ADD COLUMN image_revision INTEGER NOT NULL DEFAULT 0');
    await db.execute('CREATE TABLE catalogue_image_refs ('
        'owner TEXT NOT NULL, slot INTEGER NOT NULL, item INTEGER NOT NULL, url TEXT NOT NULL, '
        'PRIMARY KEY (owner, slot, item, url), '
        'FOREIGN KEY (owner, slot, item) REFERENCES catalogue_items (owner, slot, id) ON DELETE CASCADE)');
    await db.execute('CREATE INDEX catalogue_image_url ON catalogue_image_refs (owner, slot, url)');
    await db.execute('CREATE TABLE catalogue_image_versions ('
        'owner TEXT NOT NULL, url TEXT NOT NULL, hash TEXT, bytes INTEGER NOT NULL, '
        'checked_at INTEGER NOT NULL, PRIMARY KEY (owner, url))');
  }

  static Set<String> _imageUrls(CatalogueRow row) => {
      if (row['thumb'] case final String url when url.isNotEmpty) AppConfig.resolveImageUrl(url),
      for (final variant in row['variants'] as List? ?? const [])
        if (variant['image'] case final String url when url.isNotEmpty) AppConfig.resolveImageUrl(url),
    };

  void _indexImages(Batch batch, String owner, int slot, CatalogueRow row) {
    for (final url in _imageUrls(row)) {
      batch.insert('catalogue_image_refs', {
        'owner': owner, 'slot': slot, 'item': row['id'], 'url': url,
      });
    }
  }

  Future<void> _indexExistingImages(Database db) async {
    var after = 0;
    while (true) {
      final rows = await db.query('catalogue_items',
          columns: ['rowid', 'owner', 'slot', 'payload'],
          where: 'rowid > ?', whereArgs: [after], orderBy: 'rowid', limit: 100);
      if (rows.isEmpty) return;
      final batch = db.batch();
      for (final row in rows) {
        _indexImages(batch, row['owner'] as String, row['slot'] as int,
            jsonDecode(row['payload'] as String) as CatalogueRow);
      }
      await batch.commit(noResult: true);
      after = rows.last['rowid'] as int;
    }
  }

  Future<List<String>> imageUrls(String owner, int slot, String after, int limit) async {
    final rows = await (await _db()).rawQuery(
        'SELECT DISTINCT url FROM catalogue_image_refs WHERE owner = ? AND slot = ? '
        'AND url > ? ORDER BY url LIMIT ?', [owner, slot, after, limit]);
    return [for (final row in rows) row['url'] as String];
  }

  Future<int?> imageDeadline(String owner, String url) async {
    final db = await _db();
    final rows = await db.rawQuery(
        'SELECT s.* FROM catalogue_state s WHERE s.owner = ? AND EXISTS ('
        'SELECT 1 FROM catalogue_image_refs r WHERE r.owner = s.owner AND r.slot = s.slot AND r.url = ?)',
        [owner, url]);
    return _readDeadline(rows.firstOrNull);
  }

  Future<Map<String, Object?>?> imageVersion(String owner, String url) async {
    final rows = await (await _db()).query('catalogue_image_versions',
        where: 'owner = ? AND url = ?', whereArgs: [owner, url]);
    return rows.firstOrNull;
  }

  Future<({int deadline, Map<String, Map<String, Object?>> versions})?>
      authorizedImages(String owner, List<String> urls) async {
    final db = await _db();
    return db.transaction((tx) async {
      final saved = await state(owner, tx);
      final deadline = await _readDeadline(saved);
      if (deadline == null) return null;
      final versions = <String, Map<String, Object?>>{};
      for (var offset = 0; offset < urls.length; offset += 100) {
        final page = urls.skip(offset).take(100).toList();
        final rows = await tx.rawQuery(
            'SELECT DISTINCT r.url, v.hash, v.bytes, v.checked_at '
            'FROM catalogue_image_refs r LEFT JOIN catalogue_image_versions v '
            'ON r.owner = v.owner AND r.url = v.url '
            'WHERE r.owner = ? AND r.slot = ? '
            'AND r.url IN (${page.map((_) => '?').join(',')})',
            [owner, saved!['slot'], ...page]);
        for (final row in rows) {
          versions[row['url'] as String] = row;
        }
      }
      return (deadline: deadline, versions: versions);
    });
  }

  Future<void> saveImageVersion(String owner, String url, String? hash, int bytes) async {
    await (await _db()).insert('catalogue_image_versions', {
      'owner': owner, 'url': url, 'hash': hash, 'bytes': bytes,
      'checked_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<String>> obsoleteImages(String owner, int slot, int limit) async {
    final rows = await (await _db()).rawQuery(
        'SELECT v.url FROM catalogue_image_versions v WHERE v.owner = ? AND NOT EXISTS ('
        'SELECT 1 FROM catalogue_image_refs r WHERE r.owner = v.owner AND r.url = v.url AND r.slot = ?) '
        'LIMIT ?', [owner, slot, limit]);
    return [for (final row in rows) row['url'] as String];
  }

  Future<void> forgetImageVersions([String? owner, String? url]) async {
    await (await _db()).delete('catalogue_image_versions',
        where: owner == null ? null : url == null ? 'owner = ?' : 'owner = ? AND url = ?',
        whereArgs: owner == null ? null : [owner, if (url != null) url]);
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

  Future<void> _indexFinancialBills(Database db) async {
    await db.execute('ALTER TABLE financial_bills ADD COLUMN fingerprint TEXT');
    await db.execute(
        'CREATE INDEX financial_bill_fingerprint ON financial_bills (owner, slot, customer, fingerprint)');
  }

  static String _billStage(String owner) => '$owner#bills';

  Future<List<CatalogueRow>> unpagedBills(
      String owner, int after, int limit) async {
    final db = await _db();
    final rows = await db.rawQuery(
        'SELECT item.payload FROM catalogue_items item JOIN catalogue_state s '
        'ON s.owner = item.owner AND s.slot = item.slot '
        r"WHERE item.owner = ? AND item.id > ? AND json_extract(item.payload, '$.bill_count') IS NULL "
        'ORDER BY item.id LIMIT ?', [owner, after, limit]);
    return [for (final row in rows) jsonDecode(row['payload'] as String) as CatalogueRow];
  }

  Future<CatalogueRow?> _billRecord(DatabaseExecutor db, String owner, int slot, int id) async {
    final rows = await db.query('catalogue_items', columns: ['payload'],
        where: 'owner = ? AND slot = ? AND id = ?', whereArgs: [owner, slot, id]);
    return rows.isEmpty ? null : jsonDecode(rows.single['payload'] as String) as CatalogueRow;
  }

  Future<int?> _savedBillSlot(DatabaseExecutor db, String owner, int id, String revision, int count) async {
    final rows = await db.query('catalogue_items', columns: ['slot', 'payload'],
        where: 'owner = ? AND id = ?', whereArgs: [owner, id]);
    for (final row in rows) {
      final metadata = jsonDecode(row['payload'] as String) as CatalogueRow;
      if (metadata['bill_revision'] != revision || metadata['bill_count'] != count) continue;
      final slot = row['slot'] as int;
      if (await _savedBillCount(db, owner, slot, id) == count) return slot;
    }
    return null;
  }

  Future<int> _savedBillCount(DatabaseExecutor db, String owner, int slot, int id) async =>
      Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM financial_bills WHERE owner = ? AND slot = ? AND customer = ?',
          [owner, slot, id]))!;

  Future<int> billProgress(String owner, int id, String revision, int count,
      bool Function() current) async {
    final db = await _db();
    return db.transaction((tx) async {
      if (!current()) throw StateError('Catalogue session changed.');
      if (await _savedBillSlot(tx, owner, id, revision, count) != null) return count;
      final shadow = _billStage(owner);
      final stage = await _billRecord(tx, shadow, 0, id);
      if (stage?['revision'] == revision && stage?['count'] == count) {
        final after = stage!['after'] as int;
        if (await _savedBillCount(tx, shadow, 0, id) == after) return after;
      }
      await tx.insert('catalogue_items', {
        'owner': shadow, 'slot': 0, 'id': id, 'name': '', 'category': '',
        'payload': jsonEncode({'revision': revision, 'count': count, 'after': 0}),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return 0;
    });
  }

  Future<Map<String, CatalogueRow>> reusableBills(String owner, int id, List<String> keys) async {
    final rows = await (await _db()).query('financial_bills', columns: ['fingerprint', 'payload'],
        where: 'owner = ? AND customer = ? AND fingerprint IN (${keys.map((_) => '?').join(',')})',
        whereArgs: [owner, id, ...keys]);
    return {for (final row in rows) row['fingerprint'] as String:
        jsonDecode(row['payload'] as String) as CatalogueRow};
  }

  Future<void> stageBillPage(String owner, int id, String revision, int count,
      int after, Map<String, CatalogueRow> bills, bool Function() current) async {
    final db = await _db();
    await db.transaction((tx) async {
      if (!current()) throw StateError('Catalogue session changed.');
      final shadow = _billStage(owner);
      final stage = await _billRecord(tx, shadow, 0, id);
      if (stage?['revision'] != revision || stage?['after'] != after ||
          stage?['count'] != count || after + bills.length > count) {
        throw StateError('Outstanding checkpoint changed.');
      }
      final batch = tx.batch();
      for (final (index, bill) in bills.entries.indexed) {
        batch.insert('financial_bills', _billValues(shadow, 0, id, after + index,
            bill.value, fingerprint: bill.key));
      }
      batch.update('catalogue_items', {
        'payload': jsonEncode({...stage!, 'after': after + bills.length}),
      }, where: 'owner = ? AND slot = 0 AND id = ?', whereArgs: [shadow, id]);
      await batch.commit(noResult: true);
      if (!current()) throw StateError('Catalogue session changed.');
    });
  }

  static CatalogueRow _billValues(String owner, int slot, int id, int ordinal,
      CatalogueRow bill, {String? fingerprint}) => {
    'owner': owner, 'slot': slot, 'customer': id, 'ordinal': ordinal,
    'currency': bill['currency'], 'amount': bill['pending_amount'],
    'due_date': bill['due_date'], 'payload': jsonEncode(bill),
    'fingerprint': fingerprint,
  };

  void _copyBills(Batch batch, String source, int from, String owner, int slot, int id) {
    batch.rawInsert(
        'INSERT INTO financial_bills (owner, slot, customer, ordinal, currency, amount, due_date, payload, fingerprint) '
        'SELECT ?, ?, customer, ordinal, currency, amount, due_date, payload, fingerprint '
        'FROM financial_bills WHERE owner = ? AND slot = ? AND customer = ?',
        [owner, slot, source, from, id]);
  }

  Future<void> publishUnpagedBills(String owner, int id, String revision, int count,
      CatalogueRow summary, bool Function() current) async {
    final db = await _db();
    await db.transaction((tx) async {
      if (!current()) throw StateError('Catalogue session changed.');
      final active = await state(owner, tx);
      if (active == null) return;
      final slot = active['slot'] as int;
      final row = await _billRecord(tx, owner, slot, id);
      if (row == null || row['bill_count'] != null) return;
      final batch = tx.batch();
      if (count > 0) await _publishStagedBills(tx, batch, owner, slot, id, revision, count);
      batch.update('catalogue_items', {'payload': jsonEncode({
        ...row, 'bill_count': count, if (count > 0) 'bill_revision': revision,
        'bill_summary': {...row['bill_summary'] as Map, ...summary},
        '_bills_saved_at': DateTime.now().millisecondsSinceEpoch,
      })}, where: 'owner = ? AND slot = ? AND id = ?', whereArgs: [owner, slot, id]);
      await batch.commit(noResult: true);
      if (!current()) throw StateError('Catalogue session changed.');
    });
  }

  Future<void> _publishStagedBills(DatabaseExecutor tx, Batch batch, String owner,
      int slot, int id, String revision, int count) async {
    final shadow = _billStage(owner);
    final stage = await _billRecord(tx, shadow, 0, id);
    if (stage?['revision'] != revision || stage?['after'] != count ||
        await _savedBillCount(tx, shadow, 0, id) != count) {
      throw StateError('Outstanding pages are incomplete.');
    }
    _copyBills(batch, shadow, 0, owner, slot, id);
    batch.delete('catalogue_items', where: 'owner = ? AND slot = 0 AND id = ?',
        whereArgs: [shadow, id]);
  }

  Future<void> _indexOrderHistory(Database db) async {
    await db.execute('ALTER TABLE catalogue_items ADD COLUMN order_at INTEGER');
    await db.execute('ALTER TABLE catalogue_items ADD COLUMN order_day TEXT');
    await db.execute('ALTER TABLE catalogue_items ADD COLUMN order_agent INTEGER');
    await db.execute('ALTER TABLE catalogue_items ADD COLUMN order_dataset INTEGER');
    await db.execute('ALTER TABLE catalogue_items ADD COLUMN order_partial INTEGER');
    await db.execute('CREATE INDEX order_recent ON catalogue_items (owner, slot, order_at DESC, id DESC) WHERE order_at IS NOT NULL');
    await db.execute('CREATE INDEX order_status_recent ON catalogue_items (owner, slot, category, order_at DESC, id DESC) WHERE order_at IS NOT NULL');
    await db.execute('CREATE INDEX order_party_recent ON catalogue_items (owner, slot, related_customer, order_at DESC, id DESC) WHERE order_at IS NOT NULL');
  }

  Future<({List<CatalogueRow> rows, int count, Map<String, int> counts, int savedAt, int expiresAt})?> orderPage(
      String owner, {required int limit, required int offset, String search = '',
      List<String> statuses = const [], String? from, String? to, int? agent, int? customer, int? dataset,
      bool dispatchedArchive = false, bool Function()? current}) async {
    final trace = Perf.enabled ? (Stopwatch()..start()) : null;
    final db = await _db();
    final opened = trace?.elapsedMicroseconds ?? 0;
    var entered = opened;
    var stateRead = opened;
    var authorized = opened;
    var queried = opened;
    var decoded = opened;
    final result = await db.transaction((tx) async {
      if (current?.call() == false) return null;
      entered = trace?.elapsedMicroseconds ?? 0;
      final saved = await state(owner, tx);
      stateRead = trace?.elapsedMicroseconds ?? 0;
      final expiresAt = await _readDeadline(saved);
      authorized = trace?.elapsedMicroseconds ?? 0;
      if (saved == null || expiresAt == null || current?.call() == false) return null;
      final options = jsonDecode(saved['options'] as String) as Map;
      if (options['profile'] != 'native-history-v1') return null;
      if (dataset != null && !(options['generations'] as List? ?? const [])
          .any((row) => row['dataset_id'] == dataset)) return null;
      final needle = search.trim().toLowerCase();
      const base = 'owner = ? AND slot = ? AND order_at IS NOT NULL';
      final baseArgs = <Object?>[owner, saved['slot']];
      final onlyDataset = dataset == null ? '' : ' AND order_dataset = ?';
      final visible = dataset == null && !RegExp(r'^\d+$').hasMatch(needle) ? ' AND order_partial = 0' : '';
      const dispatchDate = "json_extract(payload, '\$.dispatched_at')";
      final archiveCutoff = dispatchedArchive ? " AND julianday($dispatchDate) <= julianday('now', '-30 days')" : '';
      final args = <Object?>[
        ...baseArgs, if (dataset != null) dataset, ...statuses,
        if (from != null) from, if (to != null) to, if (agent != null) agent,
        if (customer != null) customer, if (needle.isNotEmpty) ...[needle, needle],
      ];
      final where = '$base$onlyDataset$visible$archiveCutoff'
          '${statuses.isEmpty ? '' : ' AND category IN (${statuses.map((_) => '?').join(',')})'}'
          '${from == null ? '' : ' AND order_day >= ?'}${to == null ? '' : ' AND order_day <= ?'}'
          '${agent == null ? '' : ' AND order_agent = ?'}${customer == null ? '' : ' AND related_customer = ?'}'
          '${needle.isEmpty ? '' : ' AND (instr(name, ?) > 0 OR instr(CAST(id AS TEXT), ?) > 0)'}';
      final rows = await tx.rawQuery(
          "SELECT json_remove(payload, '\$.items', '\$.history') AS card FROM catalogue_items "
          'WHERE $where ORDER BY ${dispatchedArchive ? dispatchDate : 'order_at'} DESC, id DESC LIMIT ? OFFSET ?',
          [...args, limit, offset]);
      final count = Sqflite.firstIntValue(await tx.rawQuery('SELECT COUNT(*) FROM catalogue_items WHERE $where', args))!;
      final groups = dataset == null ? await tx.rawQuery('SELECT category, COUNT(*) AS count FROM catalogue_items '
          'WHERE $base AND order_partial = 0 GROUP BY category', baseArgs) : const <Map<String, Object?>>[];
      queried = trace?.elapsedMicroseconds ?? 0;
      final payloads = rows.map((row) => jsonDecode(row['card'] as String) as CatalogueRow).toList();
      decoded = trace?.elapsedMicroseconds ?? 0;
      return (rows: payloads, count: count,
        counts: {for (final row in groups) row['category'] as String: row['count'] as int},
        savedAt: saved['saved_at'] as int, expiresAt: expiresAt);
    });
    if (trace != null && result != null) {
      Perf.log('retained:db', 'orders open=${opened}us queue=${entered-opened}us '
          'state=${stateRead-entered}us entitlement=${authorized-stateRead}us '
          'query=${queried-authorized}us decode=${decoded-queried}us '
          'close=${trace.elapsedMicroseconds-decoded}us');
    }
    return result;
  }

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
        if (count == null ||
            await _savedBillCount(tx, owner, active['slot'] as int, id) != count) return null;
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
        '_retained_at': part == 'bills'
            ? row['_bills_saved_at'] ?? active['saved_at'] : active['saved_at'],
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
      final binding = jsonDecode(key) as List;
      if (binding.length != 2) continue;
      final source = binding[1] as String;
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

  Future<void> updateQueuedOrder(String key, int customer, CatalogueRow data) async {
    final db = await _db();
    await db.update('local_order_drafts', {'payload': jsonEncode(data)},
        where: 'owner = ? AND customer = ?', whereArgs: [key, customer]);
  }

  Future<bool> claimQueuedOrder(String key, int customer, CatalogueRow data) async {
    final db = await _db();
    return await db.update('local_order_drafts',
        {'payload': jsonEncode({...data, 'queue_state': 'synchronizing', 'sent': true})},
        where: 'owner = ? AND customer = ? AND payload = ?',
        whereArgs: [key, customer, jsonEncode(data)]) == 1;
  }

  Future<bool> removeEditableQueuedOrder(String key, int customer,
      {String? draftKey, CatalogueRow? draft}) async {
    final db = await _db();
    return db.transaction((tx) async {
      final removed = await tx.delete('local_order_drafts',
          where: "owner = ? AND customer = ? AND ("
              "(json_extract(payload, '\$.queue_state') = 'queued' "
              "AND json_extract(payload, '\$.sent') IS NULL) OR "
              "(json_extract(payload, '\$.queue_state') = 'attention' "
              "AND json_extract(payload, '\$.can_revise') = 1))",
          whereArgs: [key, customer]);
      if (removed != 1) return false;
      if (draftKey != null && draft != null) {
        // A concurrent cart for this customer must remain untouched.
        await tx.insert('local_order_drafts',
            {'owner': draftKey, 'customer': customer, 'payload': jsonEncode(draft)});
      }
      return true;
    });
  }

  Future<void> saveLocalOrderDraft(
      String owner, int customer, CatalogueRow draft) async {
    final db = await _db();
    await db.insert('local_order_drafts',
        {'owner': owner, 'customer': customer, 'payload': jsonEncode(draft)},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> queueLocalOrderDraft(String draftKey, String queueKey,
      int customer, CatalogueRow original, CatalogueRow data,
      bool Function() current) async {
    final db = await _db();
    await db.transaction((tx) async {
      if (!current()) throw StateError('Order workspace changed.');
      final removed = await tx.delete('local_order_drafts',
          where: 'owner = ? AND customer = ? AND payload = ?',
          whereArgs: [draftKey, customer, jsonEncode(original)]);
      if (removed != 1) throw StateError('The draft changed. Reopen it before queuing.');
      await tx.insert('local_order_drafts',
          {'owner': queueKey, 'customer': customer, 'payload': jsonEncode(data)});
      if (!current()) throw StateError('Order workspace changed.');
    });
  }

  Future<List<({String key, int customer, CatalogueRow data})>>
      readQueuedOrders(String owner, String workspace) async {
    final prefix = jsonEncode([owner, workspace]);
    final start = '${prefix.substring(0, prefix.length - 1)},';
    final db = await _db();
    final rows = await db.query('local_order_drafts',
        where: 'owner >= ? AND owner < ?',
        whereArgs: [start, '$start\uffff'], orderBy: 'rowid');
    return [
      for (final row in rows)
        (key: row['owner'] as String, customer: row['customer'] as int,
          data: jsonDecode(row['payload'] as String) as CatalogueRow),
    ];
  }

  Future<void> removeLocalOrderDraft(String owner, int customer) async {
    final db = await _db();
    await db.delete('local_order_drafts',
        where: 'owner = ? AND customer = ?', whereArgs: [owner, customer]);
  }

  Future<({CatalogueRow row, int savedAt, int expiresAt})?> directoryRecord(
      String owner, int id, {DatabaseExecutor? transaction}) async {
    Future<({CatalogueRow row, int savedAt, int expiresAt})?> read(
        DatabaseExecutor tx) async {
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
    }

    if (transaction != null) return read(transaction);
    return (await _db()).transaction(read);
  }

  Future<void> forgetDirectoryRecord(String owner, int id) async {
    final db = await _db();
    await db.delete('catalogue_items',
        where: 'owner IN (?, ?) AND id = ?', whereArgs: [owner, _billStage(owner), id]);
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

  Future<CatalogueRow?> readOptions(String owner, bool Function() current) async {
    final saved = await state(owner);
    if (await _readDeadline(saved) == null || !current()) return null;
    return jsonDecode(saved!['options'] as String) as CatalogueRow;
  }

  Future<List<CatalogueRow>?> readDirectoryRows(String owner, bool Function() current) async {
    final db = await _db();
    return db.transaction((tx) async {
      final saved = await state(owner, tx);
      if (await _readDeadline(saved) == null || !current()) return null;
      final result = <CatalogueRow>[];
      var after = 0;
      while (current()) {
        final rows = await tx.query('catalogue_items', columns: ['id', 'payload'],
            where: 'owner = ? AND slot = ? AND id > ?',
            whereArgs: [owner, saved!['slot'], after], orderBy: 'id', limit: 100);
        if (rows.isEmpty) return await _readDeadline(saved) != null && current() ? result : null;
        result.addAll(rows.map((row) => jsonDecode(row['payload'] as String) as CatalogueRow));
        after = rows.last['id'] as int;
      }
      return null;
    });
  }

  Future<int?> _readDeadline(Map<String, Object?>? state) async {
    if (state == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final access = AppCache.sessionGet('access');
    final authority = OfflineEntitlement.authority(access);
    final grant = state['offline_grant'];
    if (!encrypted && grant == null) {
      return !AppConfig.rotatingSessions &&
              OfflineEntitlement.accessDeadline(access) > now &&
              isReadable(state, now)
          ? state['expires_at'] as int
          : null;
    }
    if (grant == null || authority == null) return null;
    final List stateOwner;
    final String origin;
    try {
      stateOwner = jsonDecode(state['owner'] as String) as List;
      if ((!encrypted && stateOwner.length != 5) ||
          (encrypted && !const {6, 7}.contains(stateOwner.length)) ||
          stateOwner.last is! String || (stateOwner.length == 7 && stateOwner[5] is! String)) return null;
      origin = Uri.parse(stateOwner.first as String).origin;
    } catch (_) {
      return null;
    }
    final trace = Perf.enabled ? (Stopwatch()..start()) : null;
    final stored = await OfflineEntitlement.readStoredGrant(grant, sealed: !encrypted);
    if (stored == null) return null;
    final materialRead = trace?.elapsedMicroseconds ?? 0;
    final sampledAt = DateTime.now().millisecondsSinceEpoch;
    final time = await OfflineEntitlement.sample();
    if (materialRead >= 8000) {
      Perf.log('retained:db',
          'entitlement encrypted=$encrypted secure=${materialRead}us '
          'clock=${trace!.elapsedMicroseconds - materialRead}us');
    }
    final currentAccess = AppCache.sessionGet('access');
    if (time == null ||
        authority != OfflineEntitlement.authority(currentAccess)) return null;
    final remaining = OfflineEntitlement.remaining(stored.grant, time,
        device: stored.device,
        session: authority.family, generation: authority.generation,
        origin: origin,
        scope: state['scope'] as String,
        cursor: state['cursor'] as String,
        projection: !encrypted ? 'catalogue' : stateOwner.length == 6 ? 'customers' : stateOwner[5] as String,
        workspace: encrypted ? stateOwner.last as String : 'catalogue:${stateOwner[1]}',
        legacyAccessRemaining: OfflineEntitlement.accessDeadline(currentAccess) - sampledAt);
    return remaining == null
        ? null
        : sampledAt + remaining;
  }

  Future<({List<CatalogueRow> rows, bool more, int? total, Map<String, Object?> state})?>
      read(String owner,
          {int limit = 80,
          bool includeTotal = false,
          int before = 1 << 62,
          int? id,
          String search = '',
          String qr = '',
          String category = ''}) async {
    final trace = Perf.enabled ? (Stopwatch()..start()) : null;
    final db = await _db();
    final opened = trace?.elapsedMicroseconds ?? 0;
    var entered = opened;
    var stateRead = opened;
    var authorized = opened;
    var counted = opened;
    var rowsRead = opened;
    var decoded = opened;
    final page = await db.transaction((tx) async {
      entered = trace?.elapsedMicroseconds ?? 0;
      final meta = await state(owner, tx);
      stateRead = trace?.elapsedMicroseconds ?? 0;
      final time = DateTime.now().millisecondsSinceEpoch;
      final expiresAt = await _readDeadline(meta);
      authorized = trace?.elapsedMicroseconds ?? 0;
      if (expiresAt == null) return null;
      final saved = {...meta!, 'expires_at': expiresAt};
      final cutoff = time +
          (saved['server_offset'] as int) -
          Duration(days: saved['archive_days'] as int).inMilliseconds;
      const active = 'owner = ? AND slot = ? AND (archived_at IS NULL OR archived_at > ?)';
      final scope = [owner, saved['slot'], cutoff];
      final total = includeTotal
          ? Sqflite.firstIntValue(await tx.rawQuery(
              'SELECT COUNT(*) FROM catalogue_items WHERE $active', scope))
          : null;
      counted = trace?.elapsedMicroseconds ?? 0;
      final rows = await tx.query('catalogue_items',
          columns: ['payload'],
          where:
              '$active AND id < ?'
              '${id == null ? '' : ' AND id = ?'}'
              '${search.isEmpty ? '' : ' AND instr(name, ?) > 0'}'
              '${category.isEmpty ? '' : ' AND category = ?'}'
              '${qr.isEmpty ? '' : ' AND id = (SELECT item FROM catalogue_qr WHERE owner = ? AND slot = ? AND qr = ?)'}',
          whereArgs: [
            ...scope,
            before,
            if (id != null) id,
            if (search.isNotEmpty) search.toLowerCase(),
            if (category.isNotEmpty) category,
            if (qr.isNotEmpty) ...[owner, saved['slot'], qr.toLowerCase()]
          ],
          orderBy: 'id DESC',
          limit: limit + 1);
      rowsRead = trace?.elapsedMicroseconds ?? 0;
      final payloads = rows
          .take(limit)
          .map((row) => jsonDecode(row['payload'] as String) as CatalogueRow)
          .toList();
      decoded = trace?.elapsedMicroseconds ?? 0;
      return (
        rows: payloads,
        more: rows.length > limit,
        total: total,
        state: saved
      );
    });
    final elapsed = trace?.elapsedMicroseconds ?? 0;
    if (page != null && elapsed >= 8000) {
      Perf.log('retained:db',
          'catalogue open=${opened}us queue=${entered - opened}us '
          'state=${stateRead - entered}us entitlement=${authorized - stateRead}us '
          'count=${counted - authorized}us query=${rowsRead - counted}us '
          'decode=${decoded - rowsRead}us close=${elapsed - decoded}us');
    }
    return page;
  }

  static String _stagingOwner(String owner) => '$owner#snapshot';

  Future<void> retainUnservableFinance(String owner, String cursor) async {
    final db = await _db();
    await db.update('catalogue_state', {
      'scope': '', 'expires_at': 0, 'offline_grant': null,
    }, where: 'owner = ? AND cursor = ?', whereArgs: [owner, cursor]);
  }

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
    final imageAccessChanged = await db.transaction((tx) async {
      if (!current()) throw StateError('Catalogue session changed.');
      final saved = await state(owner, tx);
      if (previous != null &&
          (saved?['cursor'] != previous || saved?['slot'] != slot)) {
        throw StateError('Catalogue checkpoint changed.');
      }
      final batch = tx.batch();
      var imagesChanged = !encrypted && previous == null;
      if (!encrypted && previous != null && (rows.isNotEmpty || removed.isNotEmpty)) {
        final ids = [...removed, for (final row in rows) row['id'] as int];
        final refs = await tx.query('catalogue_image_refs', columns: ['item', 'url'],
            where: 'owner = ? AND slot = ? AND item IN (${ids.map((_) => '?').join(',')})',
            whereArgs: [owner, slot, ...ids]);
        final existing = <int, Set<String>>{};
        for (final ref in refs) {
          existing.putIfAbsent(ref['item'] as int, () => {}).add(ref['url'] as String);
        }
        imagesChanged = removed.any(existing.containsKey) || rows.any((row) {
          final before = existing[row['id']] ?? const <String>{};
          final after = _imageUrls(row);
          return before.length != after.length || !before.containsAll(after);
        });
      }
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
        if (customerFinance) {
          batch.delete('catalogue_items', where: 'owner = ? AND slot = 0 AND id = ?',
              whereArgs: [_billStage(owner), id]);
        }
      }
      for (final row in rows) {
        final id = row['id'] as int;
        final billRevision = row['bill_revision'] as String?;
        final billCount = row['bill_count'] as int?;
        final reusable = customerFinance && billRevision != null && billCount != null
            ? await _savedBillSlot(tx, owner, id, billRevision, billCount) : null;
        final existing = reusable == null ? null : await _billRecord(tx, owner, reusable, id);
        final values = <String, Object?>{
              'owner': owner,
              'slot': slot,
              'id': id,
              'name':
                  ((row['search_key'] ?? row['name']) as String).toLowerCase(),
              'category': row['category'] as String? ?? '',
              if (encrypted && row['order_at'] != null) ...{
                'order_at': row['order_at'],
                'order_day': row['order_day'],
                'order_agent': row['agent_id'],
                'order_dataset': row['order_dataset'],
                'order_partial': row['partial_bundle'] == true ? 1 : 0,
                'category': row['status'],
                'related_customer': row['customer_id'],
                'name': '${row['name']}\n${row['agent_name']}'.toLowerCase(),
              },
              if (encrypted && row['voucher_date'] != null) ...{
                'voucher_date': row['voucher_date'],
                'party_ledger': row['party_ledger_id'],
                'related_customer': row['customer_id'],
              },
              'archived_at':
                  DateTime.tryParse(row['out_of_stock_since'] as String? ?? '')
                      ?.millisecondsSinceEpoch,
              'payload': jsonEncode(customerFinance
                  ? (<String, dynamic>{
                      ...row,
                      if (billCount != null)
                        '_bills_saved_at': existing?['_bills_saved_at'] ??
                            DateTime.now().millisecondsSinceEpoch,
                    }..remove('bills'))
                  : row),
        };
        if (reusable == slot) {
          batch.update('catalogue_items', values,
              where: 'owner = ? AND slot = ? AND id = ?', whereArgs: [owner, slot, id]);
        } else {
          batch.insert('catalogue_items', values, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        if (!encrypted) _indexImages(batch, owner, slot, row);
        if (customerFinance) {
          if (billRevision != null && billCount != null) {
            if (reusable == null) {
              await _publishStagedBills(tx, batch, owner, slot, id, billRevision, billCount);
            } else if (reusable != slot) {
              _copyBills(batch, owner, reusable, owner, slot, id);
            }
          } else {
            for (final (ordinal, bill) in (row['bills'] as List).indexed) {
              batch.insert('financial_bills', _billValues(owner, slot, id, ordinal,
                  (bill as Map).cast<String, dynamic>()));
            }
            if (billCount == 0) {
              batch.delete('catalogue_items', where: 'owner = ? AND slot = 0 AND id = ?',
                  whereArgs: [_billStage(owner), id]);
            }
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
              if (!encrypted)
                'image_revision': imagesChanged
                    ? DateTime.now().microsecondsSinceEpoch
                    : (saved?['image_revision'] as int?) ?? 0,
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
      return checkpoint != null && imagesChanged;
    });
    if (imageAccessChanged) imageAccessRevision.value++;
  }

  Future<void> clear([String? owner]) => _clear(owner, purgeDrafts: false);

  Future<void> clearSession() async {
    if (encrypted && !await protectedStoreExists()) return;
    await _clear(null, purgeDrafts: encrypted);
  }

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
        await tx.delete('catalogue_items', where: 'owner = ?', whereArgs: [_billStage(owner)]);
        await tx.delete('catalogue_state', where: 'owner = ?',
            whereArgs: [_stagingOwner(owner)]);
        await tx.delete('order_details',
            where: 'owner = ?', whereArgs: ['customer:$owner']);
      }
    });
    if (!encrypted) imageAccessRevision.value++;
  }
}
