import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/core/sync/sync_client.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/data/repositories.dart';
import 'package:stock_flow_admin/features/users/customer_detail_screen.dart';
import 'package:stock_flow_admin/providers.dart';

import 'package:stock_flow_admin/features/items/item_sync_service.dart';

import 'helpers.dart';

void main() {
  test('offline customer selections include profile fields and keep fresher details', () {
    final row = <String, dynamic>{
      'id': 7,
      'name': 'Fixture customer',
      'agent_id': 3,
      'tally_ledger_id': 9,
      'profile': {
        'address': 'Projected address',
        'contact': '0000000100',
        'gst_registration_type': 'CONSUMER',
      },
    };
    final projected = CustomerRepo.fromSelection(row);
    expect(projected.address, 'Projected address');
    expect(projected.gstRegistrationType, 'CONSUMER');
    expect(projected.agent, 3);
    expect(projected.tallyLedgerId, isNull);
    expect(CustomerRepo.fromSelection({...row, 'navigation_ledger_id': 9}).tallyLedgerId, 9);
    final newer = CustomerRepo.fromSelection({...row, 'address': 'Updated address'});
    expect(newer.address, 'Updated address');
  });

  testWidgets('customer publication updates mounted details and keeps the ID',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    useTallSurface(tester);
    final customer = <String, dynamic>{
      'id': 7,
      'name': 'Fixture customer',
      'contact': '0000000101',
    };
    mockGet('/api/customers/7/', body: customer);
    mockGet('/api/orders/',
        query: {'customer': 7, 'page': 1, 'page_size': 50},
        body: {'count': 0, 'results': []});
    var historyReads = 0;
    final refreshGate = Completer<void>();
    var customerReads = 0;
    ApiClient.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (request, handler) async {
        if (request.path == '/api/orders/') historyReads++;
        if (request.path == '/api/customers/7/' && ++customerReads == 2) {
          await refreshGate.future;
        }
        handler.next(request);
      },
    ));
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: CustomerDetailScreen(customerId: 7)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('0000000101'), findsOneWidget);

    customer['contact'] = '0000000102';
    await AppCache.invalidate('customer');
    SyncSignals.instance.customers.value++;
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(customerReads, 2);
    expect(find.text('0000000101'), findsOneWidget);
    refreshGate.complete();
    await tester.pumpAndSettle();

    expect(find.text('0000000102'), findsOneWidget);
    expect(find.text('ID: #7'), findsOneWidget);
    expect(historyReads, 1);
    ItemSyncService.instance.detach();
    await SyncClient.instance.stop();
  });

  testWidgets('disconnect discards a live customer with no retained authorization and reconnect reloads it',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    useTallSurface(tester);
    final connectivity = StreamController<bool>();
    final container = ProviderContainer(overrides: [
      connectivityProvider.overrideWith((_) => connectivity.stream),
    ]);
    addTearDown(container.dispose);
    addTearDown(connectivity.close);
    var reads = 0;
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (req, next) {
      if (req.path == '/api/customers/7/') reads++;
      next.next(req);
    }));
    mockGet('/api/customers/7/', body: {'id': 7, 'name': 'Live profile'});
    mockGet('/api/orders/', query: {'customer': 7, 'page': 1, 'page_size': 50},
        body: {'count': 0, 'results': []});
    await tester.pumpWidget(UncontrolledProviderScope(container: container,
      child: const MaterialApp(home: CustomerDetailScreen(customerId: 7, profileOnly: true)),
    ));
    connectivity.add(true);
    await tester.pumpAndSettle();
    expect(find.text('Live profile'), findsOneWidget);
    final connectedReads = reads;
    connectivity.add(false);
    await tester.pumpAndSettle();
    expect(find.text('Live profile'), findsNothing);
    expect(find.text('Reconnect to verify access to this customer profile.'), findsOneWidget);
    expect(reads, connectedReads);
    connectivity.add(true);
    await tester.pumpAndSettle();
    expect(find.text('Live profile'), findsOneWidget);
    expect(reads, connectedReads + 1);
    mockGet('/api/customers/8/', body: {'id': 8, 'name': 'Another customer'});
    mockGet('/api/orders/', query: {'customer': 8, 'page': 1, 'page_size': 50},
        body: {'count': 0, 'results': []});
    await tester.pumpWidget(UncontrolledProviderScope(container: container,
      child: const MaterialApp(home: CustomerDetailScreen(customerId: 8, profileOnly: true)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Live profile'), findsNothing);
    expect(find.text('Another customer'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    ItemSyncService.instance.detach();
    await SyncClient.instance.stop();
  },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
      skip: !AppConfig.localDirectory);
}
