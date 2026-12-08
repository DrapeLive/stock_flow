const tallyIncidentsPath = '/admin/profile/tally/incidents';

String tallyDeliveryLabel(Map row) => switch (row['state']) {
      'PENDING' => 'Awaiting delivery',
      'PROCESSING' => 'Processing',
      'ACCEPTED' => 'Accepted by notification service',
      'RETRY' => 'Retry scheduled',
      'EXHAUSTED' => 'Retry exhausted',
      'PERMANENT' => row['failure'] == 'endpoint_invalid'
          ? 'Invalid endpoint'
          : 'Rejected by notification service',
      'REVOKED' => 'Recipient no longer authorized',
      'SUPPRESSED' => 'Suppressed',
      'SUPERSEDED' => 'Superseded',
      _ => 'Unavailable',
    };
final _incidentId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

bool isTallyIncidentId(Object? value) =>
    value is String && _incidentId.hasMatch(value);

String? tallyDiagnosticDestination(Map<String, dynamic> finding) {
  final entity = finding['entity_id'];
  return switch (finding['destination']) {
    'connector' => '/admin/profile/tally',
    'sync' => '/admin/profile/tally/status',
    'accounting' => '/admin/profile/tally/accounting',
    'customers' => '/admin/profile/tally/mapping',
    'ledgers' => '/admin/profile/tally/ledgers',
    'stock' => '/admin/profile/tally/stock',
    'financial' => '/admin/tally',
    'invoice'
        when finding['entity_type'] == 'invoice' &&
            entity is int &&
            entity > 0 =>
      '/admin/invoice/$entity',
    'orders'
        when finding['entity_type'] == 'order' && entity is int && entity > 0 =>
      '/admin/order/status/$entity',
    _ => null,
  };
}
