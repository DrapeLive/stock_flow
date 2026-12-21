import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/features/analytics/analytics_screen.dart';
import 'package:stock_flow_admin/features/auth/login_screen.dart';
import 'package:stock_flow_admin/features/bulk_import/bulk_import_screen.dart';
import 'package:stock_flow_admin/features/dashboard/dashboard_screen.dart';
import 'package:stock_flow_admin/features/items/item_wizard_screen.dart';
import 'package:stock_flow_admin/features/items/items_screen.dart';
import 'package:stock_flow_admin/features/items/ordered_items_screen.dart';
import 'package:stock_flow_admin/features/items/qr_print_select_screen.dart';
import 'package:stock_flow_admin/features/orders/order_create_customer_screen.dart';
import 'package:stock_flow_admin/features/orders/order_create_item_screen.dart';
import 'package:stock_flow_admin/features/orders/order_create_screen.dart';
import 'package:stock_flow_admin/features/orders/order_flow_utils.dart';
import 'package:stock_flow_admin/features/orders/order_status_screen.dart';
import 'package:stock_flow_admin/features/profile/profile_screen.dart';
import 'package:stock_flow_admin/features/summary/summary_screen.dart';
import 'package:stock_flow_admin/features/users/agent_detail_screen.dart';
import 'package:stock_flow_admin/features/users/customer_detail_screen.dart';
import 'package:stock_flow_admin/features/users/users_screen.dart';
import 'package:stock_flow_admin/providers.dart';

import 'helpers.dart';

