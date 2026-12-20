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
      (server) => server.replyCallback(
          200,
          (_) => {
                ...preview(nonGstRule),
                'ready': verified,
                if (verified) ...{
                  'preview_digest': 'reviewed-preview',
                  'invoice': {
                    'discount': '0.00',
                    'tax': '0.00',
                    'total': '100.00'
                  },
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
    dioAdapter.onPost(
        path,
        (server) => server.replyCallback(200, (_) {
              prepared = true;
              return {'invoice_id': 10};
            }),
        data: const JsonBody({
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
    await tester.tap(find.text('Add sales rule'));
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
    final picker = find.descendant(
      of: find.byKey(const ValueKey('Sales voucher type')),
      matching: find.byWidgetPredicate((widget) => widget is FormField),
    );
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(find.text('New Sales voucher'), findsOneWidget);
    await tester.tap(find.text('New Sales voucher'));
    await tester.pumpAndSettle();
    ApiClient.setWorkspace('42:dataset:8@3');
    await tester.pumpAndSettle();
    expect(find.textContaining('The active workspace changed'), findsOneWidget);
    expect(find.text('Save rule'), findsNothing);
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
    const payload = JsonBody({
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
    });
    dioAdapter.onPost(
      path,
      (server) => server.replyCallback(400, (_) {
        saves++;
        return {'detail': 'Use a unique Sales rule name.'};
      }),
      data: payload,
    );
    await pumpScreen(
      tester,
      const Scaffold(body: TallySalesRules(connectionId: 41)),
      container,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add sales rule'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Rule details'), findsOneWidget);
    expect(find.text('GST settings'), findsOneWidget);
    expect(find.text('Tally configuration'), findsOneWidget);
    await tester.enterText(
        find.byType(TextFormField).first, 'Non-GST Sales rule');

    Future<void> choose(String label, String option) async {
      final field = find.descendant(
        of: find.byKey(ValueKey(label)),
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
    await choose('Sales voucher type', 'Sales Voucher');
    await choose('Sales ledger', 'Non-GST Ledger');
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(find.text('Use a unique Sales rule name.'), findsOneWidget);
    expect(find.text('Non-GST Sales rule'), findsOneWidget);
    dioAdapter.onPost(
      path,
      (server) => server.replyCallback(201, (_) {
        saves++;
        return {};
      }),
      data: payload,
    );
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    expect(saves, 2);
    expect(find.text('Sales rule saved'), findsOneWidget);
  });
}
