import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:stock_flow_admin/features/orders/order_status_screen.dart';

void main() {
  testWidgets('retained invoice opens the exact captured voucher version',
      (tester) async {
    Uri? opened;
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => const Scaffold(
          body: RetainedOrderInvoiceLink(
            customerId: 12,
            invoice: {
              'invoice_number': 'SF-1',
              'retained_document': {'ledger': 34, 'version': 56, 'voucher': 78},
            },
          ),
        ),
      ),
      GoRoute(
        path: '/admin/tally/voucher/:id',
        builder: (_, state) {
          opened = state.uri;
          return const Scaffold(body: Text('Voucher'));
        },
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.tap(find.widgetWithText(TextButton, 'Invoice SF-1'));
    await tester.pumpAndSettle();
    expect(opened?.path, '/admin/tally/voucher/78');
    expect(opened?.queryParameters, {
      'ledger': '34',
      'version': '56',
      'kind': 'capture',
      'customer': '12',
    });
    expect(find.text('Voucher'), findsOneWidget);
  });

  testWidgets('invoice without a verified document remains a text reference',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: RetainedOrderInvoiceLink(
          customerId: 12,
          invoice: {'invoice_number': 'SF-1'},
        ),
      ),
    ));
    expect(find.text('Invoice SF-1'), findsOneWidget);
    expect(find.byType(TextButton), findsNothing);
  });
}