void main() {
  late ProviderContainer container;

  setUp(() async {
    await resetTestInfra();
    container = makeTestContainer();
    addTearDown(container.dispose);
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
  }

  group('login', () {
    testSessionWidgets('renders and validates empty fields', (tester) async {
      useTallSurface(tester);
      await pumpScreen(tester, const LoginScreen(), container);
      await settle(tester);

      expect(find.text('XL Apparals'), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);

      await tester.tap(find.text('Sign in'));
      await settle(tester);

      expect(find.text('Email is required'), findsOneWidget);
      expect(find.text('Password is required'), findsOneWidget);
    });

    testSessionWidgets('successful admin login updates the session', (tester) async {
      useTallSurface(tester);
      mockPost('/api/auth/login/', body: loginResponseJson());

      await pumpScreen(tester, const LoginScreen(), container);
      await settle(tester);

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'admin@xlapparals.in');
      await tester.enterText(fields.at(1), 'secret');
      await tester.tap(find.text('Sign in'));
      await settle(tester);

      expect(container.read(sessionProvider)?.user.role, 'ADMIN');
      expect(container.read(sessionProvider)?.access, 'mock-access-token');
    });

    testSessionWidgets('an ambiguous sign-in rejection does not blame the password',
        (tester) async {
      useTallSurface(tester);
      dioAdapter.onPost(
        '/api/auth/login/',
        (server) => server.reply(401, {'error': 'Invalid email or password'}),
        data: Matchers.any,
      );
      await pumpScreen(tester, const LoginScreen(), container);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'agent@fixture.invalid');
      await tester.enterText(fields.at(1), 'fixture-password');
      await tester.tap(find.text('Sign in'));
      await settle(tester);

      expect(find.text('Email or password not accepted'), findsOneWidget);
      expect(find.text('Wrong password'), findsNothing);
      expect(container.read(sessionProvider), isNull);
    });
  });

  group('admin screens render with mocked data', () {
    testSessionWidgets('UsersScreen customers tab', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/customers/', query: const {
        'page': 1,
        'page_size': 50
      }, body: {
        'count': 1,
        'next': null,
        'previous': null,
        'results': [customerJson()],
      });

      await pumpScreen(tester, const UsersScreen(), container);
      await settle(tester);

      expect(find.text('Customers'), findsWidgets);
      expect(find.text('XL Fashions'), findsOneWidget);
    });

    testSessionWidgets('customer search debounces the live fallback',
        (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/customers/',
          query: const {'page': 1, 'page_size': 50},
          body: {'count': 1, 'results': [customerJson()]});
      mockGet('/api/customers/',
          query: const {'page': 1, 'page_size': 50, 'search': 'final'},
          body: {
            'count': 1,
            'results': [
              {...customerJson(), 'name': 'Final customer'},
            ],
          });
      await pumpScreen(tester, const UsersScreen(), container);
      await settle(tester);

      final field = find.byType(TextField).first;
      await tester.enterText(field, 'older');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(field, 'final');
      await tester.pump(const Duration(milliseconds: 399));
      expect(find.text('XL Fashions'), findsOneWidget);
      expect(find.text('Final customer'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      await settle(tester);
      expect(find.text('Final customer'), findsOneWidget);
    });

    testSessionWidgets('Agents shows current client counts after assignment changes',
        (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      await tester.runAsync(() async {
        await AppCache.prefs.put('adminUsersActiveTab', 'Agents');
        await AppCache.write('agents', 'all', [
          {...agentJson(), 'total_customers': 0},
        ]);
      });
      mockGet('/api/agents/', body: [
        {...agentJson(), 'total_customers': 74},
      ]);

      await pumpScreen(tester, const UsersScreen(), container);
      await settle(tester);
      expect(find.text('74'), findsOneWidget);

      mockGet('/api/agents/', body: [
        {...agentJson(), 'total_customers': 75},
      ]);
      SyncSignals.instance.agents.value++;
      await settle(tester);
      expect(find.text('75'), findsOneWidget);
      expect(find.text('74'), findsNothing);
    });

    testSessionWidgets('SummaryScreen computes and renders stats', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/items/stock-list/', body: [stockEntryJson()]);

      await pumpScreen(tester, const SummaryScreen(), container);
      await settle(tester);

      expect(find.text('Inventory Summary'), findsOneWidget);
      expect(find.text('ITEM-A'), findsOneWidget);
    });

    testSessionWidgets('AnalyticsScreen renders KPI cards', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/dashboard/analytics/',
          query: {'from': Matchers.any, 'to': Matchers.any},
          body: analyticsJson());

      await pumpScreen(tester, const AnalyticsScreen(), container);
      await settle(tester);

      expect(find.text('Analytics'), findsOneWidget);
    });

    testSessionWidgets('ItemsScreen renders inventory', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      seedItemStore([stockEntryJson()]);
      mockItemSync();
      mockGet('/api/orders/order-items/unpacked/', body: [unpackedJson()]);
      mockGet('/api/items/size-ranges', body: sizeRangesJson());

      await pumpScreen(tester, const ItemsScreen(), container);
      await settle(tester);

      expect(find.text('Inventory'), findsOneWidget);
      expect(find.text('ITEM-A'), findsWidgets);
    });

    testSessionWidgets('DashboardScreen loads orders + side lists', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      _mockDashboard();

      await pumpScreen(tester, const DashboardScreen(), container);
      await settle(tester);

      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.text('ORDERS'), findsOneWidget);
      expect(find.text('XL Fashions'), findsWidgets);
      expect(find.text('Unpacked'), findsWidgets);
    });

    testSessionWidgets('OrderStatusScreen loads order + transports', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/orders/1/', body: orderJson());
      mockGet('/api/orders/1/logs/', body: const <Map<String, dynamic>>[]);
      mockGet('/api/transports/active/', body: [transportJson()]);

      await pumpScreen(tester, const OrderStatusScreen(orderId: 1), container);
      await settle(tester);

      expect(find.text('Order #1'), findsOneWidget);
      expect(find.text('XL Fashions'), findsWidgets);
    });

    testSessionWidgets('OrderStatusScreen coalesces overlapping refresh signals',
        (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      var requests = 0;
      dioAdapter.onGet('/api/orders/1/', (server) {
        server.replyCallback(200, (_) {
          requests++;
          return orderJson();
        }, delay: const Duration(milliseconds: 300));
      });
      mockGet('/api/transports/active/', body: [transportJson()]);

      await pumpScreen(tester, const OrderStatusScreen(orderId: 1), container);
      SyncSignals.instance.orderDetails.value = {1};
      SyncSignals.instance.orderDetails.value = {};
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
      expect(requests, 1);
      expect(find.text('Order #1'), findsOneWidget);

      SyncSignals.instance.orderDetails.value = {1};
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
      expect(requests, 2);
    });

    testSessionWidgets('CustomerDetailScreen loads customer + orders', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/customers/3/', body: customerJson());
      mockGet('/api/agents/', body: [agentJson()]);
      mockGet('/api/orders/',
          query: const {'customer': 3, 'page': 1, 'page_size': 50},
          body: paginatedOrderJson());

      await pumpScreen(
          tester, const CustomerDetailScreen(customerId: 3), container);
      await settle(tester);

      expect(find.text('Customer Profile'), findsOneWidget);
      expect(find.text('XL Fashions'), findsWidgets);
      expect(find.text('Maharashtra'), findsWidgets);
      expect(find.text('REGULAR'), findsOneWidget);
    });

    testSessionWidgets(
        'customer and linked ledger stay visible when order history is held',
        (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/customers/3/', body: {
        ...customerJson(),
        'tally_ledger': 19,
        'tally_group': {'id': 1},
      });
      mockGet('/api/agents/', status: 403);
      mockGet('/api/orders/',
          status: 403,
          query: const {'customer': 3, 'page': 1, 'page_size': 50});

      await pumpScreen(
          tester, const CustomerDetailScreen(customerId: 3, profileOnly: true), container);
      await settle(tester);

      expect(find.text('Customer Profile'), findsOneWidget);
      expect(find.text('Open Tally ledger'), findsOneWidget);
      expect(find.text('Order history unavailable'), findsOneWidget);
      expect(find.text('Customer not found.'), findsNothing);
    });

    testSessionWidgets('only a missing customer response shows customer not found',
        (tester) async {
      seedAdminSession();
      mockGet('/api/customers/3/', status: 403);
      await pumpScreen(
          tester, const CustomerDetailScreen(customerId: 3), container);
      await settle(tester);
      expect(find.text('Could not load customer'), findsOneWidget);

      mockGet('/api/customers/3/', status: 404);
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(find.text('Customer not found.'), findsOneWidget);
    });

    testSessionWidgets('AgentDetailScreen loads agent + variants', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/agents/2/', body: agentJson());
      mockGet('/api/agents/', body: [agentJson()]);
      mockGet('/api/items/variants/all/', body: [variantAllJson()]);

      await pumpScreen(tester, const AgentDetailScreen(agentId: 2), container);
      await settle(tester);

      expect(find.text('Agent Profile'), findsOneWidget);
    });

    testSessionWidgets('AgentDetailScreen renders real payloads', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/agents/2/', body: agentDetailJson());
      mockGet('/api/agents/', body: [agentDetailJson()]);
      mockGet('/api/items/variants/all/', body: [variantAllRealJson()]);

      await pumpScreen(tester, const AgentDetailScreen(agentId: 2), container);
      await settle(tester);

      expect(find.text('Agent Profile'), findsOneWidget);
      expect(find.textContaining('00001'), findsWidgets);
    });

    testSessionWidgets('ProfileScreen renders from session', (tester) async {
      useTallSurface(tester);
      seedAdminSession();

      await pumpScreen(tester, const ProfileScreen(), container);
      await settle(tester);

      expect(find.text('admin'), findsNWidgets(2));
      expect(find.text('ADMIN'), findsOneWidget);
    });

    testSessionWidgets('BulkImportScreen renders upload UI', (tester) async {
      useTallSurface(tester);
      seedAdminSession();

      await pumpScreen(tester, const BulkImportScreen(), container);
      await settle(tester);

      expect(find.text('Bulk Import'), findsOneWidget);
      expect(find.textContaining('Download Template'), findsOneWidget);
    });

    testSessionWidgets('ItemWizardScreen renders step 1', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/items/size-ranges', body: sizeRangesJson());

      await pumpScreen(tester, const ItemWizardScreen(), container);
      await settle(tester);

      expect(find.text('Item Details'), findsOneWidget);
    });

    testSessionWidgets('OrderedItemsScreen renders item requirements', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/items/customer-requirements/',
          query: const {'item_id': 10}, body: customerRequirementsJson());

      await pumpScreen(tester, const OrderedItemsScreen(itemId: 10), container);
      await settle(tester);

      expect(find.text('ITEM-A'), findsWidgets);
    });

    testSessionWidgets('QrPrintSelectScreen renders item picker', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/items/stock-list/', body: [stockEntryJson()]);

      await pumpScreen(tester, const QrPrintSelectScreen(), container);
      await settle(tester);

      expect(find.text('Print QR labels'), findsOneWidget);
      expect(find.text('ITEM-A'), findsWidgets);
    });

    testSessionWidgets('OrderEditScreen (editOrderId) renders edit cart',
        (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/orders/1/', body: orderJson());
      mockGet('/api/customers/3/', body: customerJson());

      await pumpScreen(
          tester, OrderCreateScreen(customerId: 0, editOrderId: 1), container);
      await settle(tester);

      expect(find.text('Edit Order'), findsOneWidget);
    });
  });

  group('admin create-order flow', () {
    testSessionWidgets('OrderCreateCustomerScreen lists customers', (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      mockGet('/api/customers/', query: const {
        'page': 1,
        'page_size': 20
      }, body: {
        'count': 1,
        'next': null,
        'previous': null,
        'results': [customerJson()],
      });

      await pumpScreen(tester, const OrderCreateCustomerScreen(), container);
      await settle(tester);

      expect(find.text('Create Order'), findsOneWidget);
      expect(find.text('XL Fashions'), findsOneWidget);
    });

    testSessionWidgets('OrderCreateScreen shows draft details + items',
        (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      OrderDraftSession.start(orderId: 1, customerId: 3);
      addTearDown(OrderDraftSession.clear);
      mockGet('/api/customers/3/', body: customerJson());
      mockGet('/api/orders/1/', body: orderJson());
      mockGet('/api/transports/active/', body: [transportJson()]);

      await pumpScreen(
          tester, const OrderCreateScreen(customerId: 3), container);
      await settle(tester);

      expect(find.text('Order Details'), findsOneWidget);
      expect(find.text('XL Fashions'), findsWidgets);
      expect(find.textContaining('ITEM-A'), findsWidgets);
      expect(find.text('Place Order'), findsOneWidget);
    });

    testSessionWidgets('OrderCreateScreen shows expired state without a session',
        (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      OrderDraftSession.clear();

      await pumpScreen(
          tester, const OrderCreateScreen(customerId: 3), container);
      await settle(tester);

      expect(find.text('Order unavailable'), findsOneWidget);
      expect(find.text('Start new order'), findsOneWidget);
    });

    testSessionWidgets('OrderCreateItemScreen opens in edit mode when item exists',
        (tester) async {
      useTallSurface(tester);
      seedAdminSession();
      OrderDraftSession.start(orderId: 1, customerId: 3);
      addTearDown(OrderDraftSession.clear);
      mockGet('/api/items/by-qr/', query: const {
        'qr_code': 'QRONE'
      }, body: {
        'id': 10,
        'name': 'ITEM-A',
        'type': 'gents',
        'price': '500',
        'description': 'Test item',
        'matched_variant_id': 100,
        'variants': [
          {
            'id': 100,
            'qr_code': 'QRONE',
            'image': '',
            'display_order': '1',
            'sizes': [
              {'size_range': 'S', 'stock': 5},
              {'size_range': 'M,L,XL', 'stock': 5},
            ],
          },
        ],
      });
      mockGet('/api/orders/1/', body: orderJson());
      mockGet('/api/items/size-ranges', body: sizeRangesJson());

      await pumpScreen(tester,
          const OrderCreateItemScreen(customerId: 3, qr: 'QRONE'), container);
      await settle(tester);

      expect(find.text('Edit Item'), findsOneWidget);
      expect(find.text('ITEM-A'), findsOneWidget);
      expect(find.text('Update Item'), findsOneWidget);
    });
  });
}

void _mockDashboard() {
  mockGet('/api/agents/', body: [agentJson()]);
  mockGet('/api/customers/', query: const {
    'page': 1,
    'page_size': 50
  }, body: {
    'count': 1,
    'next': null,
    'previous': null,
    'results': [customerJson()],
  });
  mockGet('/api/orders/my-viewed-ids/', body: [1]);
  mockGet('/api/orders/order-ids/', body: [
    {'id': 1, 'status': 'PENDING'},
  ]);
  mockGet('/api/orders/',
      query: const {
        'page': 1,
        'page_size': 50,
        'status': ['PENDING']
      },
      body: paginatedOrderJson());
}
