import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/features/tally/tally_diagnostics_screen.dart';

import 'helpers.dart';

void main() {
  const scope = '8:dataset:21@2';
  final id = List.filled(64, 'a').join();
  final finding = <String, dynamic>{
    'id': id,
    'feature': 'invoice',
    'entity_type': 'invoice',
    'entity_id': 53,
    'destination': 'invoice',
    'severity': 'blocking',
    'problem': 'The original CREATE may have completed.',
    'guidance': 'Verify the original attempt through authorized readback.',
    'operational_effect': 'invoice_reconciliation',
    'evidence': {
      'reference': {'job_id': 64},
      'verification': 'UNVERIFIED',
      'as_of': '2026-12-01T07:00:00Z',
      'freshness': 'UNKNOWN',
    },
  };
  const metadata = {'company_id': 8, 'workspace': 'dataset:21@2'};

  test('only fixed routes and valid matching entity identifiers are accepted',
      () {
    expect(tallyDiagnosticDestination(finding), '/admin/invoice/53');
    expect(tallyDiagnosticDestination({...finding, 'entity_id': '53/../../76'}),
        isNull);
    expect(tallyDiagnosticDestination({...finding, 'entity_type': 'customer'}),
        isNull);
    expect(
        tallyDiagnosticDestination(
            {...finding, 'destination': 'https://foreign.test'}),
        isNull);
  });

  testWidgets(
      'opens the detail and revalidates before crossing to the correction page',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    ApiClient.setWorkspace(scope);
    var reads = 0;
    mockGet('/api/tally/diagnostics/', query: {
      'company': 8,
      'page': 1,
      'overview': 'true'
    }, body: {
      'workspace': metadata,
      'results': [finding],
      'summary': {'blocking': 1, 'warning': 0}
    });
    dioAdapter.onGet('/api/tally/diagnostics/$id/', (server) {
      server.replyCallback(200, (_) {
        reads++;
        return {'workspace': metadata, 'finding': finding};
      });
    }, queryParameters: {
      'company': 8,
      'feature': 'invoice',
      'entity_type': 'invoice',
      'entity_id': 53
    });
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const TallyDiagnosticsScreen()),
      GoRoute(
          path: '/admin/invoice/:id',
          builder: (_, state) => Scaffold(
              body:
                  Text('Verified destination ${state.pathParameters['id']}'))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The original CREATE may have completed.'));
    await tester.pumpAndSettle();
    expect(find.text('Diagnostic Details'), findsOneWidget);
    expect(find.text('job id · 64'), findsOneWidget);
    expect(reads, 1);
    await tester.tap(find.text('Open corrective workflow'));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('Verified destination 53'), findsOneWidget);
  });

  testWidgets('shows a verified checkpoint and independent balance coverage', (tester) async {
    await resetTestInfra();
    seedAdminSession();
    ApiClient.setWorkspace(scope);
    const evidence = 'Synthetic ledgers · Verified native increment · checkpoint 42';
    mockGet('/api/tally/diagnostics/', query: {'company': 8, 'page': 1, 'overview': 'true'}, body: {
      'workspace': metadata, 'results': [], 'summary': {},
      'scheduling': {'master': {'failure': 'failed latest attempt'}, 'last_verified_master_publication': 'previous success',
        'synchronization_status': [evidence, 'Independent financial balance coverage unavailable.']},
    });
    await tester.pumpWidget(const MaterialApp(home: TallyDiagnosticsScreen()));
    await tester.pumpAndSettle();
    expect(find.text(evidence, skipOffstage: false), findsOneWidget);
    expect(find.text('Last verified master publication · previous success', skipOffstage: false), findsOneWidget);
    expect(find.text('Independent financial balance coverage unavailable.', skipOffstage: false), findsOneWidget);
  });

  testWidgets(
      'workspace invalidation clears diagnostic detail and the old navigation',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    ApiClient.setWorkspace(scope);
    mockGet('/api/tally/diagnostics/', query: {
      'company': 8,
      'page': 1,
      'overview': 'true'
    }, body: {
      'workspace': metadata,
      'results': [finding],
    });
    mockGet('/api/tally/diagnostics/$id/', query: {
      'company': 8,
      'feature': 'invoice',
      'entity_type': 'invoice',
      'entity_id': 53,
    }, body: {
      'workspace': metadata,
      'finding': finding
    });
    await tester.pumpWidget(const MaterialApp(home: TallyDiagnosticsScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The original CREATE may have completed.'));
    await tester.pumpAndSettle();
    expect(find.text('Open corrective workflow'), findsOneWidget);
    ApiClient.commercialRefreshPending = true;
    ApiClient.setWorkspace('8:dataset:22@3');
    await tester.pumpAndSettle();
    expect(find.text('Open corrective workflow'), findsNothing);
    expect(find.text('Reconnect to the current workspace to view diagnostics.'),
        findsOneWidget);
  });
}
