import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/core/sync/offline_entitlement.dart';
import 'package:stock_flow_admin/data/catalogue_database.dart';

const fixtureSession = 'encrypted-capacity-fixture';

Future<Map<String, Object?>> checkpoint(
    {String cursor = '1', int leaseMs = 900000}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  final time = (await OfflineEntitlement.sample())!;
  final device = (await OfflineEntitlement.device())!;
  return {
    'scope': 'device-capacity-fixture',
    'cursor': cursor,
    'saved_at': now,
    'expires_at': now + leaseMs,
    'archive_days': 365,
    'server_offset': 0,
    'options': '{}',
    'offline_grant': OfflineEntitlement.accept({
      'schema': 1,
      'origin': AppConfig.baseUrl,
      'scope': 'device-capacity-fixture',
      'workspace': 'dataset:1@1',
      'projection': 'customer-finance',
      'device': device,
      'session': fixtureSession,
      'issued_at': now,
      'expires_at': now + leaseMs,
      'proof': 'local-fixture',
    }, time,
        origin: AppConfig.baseUrl,
        scope: 'device-capacity-fixture',
        workspace: 'dataset:1@1',
        projection: 'customer-finance',
        device: device,
        session: fixtureSession),
  };
}

CatalogueRow ledger(int id) => {
      'id': id,
      'name': 'Capacity ledger ${id.toString().padLeft(5, '0')}',
      'category': id.isEven ? 'Supplier' : 'Customer',
      'external_id': 'SYNTHETIC-LEDGER-$id',
      'source_revision': id,
      'parent_group': id % 58,
      'is_bill_wise': true,
      'currency': 'INR',
    };

CatalogueRow voucher(int id, int parties, {int version = 1}) => {
      'id': id,
      'name': 'Capacity voucher ${id.toString().padLeft(6, '0')}',
      'voucher_date': '2026-12-${(id % 28 + 1).toString().padLeft(2, '0')}',
      'voucher_number': 'TEST-${id.toString().padLeft(6, '0')}',
      'version': version,
      'party_ledger_id': id % parties + 1,
      'customer_id': id % parties + 1,
      'currency': 'INR',
      'state': id % 3 == 0 ? 'OPTIONAL' : 'REGULAR',
      'ledger_postings': [
        if (id % 3 != 0)
          {'ledger_id': id % parties + 1, 'signed_amount': '-100.00'}
      ],
    };

CatalogueRow finance(int id) => {
      'id': id,
      'name': 'Capacity payable or receivable $id',
      'overview': {'currency': 'INR', 'closing_amount': '400.00'},
      'bill_count': 2,
      'bill_summary': {'coverage': 'COMPLETE'},
      'bills': [
        for (var bill = 1; bill <= 2; bill++)
          {
            'currency': 'INR',
            'pending_amount': id.isEven ? '-200.00' : '200.00',
            'due_date': '2027-01-03',
            'bill_reference': 'CAPACITY-$id-$bill',
          },
      ],
    };

Future<void> stage(CatalogueDatabase store, String owner, int count,
    CatalogueRow Function(int) row,
    {bool bills = false}) async {
  final slot = await store.beginSnapshot(owner);
  for (var offset = 0; offset < count; offset += 100) {
    final end = offset + 100 < count ? offset + 100 : count;
    await store.write(
        owner, slot, [for (var id = offset + 1; id <= end; id++) row(id)], [],
        current: () => true, customerFinance: bills);
  }
  expect(await store.directoryPage(owner, limit: 1, offset: 0), isNull);
  await store.write(owner, slot, [], [],
      current: () => true, checkpoint: await checkpoint());
}

