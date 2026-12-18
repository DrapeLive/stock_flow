import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/data/catalogue_database.dart';
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';

const _origin = 'http://127.0.0.1:18537';
const _workspace = '31:dataset:5@7';
const _customer = 20;
const _cursor = '890';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('signed projection survives access expiry and restart on device',
      (tester) async {
    await tester.runAsync(() async {
      expect(AppConfig.baseUrl, _origin);
      expect(AppConfig.rotatingSessions, isTrue);
      expect(CatalogueSync.directoryEnabled, isTrue);
      final support = await getApplicationSupportDirectory();
      final marker = File('${support.path}/native-grant-test-phase');
      final phase = await marker.exists() ? int.parse(await marker.readAsString()) : 0;
      final timer = Stopwatch()..start();
      final store = CatalogueDatabase.directory;
      final owner = jsonEncode([_origin, 31, 45, 'ADMIN', '', 'dataset:5@7']);
      await AppCache.init();
      ApiClient.init();
      if (phase == 0 || phase == 3) {
        final session = await ApiClient.dio.get<Map<String, dynamic>>('/fixture-session/');
        await AppCache.saveSession(session.data!);
        ApiClient.setToken(session.data!['access'] as String);
        ApiClient.setWorkspace(_workspace);
        await SyncStore.instance.setWorkspace(_workspace);
        if (phase == 3) expect((await store.state(owner))?['cursor'], _cursor);
        await CatalogueSync.directory.synchronize(owner, (_) {});
        if (phase == 0) {
          await store.saveLocalOrderDraft(jsonEncode([CatalogueSync.retainedOwner(), _workspace]),
            _customer, {'operation': 'fixture-operation-identity', 'items': <Map<String, Object>>[]});
        }
      } else {
        final access = AppCache.sessionGet('access') as String;
        ApiClient.setToken(access);
        expect(CatalogueSync.owner(), isNull, reason: 'the online access credential has expired');
        expect(SyncStore.instance.workspace, _workspace);
      }
      final read = Stopwatch()..start();
      final visible = await CatalogueSync.directory.retainedCustomer(_customer);
      final readMilliseconds = read.elapsedMicroseconds / 1000;
      expect(visible?.row['name'], phase == 2 ? null : 'Authorized fixture customer');
      expect((await store.state(owner))?['cursor'], _cursor);
      final draft = (await store.readLocalOrderDrafts(CatalogueSync.retainedOwner()!, _workspace)).single;
      expect(draft.data['operation'], 'fixture-operation-identity');
      if (phase == 1) {
        await SyncStore.instance.setWorkspace('31:dataset:8@8');
        expect(await CatalogueSync.directory.retainedCustomer(_customer), isNull);
        await SyncStore.instance.setWorkspace(_workspace);
      }
      await marker.writeAsString('${phase + 1}', flush: true);
      debugPrint('BATCH5_NATIVE_GRANT_PHASE ${jsonEncode({
        'phase': phase, 'ms': timer.elapsedMilliseconds, 'retained_read_ms': readMilliseconds,
        'cursor': _cursor, 'visible': visible != null,
      })}');
    });
  });
}
