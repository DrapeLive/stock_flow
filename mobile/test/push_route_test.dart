import 'package:flutter_test/flutter_test.dart';

import 'package:stock_flow_admin/core/notifications/push_service.dart';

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
  });
}
