class SyncEvent {
  const SyncEvent({
    required this.eventId,
    required this.sequence,
    required this.entity,
    required this.entityId,
    required this.action,
    required this.scope,
  });

  final String eventId;
  final int sequence;
  final String entity;
  final int? entityId;
  final String action;
  final String scope;

  bool get isRemoval => action == 'deleted' || action == 'invalidated';

  bool get touchesItems =>
      entity == 'item' ||
      entity == 'item_variant' ||
      entity == 'inventory' ||
      entity == 'agent_item' ||
      entity == 'catalogue_access';

  static SyncEvent? tryParse(Map<String, dynamic> json) {
    final eventId = json['event_id'];
    final sequence = json['sequence'];
    final entity = json['entity'];
    if (eventId is! String || eventId.isEmpty) return null;
    if (sequence is! num || sequence < 0) return null;
    if (entity is! String || entity.isEmpty) return null;
    final rawId = json['entity_id'];
    final entityId = rawId is num
        ? rawId.toInt()
        : int.tryParse(rawId?.toString() ?? '');
    return SyncEvent(
      eventId: eventId,
      sequence: sequence.toInt(),
      entity: entity,
      entityId: entityId,
      action: (json['action'] ?? '').toString(),
      scope: (json['scope'] ?? 'company').toString(),
    );
  }
}
