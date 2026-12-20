import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/sync/sync_client.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';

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

  test('background projection pages share two slots and yield in request order',
      () async {
    final budget = ProjectionRequestBudget();
    final started = <int>[];
    final first = Completer<void>();
    final second = Completer<void>();
    final requests = [
      budget.run(() async {
        started.add(1);
        await first.future;
        throw StateError('simulated HTTP failure');
      }),
      budget.run(() async {
        started.add(2);
        await second.future;
      }),
      for (var i = 3; i <= 6; i++)
        budget.run(() async => started.add(i)),
    ];
    final failure = expectLater(requests.first, throwsStateError);
    expect(started, [1, 2]);
    first.complete();
    await failure;
    await Future.wait(requests.skip(2));
    expect(started, [1, 2, 3, 4, 5, 6]);
    second.complete();
    await requests[1];
  });

  testWidgets('verified ticket recovers changes before handshake and on disconnect',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() async {
      final opening = Completer<void>();
      final handshake = Completer<WebSocket>();
      var socketAttempts = 0;
      final transport = SyncClient.withSocket((_) {
        socketAttempts++;
        opening.complete();
        return handshake.future;
      });
      final socket = _TestSocket();
      final cursors = <int>[];
      final signal = SyncSignals.instance.viewedOrders;
      final initialRevision = signal.value;
      final financialRevision = SyncSignals.instance.financial.value;
      final configurationRevision = SyncSignals.instance.tallyConfiguration.value;
      final applied = [Completer<void>(), Completer<void>()];
      void observe() {
        final index = signal.value - initialRevision - 1;
        if (index >= 0 && index < applied.length) applied[index].complete();
      }
      signal.addListener(observe);
      ApiClient.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/api/sync/ws-ticket/') {
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: const {
                'company_id': 7,
                'workspace': 'dataset:11@2',
                'cursor': 41,
                'ticket': 'fixture-ticket',
              },
            ));
          } else if (options.path == '/api/sync/changes/') {
            final cursor = options.queryParameters['cursor'] as int;
            cursors.add(cursor);
            final next = cursor == 40 ? 41 : 45;
            expect(options.headers['X-StockFlow-Workspace'], '7:dataset:11@2');
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'next_cursor': next,
                'has_more': false,
                'changes': [
                  {
                    'event_id': 'read-${cursor + 1}',
                    'sequence': cursor + 1,
                    'entity': 'order_read',
                    'entity_id': 9,
                    'action': 'updated',
                  },
                  if (cursor == 41) ...[
                    {
                      'event_id': 'optional-invoice-43',
                      'sequence': 43,
                      'entity': 'invoice',
                      'entity_id': 23,
                      'action': 'updated',
                    },
                    {
                      'event_id': 'financial-publication-44',
                      'sequence': 44,
                      'entity': 'financial',
                      'entity_id': 17,
                      'action': 'updated',
                    },
                    {
                      'event_id': 'new-voucher-type-45',
                      'sequence': 45,
                      'entity': 'tally_voucher_type',
                      'entity_id': 12,
                      'action': 'updated',
                    },
                  ],
                ],
              },
            ));
          } else {
            handler.next(options);
          }
        },
      ));

      final starting = transport.start();
      try {
        await opening.future.timeout(const Duration(seconds: 1));
        await applied.first.future.timeout(const Duration(seconds: 1));
        expect(handshake.isCompleted, isFalse);
        expect(store.cursor, 41);
        expect(cursors, [40]);

        handshake.complete(socket);
        await starting;
        socket.emit('{"type":"sync.ready","company_id":7,'
            '"workspace":"dataset:11@2","cursor":41}');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(cursors, [40]);

        await socket.close();
        await applied.last.future.timeout(const Duration(seconds: 1));
        expect(store.cursor, 45);
        expect(cursors, [40, 41]);
        expect(socketAttempts, 1);
        expect(SyncSignals.instance.invoice.value?.entityId, 23);
        expect(SyncSignals.instance.financial.value, financialRevision + 1);
        expect(SyncSignals.instance.tallyConfiguration.value,
            configurationRevision + 1);
      } finally {
        signal.removeListener(observe);
        await transport.stop();
        if (!handshake.isCompleted) handshake.complete(socket);
        await starting;
        await socket.close();
      }
    });
  }, skip: !SyncClient.enabled);

  testWidgets('a single hint drains a long backlog across a transient page failure',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() async {
      final socket = _TestSocket();
      final transport = SyncClient.withSocket((_) async => socket);
      final cursors = <int>[];
      final finished = Completer<void>();
      final signal = SyncSignals.instance.viewedOrders;
      void observed() => finished.complete();
      signal.addListener(observed);
      ApiClient.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/api/sync/ws-ticket/') {
            handler.resolve(Response(requestOptions: options, statusCode: 200,
                data: const {'company_id': 7, 'workspace': 'dataset:11@2',
                  'cursor': 40, 'ticket': 'fixture-ticket'}));
          } else if (options.path == '/api/sync/changes/') {
            final cursor = options.queryParameters['cursor'] as int;
            cursors.add(cursor);
            if (cursors.length == 2) {
              handler.reject(unavailable(options));
              return;
            }
            handler.resolve(Response(requestOptions: options, statusCode: 200,
                data: {'next_cursor': cursor + 1, 'has_more': cursor < 92,
                  'changes': [
                    if (cursor == 92) {'event_id': 'last', 'sequence': 93,
                      'entity': 'order_read', 'entity_id': 9, 'action': 'updated'},
                  ]}));
          } else {
            handler.next(options);
          }
        },
      ));
      try {
        await transport.start();
        socket.emit('{"type":"sync.hint","cursor":93}');
        await finished.future.timeout(const Duration(seconds: 5));
        expect(cursors, [40, 41, for (var i = 41; i <= 92; i++) i]);
        expect(store.cursor, 93);
      } finally {
        signal.removeListener(observed);
        await transport.stop();
      }
    });
  }, skip: !SyncClient.enabled);

  testWidgets('network restoration verifies the ticket before replaying once',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() async {
      final firstSocket = _TestSocket();
      final secondSocket = _TestSocket();
      final disconnectRead = Completer<void>();
      final requestedTicket = Completer<void>();
      final reconnectRead = Completer<void>();
      var ticketRequests = 0;
      var socketAttempts = 0;
      final cursors = <int>[];
      void Function()? confirmTicket;
      final transport = SyncClient.withSocket(
          (_) async => socketAttempts++ == 0 ? firstSocket : secondSocket);
      ApiClient.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/api/sync/ws-ticket/') {
            void confirm(int cursor) => handler.resolve(Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'ticket': 'fixture-ticket',
                    'company_id': 7,
                    'workspace': 'dataset:11@2',
                    'cursor': cursor,
                  },
                ));
            if (++ticketRequests == 1) {
              confirm(40);
            } else {
              confirmTicket = () => confirm(41);
              requestedTicket.complete();
            }
          } else if (options.path == '/api/sync/changes/') {
            final cursor = options.queryParameters['cursor'] as int;
            cursors.add(cursor);
            final disconnected = ticketRequests == 1;
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {'next_cursor': disconnected ? 40 : 41, 'changes': []},
            ));
            final read = disconnected ? disconnectRead : reconnectRead;
            if (!read.isCompleted) read.complete();
          } else {
            handler.next(options);
          }
        },
      ));

      try {
        await transport.start();
        await firstSocket.close();
        await disconnectRead.future.timeout(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        transport.didChangeAppLifecycleState(AppLifecycleState.resumed);
        transport.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await requestedTicket.future.timeout(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(cursors, [40]);

        final verify = confirmTicket!;
        confirmTicket = null;
        verify();
        await reconnectRead.future.timeout(const Duration(seconds: 1));
        secondSocket.emit('{"type":"sync.ready","company_id":7,'
            '"workspace":"dataset:11@2","cursor":41}');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(cursors, [40, 40]);
        expect(ticketRequests, 2);
        expect(store.cursor, 41);
      } finally {
        await transport.stop();
        confirmTicket?.call();
        await secondSocket.close();
      }
    });
  }, skip: !SyncClient.enabled);

  testWidgets('a replacement session starts while the previous ticket is held',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() async {
      final firstRequested = Completer<void>();
      final nextRequested = Completer<void>();
      RequestOptions? oldOptions;
      RequestInterceptorHandler? oldResponse;
      RequestOptions? nextOptions;
      RequestInterceptorHandler? nextResponse;
      ApiClient.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path != '/api/sync/ws-ticket/') {
            handler.next(options);
            return;
          }
          if (options.headers['Authorization'] == 'Bearer fixture-access') {
            oldOptions = options;
            oldResponse = handler;
            firstRequested.complete();
          } else if (options.headers['Authorization'] ==
              'Bearer replacement-access') {
            nextOptions = options;
            nextResponse = handler;
            nextRequested.complete();
          }
        },
      ));
      final first = client.start();
      await firstRequested.future.timeout(const Duration(seconds: 1));
      await client.stop();
      ApiClient.setToken('replacement-access');
      final next = client.start();
      try {
        await nextRequested.future.timeout(const Duration(seconds: 1));
        oldResponse!.reject(unavailable(oldOptions!));
        await first;
        expect(client.isRunning, isTrue);
        expect(store.cursor, 40);
        await client.stop();
        nextResponse!.reject(unavailable(nextOptions!));
        await next;
      } finally {
        await client.stop();
      }
    });
  }, skip: !SyncClient.enabled);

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

class _TestSocket extends Stream<dynamic> implements WebSocket {
  final _messages = StreamController<dynamic>.broadcast();

  void emit(String value) => _messages.add(value);

  @override
  StreamSubscription<dynamic> listen(void Function(dynamic)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _messages.stream.listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Future<void> close([int? code, String? reason]) => _messages.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
