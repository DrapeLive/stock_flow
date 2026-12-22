const agentRouteTemplates = <String>{
  '/admin',
  '/admin/users',
  '/admin/items',
  '/admin/profile',
  '/admin/analytics',
  '/admin/users/customers/:id',
  '/admin/order/new',
  '/admin/order/new/:id',
  '/admin/order/new/:id/scan',
  '/admin/order/new/:id/search',
  '/admin/order/new/:id/pick/:itemId',
  '/admin/order/new/:id/item/:qr',
  '/admin/order/status/:id',
  '/admin/order/status/:id/edit',
  '/admin/order/status/:id/form',
};

bool isAgentRouteTemplateAllowed(String? route) =>
    route != null && agentRouteTemplates.contains(route);

bool isAgentLocationAllowed(String location) {
  final uri = Uri.tryParse(location);
  if (uri == null) return false;
  final path = uri.path;
  final segments =
      path.split('/').where((segment) => segment.isNotEmpty).toList();
  final sharedRoute = agentRouteTemplates.any((template) {
    final routeSegments =
        template.split('/').where((segment) => segment.isNotEmpty).toList();
    if (segments.length != routeSegments.length) return false;
    for (var index = 0; index < segments.length; index++) {
      if (!routeSegments[index].startsWith(':') &&
          routeSegments[index] != segments[index]) {
        return false;
      }
    }
    return true;
  });
  if (sharedRoute) return true;

  final customerId = int.tryParse(uri.queryParameters['customer'] ?? '');
  final ledgerId = int.tryParse(uri.queryParameters['ledger'] ?? '');
  final scopedLedger =
      customerId != null && customerId > 0 && ledgerId != null && ledgerId > 0;
  if (!scopedLedger) return false;
  if (path == '/admin/tally/ledger') return true;
  final voucherPath = RegExp(r'^/admin/tally/voucher/[^/]+$').hasMatch(path);
  final version = int.tryParse(uri.queryParameters['version'] ?? '');
  return voucherPath && version != null && version > 0;
}
