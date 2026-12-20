import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/sync/ledger_mirror.dart';
import 'package:stock_flow_admin/core/sync/sync_client.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/data/repositories.dart';
import 'package:stock_flow_admin/features/items/item_sync_service.dart';
import 'package:stock_flow_admin/features/tally/tally_financial_panel.dart';
import 'package:stock_flow_admin/providers.dart';

import 'helpers.dart';

Future<void> _seedFinanceSession(WidgetTester tester) async {
  seedAdminSession();
  if (!LedgerMirror.enabled) return;
  FlutterSecureStorage.setMockInitialValues({});
  const sqlCipher = MethodChannel('com.davidmartos96.sqflite_sqlcipher');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(sqlCipher, (_) async {
    throw PlatformException(code: 'unavailable', message: 'Device storage is covered by Android acceptance.');
  });
  final expiry = DateTime.now().add(const Duration(minutes: 10));
  final claims = base64Url.encode(
      utf8.encode(jsonEncode({'exp': expiry.millisecondsSinceEpoch ~/ 1000})));
  await tester.runAsync(() => AppCache.saveSession({
    'access': 'fixture.$claims.signature',
    'refresh': 'fixture',
    'user': {...(AppCache.sessionGet('user') as Map), 'brand_id': 8},
  }));
  addTearDown(() {
    messenger.setMockMethodCallHandler(sqlCipher, null);
    ItemSyncService.instance.detach();
  });
}

