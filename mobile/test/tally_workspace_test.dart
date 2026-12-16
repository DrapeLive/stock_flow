import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/features/profile/tally_settings_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_sync_status_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_workspace_screen.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
  });

  testWidgets('an open workspace screen follows a switch on another device',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setWorkspace('8:dataset:2@3');
    final requests = <String?>[];
    void Function()? releaseOldResponse;
    final mocked = InterceptorsWrapper(onRequest: (request, handler) {
      if (request.path != '/api/tally/workspaces/') {
        handler.next(request);
        return;
      }
      final scope = ApiClient.workspace;
      requests.add(scope);
      final response = Response(requestOptions: request, data: {
        'workspace': {'company_id': 8, 'workspace': scope!.substring(2)},
        'datasets': [
          {
            'id': 2,
            'name': 'Company A',
            'mode': 'TALLY',
            'status': scope.endsWith('@3') ? 'ACTIVE' : 'ARCHIVED',
          },
          {
            'id': 3,
            'name': 'Company B',
            'mode': 'TALLY',
            'status': scope.endsWith('@5') ? 'ACTIVE' : 'ARCHIVED',
          },
        ],
      });
      if (requests.length == 2) {
        releaseOldResponse = () => handler.resolve(response);
        return;
      }
      handler.resolve(response);
    });
    ApiClient.dio.interceptors.add(mocked);
    addTearDown(() => ApiClient.dio.interceptors.remove(mocked));
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Company A')).dy,
        lessThan(tester.getTopLeft(find.text('Company B')).dy));

    await tester.tap(find.byTooltip('Refresh'));
    for (var frame = 0; frame < 5 && releaseOldResponse == null; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(releaseOldResponse, isNotNull);
    ApiClient.commercialRefreshPending = true;
    await tester.pump();
    expect(find.text('Active'), findsNothing);
    ApiClient.setWorkspace('8:dataset:3@5');
    ApiClient.commercialRefreshPending = false;
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Company B')).dy,
        lessThan(tester.getTopLeft(find.text('Company A')).dy));
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Reload active workspace'), findsNothing);
    releaseOldResponse!();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Company B')).dy,
        lessThan(tester.getTopLeft(find.text('Company A')).dy));
    expect(requests, ['8:dataset:2@3', '8:dataset:2@3', '8:dataset:3@5']);
  });

  testWidgets('opens archived orders without changing workspace',
      (tester) async {
    useTallSurface(tester);
    const scope = '8:dataset:2@3';
    const workspace = {'company_id': 8, 'workspace': 'dataset:2@3'};
    ApiClient.setWorkspace(scope);
    mockGet('/api/tally/workspaces/', body: {
      'workspace': workspace,
      'switch_enabled': false,
      'datasets': [
        {
          'id': 1,
          'name': 'Previous company',
          'mode': 'TALLY',
          'status': 'ARCHIVED'
        },
      ],
    });
    const path = '/api/tally/outstanding/summary/';
    const query = {
      'report': 'archive',
      'company': '8',
      'dataset': 1,
      'page': 1,
      'page_size': 15
    };
    mockGet(path, query: {
      ...query,
      'part': 'generations'
    }, body: {
      'workspace': scope,
      'historical': true,
      'results': [
        {
          'name': 'Archived books',
          'dataset_id': 1,
          'connection_id': 4,
          'archived_at': '2027-04-01'
        }
      ],
    });
    const details = {...query, 'connection': 4, 'component': 'OUTSTANDING'};
    mockGet(path, query: {
      ...details,
      'part': 'captures'
    }, body: {
      'workspace': scope,
      'historical': true,
      'results': [],
    });
    mockGet(path, query: {
      ...details,
      'part': 'orders'
    }, body: {
      'workspace': scope,
      'historical': true,
      'results': [
        {
          'id': 52,
          'customer': 'Prior customer',
          'status': 'DISPATCHED',
          'invoices': []
        }
      ],
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Previous company'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Historical records'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived books'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Orders, dispatches and invoices'));
    await tester.pumpAndSettle();
    expect(find.text('Order #52 · Prior customer'), findsOneWidget);
    expect(ApiClient.workspace, scope);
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
    expect(find.text('Choose a Tally company'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
  });

  testWidgets('edits the qualified master interval and shows the next sync',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setWorkspace('8:dataset:2@3');
    final workspace = {'company_id': 8, 'workspace': 'dataset:2@3'};
    mockGet('/api/tally/connections/', body: [
      {'id': 7, 'name': 'Fixture company'}
    ]);
    final requestStatus = {
      'results': [],
      'scheduling': {'next_due_at': '2026-12-11T09:30:00Z'},
    };
    mockGet('/api/tally/sync-requests/',
        query: {'connection': 7, 'page': 1, 'page_size': 10},
        body: requestStatus);
    mockGet('/api/tally/sync-requests/',
        query: {'connection': 7, 'page': 1, 'page_size': 20},
        body: requestStatus);
    mockGet('/api/tally/sync-runs/',
        query: {'connection': 7, 'page': 1, 'page_size': 20},
        body: {'results': []});
    mockGet('/api/tally/connections/7/schedule/', body: {
      'workspace': workspace,
      'intervals': {'master': 600},
      'minimums': {'master': 300},
      'maximum': 604800,
    });
    mockPatch('/api/tally/connections/7/schedule/');
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallySyncStatusScreen(), container);
    await tester.pumpAndSettle();
    expect(find.textContaining('Next master sync'), findsOneWidget);
    expect(find.text('600'), findsOneWidget);
    expect(find.textContaining('Automatic accounting sync is awaiting'),
        findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '120');
    await tester.pump();
    await tester.tap(find.text('Save sync settings'));
    await tester.pumpAndSettle();
    expect(find.text('Enter 300–604800 seconds.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '900');
    await tester.pump();
    await tester.tap(find.text('Save sync settings'));
    await tester.pumpAndSettle();
    expect(find.text('Sync settings saved.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('shows the archive preview and holds an unprepared first switch',
      (tester) async {
    const company = {
      'id': 2,
      'name': 'XL APPARAL - 26-27',
      'status': 'PREPARING',
      'mode': 'TALLY',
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
    useTallSurface(tester);
    const company = {
      'id': 2,
      'name': 'XL APPARAL - 26-27',
      'status': 'PREPARING',
      'mode': 'TALLY',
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
      'sync_pause': 'MAINTENANCE',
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
    expect(find.text('Switch Company'), findsOneWidget);
    await tester.tap(find.text('Connected company'));
    await tester.pumpAndSettle();
    expect(find.text('Company review'), findsOneWidget);
    expect(
        find.text('Switching is unavailable on this backend.'), findsOneWidget);
    expect(find.text('Paused for maintenance'), findsOneWidget);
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
    await tester.tap(find.text('StockFlow workspaces'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Legacy workspace'));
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

  testWidgets('routine switch submits the PIN with the exact preview',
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
      'pin_required': true,
    });
    const path = '/api/tally/workspaces/3/';
    final requests = <RequestOptions>[];
    final interceptor = InterceptorsWrapper(onRequest: (request, handler) {
      if (request.path == path && request.method == 'POST') {
        requests.add(request);
      }
      handler.next(request);
    });
    ApiClient.dio.interceptors.add(interceptor);
    addTearDown(() => ApiClient.dio.interceptors.remove(interceptor));
    dioAdapter.onPost(
        path, (server) => server.reply(403, {'error': 'Incorrect PIN.'}),
        data: const JsonBody({
          'confirmation': 'signed switch preview',
          'archive_current': true,
          'pin': '123456',
        }));
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    final setActive = find.text('Set as active');
    await tester.tap(find.text('Switch'));
    await tester.pumpAndSettle();
    expect(find.text('Company review'), findsOneWidget);
    await tester.ensureVisible(setActive);
    await tester.tap(setActive);
    await tester.pumpAndSettle();
    expect(find.text('Make Another company active?'), findsOneWidget);
    expect(requests, isEmpty);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(requests.single.headers['X-StockFlow-Workspace'], '8:dataset:2@3');
    expect(find.text('Incorrect PIN.'), findsOneWidget);
    expect(setActive, findsOneWidget);
  });

  testWidgets('pausing the fleet sends a separate request before confirmation',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setWorkspace('8:dataset:12@1');
    const workspace = {'company_id': 8, 'workspace': 'dataset:12@1'};
    const company = {
      'id': 13,
      'name': 'Next financial year',
      'status': 'PREPARING',
      'mode': 'TALLY',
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
