import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/data/catalogue_database.dart';
import 'package:stock_flow_admin/data/repositories.dart';
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'encrypted customer directory catches up and serves an offline selection',
      (tester) async {
    const login = String.fromEnvironment('CATALOGUE_FIXTURE_LOGIN');
    const password = String.fromEnvironment('CATALOGUE_FIXTURE_PASSWORD');
    expect(AppConfig.baseUrl, 'http://127.0.0.1:19080');
    expect(CatalogueSync.directoryEnabled, isTrue);
    expect(login, matches(r'^catalogue-dev-[0-9]+@fixture\.invalid$'));
    await tester.runAsync(() async {
      await AppCache.init();
      ApiClient.init();
      final auth = (await ApiClient.dio.post<CatalogueRow>('/api/auth/login/',
              data: {'email': login, 'password': password}))
          .data!;
      expect(auth['brand_id'], 6);
      await AppCache.saveSession({
        'access': auth['access'],
        'refresh': auth['refresh'],
        'user': {
          'id': auth['user_id'],
          'brand_id': auth['brand_id'],
          'role': auth['role'],
          'business': auth['business']
        },
      });
      ApiClient.setToken(auth['access'] as String);
      final state =
          (await ApiClient.dio.get<CatalogueRow>('/api/sync/state/')).data!;
      final workspace = '${state['company_id']}:${state['workspace']}';
      await SyncStore.instance.setWorkspace(workspace);
      ApiClient.setWorkspace(workspace);
      const search = 'Device Directory Probe';
      final sync = CatalogueSync.directory;
      await sync.clear();
      await sync.refreshDirectory();
      final loaded =
          (await sync.readDirectory(limit: 20, offset: 0, search: search))!;
      expect(loaded.rows, hasLength(1));
      expect(loaded.rows.single['contact'], isNull);
      final id = loaded.rows.single['id'];
      const renamed = 'Device Directory Probe Renamed';
      await ApiClient.dio.patch<void>('/api/customers/$id/',
          data: {'name': renamed, 'state_code': '27'});
      final refresh = Stopwatch()..start();
      await sync.refreshDirectory();
      refresh.stop();

      final file =
          File('${await cipher.getDatabasesPath()}/stockflow-directory.db');
      final header = await file.openRead(0, 16).first;
      expect(
          String.fromCharCodes(header), isNot(startsWith('SQLite format 3')));
      const secure = FlutterSecureStorage(
          aOptions: AndroidOptions(encryptedSharedPreferences: true));
      final key = await secure.read(key: 'stockflow.customer-directory-key');
      expect(key, isNotNull);
      final reopened = await cipher.openDatabase(file.path,
          password: key, singleInstance: false, readOnly: true);
      try {
        final count = await reopened.rawQuery(
            "SELECT COUNT(*) AS n FROM catalogue_items WHERE name = ?",
            [renamed.toLowerCase()]);
        expect(count.single['n'], 1);
      } finally {
        await reopened.close();
      }

      final disconnected = InterceptorsWrapper(
          onRequest: (options, handler) => handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError)));
      ApiClient.dio.interceptors.insert(0, disconnected);
      try {
        final clock = Stopwatch()..start();
        final selected = await repos.customer
            .selection(page: 1, pageSize: 20, search: renamed);
        expect(selected.page.results.single.id, id);
        expect(selected.expiresAt, isNotNull);
        print(
            'DIRECTORY_DEVICE sqlite_bytes=${await file.length()} single_delta_ms=${refresh.elapsedMilliseconds} offline_query_ms=${clock.elapsedMilliseconds}');
        ApiClient.setWorkspace('6:dataset:99999@99999');
        expect(await sync.readDirectory(limit: 20, offset: 0, search: renamed),
            isNull);
        await sync.clear();
        ApiClient.setWorkspace(workspace);
        expect(await sync.readDirectory(limit: 20, offset: 0, search: renamed),
            isNull);
      } finally {
        ApiClient.dio.interceptors.remove(disconnected);
      }
    });
  });
}