void main() {
  testWidgets(
      'uses retained finance without a live workspace and clears it on resync',
      (tester) async {
    await resetTestInfra();
    await _seedFinanceSession(tester);
    useTallSurface(tester);
    const workspace = '8:dataset:10@1';
    await SyncStore.instance.setWorkspace(workspace);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    var liveReads = 0;
    ApiClient.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (request, handler) {
        if (request.path.startsWith('/api/tally/')) liveReads++;
        handler.next(request);
      },
    ));

    await pumpScreen(tester,
        const Scaffold(body: TallyFinancialPanel(customerId: 101)), container);
    await tester.pump();
    await SyncClient.instance.stop();
    ItemSyncService.instance.detach();
    expect(ApiClient.workspace, isNull);
    await tester.tap(find.text('Customer finances'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byTooltip('Refresh finances'), findsOneWidget);
    expect(liveReads, 0);

    ApiClient.commercialRefreshPending = true;
    await tester.pump();
    expect(find.byTooltip('Refresh finances'), findsNothing);
    expect(find.text('Financial data unavailable'), findsOneWidget);
    expect(liveReads, 0);
    ApiClient.setToken(null);
  }, skip: !LedgerMirror.enabled);

  testWidgets('an open financial record resumes in its original workspace only',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    ApiClient.setToken('fixture');
    const workspace = '8:dataset:10@1';
    await SyncStore.instance.setWorkspace(workspace);
    await tester.pumpWidget(
      const MaterialApp(
        home: TallyFinancialDetailScope(child: Text('Retained invoice')),
      ),
    );
    expect(ApiClient.workspace, isNull);
    expect(find.text('Retained invoice'), findsOneWidget);

    ApiClient.commercialRefreshPending = true;
    await tester.pump();
    expect(find.text('Retained invoice'), findsNothing);
    ApiClient.setWorkspace(workspace);
    ApiClient.commercialRefreshPending = false;
    await tester.pump();
    expect(find.text('Retained invoice'), findsOneWidget);

    ApiClient.setWorkspace('8:dataset:20@2');
    await tester.pump();
    expect(find.text('Retained invoice'), findsNothing);
    expect(find.text('Reopen this record in the current workspace.'),
        findsOneWidget);
    ApiClient.setWorkspace('8:dataset:10@3');
    await tester.pump();
    expect(find.text('Retained invoice'), findsNothing);
    ApiClient.setToken(null);
  });

  testSessionWidgets('shows an official bill with a snapshot identity', (tester) async {
    await resetTestInfra();
    await _seedFinanceSession(tester);
    useTallSurface(tester);
    const workspace = '8:dataset:10@1';
    ApiClient.setWorkspace(workspace);
    const path = '/api/tally/customers/101/outstanding/';
    const params = {'report': 'financial', 'page': 1, 'page_size': 15};
    const scope = {'workspace': workspace, 'mode': 'TALLY'};
    mockGet(path, query: {...params, 'part': 'overview'}, body: scope);
    mockGet(path, query: {...params, 'part': 'bills'}, body: {
      ...scope,
      'availability': 'VERIFIED',
      'results': [
        {
          'bill_guid': null,
          'snapshot_row_id': 'fixture-carried-bill',
          'bill_reference': 'FY-A-01',
          'bill_date': '2026-03-31',
          'status': 'PENDING',
          'currency': 'INR',
          'pending_amount': '75.00',
        }
      ],
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester,
        const Scaffold(body: TallyFinancialPanel(customerId: 101)), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Customer finances'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Bills'));
    await tester.pumpAndSettle();
    expect(find.text('FY-A-01 · PENDING · INR 75.00'), findsOneWidget);
    expect(find.text('Bill date 2026-03-31 · Due unavailable'), findsOneWidget);
    await SyncClient.instance.stop();
  });

  testWidgets('a voucher document response cannot cross a workspace change',
      (tester) async {
    await resetTestInfra();
    ApiClient.setToken('fixture');
    ApiClient.setWorkspace('8:dataset:10@1');
    ApiClient.init();
    RequestOptions? request;
    RequestInterceptorHandler? transport;
    ApiClient.dio.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      request = options;
      transport = handler;
    }));

    final document = repos.tally.ledgerVoucherDocument(1, 2,
        version: 3, kind: 'invoice');
    final rejected = expectLater(document, throwsA(isA<ApiException>()
        .having((error) => error.statusCode, 'statusCode', 409)));
    for (var frame = 0; frame < 6 && transport == null; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(request?.headers['X-StockFlow-Workspace'], '8:dataset:10@1');
    ApiClient.setWorkspace('8:dataset:20@2');
    transport!
        .resolve(Response(requestOptions: request!, data: {'total': '490.00'}));
    await tester.pump();
    await rejected;
  });

  test('background retention requires the exact returned voucher version', () async {
    await resetTestInfra();
    ApiClient.setToken('fixture');
    ApiClient.setWorkspace('8:dataset:10@1');
    ApiClient.init();
    var returnedVersion = 4;
    ApiClient.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (request, handler) {
        expect(request.queryParameters['exact'], '1');
        handler.resolve(Response(requestOptions: request,
            data: {'document_version': returnedVersion, 'total': '490.00'}));
      },
    ));
    Future<Map<String, dynamic>> backfill() => repos.tally.ledgerVoucherDocument(
      1, 2, version: 3, kind: 'capture', retain: false, allowOffline: false,
      requireExactVersion: true,
    );
    await expectLater(backfill(), throwsStateError);
    returnedVersion = 3;
    expect((await backfill())['document_version'], 3);
  });

  testSessionWidgets('archive displays original generation and clears on restoration',
      (tester) async {
    await resetTestInfra();
    await _seedFinanceSession(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    useTallSurface(tester);
    const workspace = '8:closed@2';
    ApiClient.setWorkspace(workspace);
    const path = '/api/tally/outstanding/summary/';
    mockGet(path, query: {
      'report': 'financial',
      'part': 'overview',
      'page': 1,
      'page_size': 15
    }, body: {
      'workspace': workspace,
      'availability': 'UNAVAILABLE'
    });
    const archivedFilters = {
      'report': 'archive',
      'company': '8',
      'page': 1,
      'page_size': 15
    };
    mockGet(path, query: {
      ...archivedFilters,
      'part': 'generations'
    }, body: {
      'workspace': workspace,
      'historical': true,
      'results': [
        {
          'name': 'Archived company A',
          'dataset_id': 20,
          'connection_id': 41,
          'company_guid': '00000000-0000-4000-8000-000000000010',
          'retired_at': '2026-11-29T10:00:00Z'
        },
      ],
    });
    mockGet(path, query: {
      ...archivedFilters,
      'part': 'captures',
      'dataset': 20,
      'connection': 41,
      'component': 'OUTSTANDING'
    }, body: {
      'workspace': workspace,
      'historical': true,
      'results': [
        {
          'capture_id': '00000000-0000-4000-8000-000000000020',
          'source_as_of': '2026-11-28T08:00:00Z',
          'published_at': '2026-11-28T08:01:00Z',
          'freshness': 'STALE'
        },
      ]
    });
    mockGet(path, query: {
      ...archivedFilters,
      'part': 'balances',
      'dataset': 20,
      'connection': 41,
      'component': 'OUTSTANDING',
      'capture': '00000000-0000-4000-8000-000000000020'
    }, body: {
      'workspace': workspace,
      'historical': true,
      'results': [
        {
          'customer_id': 37,
          'ledger_id': 46,
          'currency': 'INR',
          'receivable': '75000.00',
          'credit': '0.00'
        },
      ]
    });
    await pumpScreen(
        tester,
        const Scaffold(
            body: SingleChildScrollView(child: TallyFinancialPanel())),
        container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Customer financial reporting'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Archive'));
    await tester.pumpAndSettle();
    expect(find.text('Historical records · Read only'), findsOneWidget);
    await tester.tap(find.text('Archived company A'));
    await tester.pumpAndSettle();
    expect(find.text('Archived company A'), findsOneWidget);
    await tester.tap(find.text('2026-11-28T08:00:00Z'));
    await tester.pumpAndSettle();
    expect(find.textContaining('INR 75000.00 receivable'), findsOneWidget);
    SyncSignals.instance.financial.value++;
    await tester.pumpAndSettle();
    expect(find.textContaining('INR 75000.00 receivable'), findsOneWidget);
    expect(find.text('Choose capture'), findsOneWidget);
    ApiClient.setWorkspace('8:dataset:20@5');
    await tester.pumpAndSettle();
    final cleared =
        find.textContaining('INR 75000.00 receivable').evaluate().isEmpty;
    expect(cleared, isTrue);
    expect(find.text('Historical evidence unavailable'), findsOneWidget);
    debugPrint('PHASE9D_FLUTTER ${jsonEncode({
          'historical_label': true,
          'original_connection': 41,
          'archived_amount_cleared_on_restore': cleared,
          'restored_workspace': ApiClient.workspace
        })}');
    ApiClient.setToken(null);
    await SyncClient.instance.stop();
  });

  testSessionWidgets('clears finance during scope changes and ignores late responses',
      (tester) async {
    await resetTestInfra();
    await _seedFinanceSession(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    useTallSurface(tester);
    ApiClient.setWorkspace('8:dataset:10@1');
    ApiClient.init();
    final requests = <(RequestOptions, RequestInterceptorHandler)>[];
    ApiClient.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.queryParameters['report'] == 'financial') {
          requests.add((options, handler));
        } else {
          handler.resolve(
              Response(requestOptions: options, data: <String, dynamic>{}));
        }
      },
    ));
    void reply(int index, String workspace, String amount,
        {String mode = 'TALLY'}) {
      final (options, handler) = requests[index];
      handler.resolve(Response(requestOptions: options, data: {
        'workspace': workspace,
        'mode': mode,
        'currencies': [
          {'currency': 'INR', 'receivable': amount}
        ],
      }));
    }

    Future<void> waitForRequests(int count) async {
      for (var frame = 0; frame < 6 && requests.length < count; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(requests.length, count);
    }

    await pumpScreen(tester,
        const Scaffold(body: TallyFinancialPanel(customerId: 100)), container);
    await tester.pumpAndSettle();
    expect(container.read(sessionProvider), isNotNull);
    expect(container.read(connectivityProvider).valueOrNull, isTrue);
    expect(ApiClient.workspace, '8:dataset:10@1');
    expect(ApiClient.hasToken, isTrue);
    expect(ApiClient.commercialRefreshPending, isFalse);
    await tester.tap(find.text('Customer finances'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('Refresh finances'), findsOneWidget);
    await waitForRequests(1);
    ApiClient.commercialRefreshPending = true;
    await tester.pump();
    expect(find.text('Financial data unavailable'), findsOneWidget);
    ApiClient.setWorkspace('8:dataset:20@2');
    ApiClient.commercialRefreshPending = false;
    await waitForRequests(2);
    expect(requests[1].$1.headers['X-StockFlow-Workspace'], '8:dataset:20@2');
    reply(1, '8:dataset:20@2', '0.00');
    await tester.pumpAndSettle();
    expect(find.text('Official receivable · INR 0.00'), findsOneWidget);
    reply(0, '8:dataset:10@1', '91.00');
    await tester.pumpAndSettle();
    expect(find.text('Official receivable · INR 91.00'), findsNothing);
    ApiClient.setWorkspace('8:dataset:30@3');
    await waitForRequests(3);
    reply(2, '8:dataset:30@3', '91.00', mode: 'STANDALONE');
    await tester.pumpAndSettle();
    expect(find.text('Financial data unavailable'), findsOneWidget);
    expect(find.text('Official receivable · INR 0.00'), findsNothing);
    final evidence = {
      'new_workspace': requests[1].$1.headers['X-StockFlow-Workspace'],
      'old_balance_visible':
          find.text('Official receivable · INR 91.00').evaluate().isNotEmpty,
      'retained_balance_visible_in_standalone':
          find.text('Official receivable · INR 0.00').evaluate().isNotEmpty,
      'standalone_availability':
          find.text('Financial data unavailable').evaluate().isNotEmpty,
    };
    debugPrint('PHASE9C_FLUTTER ${jsonEncode(evidence)}');
    ApiClient.setToken(null);
    await SyncClient.instance.stop();
  });
}
