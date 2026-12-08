import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/features/tally/tally_ledger_sync_screen.dart';

import 'helpers.dart';

void main() {
  Map<String, dynamic> job(String status) => {
        'id': 5,
        'operation': 'CREATE',
        'customer_name': 'XL Fashions',
        'gstin': '27AAAAA0000A1Z5',
        'connection_name': 'Stock flow',
        'status': status,
        'ledger_snapshot': {
          'name': 'XL Fashions',
          'group': 'Sundry Debtors',
          'gstin': '27AAAAA0000A1Z5',
        },
        'attempt_count': 0,
        'tally_ledger_identifier': null,
        'error_code': null,
        'error_message': null,
        'actions': [],
        'outbound_writes_enabled': false,
        'test_import_enabled': false,
      };

  void mockLoads(List<dynamic> Function() jobs) {
    dioAdapter.onGet(
      '/api/tally/connections/',
      (server) => server.reply(200, [
        {'id': 41, 'name': 'Stock flow'},
      ]),
    );
    dioAdapter.onGet(
      '/api/tally/ledger-sync/',
      (server) => server.replyCallback(
          200,
          (_) => {
                'count': jobs().length,
                'results': jobs(),
              }),
      queryParameters: {'page': 1, 'page_size': 100},
    );
  }

  testWidgets('awaiting-approval job shows approve action and disabled banner',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    final container = makeTestContainer();
    addTearDown(container.dispose);

    var status = 'AWAITING_APPROVAL';
    mockLoads(() => [job(status)]);
    dioAdapter.onPost(
      '/api/tally/ledger-sync/5/approve/',
      (server) => server.replyCallback(200, (_) {
        status = 'QUEUED';
        return job(status);
      }),
    );

    useTallSurface(tester);
    await pumpScreen(tester, const TallyLedgerSyncScreen(), container);
    await tester.pumpAndSettle();

    expect(find.textContaining('writes are temporarily unavailable'),
        findsOneWidget);
    expect(find.text('Queue ledger validation'), findsOneWidget);
    expect(find.text('CREATE XL Fashions'), findsOneWidget);

    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();

    expect(find.text('Ledger sync updated'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
  });

  testWidgets('needs-review job requires verified readback without a retry',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    final container = makeTestContainer();
    addTearDown(container.dispose);

    mockLoads(() => [job('NEEDS_REVIEW')]);

    useTallSurface(tester);
    await pumpScreen(tester, const TallyLedgerSyncScreen(), container);
    await tester.pumpAndSettle();

    expect(find.text('Approve'), findsNothing);
    expect(find.text('Reconcile'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(
        find.text('The original attempt needs verified readback before retry.'),
        findsOneWidget);
  });
}
