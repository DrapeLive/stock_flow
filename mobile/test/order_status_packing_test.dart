import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/sync/sync_event.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/features/orders/order_status_screen.dart';
import 'package:stock_flow_admin/models/models.dart';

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

  testSessionWidgets('Order summary uses the recorded transport name',
      (tester) async {
    var transportReads = 0;
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, next) {
      if (options.path == '/api/transports/active/') transportReads++;
      next.next(options);
    }));
    useTallSurface(tester);
    final order = _packedOrderJson()
      ..['preferred_transport'] = 17
      ..['preferred_transport_name'] = 'Recorded transport';

    await _pumpOrderStatus(tester, container, order);

    expect(find.text('Recorded transport'), findsOneWidget);
    expect(transportReads, 0);
  });

  testSessionWidgets('agent summary shows all items without warehouse controls',
      (tester) async {
    useTallSurface(tester);
    AppCache.seedSessionForTest({
      'access': 'test-access',
      'refresh': 'test-refresh',
      'user': const AuthUser(id: 8, role: 'AGENT', brandId: 7).toJson(),
    });
    mockGet('/api/sync/state/', status: 503);
    final order = _twoItemOrderJson()
      ..['status'] = 'PACKED'
      ..['items'] = [_itemEntryA(packed: 8), _itemEntryB()];
    await _pumpOrderStatus(tester, container, order);

    expect(find.text('Packing'), findsNothing);
    expect(find.text('Dispatching'), findsNothing);
    expect(find.text('Order items'), findsOneWidget);
    expect(find.textContaining('ITEM-A'), findsWidgets);
    expect(find.textContaining('ITEM-B'), findsWidgets);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(find.text('Update Packing'), findsNothing);
  });

  testSessionWidgets('Dispatch opens invoice preparation without checking accounting first',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/sync/state/', status: 503);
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
    mockGet('/api/sync/state/',
        body: {'company_id': 7, 'workspace': 'dataset:4@2'});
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
    expect(find.text(hold), findsNothing);
    expect(find.text('Dispatch and prepare invoice'), findsNothing);
    expect(find.text('Sales ledger'), findsNothing);
    expect(find.text('Sales voucher type'), findsNothing);
    expect(find.text('Verify in Tally'), findsNothing);

    final dispatched = _packedOrderJson()..['status'] = 'DISPATCHED';
    mockGet('/api/orders/1/', body: dispatched);
    mockGet('/api/orders/1/prepare-dispatch-invoice/', body: {
      'order_id': 1, 'shipment': '#1', 'customer': 'Sample Buyer',
      'company': 'Sample Tally', 'subtotal': '4000.00',
      'invoice_format': 'ACCOUNTING', 'options': {'company_sales_rules': true},
      'ready': false, 'blockers': [{'message': hold}],
    });
    await tester.tap(find.text('Dispatch'));
    await tester.pumpAndSettle();
    expect(find.text('Sample Buyer'), findsOneWidget);
    expect(find.text(hold), findsOneWidget);
    expect(writes.map((request) => request.method), ['POST']);
    for (final request in writes) {
      expect(request.headers['X-StockFlow-Workspace'], '7:dataset:4@2');
      expect(request.headers['X-StockFlow-Commercial-Protocol'], '2');
    }
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testSessionWidgets('Interstate dispatch uses the default class and its Sales ledger',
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

  testSessionWidgets('A shipped order keeps an invoice action and opens its review',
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
    const prepare = '/api/orders/1/prepare-dispatch-invoice/';
    const selections = {'sales_ledger_id': 8, 'voucher_type_id': 14};
    final preview = {
      'order_id': 1, 'shipment': '#1', 'customer': 'Sample Buyer',
      'company': 'Sample Tally', 'subtotal': '4000.00',
      'invoice_format': 'ACCOUNTING', 'options': options,
      'shipment_items': [
        {'item_name': 'Shipped shirt', 'quantity': 2, 'piece_count': 4, 'line_total': '4000.00'},
      ],
      'invoiceable_items': [
        {'order_item_id': 12, 'item_name': 'Shipped shirt', 'item_price': '500.00',
         'remaining_quantity': 8, 'quantity_pieces': 8},
        {'order_item_id': 13, 'item_name': 'Shipped trousers', 'item_price': '100.00',
         'remaining_quantity': 1, 'quantity_pieces': 1},
        {'order_item_id': 14, 'item_name': 'Another shipped shirt', 'item_price': '500',
         'remaining_quantity': 2, 'quantity_pieces': 2},
      ],
    };
    mockGet(prepare, body: preview);
    dioAdapter.onGet(
      prepare,
      (server) => server.reply(200, {...preview, 'ready': false, 'blockers': [{'message': hold}]}),
      queryParameters: selections,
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
    expect(find.text('Shipped shirt'), findsOneWidget);
    expect(find.text('Accounting Invoice'), findsOneWidget);
    final prepareButton = find.ancestor(
      of: find.text('Prepare Invoice'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    );
    expect(tester.widget<FilledButton>(prepareButton).onPressed, isNull);
    expect(find.text('Dispatch without invoice'), findsNothing);

    final editable = [
      for (final row in (preview['invoiceable_items'] as List).cast<Map>())
        {...row, 'tally_stock_item_name': 'Mapped Tally stock'},
    ];
    dioAdapter.onGet(
      prepare,
      (server) => server.reply(200, {
        ...preview, 'invoiceable_items': editable,
        'ready': true, 'preview_digest': 'current-preview',
      }),
      queryParameters: selections,
    );
    for (final (shirt, trousers, other) in [(8, 1, 1), (8, 1, 2), (2, 0, 0)]) {
      final amount = 500 * (shirt + other) + 100 * trousers;
      dioAdapter.onGet(
        prepare,
        (server) => server.reply(200, {
          ...preview,
          'invoiceable_items': [
            {...editable[0], 'quantity_pieces': shirt},
            {...editable[1], 'quantity_pieces': trousers,
              if (trousers == 0) 'tally_stock_item_name': ''},
            {...editable[2], 'quantity_pieces': other,
              if (other == 0) 'tally_stock_item_name': ''},
          ],
          'ready': true, 'preview_digest': 'edited-preview',
          'invoice': {'taxable': '$amount', 'discount': '0.00',
                      'tax': '${amount * .05}', 'total': '${amount * 1.05}'},
        }),
        queryParameters: {...selections, 'quantities': '{"12":$shirt,"13":$trousers,"14":$other}'},
      );
    }
    dioAdapter.onPost(
      prepare,
      (server) => server.reply(201, {'invoice_id': 81}),
      data: const JsonBody({...selections, 'preview_digest': 'edited-preview', 'quantities': {'12': 2, '13': 0, '14': 0}}),
    );
    await tester.tap(find.byTooltip('Invoice actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refresh invoice'));
    await tester.pumpAndSettle();
    final shirt = find.byKey(const ValueKey('invoice-quantity-12'));
    expect(find.text('Mapped Tally stock'), findsNWidgets(2));
    expect(find.text('Shipped shirt'), findsNothing);
    expect(find.byKey(const ValueKey('invoice-quantity-14')), findsNothing);
    expect(tester.widget<TextField>(shirt).controller!.text, '10');
    expect(tester.widget<TextField>(shirt).keyboardType, TextInputType.number);
    expect(tester.getSize(shirt).width, greaterThanOrEqualTo(36));
    final editor = find.ancestor(of: shirt, matching: find.byType(Row)).first;
    Finder stepButton(String action) => find.descendant(
        of: editor,
        matching: find.byWidgetPredicate((widget) => widget is IconButton &&
            widget.tooltip == '$action quantity for Mapped Tally stock'));
    final increase = stepButton('Increase');
    expect(tester.widget<IconButton>(increase).onPressed, isNull);
    await tester.tap(stepButton('Decrease'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(shirt).controller!.text, '9');
    await tester.tap(increase);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    await tester.enterText(shirt, '11');
    expect(tester.widget<TextField>(shirt).controller!.text, '10');
    await tester.enterText(shirt, '-1');
    expect(tester.widget<TextField>(shirt).controller!.text, '10');
    await tester.enterText(shirt, '2');
    await tester.enterText(find.byKey(const ValueKey('invoice-quantity-13')), '0');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('Mapped Tally stock'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('invoice-quantity-14')), findsNothing);
    expect(find.text('₹50.00'), findsOneWidget);
    expect(find.textContaining('1,050.00'), findsOneWidget);
    mockGet('/api/orders/1/', body: {...shipped, 'dispatch_invoice_id': 81});
    mockGet('/api/orders/invoices/81/', body: {'review_status': 'AWAITING_REVIEW'});
    await tester.tap(prepareButton);
    await tester.pumpAndSettle();
    expect(find.text('Invoice review #81'), findsOneWidget);
  });

  testSessionWidgets('Open dispatch updates only its invoice after connector changes',
      (tester) async {
    useTallSurface(tester);
    const invoicePath = '/api/orders/invoices/81/';
    int orderReads = 0;
    int invoiceReads = 0;
    ApiClient.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (request, next) {
        if (request.path == '/api/orders/1/') orderReads++;
        if (request.path == invoicePath) invoiceReads++;
        next.next(request);
      },
    ));
    void respond(String status, {Duration delay = Duration.zero}) {
      dioAdapter.onGet(invoicePath, (server) => server.reply(200, {
            'review_status': 'APPROVED',
            'tally_mapping': {
              'status': status,
              if (status == 'SYNCED') 'reconciliation_status': 'VERIFIED',
            },
          }, delay: delay));
    }

    void invoiceEvent(int sequence, {int invoice = 81}) {
      SyncSignals.instance.invoice.value = SyncEvent(
        eventId: 'invoice-$sequence',
        sequence: sequence,
        entity: 'invoice',
        entityId: invoice,
        action: 'updated',
        scope: 'company',
      );
    }

    addTearDown(() => SyncSignals.instance.invoice.value = null);
    respond('QUEUED');
    final shipped = _packedOrderJson()
      ..['status'] = 'DISPATCHED'
      ..['dispatch_invoice_id'] = 81;
    await _pumpOrderStatus(tester, container, shipped);
    expect(find.textContaining('Tally: Sync Queued'), findsOneWidget);
    final orderHeader = find.text('Order #1');
    final originalOrderHeader = tester.widget(orderHeader);

    invoiceEvent(1, invoice: 99);
    await tester.pumpAndSettle();
    expect(invoiceReads, 1);

    respond('FAILED', delay: const Duration(milliseconds: 200));
    invoiceEvent(2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(invoiceReads, 2);

    respond('SYNCED', delay: const Duration(milliseconds: 200));
    invoiceEvent(3);
    invoiceEvent(4);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.textContaining('Tally: Sync Failed'), findsNothing);
    expect(invoiceReads, 3);

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tally: Synced and Verified'), findsOneWidget);
    expect(tester.widget(orderHeader), same(originalOrderHeader));
    expect(orderReads, 1);

    respond('FAILED', delay: const Duration(milliseconds: 200));
    invoiceEvent(5);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(invoiceReads, 4);
    // The original dispatched order belongs to the outgoing company. A fresh
    // lookup in the incoming workspace must receive its own scoped response.
    // Keep the old invoice GET pending to exercise stale-response rejection.
    mockGet('/api/orders/1/', status: 404, body: {'detail': 'Order not found'});
    ApiClient.setWorkspace('7:dataset:5@3');
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(find.textContaining('Tally: Sync Failed'), findsNothing);
    expect(invoiceReads, 4);
  });

  testSessionWidgets('Dispatch verifies the saved item and GST class automatically',
      (tester) async {
    useTallSurface(tester);
    await _pumpOrderStatus(tester, container, _packedOrderJson());
    mockGet('/api/orders/1/dispatch-sales-ledgers/', body: {
      'required': true,
      'can_verify_invoice_setup': true,
      'can_prepare_verified_dispatch': true,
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
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Verify in Tally'), findsNothing);
    expect(find.textContaining('Waiting for the paired Windows connector'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('HSN 62052000 · Unit Nos · GST 5%'), findsOneWidget);
    expect(find.textContaining('CGST 2.5%, SGST 2.5%'), findsOneWidget);
    expect(find.text('Dispatch and prepare invoice'), findsOneWidget);
    expect(find.textContaining('Review the invoice before sending'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testSessionWidgets('Shipment preparation refreshes the selected class and shows checked GST totals',
      (tester) async {
    useTallSurface(tester);
    final shipped = _packedOrderJson()
      ..['status'] = 'DISPATCHED'
      ..['can_prepare_dispatched_invoice'] = true;
    await _pumpOrderStatus(tester, container, shipped);

    const prepare = '/api/orders/1/prepare-dispatch-invoice/';
    const verify = '/api/orders/1/verify-tally-invoice-setup/';
    const selection = {'sales_ledger_id': 8, 'voucher_type_id': 14, 'voucher_class': '5%'};
    final preview = {
      'order_id': 1, 'shipment': '#1', 'customer': 'Sample Buyer',
      'company': 'Sample Tally', 'subtotal': '3240.00',
      'invoice_format': 'INVENTORY', 'import_preference': 'MANUAL',
      'options': {
        'ledgers': [{'id': 8, 'name': 'Sales@5%'}],
        'default_ledger_id': 8, 'default_voucher_type_id': 14,
        'configured_voucher_class': '5%', 'voucher_classes_ready': true,
        'voucher_types': [
          {'id': 14, 'name': 'GST SALE', 'classes': [
            {'name': '5%', 'sales_ledger': 'Sales@5%', 'selectable': false},
          ]},
        ],
      },
    };
    mockGet(prepare, body: preview);
    dioAdapter.onGet(prepare, (server) => server.reply(200, {
      ...preview, 'class_check': {'status': 'REQUIRED', 'can_refresh': true},
    }), queryParameters: selection);
    dioAdapter.onPost(verify, (server) => server.reply(200,
        {'request': 35, 'status': 'QUEUED'}), data: const JsonBody(selection));
    dioAdapter.onGet(verify, (server) => server.reply(200,
        {'request': 35, 'status': 'VERIFIED'}), queryParameters: {'request': 35});

    await tester.tap(find.text('Prepare Tally Invoice').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Checking'), findsOneWidget);
    dioAdapter.onGet(prepare, (server) => server.reply(200, {
      ...preview,
      'class_check': {'status': 'VERIFIED', 'message': 'Verified against Tally.'},
      'blockers': [{'message': 'Stock-effect approval is required.'}],
      'invoice': {
        'invoice_date': '2026-12-09', 'discount': '0.00', 'taxable': '3240.00',
        'total': '3402.00',
        'lines': [
          {'tally_stock_item_name': 'Sample Shirt', 'hsn': '62052000',
           'unit': 'Nos', 'gst_rate': '5', 'quantity_pieces': 9,
           'rate': '360.00', 'amount': '3240.00'},
        ],
        'taxes': [
          {'ledger': 'CGST 2.5%', 'amount': '81.00'},
          {'ledger': 'SGST 2.5%', 'amount': '81.00'},
        ],
      },
    }), queryParameters: selection);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Verify in Tally'), findsNothing);
    expect(find.textContaining('Sample Shirt'), findsOneWidget);
    expect(find.textContaining('3,402.00'), findsOneWidget);
    expect(find.text('Stock-effect approval is required.'), findsOneWidget);
    final prepareButton = find.ancestor(
      of: find.text('Prepare Invoice'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    );
    expect(tester.widget<FilledButton>(prepareButton).onPressed, isNull);
  });

  testSessionWidgets('Shipment preparation keeps the selected Sales rule when it is blocked',
      (tester) async {
    useTallSurface(tester);
    final shipped = _packedOrderJson()
      ..['status'] = 'DISPATCHED'
      ..['can_prepare_dispatched_invoice'] = true;
    await _pumpOrderStatus(tester, container, shipped);

    const path = '/api/orders/1/prepare-dispatch-invoice/';
    const options = {
      'company_sales_rules': true,
      'preferred_sales_rule_id': 'remembered',
      'sales_rules': [
        {'id': 'remembered', 'name': 'Preferred Accounting Sales'},
        {'id': 'alternate', 'name': 'Other Accounting Sales'},
      ],
    };
    const preview = {
      'order_id': 1, 'shipment': '#1', 'customer': 'Sample Buyer',
      'company': 'Sample Tally', 'subtotal': '100.00',
      'invoice_format': 'ACCOUNTING',
    };
    mockGet(path, body: {
      ...preview,
      'ready': true,
      'options': {
        ...options,
        'sales_rule': {'id': 'remembered', 'name': 'Preferred Accounting Sales'},
        'default_ledger_id': 8, 'default_voucher_type_id': 14,
        'ledgers': [{'id': 8, 'name': 'Sales at 5%'}],
        'voucher_types': [{'id': 14, 'name': 'Accounting Sales'}],
      },
    });
    dioAdapter.onGet(path, (server) => server.reply(200, {
      ...preview,
      'ready': false,
      'options': options,
      'class_check': {'status': 'REQUIRED', 'can_refresh': true},
      'blockers': [{'message': 'The selected rule has no verified GST rate.'}],
    }), queryParameters: {'sales_rule_id': 'alternate'});

    final selector = find.byType(DropdownButton<String>);
    final prepareButton = find.widgetWithText(FilledButton, 'Prepare Invoice');
    await tester.tap(find.text('Prepare Tally Invoice').hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<String>>(selector).value, 'remembered');
    expect(tester.widget<FilledButton>(prepareButton).onPressed, isNotNull);

    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other Accounting Sales').hitTestable().last);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<String>>(selector).value, 'alternate');
    expect(find.text('The selected rule has no verified GST rate.'), findsOneWidget);
    expect(tester.widget<FilledButton>(prepareButton).onPressed, isNull);
  });

  testSessionWidgets(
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

  testSessionWidgets(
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

  testSessionWidgets('Bug 3: per-row Edit buttons stay removed; Edit lives only on '
        'the Order Summary header', (tester) async {
    useTallSurface(tester);
    await _pumpOrderStatus(tester, container, _twoItemOrderJson());

    expect(find.byIcon(Icons.edit_outlined), findsOneWidget,
        reason: 'exactly one pencil Edit button, on the summary header '
            '(next to Delete) - never on the item rows');
    expect(find.byIcon(Icons.delete_outline), findsWidgets,
        reason: 'delete stays available for pending/packed rows');
  });

  testSessionWidgets(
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
