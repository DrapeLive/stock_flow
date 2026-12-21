import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';
import 'package:stock_flow_admin/features/tally/tally_sync_control.dart';
import 'package:stock_flow_admin/features/tally/tally_sync_status_screen.dart';

import 'helpers.dart';

void main() {
  late ProviderContainer container;
  late int completions;
  late List<Map<String, dynamic>> rows;
  late int getCalls;

  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
    container = makeTestContainer();
    addTearDown(container.dispose);
    completions = 0;
    rows = [];
    getCalls = 0;
  });

  Map<String, dynamic> connection({bool online = true}) => {
        'id': 41,
        'name': 'Stock flow',
        'is_enabled': true,
        'connector_online': online,
        'last_successful_sync_at': null,
        'last_error': null,
      };

  Map<String, dynamic> status(
    int id,
    String state, {
    bool online = true,
    String? error,
    int received = 0,
    int total = 10,
  }) =>
      {
        'id': id,
        'connection': 41,
        'connection_name': 'Stock flow',
        'status': state,
        'requested_at': DateTime.now()
            .subtract(const Duration(seconds: 5))
            .toUtc()
            .toIso8601String(),
        'claimed_at': null,
        'completed_at': null,
        'error_message': error,
        'sync_run': null,
        'connector_online': online,
        'last_successful_sync_at': null,
        'connector_last_seen_at': null,
        'progress': state == 'CLAIMED' || state == 'COMPLETED'
            ? {
                'received_ledgers': received,
                'total_ledgers': total,
                'status': 'RUNNING',
              }
            : null,
      };

  void mockStatus(Map<String, dynamic> Function() body) {
    for (final requestId in <int?>[null, 7]) {
    dioAdapter.onGet(
      '/api/tally/sync-requests/',
      (server) => server.replyCallback(200, (_) {
        getCalls++;
        return body();
      }),
      queryParameters: {
        'connection': 41,
        if (requestId != null) 'request_id': requestId,
        'page': 1,
        'page_size': 20,
      },
    );
    }
  }

  void mockSubmit(Map<String, dynamic> Function() body) {
    dioAdapter.onPost(
      '/api/tally/sync-requests/',
      (server) => server.replyCallback(201, (_) => body()),
      data: Matchers.any,
    );
  }

  testWidgets('shows financial updates under the existing master schedule',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/tally/connections/', body: [connection()]);
    mockGet('/api/tally/sync-requests/', query: {
      'connection': 41,
      'page': 1,
      'page_size': 10,
    }, body: {
      'results': [],
      'components': {
        'voucher_history': {
          'scheduled_with': 'master',
          'automatic': true,
          'records': 240,
        },
      },
    });
    mockGet('/api/tally/sync-runs/',
        query: {'connection': 41, 'page': 1, 'page_size': 20},
        body: {'results': []});
    mockGet('/api/tally/connections/41/schedule/', body: {
      'minimums': {'master': 300},
      'intervals': {'master': 1800},
    });
    await pumpScreen(tester, const TallySyncStatusScreen(), container);
    await tester.pumpAndSettle();

    expect(find.textContaining('240 records · Runs with scheduled master sync'),
        findsOneWidget);
    expect(find.text('Financial updates follow the master sync schedule.'),
        findsOneWidget);
    expect(
        find.textContaining('awaiting provider qualification'), findsNothing);
  });

  Future<void> pumpControl(WidgetTester tester, {bool compact = false}) async {
    useTallSurface(tester);
    await pumpScreen(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: TallySyncControl(
            connection: connection(),
            compact: compact,
            onCompleted: () async {
              completions++;
            },
          ),
        ),
      ),
      container,
    );
    await tester.pumpAndSettle();
  }

  Future<void> advance(WidgetTester tester,
      [Duration d = const Duration(seconds: 3)]) async {
    await tester.pump(d);
    await tester.pumpAndSettle();
  }

  Future<void> tapSync(WidgetTester tester) async {
    await tester.tap(find.text('Sync Now'));
    await tester.pumpAndSettle();
  }

  testWidgets('bounded verification is displayed without claiming publication',
      (tester) async {
    mockStatus(() => {
          'results': [
            {...status(17, 'FAILED'), 'verification_pending': true}
          ],
        });
    await pumpControl(tester, compact: true);
    expect(find.text('Ledger verification in progress'), findsOneWidget);
    expect(find.text('Sync failed'), findsNothing);
    expect(find.text('Sync Now'), findsOneWidget);
    expect(completions, 0);
  });

  testWidgets('server fleet pause blocks Sync Now before a request exists',
      (tester) async {
    var paused = true;
    mockStatus(() => {
          'results': [],
          if (paused)
            'fleet': {
              'pause': 'paired-pause',
              'state': 'DRAIN_BLOCKED',
              'guidance': ['Bring the enrolled installation online.'],
            },
        });
    await pumpControl(tester);
    final sync = find.ancestor(
        of: find.text('Sync Now'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton));
    expect(tester.widget<FilledButton>(sync).onPressed, isNull);
    expect(
        find.text('Bring the enrolled installation online.'), findsOneWidget);

    paused = false;
    await tester.tap(find.text('Refresh status'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(sync).onPressed, isNotNull);
    expect(find.text('Bring the enrolled installation online.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tracked request moves from queued to running to completed',
      (tester) async {
    mockStatus(() => {
          'count': rows.length,
          'results': rows,
        });
    mockSubmit(() {
      rows = [status(7, 'QUEUED')];
      return rows.first;
    });

    await pumpControl(tester);
    await tapSync(tester);
    expect(find.text('Sync requested'), findsOneWidget);

    rows = [status(7, 'CLAIMED', received: 3)];
    await advance(tester);
    expect(find.text('Sync processing'), findsOneWidget);
    expect(find.text('Ledgers: 3 / 10'), findsOneWidget);

    rows = [status(7, 'COMPLETED', received: 10)];
    await advance(tester);
    expect(find.text('Sync completed'), findsOneWidget);
    expect(completions, 1);

    final calls = getCalls;
    await advance(tester, const Duration(seconds: 9));
    expect(getCalls, calls);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact sync status shows acknowledged ledger upload progress',
      (tester) async {
    rows = [status(7, 'CLAIMED', received: 3)];
    mockStatus(() => {'count': rows.length, 'results': rows});
    await pumpControl(tester, compact: true);
    expect(find.text('Sync in progress'), findsOneWidget);
    expect(find.text('Ledgers: 3 / 10'), findsOneWidget);
    final progress = tester
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(progress.value, 0.3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failed request stops polling and shows the error',
      (tester) async {
    mockStatus(() => {
          'count': rows.length,
          'results': rows,
        });
    mockSubmit(() {
      rows = [status(7, 'QUEUED')];
      return rows.first;
    });

    await pumpControl(tester);
    await tapSync(tester);

    rows = [status(7, 'FAILED', error: 'Tally closed unexpectedly')];
    await advance(tester);
    expect(find.text('Sync failed'), findsOneWidget);
    expect(find.text('Tally closed unexpectedly'), findsOneWidget);
    expect(completions, 0);

    final calls = getCalls;
    await advance(tester, const Duration(seconds: 9));
    expect(getCalls, calls);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('offline queued request resumes without submitting a duplicate',
      (tester) async {
    mockStatus(() => {
          'count': rows.length,
          'results': rows,
        });
    mockSubmit(() {
      rows = [status(7, 'QUEUED', online: false)];
      return rows.first;
    });

    await pumpControl(tester);
    await tapSync(tester);
    expect(find.textContaining('Connector offline'), findsOneWidget);

    final calls = getCalls;
    await advance(tester, const Duration(seconds: 9));
    expect(getCalls, calls);

    rows = [status(7, 'CLAIMED', received: 1)];
    await advance(tester, const Duration(seconds: 6));
    expect(getCalls, calls + 1);
    expect(find.text('Sync processing'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('malformed status response stops polling with an error',
      (tester) async {
    mockStatus(() => {
          'count': rows.length,
          'results': rows,
        });
    mockSubmit(() {
      rows = [status(7, 'QUEUED')];
      return rows.first;
    });

    await pumpControl(tester);
    await tapSync(tester);

    mockStatus(() => {'results': 'not-a-list'});
    await advance(tester);
    expect(find.textContaining('invalid sync status'), findsOneWidget);

    final calls = getCalls;
    await advance(tester, const Duration(seconds: 9));
    expect(getCalls, calls);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('request missing from the status list stops after three polls',
      (tester) async {
    mockStatus(() => {
          'count': rows.length,
          'results': rows,
        });
    mockSubmit(() {
      rows = [status(7, 'QUEUED')];
      return rows.first;
    });

    await pumpControl(tester);
    await tapSync(tester);

    rows = [status(99, 'QUEUED')];
    await advance(tester);
    await advance(tester);
    await advance(tester);
    expect(find.textContaining('no longer available'), findsOneWidget);

    final calls = getCalls;
    await advance(tester, const Duration(seconds: 9));
    expect(getCalls, calls);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('disposing the widget cancels status polling', (tester) async {
    mockStatus(() => {
          'count': rows.length,
          'results': rows,
        });
    mockSubmit(() {
      rows = [status(7, 'QUEUED')];
      return rows.first;
    });

    await pumpControl(tester);
    await tapSync(tester);
    expect(getCalls, greaterThan(0));

    await tester.pumpWidget(const SizedBox());
    final calls = getCalls;
    await advance(tester, const Duration(seconds: 15));
    expect(getCalls, calls);
  });
}
