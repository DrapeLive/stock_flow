import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:stock_flow_admin/features/dashboard/dashboard_screen.dart';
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
    for (final status in ['PENDING', 'PACKED', 'DISPATCHED']) {
      mockGet('/api/orders/',
          query: {
            'page': 1,
            'page_size': 50,
            'status': [status],
          },
          body: pageFor(customerName));
    }
    mockGet('/api/orders/',
        query: const {'page': 1, 'page_size': 50}, body: pageFor(customerName));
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
      seedAdminSession();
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
}
