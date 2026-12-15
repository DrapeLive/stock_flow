import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/sync/sync_client.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';

import 'helpers.dart';

// Run this transport regression with the same explicit flag as the pilot:
// flutter test --dart-define=REALTIME_SYNC=true test/sync_http_fallback_test.dart
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const connectivityChannel =
      MethodChannel('dev.fluttercommunity.plus/connectivity_status');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final client = SyncClient.instance;
  final store = SyncStore.instance;

  setUp(() async {
    await client.stop();
    await resetTestInfra();
    messenger.setMockMethodCallHandler(connectivityChannel, (_) async => null);
    ApiClient.setToken('fixture-access');
    await store.setWorkspace('7:dataset:11@2');
    await store.setCursor(40);
  });

  tearDown(() async {
    await client.stop();
    messenger.setMockMethodCallHandler(connectivityChannel, null);
  });

  DioException unavailable(RequestOptions options) => DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: options,
          statusCode: 503,
          data: const {'detail': 'Realtime is disabled.'},
        ),
      );

  testWidgets(
      'ticket 503 keeps HTTP catch-up alive with bounded socket retries',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() async {
      var ticketRequests = 0;
      var stateRequests = 0;
      final cursors = <int>[];
      final readRevision = SyncSignals.instance.viewedOrders.value;
      ApiClient.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/api/sync/ws-ticket/') {
            ticketRequests++;
            handler.reject(unavailable(options));
          } else if (options.path == '/api/sync/state/') {
            stateRequests++;
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: const {'company_id': 7, 'workspace': 'dataset:11@2'},
            ));
          } else if (options.path == '/api/sync/changes/') {
            final cursor = options.queryParameters['cursor'] as int;
            cursors.add(cursor);
            final next = cursor + 1;
            expect(options.queryParameters['workspace'], 'dataset:11@2');
            expect(options.headers['X-StockFlow-Workspace'], '7:dataset:11@2');
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'next_cursor': next,
                'has_more': false,
                'changes': [
                  {
                    'event_id': 'read-$next',
                    'sequence': next,
                    'entity': 'order_read',
                    'entity_id': 9,
                    'action': 'updated',
                  }
                ],
              },
            ));
          } else {
            handler.next(options);
          }
        },
      ));

      final starting = client.start();
      await starting;
      expect(client.isRunning, isTrue);
      expect(stateRequests, 1);
      expect(store.cursor, 41);
      expect(cursors, [40]);
      expect(SyncSignals.instance.viewedOrders.value, readRevision + 1);

      await Future<void>.delayed(const Duration(seconds: 5));
      expect(ticketRequests, 1);
      await Future<void>.delayed(const Duration(seconds: 26));
      expect(ticketRequests, 2);
      expect(store.cursor, greaterThan(41));
      expect(cursors.skip(1), everyElement(greaterThanOrEqualTo(41)));
      expect(SyncSignals.instance.viewedOrders.value,
          greaterThan(readRevision + 1));

      await client.stop();
      final stoppedCursor = store.cursor;
      final stoppedTickets = ticketRequests;
      await Future<void>.delayed(Duration.zero);
      expect(client.isRunning, isFalse);
      expect(store.cursor, stoppedCursor);
      expect(ticketRequests, stoppedTickets);
    });
  }, skip: !SyncClient.enabled);

  testWidgets('a late ticket failure cannot restart a stopped session',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() async {
      final ticketRequested = Completer<void>();
      RequestOptions? ticketOptions;
      RequestInterceptorHandler? ticketHandler;
      var fallbackRequests = 0;
      ApiClient.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/api/sync/ws-ticket/') {
            ticketOptions = options;
            ticketHandler = handler;
            ticketRequested.complete();
          } else {
            fallbackRequests++;
            handler.next(options);
          }
        },
      ));

      final starting = client.start();
      await ticketRequested.future;
      await client.stop();
      ticketHandler!.reject(unavailable(ticketOptions!));
      await starting;
      await Future<void>.delayed(Duration.zero);
      expect(client.isRunning, isFalse);
      expect(fallbackRequests, 0);
      expect(store.cursor, 40);
    });
  }, skip: !SyncClient.enabled);

  testWidgets(
      'a late fallback workspace response cannot restore a signed-out scope',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() async {
      final stateRequested = Completer<void>();
      RequestOptions? stateOptions;
      RequestInterceptorHandler? stateHandler;
      var changeRequests = 0;
      ApiClient.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/api/sync/ws-ticket/') {
            handler.reject(unavailable(options));
          } else if (options.path == '/api/sync/state/') {
            stateOptions = options;
            stateHandler = handler;
            stateRequested.complete();
          } else {
            changeRequests++;
            handler.next(options);
          }
        },
      ));

      final starting = client.start();
      await stateRequested.future;
      await client.stop();
      ApiClient.setToken(null);
      stateHandler!.resolve(Response(
        requestOptions: stateOptions!,
        statusCode: 200,
        data: const {'company_id': 7, 'workspace': 'dataset:11@2'},
      ));
      await starting;
      await Future<void>.delayed(Duration.zero);
      expect(client.isRunning, isFalse);
      expect(ApiClient.workspace, isNull);
      expect(changeRequests, 0);
      expect(store.cursor, 40);
    });
  }, skip: !SyncClient.enabled);
}
