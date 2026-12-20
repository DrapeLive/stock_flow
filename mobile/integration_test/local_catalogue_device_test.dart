import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/data/catalogue_database.dart';
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('physical SQLite catalogue stages, catches up and reads offline',
      (tester) async {
    const login = String.fromEnvironment('CATALOGUE_FIXTURE_LOGIN');
    const password = String.fromEnvironment('CATALOGUE_FIXTURE_PASSWORD');
    expect(AppConfig.baseUrl, 'http://127.0.0.1:19080');
    expect(AppConfig.localCatalogue, isTrue);
    expect(login, matches(r'^catalogue-dev-[0-9]+@fixture\.invalid$'));
    await tester.runAsync(() async {
      await AppCache.init();
      ApiClient.init();
      final store = CatalogueDatabase.instance;
      await CatalogueSync.instance.clear();
      final auth = (await ApiClient.dio.post<CatalogueRow>('/api/auth/login/',
              data: {'email': login, 'password': password}))
          .data!;
      await AppCache.saveSession({
        'access': auth['access'],
        'refresh': auth['refresh'],
        'user': {
          'id': auth['user_id'],
          'brand_id': auth['brand_id'],
          'role': auth['role'],
          'business': auth['business'],
        }
      });
      expect(AppCache.sessionBox.containsKey('access'), isFalse);
      ApiClient.setToken(auth['access'] as String);
      final owner = CatalogueSync.owner()!;
      final sw = Stopwatch()..start();
      final sync = CatalogueSync.instance;
      await sync.synchronize(owner, (_) {});
      final initialMs = sw.elapsedMilliseconds;
      sw.reset();
      final first = (await store.read(owner, includeTotal: true))!;
      final warmMs = sw.elapsedMilliseconds;
      expect(first.rows, hasLength(80));
      expect(first.more, isTrue);
      expect(first.total, greaterThan(first.rows.length));
      final row = first.rows.first;
      final id = row['id'];
      final qr = ((row['variants'] as List).first as Map)['qr_code'] as String;
      sw.reset();
      final matched = (await store.read(owner, qr: qr, includeTotal: true))!;
      expect(matched.rows.single['id'], id);
      expect(matched.total, first.total);
      final qrMs = sw.elapsedMilliseconds;
      final renamed =
          'Catalogue changed on device ${DateTime.now().millisecondsSinceEpoch}';
      await ApiClient.dio
          .patch<void>('/api/items/$id/', data: {'name': renamed});
      sw.reset();
      await sync.synchronize(owner, (_) {});
      final deltaMs = sw.elapsedMilliseconds;
      expect((await store.read(owner, search: renamed))!.rows.single['id'], id);
      final checkpoint = (await store.state(owner))!['cursor'];
      await sync.synchronize(owner, (_) {});
      expect((await store.state(owner))!['cursor'], checkpoint);

      final ready = (await store.state(owner))!;
      await expectLater(
          store.write(
              owner,
              ready['slot'] as int,
              [
                {...row, 'id': (id as int) + 100000, 'name': 'Duplicate QR'}
              ],
              [],
              current: () => true,
              previous: checkpoint as String,
              checkpoint: {...ready, 'cursor': '999999999'}),
          throwsA(isA<DatabaseException>()));
      expect((await store.state(owner))!['cursor'], checkpoint);
      expect((await store.read(owner, search: 'Duplicate QR'))!.rows, isEmpty);

      // Interrupt one pending snapshot before publication. The active generation stays visible.
      final pending = await store.beginSnapshot(owner);
      await store.write(
          owner,
          pending,
          [
            {...row, 'name': 'Unpublished catalogue'}
          ],
          [],
          current: () => true);
      expect((await store.read(owner, search: 'Unpublished catalogue'))!.rows,
          isEmpty);
      expect((await store.read(owner, search: renamed))!.rows.single['id'], id);

      final dbPath = '${await getDatabasesPath()}/stockflow-catalogue.db';
      final reopened = await openDatabase(dbPath, singleInstance: false);
      expect(
          await reopened
              .query('catalogue_state', where: 'owner = ?', whereArgs: [owner]),
          hasLength(1));
      await reopened.close();
      final bytes = await File(dbPath).length();
      final offline = InterceptorsWrapper(onRequest: (options, handler) {
        handler.reject(DioException(
            requestOptions: options, type: DioExceptionType.connectionError));
      });
      ApiClient.dio.interceptors.add(offline);
      await expectLater(
          sync.synchronize(owner, (_) {}), throwsA(isA<DioException>()));
      expect((await store.read(owner, search: renamed))!.rows.single['id'], id);
      ApiClient.dio.interceptors.remove(offline);
      expect(await store.read('different-user', search: renamed), isNull);
      debugPrint(
          'CATALOGUE_DEVICE initial_ms=$initialMs warm_80_ms=$warmMs qr_ms=$qrMs delta_ms=$deltaMs sqlite_bytes=$bytes');
      await sync.clear();
      expect(await store.read(owner), isNull);
      ApiClient.setToken(null);
      await AppCache.clearSession();
    });
  });
}
