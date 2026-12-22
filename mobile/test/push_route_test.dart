import 'package:flutter_test/flutter_test.dart';

import 'package:stock_flow_admin/core/notifications/push_service.dart';
import 'package:stock_flow_admin/core/router/agent_route_policy.dart';

void main() {
  group('routeForPush', () {
    test('opens order status for order_status payloads', () {
      expect(
        routeForPush({'type': 'order_status', 'order_id': '42'}),
        '/admin/order/status/42',
      );
    });

    test('opens the items list for item assignments', () {
      expect(routeForPush({'type': 'item_assignment'}), '/admin/items');
    });

    test('prefers an explicit route and falls back to the dashboard', () {
      expect(routeForPush({'route': '/admin/analytics'}), '/admin/analytics');
      expect(routeForPush({'type': 'order_status'}), '/admin');
    });

    test('uses shared order navigation for Admin and Agent roles', () {
      final payload = {'type': 'order_status', 'order_id': '42'};
      final adminRoute = routeForPush(payload, role: 'ADMIN');
      final agentRoute = routeForPush(payload, role: 'AGENT');

      expect(adminRoute, '/admin/order/status/42');
      expect(agentRoute, adminRoute);
      expect(isAgentLocationAllowed(agentRoute), isTrue);
    });

    test('keeps Agent item notifications on shared routes', () {
      expect(
        routeForPush({'type': 'item_assignment'}, role: 'AGENT'),
        '/admin/items',
      );
      expect(
        routeForPush({'type': 'item', 'item_id': '7'}, role: 'AGENT'),
        '/admin/items',
      );
      expect(
        routeForPush({'type': 'item', 'item_id': '7'}, role: 'ADMIN'),
        '/admin/items/edit/7',
      );
    });

    test('redirects Agent notifications away from Admin-only routes', () {
      expect(
        routeForPush({'route': '/admin/tally/setup'}, role: 'AGENT'),
        '/admin',
      );
      expect(isAgentLocationAllowed('/admin/order/status/42'), isTrue);
      expect(isAgentLocationAllowed('/admin/tally/setup'), isFalse);
    });

    test('preserves customer-scoped financial navigation for Agents', () {
      expect(
        isAgentLocationAllowed(
          '/admin/tally/ledger?customer=4&ledger=12',
        ),
        isTrue,
      );
      expect(
        isAgentLocationAllowed(
          '/admin/tally/voucher/9?customer=4&ledger=12&version=2',
        ),
        isTrue,
      );
      expect(
        isAgentLocationAllowed(
          '/admin/tally/ledger?customer=0&ledger=12',
        ),
        isFalse,
      );
    });
  });
}
