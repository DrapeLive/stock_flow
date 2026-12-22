import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/sync/sync_client.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/features/profile/tally_settings_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_sync_status_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_workspace_screen.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
  });

  testWidgets('deletes the selected company only after entering its admin PIN',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setWorkspace('8:dataset:2@3');
    final deletes = <RequestOptions>[];
    final mocked = InterceptorsWrapper(onRequest: (request, handler) {
      if (request.path == '/api/tally/workspaces/') {
        handler.resolve(Response(requestOptions: request, data: {
          'workspace': _routineWorkspace,
          'datasets': [
            if (deletes.isEmpty)
              {..._nextCompany, 'removable_connection_id': 73},
          ],
        }));
      } else if (request.path == '/api/tally/connections/73/' &&
          request.method == 'DELETE') {
        deletes.add(request);
        handler.resolve(Response(requestOptions: request, statusCode: 204));
      } else {
        handler.next(request);
      }
    });
    ApiClient.dio.interceptors.add(mocked);
    addTearDown(() => ApiClient.dio.interceptors.remove(mocked));
    mockGet(_routinePath, body: _routinePreview);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Another company'));
    await tester.pumpAndSettle();
    final action = find.text('Delete company');
    await tester.scrollUntilVisible(action, 160);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('Delete Tally company'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, 'Delete company');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(deletes, isEmpty);

    await _typePin(tester);
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(deletes.single.data, {'pin': '123456'});
    expect(deletes.single.headers['X-StockFlow-Workspace'], '8:dataset:2@3');
    expect(find.text('Another company'), findsNothing);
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
      'current': {'name': 'Existing StockFlow data', 'mode': 'STANDALONE'},
      'destination': company,
      'archive': {'customers': 1431, 'orders': 326, 'open_orders': 12},
      'destination_customers': 1425,
      'initial_migration': true,
      'blockers': [
        {'code': 'LEGACY_ARCHIVE_REQUIRED', 'count': 1},
        {'code': 'VERIFIED_LEDGER_SYNC_REQUIRED', 'count': 1},
      ],
      'blocker_guidance': {
        'LEGACY_ARCHIVE_REQUIRED':
            'The existing records need a verified archive.',
        'VERIFIED_LEDGER_SYNC_REQUIRED':
            'No verified import is configured for this enrollment.',
      },
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('XL APPARAL - 26-27'));
    await tester.pumpAndSettle();
    expect(find.text('Customers in current workspace'), findsOneWidget);
    expect(find.text('326'), findsOneWidget);
    await _openChecks(tester);
    expect(find.text('Not required'), findsOneWidget);
    await tester.tap(find.text('Archive existing StockFlow data'));
    await tester.pumpAndSettle();
    expect(find.textContaining('need a verified archive'), findsOneWidget);
    await tester.tap(find.text('Verified ledger sync'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No verified import is configured'),
        findsOneWidget);
    expect(find.text('Switch not ready'), findsOneWidget);
    final archive = find.widgetWithText(FilledButton, 'Archive StockFlow data and switch');
    expect(tester.widget<FilledButton>(archive).onPressed, isNull);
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
    await _openChecks(tester);
    final review = find.text('Archive StockFlow data and switch');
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
    await _openChecks(tester);
    await tester.tap(find.text('Continue to confirmation'));
    await tester.pumpAndSettle();
    expect(find.text('Switch to Legacy workspace?'), findsOneWidget);
    expect(find.text('Archive and switch'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Continue to confirmation'), findsOneWidget);
  });

  testWidgets('readiness loads, observes realtime, and requires positive drain',
      (tester) async {
    useTallSurface(tester);
    var reads = 0;
    var drained = false;
    void Function()? releaseCheck;
    await _prepareRoutine(tester, onPreview: (request, handler) {
      final body = {
        ..._routinePreview,
        'fleet': drained
            ? {'state': 'DRAINED', 'purpose': 'RETIREMENT'}
            : {'state': 'ACTIVE'},
        'blockers': drained
            ? []
            : [
                {'code': 'FLEET_DRAIN_REQUIRED', 'count': 1}
              ],
      };
      final response = Response(requestOptions: request, data: body);
      if (++reads == 2) {
        releaseCheck = () => handler.resolve(response);
      } else {
        handler.resolve(response);
      }
    });

    await tester.tap(find.text('Switch company'));
    await tester.pump();
    expect(find.text('Switch not ready'), findsOneWidget);
    expect(find.text('Continue to confirmation'), findsNothing);
    for (var frame = 0; frame < 5 && releaseCheck == null; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(releaseCheck, isNotNull);
    releaseCheck!();
    await tester.pumpAndSettle();
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('All checks passed'), findsNothing);
    drained = true;
    SyncSignals.instance.tallyStatus.value++;
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    expect(reads, 3);
    expect(find.text('Drained'), findsOneWidget);
    expect(find.text('All checks passed'), findsOneWidget);
  });

  for (final (label, status, body, message) in [
    ('incorrect PIN', 403, {'error': 'Incorrect PIN.'}, 'Incorrect PIN.'),
    (
      'PIN lockout',
      429,
      {'detail': 'Try again in 300 seconds.'},
      'Try again in 300 seconds.'
    ),
    (
      'expired preview',
      400,
      ['The switch preview expired. Review it again.'],
      'The switch preview expired. Review it again.'
    ),
  ]) {
    testWidgets('routine switch handles $label', (tester) async {
      useTallSurface(tester);
      final requests = <RequestOptions>[];
      var reads = 0;
      await _prepareRoutine(tester, onPreview: (request, handler) {
        reads++;
        handler
            .resolve(Response(requestOptions: request, data: _routinePreview));
      }, requests: requests);
      dioAdapter.onPost(_routinePath, (server) => server.reply(status, body),
          data: _pinBody);
      await _openChecks(tester);
      await _openPin(tester);
      await _typePin(tester);
      await tester.tap(find.text('Confirm switch'));
      await tester.pumpAndSettle();

      expect(requests.single.headers['X-StockFlow-Workspace'], '8:dataset:2@3');
      expect(find.text(message), findsOneWidget);
      if (status == 400) {
        expect(reads, 3);
        expect(find.text('Confirm company switch'), findsNothing);
        expect(find.text('Continue to confirmation'), findsOneWidget);
      } else {
        expect(reads, 2);
        expect(find.text('Confirm company switch'), findsOneWidget);
        expect(
            tester
                .widget<FilledButton>(
                    find.widgetWithText(FilledButton, 'Confirm switch'))
                .onPressed,
            isNull);
      }
    });
  }

  testWidgets(
      'confirmed switch refreshes the active workspace and submits once',
      (tester) async {
    useTallSurface(tester);
    final requests = <RequestOptions>[];
    await _prepareRoutine(tester, requests: requests);
    var stateReads = 0;
    dioAdapter.onGet('/api/sync/state/', (server) {
      stateReads++;
      server.reply(200, {
        'company_id': 8,
        'workspace': 'dataset:3@5',
        'cursor': 4,
      });
    });
    dioAdapter.onPost('/api/sync/ws-ticket/',
        (server) => server.reply(503, {'detail': 'Unavailable'}));
    for (final entity in ['customers', 'orders']) {
      mockGet('/api/sync/snapshot/', query: {
        'entity': entity,
        'cursor': 0,
        'limit': 500,
        'workspace': 'dataset:3@5',
      }, body: {
        'results': [],
        'workspace': 'dataset:3@5'
      });
    }
    dioAdapter.onPost(
        _routinePath,
        (server) =>
            server.reply(200, {}, delay: const Duration(milliseconds: 200)),
        data: _pinBody);
    await _openChecks(tester);
    await _openPin(tester);
    await _typePin(tester);
    await tester.tap(find.text('Confirm switch'));
    await tester.pump();
    expect(find.text('Switching company…'), findsWidgets);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    expect(stateReads, 1);
    expect(ApiClient.workspace, '8:dataset:3@5');
    expect(find.text('Another company is now active.'), findsOneWidget);
    await SyncClient.instance.stop();
  });

  testWidgets('a change in readiness returns to the blocked checks',
      (tester) async {
    useTallSurface(tester);
    final requests = <RequestOptions>[];
    await _prepareRoutine(tester, requests: requests,
        onPreview: (request, handler) {
      handler.resolve(Response(
          requestOptions: request,
          data: requests.isEmpty
              ? _routinePreview
              : {
                  ..._routinePreview,
                  'confirmation': null,
                  'blockers': [
                    {'code': 'OPTIONAL_VOUCHER_REVIEW', 'count': 1}
                  ],
                }));
    });
    dioAdapter.onPost(
        _routinePath,
        (server) => server.reply(400,
            ['Workspace readiness changed. Review the archive preview again.']),
        data: _pinBody);
    await _openChecks(tester);
    await _openPin(tester);
    await _typePin(tester);
    await tester.tap(find.text('Confirm switch'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Workspace readiness changed'), findsOneWidget);
    expect(find.text('Switch not ready'), findsOneWidget);
    expect(find.text('Continue to confirmation'), findsNothing);
    expect(requests, hasLength(1));
  });

  testWidgets('a switch on another device closes the stale PIN sheet',
      (tester) async {
    useTallSurface(tester);
    final requests = <RequestOptions>[];
    await _prepareRoutine(tester, requests: requests);
    await _openChecks(tester);
    await _openPin(tester);
    ApiClient.commercialRefreshPending = true;
    ApiClient.setWorkspace('8:dataset:3@5');
    ApiClient.commercialRefreshPending = false;
    await tester.pumpAndSettle();
    expect(find.text('Confirm company switch'), findsNothing);
    expect(find.text('Active'), findsOneWidget);
    expect(requests, isEmpty);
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
    await _openChecks(tester);
    final pause = find.text('Pause connector fleet');
    await tester.ensureVisible(pause);
    await tester.tap(pause);
    await tester.pumpAndSettle();
    expect(paused, isTrue);
    expect(find.text('Reserved stock stays with its original company'),
        findsOneWidget);
    expect(find.text('Review and confirm'), findsNothing);
  });

  testWidgets('stops the queued requests from the current switch review',
      (tester) async {
    useTallSurface(tester);
    final requests = <RequestOptions>[];
    await _prepareRoutine(tester, requests: requests,
        onPreview: (request, handler) {
      final stopped = requests.isNotEmpty;
      handler.resolve(Response(requestOptions: request, data: {
        ..._routinePreview,
        'confirmation': null,
        'pending_sync': stopped ? 0 : 1,
        'blockers': [
          if (!stopped) {'code': 'SYNC_IN_PROGRESS', 'count': 1},
          {'code': 'FLEET_DRAIN_REQUIRED', 'count': 1},
        ],
        'fleet': {'state': 'ACTIVE'},
        if (stopped) 'can_pause_for_switch': true,
        if (!stopped) 'stoppable_sync_requests': [271],
      }));
    });
    const stopBody = JsonBody({
      'action': 'stop_queued_sync',
      'request_ids': [271],
    });
    dioAdapter.onPost(
        _routinePath,
        (server) => server.reply(200, {
              'stopped': [271]
            }),
        data: stopBody);
    await _openChecks(tester);
    final stop = find.text('Stop queued sync');
    await tester.ensureVisible(stop);
    await tester.tap(stop);
    await tester.pumpAndSettle();
    expect(requests.single.headers['X-StockFlow-Workspace'], '8:dataset:2@3');
    expect(requests.single.data, {
      'action': 'stop_queued_sync',
      'request_ids': [271],
    });
    expect(stop, findsNothing);
    expect(find.text('Pause connector fleet'), findsOneWidget);
    expect(find.text('Continue to confirmation'), findsNothing);
  });

  testWidgets('can resume the current company while invoice work blocks switching',
      (tester) async {
    useTallSurface(tester);
    final requests = <RequestOptions>[];
    await _prepareRoutine(tester, requests: requests,
        onPreview: (request, handler) {
      final resumed = requests.isNotEmpty;
      handler.resolve(Response(requestOptions: request, data: {
        ..._routinePreview,
        'confirmation': null,
        'blockers': [
          {'code': 'UNRESOLVED_INVOICE_JOB', 'count': 1},
          {'code': 'FLEET_DRAIN_REQUIRED', 'count': 1},
        ],
        'fleet': resumed
            ? {'state': 'ACTIVE'}
            : {'state': 'DRAIN_BLOCKED', 'purpose': 'RETIREMENT'},
        if (!resumed) 'switch_pause': 'current-pause',
      }));
    });
    dioAdapter.onPost(_routinePath,
        (server) => server.reply(200, {'state': 'ACTIVE'}), data: const JsonBody({
      'action': 'resume_after_switch_pause',
      'pause': 'current-pause',
    }));
    await _openChecks(tester);
    final resume = find.text('Resume current company');
    await tester.scrollUntilVisible(resume, 120);
    await tester.tap(resume);
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    expect(requests.single.headers['X-StockFlow-Workspace'], '8:dataset:2@3');
    expect(requests.single.data, {
      'action': 'resume_after_switch_pause',
      'pause': 'current-pause',
    });
    expect(ApiClient.workspace, '8:dataset:2@3');
    expect(resume, findsNothing);
    expect(find.text('Pause connector fleet'), findsNothing);
    expect(find.text('Switch not ready'), findsOneWidget);
  });
}

const _routinePath = '/api/tally/workspaces/3/';
const _routineWorkspace = {'company_id': 8, 'workspace': 'dataset:2@3'};
const _nextCompany = {
  'id': 3,
  'name': 'Another company',
  'mode': 'TALLY',
  'status': 'PREPARING',
};
const _routinePreview = {
  'workspace': _routineWorkspace,
  'current': {'name': 'Current company'},
  'destination': _nextCompany,
  'archive': {
    'customers': 1423,
    'orders': 2,
    'open_orders': 0,
    'reserved_orders': 0,
    'pending_invoices': 0
  },
  'destination_customers': 1,
  'destination_suppliers': 2,
  'pending_sync': 0,
  'blockers': [],
  'fleet': {'state': 'DRAINED', 'purpose': 'RETIREMENT'},
  'confirmation': 'signed switch preview',
  'pin_required': true,
};
const _pinBody = JsonBody({
  'confirmation': 'signed switch preview',
  'archive_current': true,
  'pin': '123456',
});

Future<void> _prepareRoutine(
  WidgetTester tester, {
  void Function(RequestOptions, RequestInterceptorHandler)? onPreview,
  List<RequestOptions>? requests,
}) async {
  ApiClient.setWorkspace('8:dataset:2@3');
  final interceptor = InterceptorsWrapper(onRequest: (request, handler) {
    if (request.path == _routinePath) {
      if (request.method == 'POST') requests?.add(request);
      if (request.method == 'GET' && onPreview != null) {
        onPreview(request, handler);
        return;
      }
    }
    if (request.path == '/api/tally/workspaces/' &&
        ApiClient.workspace == '8:dataset:3@5') {
      handler.resolve(Response(requestOptions: request, data: {
        'workspace': {'company_id': 8, 'workspace': 'dataset:3@5'},
        'datasets': [
          {..._nextCompany, 'status': 'ACTIVE'}
        ],
      }));
      return;
    }
    handler.next(request);
  });
  ApiClient.dio.interceptors.add(interceptor);
  addTearDown(() => ApiClient.dio.interceptors.remove(interceptor));
  mockGet('/api/tally/workspaces/', body: {
    'workspace': _routineWorkspace,
    'switch_enabled': true,
    'onboarding_enabled': true,
    'datasets': [_nextCompany],
  });
  mockGet('/api/tally/workspaces/3/onboarding/', body: {
    'workspace': _routineWorkspace,
    'prepared': true,
    'device_enrolled': true,
    'activation_approved': true,
    'masters': {'groups': 28, 'ledgers': 3},
  });
  mockGet(_routinePath, body: _routinePreview);
  final container = makeTestContainer();
  addTearDown(container.dispose);
  await pumpScreen(tester, const TallyWorkspaceScreen(), container);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Another company'));
  await tester.pumpAndSettle();
  expect(find.text('Company review'), findsOneWidget);
  expect(find.text('28'), findsOneWidget);
  expect(find.text('Groups'), findsOneWidget);
  expect(find.text('Impact summary'), findsOneWidget);
}

Future<void> _openChecks(WidgetTester tester) async {
  await tester.tap(find.text('Switch company'));
  await tester.pump();
  for (var frame = 0;
      frame < 10 &&
          find.text('Waiting for the server’s checks.').evaluate().isNotEmpty;
      frame++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle();
}

Future<void> _openPin(WidgetTester tester) async {
  expect(find.text('All checks passed'), findsOneWidget);
  await tester.tap(find.text('Continue to confirmation'));
  await tester.pumpAndSettle();
  expect(find.text('Confirm company switch'), findsOneWidget);
  expect(
      tester
          .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirm switch'))
          .onPressed,
      isNull);
}

Future<void> _typePin(WidgetTester tester) async {
  for (final digit in '123456'.split('')) {
    final key = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.widgetWithText(TextButton, digit),
    );
    await tester.ensureVisible(key);
    await tester.tap(key);
    await tester.pump();
  }
}
