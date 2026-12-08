import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/features/profile/tally_customer_administration.dart';
import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
    mockGet('/api/tally/customer-groups/', query: {
      'connection': 41
    }, body: {
      'results': [
        {
          'id': 5,
          'name': 'Kerala',
          'parent': 'Sundry Debtors',
          'customer_count': 1,
          'mapping_status': 'UNASSIGNED',
          'assigned_agent': null,
          'assignment_id': null,
          'inherited_agents': <dynamic>[],
          'last_sync': '2026-11-03',
          'customers': [
            {
              'id': 7,
              'name': 'ABC Textiles',
              'gst': '',
              'ledger': 8,
              'import_status': 'ACTIVE'
            }
          ]
        }
      ]
    });
    mockGet('/api/tally/agents/', body: [
      {'id': 2, 'username': 'agent-a', 'display_name': 'Agent A'}
    ]);
    mockGet('/api/tally/customer-migration/', query: {
      'connection': 41
    }, body: {
      'legacy_customers_to_deactivate': 1,
      'imported_customers': 1,
      'already_linked': 1,
      'historical_orders_affected': 3,
      'existing_agent_assignments': 1,
      'identity_conflicts': 0,
      'cannot_safely_transition': 0,
      'preview_token': 'signed-preview',
      'rows': <dynamic>[],
      'migrations': <dynamic>[]
    });
  });

  Future<void> showAdministration(WidgetTester tester) async {
    useTallSurface(tester);
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: TallyCustomerAdministration(connections: [
        {'id': 41, 'name': 'Tally A'}
      ]),
    ))));
    await tester.pumpAndSettle();
  }

  testWidgets('nested customer without GSTIN appears in group preview',
      (tester) async {
    await showAdministration(tester);
    await tester.tap(find.text('Kerala'));
    await tester.pumpAndSettle();
    expect(find.text('ABC Textiles'), findsOneWidget);
    expect(find.textContaining('Not provided'), findsOneWidget);
    expect(find.text('Assign agent (includes subgroups)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('migration preview never executes without explicit confirmation',
      (tester) async {
    var executions = 0;
    ApiClient.dio.interceptors
        .add(InterceptorsWrapper(onRequest: (request, handler) {
      if (request.method == 'POST' &&
          request.path == '/api/tally/customer-migration/') {
        executions++;
        expect(request.data['confirm'], isTrue);
        expect(request.data['preview_token'], 'signed-preview');
      }
      handler.next(request);
    }));
    mockPost('/api/tally/customer-migration/', body: {'audit': 3});
    await showAdministration(tester);
    await tester.tap(find.text('Preview Migration'));
    await tester.pumpAndSettle();
    expect(executions, 0);
    await tester.ensureVisible(find.text('Confirm Migration'));
    await tester.tap(find.text('Confirm Migration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(executions, 0);
    await tester.tap(find.text('Confirm Migration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(executions, 1);
    expect(tester.takeException(), isNull);
  });
}
