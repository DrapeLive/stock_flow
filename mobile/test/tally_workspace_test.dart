import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/features/profile/tally_settings_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_workspace_screen.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
  });

  testWidgets(
      'integration keeps company workspaces visible on overview failure',
      (tester) async {
    mockGet('/api/tally/overview/',
        status: 503, body: {'detail': 'Unavailable'});
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallySettingsScreen(), container);
    await tester.pumpAndSettle();
    expect(find.text('Company workspaces'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
  });

  testWidgets('shows the archive preview and holds an unprepared first switch',
      (tester) async {
    const company = {
      'id': 2,
      'name': 'XL APPARAL - 26-27',
      'status': 'PREPARING',
    };
    mockGet('/api/tally/workspaces/', body: {
      'workspace': {'workspace': 'legacy'},
      'datasets': [company],
    });
    mockGet('/api/tally/workspaces/2/', body: {
      'current': {'name': 'Existing StockFlow data'},
      'destination': company,
      'archive': {'customers': 1431, 'orders': 326, 'open_orders': 12},
      'destination_customers': 1425,
      'blockers': [
        {'code': 'LEGACY_ARCHIVE_REQUIRED', 'count': 1}
      ],
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('XL APPARAL - 26-27'));
    await tester.pumpAndSettle();
    expect(find.text('Customers to archive'), findsOneWidget);
    expect(find.text('326'), findsOneWidget);
    expect(find.textContaining('need a verified archive'), findsOneWidget);
    expect(find.text('Review and confirm'), findsNothing);
  });

  testWidgets('first activation offers a separate archive confirmation',
      (tester) async {
    const company = {
      'id': 2,
      'name': 'XL APPARAL - 26-27',
      'status': 'PREPARING',
    };
    mockGet('/api/tally/workspaces/', body: {
      'workspace': {'workspace': 'legacy'},
      'datasets': [company],
    });
    mockGet('/api/tally/workspaces/2/', body: {
      'current': {'name': 'Existing StockFlow data'},
      'destination': company,
      'archive': {'customers': 1431, 'orders': 326, 'open_orders': 12},
      'destination_customers': 1425,
      'initial_migration': true,
      'blockers': [],
      'confirmation': 'signed migration preview',
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('XL APPARAL - 26-27'));
    await tester.pumpAndSettle();
    final review = find.text('Review data migration');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('Archive and activate'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(review, findsOneWidget);
  });

  testWidgets('active Tally company shows onboarding without reviewer controls',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setWorkspace('8:dataset:2@3');
    const workspace = {'company_id': 8, 'workspace': 'dataset:2@3'};
    mockGet('/api/tally/workspaces/', body: {
      'workspace': workspace,
      'onboarding_enabled': true,
      'switch_enabled': false,
      'datasets': [
        {
          'id': 2,
          'name': 'Connected company',
          'status': 'ACTIVE',
          'mode': 'TALLY'
        },
      ],
    });
    mockGet('/api/tally/workspaces/2/onboarding/', body: {
      'workspace': workspace,
      'device_enrolled': true,
      'prepared': true,
      'requested': true,
      'activation_approved': true,
      'reviewer': false,
      'masters': {'groups': 58, 'ledgers': 2123, 'customers': 1426},
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    expect(find.text('1426'), findsOneWidget);
    await tester.tap(find.text('Connected company'));
    await tester.pumpAndSettle();
    expect(find.text('Company review'), findsOneWidget);
    expect(
        find.text('Switching is unavailable on this backend.'), findsOneWidget);
    expect(find.text('Ready to use'), findsOneWidget);
    expect(find.text('1426'), findsOneWidget);
    expect(find.text('Approve master preparation'), findsNothing);
    expect(find.text('Approve activation'), findsNothing);
  });

  testWidgets('restoration requires confirmation of the current archive',
      (tester) async {
    const archive = {'id': 1, 'name': 'Legacy workspace', 'status': 'ARCHIVED'};
    mockGet('/api/tally/workspaces/', body: {
      'workspace': {'workspace': 'dataset:2@3'},
      'datasets': [archive],
    });
    mockGet('/api/tally/workspaces/1/', body: {
      'current': {'name': 'XL APPARAL - 26-27'},
      'destination': archive,
      'archive': {'customers': 1425, 'orders': 0, 'open_orders': 0},
      'destination_customers': 1431,
      'blockers': [],
      'confirmation': 'signed preview',
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Legacy workspace'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Review and confirm'));
    await tester.tap(find.text('Review and confirm'));
    await tester.pumpAndSettle();
    expect(find.text('Switch to Legacy workspace?'), findsOneWidget);
    expect(find.text('Archive and switch'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Review and confirm'), findsOneWidget);
  });

  testWidgets('set as active opens switch review and confirmation',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setWorkspace('8:dataset:2@3');
    const workspace = {'company_id': 8, 'workspace': 'dataset:2@3'};
    const next = {
      'id': 3,
      'name': 'Another company',
      'mode': 'TALLY',
      'status': 'PREPARING',
    };
    mockGet('/api/tally/workspaces/', body: {
      'workspace': workspace,
      'switch_enabled': true,
      'onboarding_enabled': true,
      'datasets': [next],
    });
    mockGet('/api/tally/workspaces/3/onboarding/', body: {
      'workspace': workspace,
      'prepared': true,
      'device_enrolled': true,
      'activation_approved': true,
      'masters': {'groups': 1, 'ledgers': 1, 'customer_ledgers': 1},
    });
    mockGet('/api/tally/workspaces/3/', body: {
      'workspace': workspace,
      'current': {'name': 'Current company'},
      'destination': next,
      'archive': {'customers': 1, 'orders': 0, 'open_orders': 0},
      'destination_customers': 1,
      'blockers': [],
      'confirmation': 'signed switch preview',
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    final setActive = find.text('Set as active');
    await tester.ensureVisible(setActive);
    await tester.tap(setActive);
    await tester.pumpAndSettle();
    expect(find.text('Company review'), findsOneWidget);
    await tester.ensureVisible(setActive);
    await tester.tap(setActive);
    await tester.pumpAndSettle();
    expect(find.text('Make Another company active?'), findsOneWidget);
  });

  testWidgets('pausing the fleet sends a separate request before confirmation',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setWorkspace('8:dataset:12@1');
    const workspace = {'company_id': 8, 'workspace': 'dataset:12@1'};
    const company = {
      'id': 13,
      'name': 'Next financial year',
      'status': 'PREPARING'
    };
    const path = '/api/tally/workspaces/13/';
    mockGet('/api/tally/workspaces/', body: {
      'workspace': workspace,
      'datasets': [company],
    });
    mockGet(path, body: {
      'workspace': workspace,
      'current': {'name': 'Current year'},
      'destination': company,
      'archive': {
        'customers': 2,
        'orders': 1,
        'open_orders': 1,
        'reserved_orders': 1
      },
      'destination_customers': 2,
      'blockers': [
        {'code': 'FLEET_DRAIN_REQUIRED', 'count': 1}
      ],
      'can_pause_for_switch': true,
    });
    var paused = false;
    dioAdapter.onPost(path, (server) {
      paused = true;
      server.reply(200, {'state': 'DRAIN_BLOCKED'});
    }, data: const JsonBody({'action': 'pause_for_switch'}));
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next financial year'));
    await tester.pumpAndSettle();
    final pause = find.text('Pause connector fleet');
    await tester.ensureVisible(pause);
    await tester.tap(pause);
    await tester.pumpAndSettle();
    expect(paused, isTrue);
    expect(find.text('Orders with reserved stock'), findsOneWidget);
    expect(find.text('Review and confirm'), findsNothing);
  });
}
