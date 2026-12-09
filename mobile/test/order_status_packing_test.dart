import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/features/orders/order_status_screen.dart';

import 'helpers.dart';

// ---------------------------------------------------------------------------
// Fixtures: a two-item PENDING order (ITEM-A qty 2 x 4 pcs, ITEM-B qty 1 x 1
// pc) and a fully-packed single-item order.
// ---------------------------------------------------------------------------

Map<String, dynamic> _itemBJson() => {
      'id': 12,
      'name': 'ITEM-B',
      'type': 'gents',
      'price': '300',
      'description': 'Test item 2',
      'variants': [
        {
          'id': 200,
          'qr_code': 'QRTWO',
          'image': '',
          'display_order': '1',
          'sizes': [
            {'id': 3, 'size_range': 'S', 'stock': 5},
            {'id': 4, 'size_range': 'M,L,XL', 'stock': 5},
          ],
        },
      ],
    };

Map<String, dynamic> _itemEntryA({int packed = 0}) => {
      'id': 11,
      'item': itemJson(),
      'variant': 100,
      'size_group': 'S,M,L,XL',
      'size': 'M,L,XL',
      'item_name': 'ITEM-A',
      'item_price': '500',
      'variant_image': '',
      'quantity': 2,
      'original_quantity': 2,
      'packed_quantity': packed,
      'piece_count': 4,
      'variant_display_order': '1',
      'order': 1,
    };

Map<String, dynamic> _itemEntryB() => {
      'id': 12,
      'item': _itemBJson(),
      'variant': 200,
      'size_group': 'S,M,L,XL',
      'size': 'M,L,XL',
      'item_name': 'ITEM-B',
      'item_price': '300',
      'variant_image': '',
      'quantity': 1,
      'original_quantity': 1,
      'packed_quantity': 0,
      'piece_count': 1,
      'variant_display_order': '1',
      'order': 1,
    };

Map<String, dynamic> _twoItemOrderJson({int aPacked = 0}) {
  final order = orderJson();
  order['status'] = 'PENDING';
  order['items'] = [_itemEntryA(packed: aPacked), _itemEntryB()];
  order['total_quantity'] = '3';
  order['total_sets'] = 3;
  order['total_pieces'] = 9;
  return order;
}

Map<String, dynamic> _packedOrderJson() {
  final order = orderJson();
  order['status'] = 'PACKED';
  order['items'] = [_itemEntryA(packed: 8)];
  order['total_quantity'] = '2';
  order['total_sets'] = 2;
  order['total_pieces'] = 8;
  return order;
}

// ---------------------------------------------------------------------------

Future<void> _pumpOrderStatus(
  WidgetTester tester,
  ProviderContainer container,
  Map<String, dynamic> order,
) async {
  mockGet('/api/orders/1/', body: order);
  mockGet('/api/orders/1/logs/', body: const <Map<String, dynamic>>[]);
  mockGet('/api/transports/active/', body: [transportJson()]);
  mockItemSync();
  await pumpScreen(
      tester, const OrderStatusScreen(orderId: 1), container);
  await tester.pumpAndSettle();
}

double _dy(WidgetTester tester, String text) =>
    tester.getTopLeft(find.textContaining(text)).dy;

