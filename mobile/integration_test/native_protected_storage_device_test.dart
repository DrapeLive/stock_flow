import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/core/sync/ledger_mirror.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/data/catalogue_database.dart';

const _workspace = '18:dataset:7@2';
const _owner = 'isolated-s06-admin';
const _access = 'stockflow-migration-fixture-access';
const _notes = 'stockflow-encrypted-fixture-draft';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('isolated native storage upgrade across force-stop boundaries',
      (tester) async {
    await tester.runAsync(() async {
      expect(AppConfig.localCatalogue, isFalse);
      expect(AppConfig.baseUrl, 'http://127.0.0.1:19118');
      final fixtures = await getApplicationSupportDirectory();
      final control = File(fixtures.path + '/s06-protected-storage-phase');
      final phase =
          await control.exists() ? int.parse(await control.readAsString()) : 0;
      final time = Stopwatch()..start();
      final documents = await getApplicationDocumentsDirectory();
      final sql = CatalogueDatabase.directory;
      if (phase == 0) {
        Hive.init(documents.path);
        final credentials = await Hive.openBox(AppCache.sessionBoxName);
        await credentials.putAll({
          'access': _access,
          'refresh': 'stockflow-migration-fixture-refresh',
          'user': {'id': 77, 'brand_id': 18, 'role': 'ADMIN'},
        });
        final cache = await Hive.openBox(AppCache.cacheBoxName);
        await cache
            .put('logs::41', {'data': 'stockflow-legacy-order-activity'});
        final sync = await Hive.openBox(AppCache.syncBoxName);
        await sync.put('customer:41', {'name': 'stockflow-legacy-customer'});
        await sync.put('meta', {'cursor': 923, 'workspace': _workspace});
        await sql.saveLocalOrderDraft(jsonEncode([_owner, _workspace]), 41, {
          'operation': 'fixture-operation-identity',
          'notes': _notes,
        });
        await Hive.close();
      } else {
        await AppCache.init();
        if (phase < 3) {
          expect(AppCache.sessionGet('access'), _access);
          expect(AppCache.sessionBox.containsKey('refresh'), isFalse);
          expect(await AppCache.read('logs', '41'), isNull);
          expect(AppCache.syncBox.containsKey('customer:41'), isFalse);
          expect(SyncStore.instance.cursor, 923);
          expect(SyncStore.instance.workspace, _workspace);
          final draft =
              (await sql.readLocalOrderDrafts(_owner, _workspace)).single;
          expect(draft.data['notes'], _notes);
          expect(draft.data['operation'], 'fixture-operation-identity');
          expect(
              await sql.readLocalOrderDrafts('unrelated-account', _workspace),
              isEmpty);
          expect(await sql.readLocalOrderDrafts(_owner, '18:dataset:8@2'),
              isEmpty);
          expect(await File(documents.path + '/cache.hive').exists(), isFalse);
          final sessionFile = File(documents.path + '/session.hive');
          expect(latin1.decode(await sessionFile.readAsBytes()),
              isNot(contains(_access)));
          final queuedKey = jsonEncode([_owner, _workspace, 'fixture-operation-identity']);
          const queuedCustomer = 42;
          if (phase == 1) {
            final original = {'operation': 'fixture-operation-identity', 'notes': _notes};
            await sql.saveLocalOrderDraft(jsonEncode([_owner, _workspace]), queuedCustomer, original);
            await sql.queueLocalOrderDraft(
                jsonEncode([_owner, _workspace]), queuedKey, queuedCustomer, original,
                {...original, 'queue_state': 'queued'}, () => true);
            final queued = (await sql.readQueuedOrders(_owner, _workspace)).single;
            expect(await sql.claimQueuedOrder(queued.key, queued.customer, queued.data), isTrue);
            expect(await sql.claimQueuedOrder(queued.key, queued.customer, queued.data), isFalse);
          }
          if (phase == 2) {
            final queued = (await sql.readQueuedOrders(_owner, _workspace)).single;
            expect(queued.data['operation'], 'fixture-operation-identity');
            expect(queued.data['queue_state'], 'synchronizing');
            expect(await sql.readQueuedOrders(_owner, '18:dataset:7@3'), isEmpty);
            expect(await sql.readQueuedOrders('unrelated-account', _workspace), isEmpty);
            expect(await sql.removeEditableQueuedOrder(queued.key, queued.customer), isFalse);
            await AppCache.clearSession();
            await sql.clearSession();
            await LedgerMirror.instance.clear();
            await AppCache.clearSync();
          }
        } else {
          expect(phase, 3);
          expect(AppCache.sessionGet('access'), isNull);
          expect(await sql.readLocalOrderDrafts(_owner, _workspace), isEmpty);
          expect(await sql.readQueuedOrders(_owner, _workspace), isEmpty);
          expect(SyncStore.instance.cursor, 0);
        }
      }
      await control.writeAsString((phase + 1).toString(), flush: true);
      // Report durations without including any synthetic credentials or payload.
      debugPrint('S06_DEVICE_PHASE ' +
          jsonEncode({
            'phase': phase,
            'work_ms': time.elapsedMilliseconds,
          }));
    });
  });
}
