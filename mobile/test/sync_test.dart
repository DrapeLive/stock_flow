import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/sync/sync_event.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/data/repositories.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
  });

  test('a form keeps its first workspace across reconnect and logout', () async {
    final headers = <Map<String, dynamic>>[];
    ApiClient.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        headers.add(Map.of(options.headers));
        handler.resolve(Response(requestOptions: options, statusCode: 200));
      },
    ));
    final offline = ApiClient.pinWorkspace(ApiClient.workspace);
    ApiClient.setWorkspace('2:dataset:7@1');
    final form = ApiClient.pinWorkspace(ApiClient.workspace);
    ApiClient.setWorkspace('2:dataset:7@2');
    await ApiClient.dio.post('/api/customers/', options: form);
    await ApiClient.dio.post('/api/customers/', options: offline);
    expect(headers[0]['X-StockFlow-Workspace'], '2:dataset:7@1');
    expect(headers[0]['X-StockFlow-Commercial-Protocol'], '2');
    expect(headers[1]['X-StockFlow-Workspace'], isNull);
    ApiClient.setToken(null);
    expect(ApiClient.workspace, isNull);
  });

  group('SyncEvent', () {
    test('parses a server event and numeric ids', () {
      final event = SyncEvent.tryParse({
        'event_id': 'e1',
        'sequence': 4,
        'entity': 'order',
        'entity_id': '9',
        'action': 'updated',
        'scope': 'agent:2',
      });

      expect(event, isNotNull);
      expect(event!.sequence, 4);
      expect(event.entityId, 9);
      expect(event.touchesItems, isFalse);
      expect(event.isRemoval, isFalse);
    });

    test('rejects events without identity or sequence', () {
      expect(SyncEvent.tryParse({'sequence': 1}), isNull);
      expect(SyncEvent.tryParse({'event_id': 'e', 'entity': 'item'}), isNull);
    });

    test('flags removals and inventory changes', () {
      final event = SyncEvent.tryParse({
        'event_id': 'e2',
        'sequence': 1,
        'entity': 'inventory',
        'entity_id': 3,
        'action': 'deleted',
      });

      expect(event!.touchesItems, isTrue);
      expect(event.isRemoval, isTrue);
    });
  });

  group('SyncStore', () {
    test('keeps the cursor monotonic and dedupes event ids', () async {
      final store = SyncStore.instance;

      await store.markSeen('a', sequence: 5);
      await store.markSeen('b', sequence: 3);

      expect(store.cursor, 5);
      expect(store.hasSeen('a'), isTrue);
      expect(store.hasSeen('b'), isTrue);
      expect(store.hasSeen('c'), isFalse);
    });

    test('mirrors rows into a paginated shape sorted by id', () async {
      final store = SyncStore.instance;
      await store.save('order', 1, {'id': 1, 'status': 'PENDING'});
      await store.save('order', 2, {'id': 2, 'status': 'PACKED'});

      final page = store.page('order')!;
      expect(page['count'], 2);
      expect((page['results'] as List).first['id'], 2);
      expect(store.read('order', 1)?['status'], 'PENDING');

      await store.remove('order', 1);
      expect(store.read('order', 1), isNull);
    });

    test('clearBusinessData wipes mirrors and cursor', () async {
      final store = SyncStore.instance;
      await store.markSeen('a', sequence: 9);
      await store.save('customer', 1, {'id': 1});

      await store.clearBusinessData();

      expect(store.read('customer', 1), isNull);
      expect(store.hasSeen('a'), isFalse);
      expect(store.cursor, 0);
    });

    test('customer list falls back to the mirror when offline', () async {
      await SyncStore.instance
          .save('customer', 3, {...customerJson(), 'id': 3});
      dioAdapter.onGet(
          '/api/customers/',
          (server) => server.throws(
                503,
                DioException(
                  requestOptions: RequestOptions(path: '/api/customers/'),
                  type: DioExceptionType.connectionError,
                ),
              ));

      final page = await repos.customer.list();

      expect(page.results.single.id, 3);
    });

    test('authoritative denial never returns mirrored customer data', () async {
      await SyncStore.instance
          .save('customer', 3, {...customerJson(), 'id': 3});
      mockGet('/api/customers/3/', status: 404);
      await expectLater(repos.customer.getOne(3), throwsA(isA<DioException>()));
    });

    test('interrupted workspace refresh hides partial commercial rows',
        () async {
      final store = SyncStore.instance;
      await store.beginRefresh();
      await store.save('order', 4, {'id': 4});
      expect(store.page('order'), isNull);
      expect(store.read('order', 4), isNull);
      await store.setWorkspace('7:dataset:8');
      expect(store.read('order', 4)?['id'], 4);
    });

    test('a restart hides unconfirmed commercial mirrors and keeps inventory',
        () async {
      await SyncStore.instance.save('customer', 4, {'id': 4});
      await AppCache.itemSyncBox.put('i:7', {'id': 7});
      AppCache.commercialWorkspaceConfirmed = false;
      expect(SyncStore.instance.read('customer', 4), isNull);
      expect(AppCache.itemSyncBox.get('i:7')['id'], 7);
      await SyncStore.instance.setWorkspace('7:legacy');
      expect(SyncStore.instance.read('customer', 4)?['id'], 4);
    });
  });
}
