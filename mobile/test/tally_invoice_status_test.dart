import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/utils/tally_invoice_status.dart';
import 'package:stock_flow_admin/features/tally/tally_invoice_sync_screen.dart';

import 'helpers.dart';

void main() {
  testWidgets('write hold disables new invoices even with an empty job list',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    final container = makeTestContainer();
    addTearDown(container.dispose);
    dioAdapter.onGet(
        '/api/tally/connections/',
        (server) => server.reply(200, [
              {'id': 41, 'name': 'Fixture'}
            ]));
    dioAdapter.onGet(
      '/api/tally/invoice-sync/',
      (server) => server.reply(200, {
        'count': 0,
        'results': [],
        'outbound_writes_enabled': false,
      }),
      queryParameters: {'page': 1, 'page_size': 100},
    );
    useTallSurface(tester);
    await pumpScreen(tester, const TallyInvoiceSyncScreen(), container);
    await tester.pumpAndSettle();
    expect(find.textContaining('writes are temporarily unavailable'),
        findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.ancestor(
              of: find.text('Queue invoice'),
              matching:
                  find.byWidgetPredicate((widget) => widget is FilledButton),
            ))
            .onPressed,
        isNull);
    dioAdapter.onGet(
      '/api/tally/invoice-sync/',
      (server) => server.reply(200, {
        'count': 1,
        'results': [
          {
            'id': 21,
            'invoice_number': 'INV-6-01',
            'customer_name': 'Fixture buyer',
            'order': 6,
            'review_status': 'AWAITING_REVIEW',
            'total': '2100.00',
          }
        ],
      }),
      queryParameters: {'view': 'pending', 'page': 1, 'page_size': 100},
    );
    await tester.tap(find.text('Pending invoices'));
    await tester.pumpAndSettle();
    expect(find.text('INV-6-01 · Fixture buyer'), findsOneWidget);
    expect(find.text('Order #6 · Awaiting review'), findsOneWidget);
    expect(find.text('Queue invoice'), findsNothing);
  });

  test('Tally invoice number stays pending until read back', () {
    expect(tallyInvoiceNumberLabel(null), 'Pending');
    expect(tallyInvoiceNumberLabel(''), 'Pending');
    expect(tallyInvoiceNumberLabel(' SO-001 '), 'SO-001');
  });

  test('GST registration labels include unregistered consumer', () {
    expect(gstRegistrationLabel('UNREGISTERED'), 'Unregistered');
    expect(gstRegistrationLabel('CONSUMER'), 'Consumer');
    expect(gstRegistrationLabel(''), 'Not set');
  });
}
