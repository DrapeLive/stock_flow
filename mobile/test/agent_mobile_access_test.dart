import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/router/app_router.dart';
import 'package:stock_flow_admin/data/repositories.dart';
import 'package:stock_flow_admin/features/tally/customer_ledger_screen.dart';
import 'package:stock_flow_admin/features/users/customer_detail_screen.dart';
import 'package:stock_flow_admin/models/models.dart';

import 'helpers.dart';

void main() {
  setUp(resetTestInfra);

  test('login accepts the agent role without granting administrator access',
      () async {
    mockPost('/api/auth/login/', body: {
      'user_id': 8,
      'role': 'AGENT',
      'brand_id': 4,
      'access': 'agent-access',
      'refresh': 'agent-refresh',
    });
    final session = await repos.auth.login('agent', 'fixture-password');
    expect(session.user.id, 8);
    expect(session.user.role, 'AGENT');
    expect(session.user.brandId, 4);
    expect(session.user.isSuperuser, isFalse);
  });

  testSessionWidgets(
      'agent navigation shares order and customer screens and guards admin routes',
      (tester) async {
    AppCache.seedSessionForTest({
      'access': 'agent-access',
      'refresh': 'agent-refresh',
      'user': const AuthUser(id: 8, role: 'AGENT', brandId: 4).toJson(),
    });
    ApiClient.setToken('agent-access');
    final container = makeTestContainer();
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    addTearDown(router.dispose);
    mockGet('/api/dashboard/agent-analytics/',
        query: {'from': Matchers.any, 'to': Matchers.any},
        body: analyticsJson());
    mockGet('/api/customers/',
        query: const {'page': 1, 'page_size': 50},
        body: {
          'count': 1,
          'results': [
            {
              ...customerJson(),
              'id': 2,
              'tally_ledger': 3,
              'tally_group': {'id': 1, 'path': 'Customers'},
            },
          ],
        });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('CUSTOMERS'), findsOneWidget);
    expect(find.text('ORDERS'), findsOneWidget);
    expect(find.text('ITEMS'), findsOneWidget);
    expect(find.text('STATS'), findsOneWidget);
    await tester.tap(find.text('CUSTOMERS'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/admin/users');
    expect(find.text('Agents'), findsNothing);
    expect(find.text('Add Customer'), findsNothing);
    await tester.tap(find.text('XL Fashions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(CustomerLedgerScreen), findsOneWidget);
    expect(find.byType(CustomerDetailScreen), findsNothing);
    await tester.pumpAndSettle();
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('ITEMS'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/admin/items');
    expect(find.textContaining('Stock In'), findsOneWidget);
    expect(find.textContaining('Stock Out'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^Ordered(?: |$)')), findsNothing);
    await tester.tap(find.text('STATS'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/admin/analytics');
    await tester.scrollUntilVisible(find.text('TOTAL ORDER VALUE'), 150);
    expect(find.text('₹15,000', findRichText: true), findsOneWidget);
    await tester.scrollUntilVisible(find.text('TOP CUSTOMERS'), 200);
    expect(find.text('XL Fashions'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('TOP ITEMS'), 200);
    expect(find.text('TOP AGENTS'), findsNothing);
    for (final path in [
      '/admin/users/agents/1',
      '/admin/items/edit/3',
      '/admin/profile?tab=settings',
      '/admin/profile/tally/accounting',
      '/admin/tally/ledger?ledger=3',
      '/admin/tally/voucher/2?ledger=3&version=1',
      '/admin/invoice/7',
      '/admin/analytics/items',
    ]) {
      router.go(path);
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/admin',
          reason: path);
    }
    router.push('/admin/tally/ledger?ledger=3&customer=2');
    await tester.pumpAndSettle();
    final ledger =
        tester.widget<CustomerLedgerScreen>(find.byType(CustomerLedgerScreen));
    expect(ledger.ledgerId, 3);
    expect(ledger.customerId, 2);
  });
}