void main() {
  late ProviderContainer container;

  setUp(() async {
    await resetTestInfra();
    container = makeTestContainer();
    seedAdminSession();
    ApiClient.setToken('test-access');
    mockGet('/api/sync/state/',
        body: {'company_id': 7, 'workspace': 'dataset:4@2'});
    addTearDown(container.dispose);
  });

  testWidgets('Held invoice setup lets the user save Sales choices separately',
      (tester) async {
    useTallSurface(tester);
    await _pumpOrderStatus(tester, container, _packedOrderJson());
    const hold = 'Tally invoice preparation is on hold.';
    mockGet('/api/orders/1/dispatch-sales-ledgers/', body: {
      'required': true,
      'stockflow_only_available': true,
      'invoice_hold_reason': hold,
      'ledgers': [{'id': 8, 'name': 'Sales'}],
      'default_ledger_id': 8,
      'voucher_types': [{'id': 14, 'name': 'Local Sales'}],
      'default_voucher_type_id': 14,
      'stock_item': {'name': 'Invoice Shirt', 'catalog_draft': true},
    });
    dioAdapter.onPatch('/api/orders/1/dispatch-sales-ledgers/',
      (server) => server.reply(200, {}),
      data: const JsonBody({'sales_ledger_id': 8, 'voucher_type_id': 14}),
    );
    dioAdapter.onPost(
      '/api/orders/1/dispatch/',
      (server) => server.reply(200, {'stockflow_only': true}),
      data: const JsonBody({
        'stockflow_only': true,
        'dispatch_type': 'full',
        'transport_company': 1,
        'lr_number': null,
      }),
    );
    expect(ApiClient.workspace, isNull);
    final writes = <RequestOptions>[];
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onResponse: (res, next) {
      final request = res.requestOptions;
      if (request.method == 'PATCH' || request.method == 'POST') {
        writes.add(request);
      }
      next.next(res);
    }));
    await tester.tap(find.text('Confirm Dispatch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(hold), findsOneWidget);
    expect(find.text('Dispatch and prepare invoice'), findsNothing);
    expect(find.text('Sales ledger'), findsOneWidget);
    expect(find.text('Sales voucher type'), findsOneWidget);
    expect(find.text('Invoice stock item: Invoice Shirt (catalog draft)'), findsOneWidget);
    await tester.ensureVisible(find.text('Save for this customer'));
    await tester.tap(find.text('Save for this customer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Saved for this customer'), findsOneWidget);

    final dispatched = _packedOrderJson()..['status'] = 'DISPATCHED';
    mockGet('/api/orders/1/', body: dispatched);
    await tester.tap(find.text('Dispatch without invoice'));
    await tester.pumpAndSettle();
    expect(find.text('Order has been dispatched'), findsOneWidget);
    expect(writes.map((request) => request.method), ['PATCH', 'POST']);
    for (final request in writes) {
      expect(request.headers['X-StockFlow-Workspace'], '7:dataset:4@2');
      expect(request.headers['X-StockFlow-Commercial-Protocol'], '2');
    }
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('Interstate dispatch uses the default class and its Sales ledger',
      (tester) async {
    useTallSurface(tester);
    await _pumpOrderStatus(tester, container, _packedOrderJson());
    mockGet('/api/orders/1/dispatch-sales-ledgers/', body: {
      'required': true,
      'ledgers': [
        {'id': 8, 'name': 'Local Sales'},
        {'id': 9, 'name': 'Interstate Sales'},
      ],
      'default_ledger_id': 9,
      'voucher_types': [
        {
          'id': 14,
          'name': 'Local GST',
          'classes': [
            {'name': '5%', 'sales_ledger': 'Local Sales'},
          ],
        },
        {
          'id': 15,
          'name': 'Interstate GST',
          'classes': [
            {'name': '5%', 'sales_ledger': 'Interstate Sales'},
            {'name': '12%', 'selectable': false},
          ],
        },
      ],
      'default_voucher_type_id': 15,
      'default_voucher_class': '5%',
      'voucher_classes_ready': true,
    });
    dioAdapter.onPost(
      '/api/orders/1/dispatch/',
      (server) => server.reply(200, {}),
      data: const JsonBody({
        'dispatch_type': 'full',
        'transport_company': 1,
        'lr_number': null,
        'sales_ledger_id': 9,
        'voucher_type_id': 15,
        'voucher_class': '5%',
      }),
    );
    Future<void> animateDialog() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    await tester.tap(find.text('Confirm Dispatch'));
    await animateDialog();
    expect(find.text('Interstate GST'), findsOneWidget);
    expect(find.text('Interstate Sales'), findsOneWidget);
    expect(find.text('5%'), findsOneWidget);
    await tester.tap(find.text('5%'));
    await animateDialog();
    final pending = find.widgetWithText(
      DropdownMenuItem<String>,
      '12% (verification pending)',
    ).hitTestable();
    expect(tester.widget<DropdownMenuItem<String>>(pending).enabled, isFalse);
    await tester.tap(find.text('5%').last);
    await animateDialog();
    await tester.tap(find.text('Interstate GST'));
    await animateDialog();
    await tester.tap(find.text('Local GST').last);
    await animateDialog();
    expect(find.text('Local Sales'), findsOneWidget);
    await tester.tap(find.text('Local GST'));
    await animateDialog();
    await tester.tap(find.text('Interstate GST').last);
    await animateDialog();
    expect(find.text('Interstate Sales'), findsOneWidget);
    expect(find.text('5%'), findsOneWidget);
    mockGet('/api/orders/1/', body: _packedOrderJson()..['status'] = 'DISPATCHED');
    await tester.tap(find.text('Dispatch and prepare invoice'));
    await tester.pumpAndSettle();
    expect(find.text('Order has been dispatched'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('A shipped order keeps an invoice action and opens its review',
      (tester) async {
    useTallSurface(tester);
    final shipped = _packedOrderJson()
      ..['status'] = 'DISPATCHED'
      ..['can_prepare_dispatched_invoice'] = true;
    mockGet('/api/orders/1/', body: shipped);
    mockGet('/api/transports/active/', body: [transportJson()]);
    final options = {
      'required': true,
      'ledgers': [{'id': 8, 'name': 'Sales'}],
      'default_ledger_id': 8,
      'voucher_types': [{'id': 14, 'name': 'Sales'}],
      'default_voucher_type_id': 14,
    };
    const hold = 'Verify GST for the invoice stock item.';
    mockGet('/api/orders/1/dispatch-sales-ledgers/',
        body: {...options, 'invoice_hold_reason': hold});
    const selections = JsonBody({'sales_ledger_id': 8, 'voucher_type_id': 14});
    dioAdapter.onPost(
      '/api/orders/1/prepare-dispatch-invoice/',
      (server) => server.reply(409, {
        'code': 'accounting_readiness_blocked',
        'blocking': [{'message': hold}],
        'shipment_preview': {
          'order_id': 1,
          'subtotal': '4000.00',
          'lines': [
            {'item_name': 'Shipped shirt', 'quantity': 2, 'piece_count': 4, 'line_total': '4000.00'},
          ],
        },
      }),
      data: selections,
    );
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const OrderStatusScreen(orderId: 1)),
      GoRoute(path: '/admin/invoice/81', builder: (_, __) =>
          const Scaffold(body: Text('Invoice review #81'))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prepare Tally Invoice').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(hold), findsOneWidget);
    expect(find.text('Dispatch without invoice'), findsNothing);
    await tester.tap(find.text('Prepare for Review'));
    await tester.pumpAndSettle();
    expect(find.text('Shipment review for order #1'), findsOneWidget);
    expect(find.text('Shipped shirt'), findsOneWidget);
    expect(find.text('2 sets × 4 pcs'), findsOneWidget);
    expect(find.text('Tally sending is on hold'), findsOneWidget);
    expect(find.text(hold), findsOneWidget);
    expect(find.text('Send to Tally'), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    mockGet('/api/orders/1/dispatch-sales-ledgers/', body: options);
    dioAdapter.onPost(
      '/api/orders/1/prepare-dispatch-invoice/',
      (server) => server.reply(201, {'invoice_id': 81}),
      data: selections,
    );
    await tester.tap(find.text('Prepare Tally Invoice').hitTestable());
    await tester.pumpAndSettle();
    mockGet('/api/orders/1/', body: {...shipped, 'dispatch_invoice_id': 81});
    mockGet('/api/orders/invoices/81/', body: {'review_status': 'AWAITING_REVIEW'});
    await tester.tap(find.text('Prepare for Review'));
    await tester.pumpAndSettle();
    expect(find.text('Invoice review #81'), findsOneWidget);
  });

  testWidgets('The order can verify its selected item and GST class in Tally',
      (tester) async {
    useTallSurface(tester);
    await _pumpOrderStatus(tester, container, _packedOrderJson());
    mockGet('/api/orders/1/dispatch-sales-ledgers/', body: {
      'required': true,
      'can_verify_invoice_setup': true,
      'voucher_classes_ready': true,
      'invoice_hold_reason': 'GST setup needs verification.',
      'stock_item': {'name': 'Sample Shirt', 'catalog_draft': true},
      'ledgers': [{'id': 8, 'name': 'Sales 5%'}],
      'default_ledger_id': 8,
      'voucher_types': [
        {'id': 14, 'name': 'GST Sales', 'classes': [
          {'name': '5%', 'sales_ledger': 'Sales 5%'},
        ]},
      ],
      'default_voucher_type_id': 14,
    });
    const path = '/api/orders/1/verify-tally-invoice-setup/';
    dioAdapter.onPost(
      path,
      (server) => server.reply(200, {'request': 35, 'status': 'QUEUED'}),
      data: const JsonBody({
        'sales_ledger_id': 8, 'voucher_type_id': 14, 'voucher_class': '5%',
      }),
    );
    dioAdapter.onGet(
      path,
      (server) => server.reply(200, {
        'request': 35,
        'status': 'VERIFIED',
        'date': '2026-12-09',
        'hsn': '62052000',
        'unit': 'Nos',
        'gst_rate': '5',
        'tax_ledgers': ['CGST 2.5%', 'SGST 2.5%'],
      }),
      queryParameters: {'request': 35},
    );
    await tester.tap(find.text('Confirm Dispatch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.ensureVisible(find.text('Verify in Tally'));
    await tester.tap(find.text('Verify in Tally'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Waiting for the paired Windows connector'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('HSN 62052000 · Unit Nos · GST 5%'), findsOneWidget);
    expect(find.textContaining('CGST 2.5%, SGST 2.5%'), findsOneWidget);
    expect(find.textContaining('still requires invoice execution approval'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('Shipment review shows checked GST totals and only sending requirements',
      (tester) async {
    useTallSurface(tester);
    final shipped = _packedOrderJson()
      ..['status'] = 'DISPATCHED'
      ..['can_prepare_dispatched_invoice'] = true;
    await _pumpOrderStatus(tester, container, shipped);
    mockGet('/api/orders/1/dispatch-sales-ledgers/', body: {
      'required': true,
      'invoice_hold_reason': 'Stock item needs verification.',
      'ledgers': [{'id': 8, 'name': 'Sales'}],
      'default_ledger_id': 8,
      'voucher_types': [{'id': 14, 'name': 'Sales'}],
      'default_voucher_type_id': 14,
    });
    dioAdapter.onPost(
      '/api/orders/1/prepare-dispatch-invoice/',
      (server) => server.reply(409, {
        'code': 'accounting_readiness_blocked',
        'blocking': [{'message': 'Stock item needs verification.'}],
        'shipment_preview': {
          'order_id': 1,
          'subtotal': '3240.00',
          'invoice': {
            'item': 'Sample Shirt', 'hsn': '62052000', 'unit': 'Nos',
            'gst_rate': '5', 'voucher_type': 'GST SALE', 'voucher_class': '5%',
            'sales_ledger': 'Sales@5%', 'date': '2026-12-09', 'total': '3402.00',
            'lines': [{'quantity_pieces': 9, 'rate': '360.00', 'amount': '3240.00'}],
            'taxes': [
              {'ledger': 'CGST 2.5%', 'amount': '81.00'},
              {'ledger': 'SGST 2.5%', 'amount': '81.00'},
            ],
            'sending_requirements': ['Stock-effect approval is required.'],
          },
        },
      }),
      data: const JsonBody({'sales_ledger_id': 8, 'voucher_type_id': 14}),
    );
    await tester.tap(find.text('Prepare Tally Invoice').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prepare for Review'));
    await tester.pumpAndSettle();
    expect(find.text('Invoice preview for order #1'), findsOneWidget);
    expect(find.text('Sample Shirt'), findsOneWidget);
    expect(find.textContaining('3,402.00'), findsOneWidget);
    expect(find.text('Stock-effect approval is required.'), findsOneWidget);
    expect(find.text('Stock item needs verification.'), findsNothing);
  });

  testWidgets(
      'Bug 1: packed item stays in place during the session; only the saved '
      'server state re-sorts the list', (tester) async {
    useTallSurface(tester);
    await _pumpOrderStatus(tester, container, _twoItemOrderJson());

    await tester.tap(find.text('Update Packing'));
    await tester.pumpAndSettle();
    expect(find.text('Done Selecting'), findsOneWidget);

    expect(_dy(tester, 'ITEM-A') < _dy(tester, 'ITEM-B'), isTrue,
        reason: 'ITEM-A starts above ITEM-B');

    mockPatch('/api/orders/order-items/11/');
    await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
    await tester.pump();
    expect(find.byIcon(Icons.check_circle), findsOneWidget,
        reason: 'ITEM-A checkbox flipped instantly (optimistic)');
    expect(_dy(tester, 'ITEM-A') < _dy(tester, 'ITEM-B'), isTrue,
        reason: 'ITEM-A must NOT jump below ITEM-B while still ticking');

    await tester.pumpAndSettle();
    expect(_dy(tester, 'ITEM-A') < _dy(tester, 'ITEM-B'), isTrue,
        reason: 'still stable after the save round-trip completes');

    mockGet('/api/orders/1/', body: _twoItemOrderJson(aPacked: 8));
    await tester.tap(find.text('Done Selecting'));
    await tester.pumpAndSettle();
    expect(_dy(tester, 'ITEM-B') < _dy(tester, 'ITEM-A'), isTrue,
        reason: 're-sort only happens from saved server state, so unpacked '
            'ITEM-B rises after the packing session is saved/reloaded');
  });

  testWidgets(
      'Bug 2: a fully-packed order can still re-enter packing and unpack',
      (tester) async {
    useTallSurface(tester);
    await _pumpOrderStatus(tester, container, _packedOrderJson());

    expect(find.textContaining('Items to Dispatching'), findsOneWidget,
        reason: 'PACKED orders auto-open on the Dispatching tab');

    await tester.tap(find.text('Packing'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Items to Packing'), findsOneWidget);

    mockPatch('/api/orders/order-items/11/');
    mockPatch('/api/orders/1/');
    await tester.tap(find.text('Update Packing'));
    await tester.pumpAndSettle();

    expect(find.text('Done Selecting'), findsOneWidget,
        reason: 'entering packing mode must keep the Packing tab for a PACKED '
            'order, otherwise the checkbox could never be reached');
    expect(find.byIcon(Icons.check_circle), findsWidgets,
        reason: 'checkbox must be visible on the fully-packed PACKED order');

    await tester.tap(find.byIcon(Icons.check_circle).first);
    await tester.pumpAndSettle();
    expect(find.text('Unpack Items?'), findsOneWidget);

    await tester.tap(find.text('Unpack'));
    await tester.pumpAndSettle();

    expect(find.text('PENDING'), findsWidgets,
        reason: 'unpacking flips a PACKED order back to PENDING');
    expect(find.text('PACKED'), findsNothing);
    expect(find.byIcon(Icons.radio_button_unchecked), findsWidgets,
        reason: 'row shows the unpacked checkbox again');
    expect(find.textContaining('status changed to PENDING'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('Bug 3: per-row Edit buttons stay removed; Edit lives only on '
        'the Order Summary header', (tester) async {
    useTallSurface(tester);
    await _pumpOrderStatus(tester, container, _twoItemOrderJson());

    expect(find.byIcon(Icons.edit_outlined), findsOneWidget,
        reason: 'exactly one pencil Edit button, on the summary header '
            '(next to Delete) - never on the item rows');
    expect(find.byIcon(Icons.delete_outline), findsWidgets,
        reason: 'delete stays available for pending/packed rows');
  });

  testWidgets(
      'Bug 4: Update Packing gives instant feedback (spinner + disabled) '
      'instead of a dead button', (tester) async {
    useTallSurface(tester);
    await _pumpOrderStatus(tester, container, _twoItemOrderJson());
    expect(find.text('Update Packing'), findsOneWidget);

    dioAdapter.onGet(
      '/api/orders/1/',
      (server) => server.reply(200, _twoItemOrderJson(),
          delay: const Duration(seconds: 30)),
    );

    await tester.tap(find.text('Update Packing'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget,
        reason: 'header button shows a spinner immediately');
    expect(find.text('Update Packing'), findsOneWidget,
        reason: 'still shows the pending action while the reload is in flight');

    await tester.tap(find.text('Update Packing'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget,
        reason: 'double-tap is a no-op while busy (button disabled)');

    await tester.pump(const Duration(seconds: 31));
    await tester.pump();
    expect(find.text('Done Selecting'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpAndSettle();

    mockGet('/api/orders/1/', body: _twoItemOrderJson());
    await tester.tap(find.text('Done Selecting'));
    await tester.pumpAndSettle();
    expect(find.text('Update Packing'), findsOneWidget);
  });
}
