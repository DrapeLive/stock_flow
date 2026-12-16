import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stock_flow_admin/features/dashboard/dashboard_screen.dart';

import 'helpers.dart';

void main() {
  late ProviderContainer container;

  setUp(() async {
    await resetTestInfra();
    container = makeTestContainer();
    addTearDown(container.dispose);
  });

  const appliedQuery = {
    'page': 1,
    'page_size': 50,
    'status': ['PENDING'],
    'agent': 2,
  };

  void mockDashboard({bool failApplied = false}) {
    mockGet('/api/agents/', body: [agentJson()]);
    mockGet('/api/customers/',
        query: const {'page': 1, 'page_size': 50},
        body: {
          'count': 1,
          'next': null,
          'previous': null,
          'results': [customerJson()],
        });
    mockGet('/api/orders/my-viewed-ids/', body: [1]);
    mockGet('/api/orders/order-ids/',
        body: [
          {'id': 1, 'status': 'PENDING'},
        ]);
    mockGet('/api/orders/',
        query: const {'page': 1, 'page_size': 50, 'status': ['PENDING']},
        body: paginatedOrderJson());
    mockGet('/api/orders/',
        query: appliedQuery,
        status: failApplied ? 500 : 200,
        body: failApplied
            ? const {'detail': 'Server error'}
            : paginatedOrderJson());
  }

  Future<void> openFilters(WidgetTester tester) async {
    await tester.tap(find.text('Show filters'));
    await tester.pumpAndSettle();
  }

  Future<void> selectAgent(WidgetTester tester) async {
    await tester.tap(find.text('All Agents'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('agent_alpha').last);
    await tester.pumpAndSettle();
  }

  testSessionWidgets('filter panel labels fields and Apply collapses on success',
      (tester) async {
    useTallSurface(tester);
    seedAdminSession();
    mockDashboard();

    await pumpScreen(tester, const DashboardScreen(), container);
    await tester.pumpAndSettle();
    await openFilters(tester);

    expect(find.text('From Date'), findsOneWidget);
    expect(find.text('To Date'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('From Date')).dy,
      tester.getTopLeft(find.text('To Date')).dy,
    );
    expect(find.text('Agent'), findsOneWidget);
    expect(find.text('Customer'), findsOneWidget);
    expect(find.text('to'), findsNothing);

    await selectAgent(tester);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(find.text('From Date'), findsNothing);
    expect(find.text('Show filters'), findsOneWidget);

    await openFilters(tester);
    expect(find.text('agent_alpha'), findsOneWidget);
  });

  testSessionWidgets('Hide filters collapses without clearing applied filters',
      (tester) async {
    useTallSurface(tester);
    seedAdminSession();
    mockDashboard();

    await pumpScreen(tester, const DashboardScreen(), container);
    await tester.pumpAndSettle();
    await openFilters(tester);
    await selectAgent(tester);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    await openFilters(tester);
    await tester.tap(find.text('Hide filters'));
    await tester.pumpAndSettle();
    expect(find.text('From Date'), findsNothing);

    await openFilters(tester);
    expect(find.text('agent_alpha'), findsOneWidget);
  });

  testSessionWidgets('failed Apply keeps panel open with selections', (tester) async {
    useTallSurface(tester);
    seedAdminSession();
    mockDashboard(failApplied: true);

    await pumpScreen(tester, const DashboardScreen(), container);
    await tester.pumpAndSettle();
    await openFilters(tester);
    await selectAgent(tester);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(find.text('From Date'), findsOneWidget);
    expect(find.text('agent_alpha'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testSessionWidgets('Clear resets applied filters and collapses', (tester) async {
    useTallSurface(tester);
    seedAdminSession();
    mockDashboard();

    await pumpScreen(tester, const DashboardScreen(), container);
    await tester.pumpAndSettle();
    await openFilters(tester);
    await selectAgent(tester);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    await openFilters(tester);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();

    expect(find.text('From Date'), findsNothing);
    await openFilters(tester);
    expect(find.text('All Agents'), findsOneWidget);
    expect(find.text('agent_alpha'), findsNothing);
  });

  testSessionWidgets('filter panel fits a narrow phone without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    seedAdminSession();
    mockDashboard();

    await pumpScreen(tester, const DashboardScreen(), container);
    await tester.pumpAndSettle();
    await openFilters(tester);

    expect(tester.takeException(), isNull);
  });
}
