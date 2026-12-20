import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/features/dashboard/dashboard_screen.dart';
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';
import 'package:stock_flow_admin/providers.dart';
import 'package:stock_flow_admin/shared/widgets.dart';

import 'helpers.dart';

void main() {
  late ProviderContainer container;

  setUp(() async {
    await resetTestInfra();
    container = makeTestContainer();
    addTearDown(container.dispose);
  });

  Map<String, dynamic> orderFor(String customerName) => {
        ...orderJson(),
        'customer_details': {
          ...customerJson(),
          'name': customerName,
        },
      };

  Map<String, dynamic> pageFor(String customerName) => {
        ...paginatedOrderJson(),
        'results': [orderFor(customerName)],
      };

  void seedOrderCardSession() {
    seedAdminSession();
    final expires = DateTime.now().add(const Duration(hours: 1));
    final claims = base64Url.encode(utf8.encode(jsonEncode({
      'exp': expires.millisecondsSinceEpoch ~/ 1000,
    })));
    AppCache.seedSessionForTest({
      'access': 'test.$claims.signature',
      'refresh': AppCache.sessionGet('refresh'),
      'user': AppCache.sessionGet('user'),
    });
  }

  void mockDashboard(String customerName) {
    mockGet('/api/agents/', body: [agentJson()]);
    mockGet('/api/customers/', query: const {
      'page': 1,
      'page_size': 50
    }, body: {
      'count': 1,
      'next': null,
      'previous': null,
      'results': [
        {...customerJson(), 'name': customerName},
      ],
    });
    mockGet('/api/orders/my-viewed-ids/', body: [1]);
    mockGet('/api/orders/order-ids/', body: [
      {'id': 1, 'status': 'PENDING'},
    ]);
    mockGet('/api/orders/', query: const {'status': 'DRAFT', 'page_size': 200},
        body: {'count': 0, 'results': []});
    for (final status in [null, 'PENDING', 'PACKED', 'DISPATCHED']) {
      final query = {
        'page': 1,
        'page_size': 50,
        if (status != null) 'status': [status],
      };
      mockGet('/api/orders/', query: query, body: pageFor(customerName));
      if (!CatalogueSync.ordersEnabled) continue;
      mockGet('/api/orders/',
          query: {...query, 'history': '1'},
          body: pageFor(customerName));
    }
  }

  const names = {
    'short': 'XL Fashions',
    'medium': 'COLORLINE GARMENTS PRIVATE LIMITED',
    'very long': 'COLORLINE GARMENTS AND TEXTILES PRIVATE LIMITED DISTRIBUTORS',
  };

  for (final entry in names.entries) {
    testSessionWidgets('${entry.key} customer name opens the order without a popup',
        (tester) async {
      tester.view.physicalSize = const Size(360, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      seedOrderCardSession();
      mockDashboard(entry.value);

      final router = GoRouter(routes: [
        GoRoute(
          path: '/',
            builder: (_, state) => const DashboardScreen(),
        ),
        GoRoute(
          path: '/admin/order/status/:id',
          builder: (_, state) => Scaffold(
              body: Text('Order detail ${state.pathParameters['id']}')),
        ),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ));
      await tester.pumpAndSettle();

      final name = find.text(entry.value);
      expect(name, findsOneWidget);
      final text = tester.widget<Text>(name);
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(
        tester.getRect(name).right,
        lessThanOrEqualTo(tester.getRect(find.byType(StatusBadge)).left),
      );
      expect(tester.takeException(), isNull);

      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(find.text('Customer name'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Order detail 1'), findsOneWidget);
    });
  }

  testSessionWidgets('Orders refreshes once on a real reconnect', (tester) async {
    useTallSurface(tester);
    seedOrderCardSession();
    mockDashboard('Fixture buyer');
    final network = StreamController<bool>();
    final scoped = ProviderContainer(overrides: [
      connectivityProvider.overrideWith((ref) => network.stream),
    ]);
    addTearDown(() async {
      scoped.dispose();
      await network.close();
    });
    var draftReads = 0;
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (r.path == '/api/orders/admin-drafts/') draftReads++;
      h.next(r);
    }));
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, state) => const DashboardScreen()),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: scoped,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    final initial = draftReads;
    expect(initial, greaterThan(0));
    network.add(true);
    await tester.pumpAndSettle();
    expect(draftReads, initial);
    network.add(false);
    await tester.pumpAndSettle();
    network.add(true);
    await tester.pumpAndSettle();
    expect(draftReads, initial + 1);
    expect(find.text('Fixture buyer'), findsOneWidget);
  });
}
