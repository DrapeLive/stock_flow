import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/router/app_router.dart';
import 'package:stock_flow_admin/features/orders/order_flow_utils.dart';
import 'package:stock_flow_admin/features/orders/order_form.dart';
import 'package:stock_flow_admin/models/models.dart';

import 'helpers.dart';

Map<String, dynamic> _formJson() => {
      'id': 1,
      'created_at': '2026-11-26',
      'status': 'PENDING',
      'brand': {'name': 'Test Apparel', 'address_line1': 'Kozhikode'},
      'customer': customerJson(),
      'agent': {'id': 2, 'username': 'Order Agent'},
      'items': List.generate(
          57,
          (index) => {
                ...orderItemJson(),
                'item': 10,
                'item_name': 'Ordered item ${index + 1}',
              }),
      'total_price': 228000,
      'gst_rate': 5,
    };

void main() {
  setUp(resetTestInfra);

  testSessionWidgets('placing an agent order opens its shareable form',
      (tester) async {
    useTallSurface(tester);
    AppCache.seedSessionForTest({
      'access': 'agent-access',
      'refresh': 'agent-refresh',
      'user': const AuthUser(id: 8, role: 'AGENT', brandId: 4).toJson(),
    });
    ApiClient.setToken('agent-access');
    final container = makeTestContainer();
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    addTearDown(router.dispose);
    OrderDraftSession.start(orderId: 1, customerId: 3);
    addTearDown(OrderDraftSession.clear);
    mockGet('/api/customers/3/', body: customerJson());
    mockGet('/api/orders/1/', body: orderJson());
    mockGet('/api/transports/active/', body: [transportJson()]);
    var autosaves = 0;
    Object? submission;
    ApiClient.dio.interceptors
        .add(InterceptorsWrapper(onRequest: (request, next) {
      if (request.method == 'PATCH' && request.path == '/api/orders/1/') {
        autosaves++;
      }
      if (request.path == '/api/orders/1/place-order/')
        submission = request.data;
      next.next(request);
    }));
    mockPatch('/api/orders/1/');
    mockPost('/api/orders/1/place-order/');
    mockGet('/api/orders/1/invoice/', body: _formJson());

    router.go('/admin/order/new/3');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    final notes = find.byType(TextField);
    await tester.ensureVisible(notes);
    await tester.enterText(notes, 'New delivery instruction');
    await tester.pump();
    await tester.tap(find.text('Place Order'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(autosaves, 0);
    expect(submission, containsPair('notes', 'New delivery instruction'));

    expect(router.routeInformationProvider.value.uri.path,
        '/admin/order/status/1/form');
    expect(find.text('Test Apparel'), findsOneWidget);
    expect(find.text('Order Agent'), findsOneWidget);
    expect(find.text('Showing 6 of 57 lines'), findsOneWidget);
    expect(find.text('₹2,39,400.00'), findsOneWidget);
    expect(find.text('Share PDF'), findsOneWidget);
    await tester.tap(find.text('View all items'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Ordered item 57 (1)'), 500,
        scrollable: find
            .descendant(
              of: find.byType(ListView).hitTestable(),
              matching: find.byType(Scrollable),
            )
            .first);
    expect(find.text('Ordered item 57 (1)'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testSessionWidgets('a lost placement response opens the confirmed order',
      (tester) async {
    useTallSurface(tester);
    seedAdminSession();
    ApiClient.setToken('test-access');
    final container = makeTestContainer();
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    addTearDown(router.dispose);
    OrderDraftSession.start(orderId: 1, customerId: 3);
    addTearDown(OrderDraftSession.clear);
    mockGet('/api/customers/3/', body: customerJson());
    mockGet('/api/orders/1/', body: {...orderJson(), 'status': 'DRAFT'});
    mockGet('/api/transports/active/', body: [transportJson()]);
    var placements = 0;
    ApiClient.dio.interceptors
        .add(InterceptorsWrapper(onRequest: (request, next) {
      if (request.path == '/api/orders/1/place-order/') {
        placements++;
        mockGet('/api/orders/1/', body: {...orderJson(), 'status': 'PENDING'});
        next.reject(DioException(
          requestOptions: request,
          type: DioExceptionType.connectionError,
        ));
        return;
      }
      next.next(request);
    }));

    router.go('/admin/order/new/3');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Place Order'));
    await tester.pumpAndSettle();

    expect(placements, 1);
    expect(router.routeInformationProvider.value.uri.path,
        '/admin/order/status/1');
    expect(OrderDraftSession.orderId, isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testSessionWidgets('a pending cart write blocks placement and a second write',
      (tester) async {
    useTallSurface(tester);
    seedAdminSession();
    ApiClient.setToken('test-access');
    final container = makeTestContainer();
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    addTearDown(router.dispose);
    OrderDraftSession.start(orderId: 1, customerId: 3);
    addTearDown(OrderDraftSession.clear);
    mockGet('/api/customers/3/', body: customerJson());
    mockGet('/api/orders/1/', body: {...orderJson(), 'status': 'DRAFT'});
    mockGet('/api/transports/active/', body: [transportJson()]);
    var placements = 0;
    ApiClient.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (request, next) {
        if (request.path.endsWith('/place-order/')) placements++;
        next.next(request);
      },
    ));
    router.go('/admin/order/new/3');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();

    final original = OrderDraftSession.cartItems!;
    final changed = [
      original.first.copyWith(quantity: original.first.quantity + 1),
      ...original.skip(1),
    ];
    final heldResponse = Completer<List<OrderItem>?>();
    final pending = OrderDraftSession.mutate(
      draftId: 1,
      before: original,
      optimistic: changed,
      write: () => heldResponse.future,
    );
    await tester.pump();
    var secondWrites = 0;
    await OrderDraftSession.mutate(
      draftId: 1,
      before: changed,
      optimistic: original,
      write: () async {
        secondWrites++;
        return original;
      },
    );
    await tester.tap(find.text('Place Order'));
    await tester.pump();
    expect(placements, 0);
    expect(secondWrites, 0);
    expect(OrderDraftSession.cartItems, changed);

    heldResponse.completeError(
        ApiException('Insufficient stock', statusCode: 400));
    await pending;
    await tester.pumpAndSettle();
    expect(find.text('Insufficient stock'), findsOneWidget);
    expect(OrderDraftSession.cartItems, original);
    expect(placements, 0);
  });

  test('embeds the supplied logo in the multipage order form PDF', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final form = OrderForm.fromJson(_formJson());
    expect(form.pieces, 456);
    expect(form.taxPaise, 1140000);
    expect(form.cells(form.order.items.first).last, '4,000.00');
    final logo = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAE'
      'hQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    final bytes = await renderOrderForm(form, logo);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(
        RegExp(r'/Subtype\s*/Image\b').hasMatch(latin1.decode(bytes)), isTrue);
  });
}