Future<double> p95(Future<void> Function(int) read) async {
  final samples = <int>[];
  for (var sample = 0; sample < 30; sample++) {
    final watch = Stopwatch()..start();
    await read(sample);
    samples.add(watch.elapsedMicroseconds);
  }
  samples.sort();
  return samples[28] / 1000;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('stages large accounting summaries in encrypted Android storage',
      (tester) async {
    expect(Platform.isAndroid, isTrue);
    expect(AppConfig.baseUrl, 'http://127.0.0.1:19991');
    expect(const bool.fromEnvironment('STOCKFLOW_CAPACITY_FIXTURE'), isTrue);
    await tester.runAsync(() async {
      await AppCache.init();
      final claims = base64Url
          .encode(utf8.encode(jsonEncode({'session': fixtureSession})));
      await AppCache.saveSession({'access': 'fixture.$claims.signature'});
      final store = CatalogueDatabase.directory;
      final opening = Stopwatch()..start();
      final db = await CatalogueDatabase.openProtectedStore();
      opening.stop();
      final file =
          File('${await cipher.getDatabasesPath()}/stockflow-directory.db');
      expect(String.fromCharCodes(await file.openRead(0, 16).first),
          isNot(startsWith('SQLite format 3')));
      expect((await db.rawQuery('PRAGMA cipher_version')).single.values.single,
          isNotEmpty);
      expect((await db.rawQuery('PRAGMA temp_store')).single.values.single, 2);
      const secure = FlutterSecureStorage(
          aOptions: AndroidOptions(encryptedSharedPreferences: true));
      final key = await secure.read(key: 'stockflow.customer-directory-key');
      expect(key, isNotEmpty);

      // Use independent stores for each case. Removing only these owners keeps
      // the test repeatable even when its process was interrupted.
      for (final (ledgers, vouchers, bills) in [
        (2000, 10000, 4000),
        (10000, 100000, 20000)
      ]) {
        final base = 'synthetic-android-capacity-$ledgers';
        final masters = '$base:masters',
            activity = '$base:vouchers',
            payables = '$base:balances';
        for (final owner in [masters, activity, payables]) {
          await store.clear(owner);
        }
        final write = Stopwatch()..start();
        await stage(store, masters, ledgers, ledger);
        await stage(store, activity, vouchers, (id) => voucher(id, ledgers));
        await stage(store, payables, bills ~/ 2, finance, bills: true);
        write.stop();
        expect((await store.directoryPage(masters, limit: 1, offset: 0))?.count,
            ledgers);
        expect(
            (await store.directoryPage(activity,
                    limit: 1, offset: 0, vouchers: true))
                ?.count,
            vouchers);
        expect(
            (await db.rawQuery(
                    'SELECT COUNT(*) AS n FROM financial_bills WHERE owner = ?',
                    [payables]))
                .single['n'],
            bills);
        final search = await p95((i) async {
          final page = await store.directoryPage(masters,
              limit: 25,
              offset: 0,
              search:
                  'Capacity ledger ${(i + 123).toString().padLeft(5, '0')}');
          expect(page?.rows, hasLength(1));
        });
        final voucherPage = await p95((i) async {
          final page = await store.directoryPage(activity,
              limit: 25, offset: i * 25, vouchers: true);
          expect(page?.rows, hasLength(25));
        });
        final billPage = await p95((i) async {
          final report =
              await store.readCustomerFinance(payables, i + 1, 'bills', 1, 25);
          expect(report?['results'], hasLength(2));
        });
        final delta = Stopwatch()..start();
        final active = (await store.state(activity))!;
        await store.write(
            activity,
            active['slot'] as int,
            [
              for (var id = 1; id <= 100; id++) voucher(id, ledgers, version: 2)
            ],
            [],
            current: () => true,
            checkpoint: await checkpoint(cursor: '2'),
            previous: '1');
        delta.stop();
        final reopen = Stopwatch()..start();
        final reopened = await cipher.openDatabase(file.path,
            password: key, readOnly: true, singleInstance: false);
        expect(
            (await reopened.rawQuery(
                    'SELECT cursor FROM catalogue_state WHERE owner = ?',
                    [activity]))
                .single['cursor'],
            '2');
        reopen.stop();
        await reopened.close();
        print('FINANCIAL_CAPACITY ${jsonEncode({
              'ledgers': ledgers,
              'vouchers': vouchers,
              'bills': bills,
              'initial_ms': write.elapsedMilliseconds,
              'opening_ms': opening.elapsedMilliseconds,
              'reopen_ms': reopen.elapsedMilliseconds,
              'database_bytes': await file.length(),
              'process_peak_rss_bytes': ProcessInfo.maxRss,
              'search_p95_ms': search,
              'voucher_page_p95_ms': voucherPage,
              'bill_page_p95_ms': billPage,
              'delta_100_ms': delta.elapsedMilliseconds,
            })}');
        for (final owner in [masters, activity, payables]) {
          await store.clear(owner);
        }
        await db.execute('VACUUM');
      }

      const expiry = 'synthetic-android-capacity-expiry';
      const workspace = '1:dataset:1@1';
      final draftKey = jsonEncode([expiry, workspace]);
      await store.saveLocalOrderDraft(draftKey, 1, {
        'operation': 'expiry-fixture-operation',
        'pending': true,
        'items': [
          {'qr_code': 'fixture', 'quantity': 2}
        ],
      });
      await store.clear(expiry);
      final slot = await store.beginSnapshot(expiry);
      await store.write(expiry, slot, [finance(1)], [],
          current: () => true,
          checkpoint: await checkpoint(leaseMs: 2000),
          customerFinance: true);
      expect(await store.readCustomerFinance(expiry, 1, 'overview', 1, 25),
          isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      expect(await store.readCustomerFinance(expiry, 1, 'overview', 1, 25),
          isNull);
      expect(await store.directoryRecord(expiry, 1), isNull);
      expect((await store.state(expiry))?['cursor'], '1');
      expect(
          (await store.readLocalOrderDrafts(expiry, workspace))
              .single
              .data['operation'],
          'expiry-fixture-operation');
      await store.write(expiry, slot, [finance(2)], [],
          current: () => true,
          previous: '1',
          customerFinance: true,
          checkpoint: {
            ...await checkpoint(cursor: '2'),
            'offline_grant': null
          });
      expect((await store.state(expiry))?['cursor'], '2');
      expect(await store.directoryRecord(expiry, 1), isNull);
      await store.write(expiry, slot, [], [],
          current: () => true,
          previous: '2',
          checkpoint: await checkpoint(cursor: '2'));
      expect((await store.directoryRecord(expiry, 1))?.row['id'], 1);
      expect((await store.directoryRecord(expiry, 2))?.row['id'], 2);
      expect((await store.state(expiry))?['slot'], slot);
      expect(
          (await store.readLocalOrderDrafts(expiry, workspace))
              .single
              .data['pending'],
          true);
      await store.removeLocalOrderDraft(draftKey, 1);
      await store.clear(expiry);
      await AppCache.clearSession();
      print(
          'FINANCIAL_CAPACITY disconnected expiry denied both protected read paths');
    });
  }, timeout: const Timeout(Duration(minutes: 10)));
}
