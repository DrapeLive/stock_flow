import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/features/profile/tally_settings_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_connector_setup_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_customer_admin_pages.dart';
import 'package:stock_flow_admin/features/tally/tally_ui.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
  });

  void compactPhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  testWidgets('integration keeps navigation and full metrics at large text',
      (tester) async {
    compactPhone(tester);
    const company = 'XL APPARAL — Financial Qualification 2026 to 2027';
    const status = 'WAITING FOR APPROVED CONNECTOR INSTALLATION';
    const amount = 'INR 1234567890.00';
    mockGet('/api/tally/overview/', body: {
      'connections': [
        {'id': 42, 'name': 'Other connection', 'status': 'ACTIVE'},
        {'id': 41, 'name': company, 'status': status},
      ],
      'active_connection_id': 41,
      'currency': 'INR',
      'total_receivable': '1234567890.00',
    });
    mockGet('/api/tally/connections/', body: []);
    mockGet('/api/tally/connector-keys/', body: []);
    mockGet('/api/tally/sync-requests/',
        body: {'results': []},
        query: {'connection': 41, 'page': 1, 'page_size': 20});
    final container = makeTestContainer();
    addTearDown(container.dispose);
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const TallySettingsScreen()),
      GoRoute(
          path: tallyConnectorSetupPath,
          builder: (_, __) => const TallyConnectorSetupScreen()),
      GoRoute(
          path: '/admin/profile/tally/customers-agents',
          builder: (_, __) => const TallyCustomersAgentsScreen()),
      GoRoute(
          path: '/admin/profile/tally/settings',
          builder: (_, __) => const TallySettingsScreen(advanced: true)),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();

    expect(find.text(company), findsOneWidget);
    expect(find.text(status), findsOneWidget);
    expect(tester.takeException(), isNull);

    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text(amount), 100, scrollable: list);
    await tester.pumpAndSettle();
    expect(find.text(amount).hitTestable(), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Customers & Agents'), 180,
        scrollable: list);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Customers & Agents').hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(TallyCustomersAgentsScreen), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Windows Connector'), 140);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Windows Connector').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Connect Windows connector'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tally settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Legacy connector API keys'), 150,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(
        find.text('Legacy connector API keys').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'receivables shows coverage and refreshes on a financial publication',
      (tester) async {
    final data = <String, dynamic>{
      'connections': [
        {'id': 41, 'name': 'Test company'},
      ],
      'receivables_coverage': {
        'scope': 'PARTIAL',
        'verified_ledgers': 2,
        'eligible_ledgers': 5,
        'as_of': '2026-12-20',
        'verified_by_currency': [
          {'currency': 'INR', 'receivable': '100.00'},
        ],
      },
    };
    mockGet('/api/tally/overview/', body: data);
    mockGet('/api/tally/sync-requests/',
        body: {'results': []},
        query: {'connection': 41, 'page': 1, 'page_size': 20});
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallySettingsScreen(), container);
    await tester.pumpAndSettle();
    expect(find.text('Total receivable'), findsNothing);
    expect(find.textContaining('2 of 5 ledgers verified'), findsOneWidget);
    expect(find.textContaining('Verified subtotal · INR 100.00'), findsOneWidget);

    data['receivables_coverage'] = {'scope': 'COMPLETE'};
    data['currency'] = 'INR';
    data['total_receivable'] = '350.00';
    SyncSignals.instance.financial.value++;
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pumpAndSettle();
    expect(find.text('Total receivable'), findsOneWidget);
    expect(find.text('INR 350.00'), findsOneWidget);
  });

  testWidgets(
      'shows a verified company awaiting activation without offering sync',
      (tester) async {
    compactPhone(tester);
    mockGet('/api/tally/overview/', body: {
      'connections': [],
      'prepared_connections': [
        {'id': 2, 'name': 'XL APPARAL - 26-27'},
      ],
    });
    mockGet('/api/tally/connections/', body: []);
    mockGet('/api/tally/connector-keys/', body: []);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const TallySettingsScreen(advanced: true), container);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('XL APPARAL - 26-27'), 140);
    await tester.pumpAndSettle();
    expect(find.text('XL APPARAL - 26-27'), findsOneWidget);
    expect(find.text('VERIFIED'), findsOneWidget);
    expect(find.text('Awaiting workspace activation'), findsOneWidget);
    expect(find.text('Sync Now'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('prepared company can request sync and show verified ledgers',
      (tester) async {
    mockGet('/api/tally/overview/', body: {
      'prepared_connections': [
        {
          'id': 2,
          'name': 'XL APPARAL - 26-27',
          'ledger_sync_enabled': true,
          'ledger_count': 1
        },
      ],
    });
    mockGet('/api/tally/connections/', body: []);
    mockGet('/api/tally/connector-keys/', body: []);
    mockGet('/api/tally/sync-requests/',
        body: {'results': []},
        query: {'connection': 2, 'page': 1, 'page_size': 20});
    mockPost('/api/tally/sync-requests/',
        body: {'id': 9, 'status': 'QUEUED', 'connector_online': false});
    mockGet('/api/tally/ledgers/', query: {
      'connection': 2,
      'prepared': 'true',
      'page': 1,
      'page_size': 50,
    }, body: {
      'results': [
        {'name': 'Verified buyer', 'group_path': 'Sundry Debtors'}
      ],
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const TallySettingsScreen(advanced: true), container);
    await tester.pumpAndSettle();

    final sync = find.text('Sync Now');
    await tester.ensureVisible(sync);
    await tester.tap(sync);
    await tester.pumpAndSettle();
    expect(find.text('Sync requested'), findsOneWidget);
    final ledgers = find.text('View 1 synced ledgers');
    await tester.ensureVisible(ledgers);
    await tester.tap(ledgers);
    await tester.pumpAndSettle();
    expect(find.text('Verified buyer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'footer leaves the last detail above it and above the system inset',
      (tester) async {
    compactPhone(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    final footer = FilledButton(
      onPressed: () {},
      child: const Text('Queue ledger validation'),
    );
    await pumpScreen(
      tester,
      TallyPage(
        title: 'Ledger Sync',
        footer: footer,
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (var index = 0; index < 20; index++)
              TallyDetailRow('Verification record $index', 'Matched'),
            const TallyDetailRow('Final accounting status', 'Outstanding'),
          ],
        ),
      ),
      container,
    );
    await tester.scrollUntilVisible(find.text('Outstanding'), 240);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('Outstanding')).dy,
        lessThan(tester.getTopLeft(find.byWidget(footer)).dy));
    expect(
        tester.getBottomLeft(find.byWidget(footer)).dy, lessThanOrEqualTo(616));
    expect(tester.takeException(), isNull);
  });
}
