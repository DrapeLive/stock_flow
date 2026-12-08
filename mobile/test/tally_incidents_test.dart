import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/notifications/push_service.dart';
import 'package:stock_flow_admin/features/tally/tally_incidents_screen.dart';

import 'helpers.dart';

void main() {
  const id = '76915ad3-3b31-4299-bc2d-b0dc70fd8459';
  const scope = '8:dataset:21@2';

  test('incident pushes accept only an opaque UUID and ignore supplied routes',
      () {
    expect(
      routeForPush({
        'screen': 'tally_incident',
        'incident_id': id,
        'route': '/admin/order/status/99',
      }),
      '/admin/profile/tally/incidents/$id',
    );
    expect(
      routeForPush({
        'screen': 'tally_incident',
        'incident_id': '../another-brand',
        'route': '/admin/order/status/99',
      }),
      '/admin',
    );
  });

  testWidgets(
      'opaque incident detail rechecks scope and clears on invalidation',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    ApiClient.setWorkspace(scope);
    mockGet('/api/tally/incidents/$id/', query: {
      'company': 8,
      'page': 1
    }, body: {
      'workspace': {'company_id': 8, 'workspace': 'dataset:21@2'},
      'incident': {'id': id, 'state': 'OPEN', 'reason': 'OUTCOME_UNKNOWN'},
      'finding': {
        'problem': 'Original attempt still requires review.',
        'guidance': 'Review authorized retained evidence.',
        'destination': null,
      },
      'results': [],
      'delivery_status': [],
    });
    await tester.pumpWidget(
        const MaterialApp(home: TallyIncidentsScreen(incidentId: id)));
    await tester.pumpAndSettle();
    expect(
        find.text('Original attempt still requires review.'), findsOneWidget);
    ApiClient.commercialRefreshPending = true;
    ApiClient.setWorkspace('8:dataset:22@3');
    await tester.pumpAndSettle();
    expect(find.text('Original attempt still requires review.'), findsNothing);
    expect(find.text('Verify the active workspace to view this incident.'),
        findsOneWidget);
  });

  testWidgets('acknowledges only the displayed revision and leaves it open',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    ApiClient.setWorkspace(scope);
    var acknowledged = false;
    dioAdapter.onPost('/api/tally/incidents/$id/acknowledgment/', (server) {
      server.replyCallback(200, (options) {
        expect(options.data, {'revision': 2});
        expect(options.headers['X-StockFlow-Workspace'], scope);
        acknowledged = true;
        return {};
      });
    }, queryParameters: {'company': 8}, data: {'revision': 2});
    dioAdapter.onGet('/api/tally/incidents/$id/', (server) {
      server.replyCallback(
          200,
          (_) => {
                'workspace': {'company_id': 8, 'workspace': 'dataset:21@2'},
                'incident': {
                  'id': id,
                  'state': 'OPEN',
                  'reason': 'stock_master_hsn_invalid',
                  'revision': 2,
                  'occurrence': 1,
                  'entity_type': 'item',
                  'entity_id': 20,
                },
                'finding': {
                  'problem': 'HSN requires correction.',
                  'destination': null
                },
                'results': [],
                'delivery_status': [
                  {
                    'state': 'ACCEPTED',
                    'channel': 'FCM',
                    'count': 2,
                    'ambiguous': true
                  },
                ],
                'can_acknowledge': true,
                'acknowledgment':
                    acknowledged ? {'acknowledged_at': '10:00'} : null,
              });
    }, queryParameters: {'company': 8, 'page': 1});
    await tester.pumpWidget(
        const MaterialApp(home: TallyIncidentsScreen(incidentId: id)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Accepted by notification service'),
        findsOneWidget);
    expect(find.textContaining('earlier outcome uncertain'), findsOneWidget);
    expect(find.textContaining('Acknowledged by you'), findsNothing);
    await tester.tap(find.text('Acknowledge this revision'));
    await tester.pumpAndSettle();
    expect(acknowledged, isTrue);
    expect(find.text('Acknowledged by you · 10:00'), findsOneWidget);
    expect(find.text('OPEN · stock_master_hsn_invalid'), findsOneWidget);
  });
}
