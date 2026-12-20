import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/features/orders/tally_invoice_preparation_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_sales_rules.dart';

import 'helpers.dart';

void main() {
  const workspace = '42:dataset:7@2';
  late ProviderContainer container;
  setUp(() async {
    await resetTestInfra();
    ApiClient.setWorkspace(workspace);
    seedAdminSession();
    container = makeTestContainer();
    addTearDown(container.dispose);
  });

  testWidgets('suggests a remembered rule and verifies a classless override',
      (tester) async {
    useTallSurface(tester);
    const path = '/api/orders/2/prepare-dispatch-invoice/';
    const gstRule = {
      'id': 'gst',
      'name': 'Retail sale',
      'treatment': 'TAXABLE'
    };
    const nonGstRule = {
      'id': 'non-gst',
      'name': 'Non-GST sale',
      'treatment': 'NON_GST'
    };
    Map<String, dynamic> preview(Map<String, String> rule) => {
          'order_id': 2,
          'customer': 'Customer',
          'invoice_format': 'ACCOUNTING',
          'subtotal': '100.00',
          'options': {
            'company_sales_rules': true,
            'sales_rules': [gstRule, nonGstRule],
            'sales_rule': rule,
            'preferred_sales_rule_id': 'gst',
          },
        };
    mockGet(path, body: {...preview(gstRule), 'ready': true});
    var verified = false;
    dioAdapter.onPost(
      '/api/orders/2/verify-tally-invoice-setup/',
      (server) => server.replyCallback(200, (_) {
        verified = true;
        return {'status': 'VERIFIED'};
      }),
      data: const JsonBody({'sales_rule_id': 'non-gst'}),
    );
    dioAdapter.onGet(
      path,
      (server) => server.replyCallback(200, (_) => {
        ...preview(nonGstRule),
        'ready': verified,
        if (verified) ...{
          'preview_digest': 'reviewed-preview',
          'invoice': {'discount': '0.00', 'tax': '0.00', 'total': '100.00'},
        } else
          'class_check': {'status': 'REQUIRED', 'can_refresh': true},
      }),
      queryParameters: {'sales_rule_id': 'non-gst'},
    );

    await pumpScreen(
      tester,
      const TallyInvoicePreparationScreen(orderId: 2, workspace: workspace),
      container,
    );
    await tester.pumpAndSettle();
    expect(find.text('Customer preference'), findsOneWidget);
    expect(verified, isFalse);
    await tester.tap(find.text('Retail sale'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Non-GST sale').last);
    await tester.pumpAndSettle();
    expect(find.text('Customer preference'), findsNothing);
    expect(verified, isTrue);
    expect(find.text('GST'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Prepare Invoice'))
          .onPressed,
      isNotNull,
    );
    var prepared = false;
    dioAdapter.onPost(path, (server) => server.replyCallback(200, (_) {
      prepared = true;
      return {'invoice_id': 10};
    }), data: const JsonBody({
      'sales_rule_id': 'non-gst',
      'preview_digest': 'reviewed-preview',
    }));
    await tester.tap(find.widgetWithText(FilledButton, 'Prepare Invoice'));
    await tester.pumpAndSettle();
    expect(prepared, isTrue);
  });

  testWidgets('an open Sales Rules screen offers newly synced voucher types',
      (tester) async {
    useTallSurface(tester);
    const path = '/api/tally/connections/41/sales-rules/';
    mockGet(path, body: {
      'catalog': {'voucher_types': []},
      'rules': [],
    });
    await pumpScreen(
      tester,
      const Scaffold(body: TallySalesRules(connectionId: 41)),
      container,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Sales rule'));
    await tester.pumpAndSettle();
    mockGet(path, body: {
      'catalog': {
        'voucher_types': [
          {'id': 9, 'name': 'New Sales voucher'},
        ],
      },
      'rules': [],
    });
    SyncSignals.instance.tallyConfiguration.value++;
    await tester.pumpAndSettle();
    final picker = find.ancestor(
      of: find.text('Sales voucher type (automatic numbering)'),
      matching: find.byWidgetPredicate((widget) => widget is FormField),
    );
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(find.text('New Sales voucher'), findsOneWidget);
  });

  testWidgets('saves a Non-GST Sales rule with zero rate and no GST ledgers',
      (tester) async {
    useTallSurface(tester);
    const path = '/api/tally/connections/41/sales-rules/';
    final catalog = {
      'voucher_types': [
        {'id': 9, 'name': 'Sales Voucher'}
      ],
      'sales_ledgers': [
        {'id': 8, 'name': 'Non-GST Ledger'}
      ],
    };
    mockGet(path, body: {'catalog': catalog, 'rules': []});
    var saves = 0;
    dioAdapter.onPost(
      path,
      (server) {
        saves++;
        server.reply(201, {});
      },
      data: const JsonBody({
        'name': 'Non-GST Sales rule',
        'supply': 'INTRASTATE',
        'treatment': 'NON_GST',
        'rate': '0.00',
        'sales_ledger_id': 8,
        'voucher_type_id': 9,
        'voucher_class': '',
        'invoice_representation': 'ACCOUNTING',
        'taxes': [],
        'registration_id': null,
        'starts_on': null,
        'ends_on': null,
        'enabled': true,
      }),
    );
    await pumpScreen(
      tester,
      const Scaffold(body: TallySalesRules(connectionId: 41)),
      container,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Sales rule'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextFormField).first, 'Non-GST Sales rule');

    Future<void> choose(String label, String option) async {
      final field = find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((widget) => widget is FormField),
      );
      await tester.ensureVisible(field);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    await choose('GST treatment', 'Non-GST');
    expect(find.text('Total GST rate (%)'), findsNothing);
    await choose('Invoice mode', 'Accounting Invoice');
    await choose('Sales voucher type (automatic numbering)', 'Sales Voucher');
    await choose('Sales ledger', 'Non-GST Ledger');
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    expect(saves, 1);
  });
}
