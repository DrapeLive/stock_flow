/// Helpers for the admin "create order for a customer" flow, mirroring the
/// web app's `orderFlow.ts` and `[qr]/utils.ts`.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/api/api_client.dart';
import '../../core/config/app_config.dart';
import '../../core/utils/perf.dart';
import '../../core/utils/piece_counts.dart';
import '../../data/catalogue_database.dart';
import '../../models/models.dart';
import '../items/catalogue_sync.dart';
import 'local_order_draft.dart';

/// Reads the item and size options from one authorized catalogue publication.
Future<({ItemQR item, Map<String, dynamic>? options, int expiresAt})?>
    retainedOrderItem({String qr = '', int? itemId}) async {
  if (!AppConfig.localCatalogue ||
      ApiClient.commercialRefreshPending ||
      (qr.isEmpty && itemId == null)) return null;
  final owner = CatalogueSync.retainedOwner();
  if (owner == null) return null;
  final revision = ApiClient.commercialReadRevision.value;
  final result = await CatalogueDatabase.instance
      .read(owner, limit: 1, id: itemId, qr: qr)
      .catchError((Object _) => null);
  if (result == null ||
      result.rows.isEmpty ||
      CatalogueSync.retainedOwner() != owner ||
      revision != ApiClient.commercialReadRevision.value ||
      ApiClient.commercialRefreshPending) return null;
  final expiresAt = result.state['expires_at'] as int;
  if (expiresAt <= DateTime.now().millisecondsSinceEpoch) return null;
  final row = result.rows.single;
  final entry = ItemQR.fromJson(row);
  final variant = qr.isEmpty
      ? entry.variants.firstOrNull
      : entry.variants
          .where((v) => v.qrCode?.toLowerCase() == qr.toLowerCase())
          .firstOrNull;
  if (qr.isNotEmpty && variant == null) return null;
  final options = result.state['options'];
  return (
    item: ItemQR(
        id: entry.id,
        name: entry.name,
        type: entry.type,
        price: entry.price,
        description: entry.description,
        variants: entry.variants,
        matchedVariantId: variant?.id),
    options:
        options is String ? jsonDecode(options) as Map<String, dynamic> : null,
    expiresAt: expiresAt,
  );
}

/// Active draft shared by the existing cart, scanner and item picker.
class OrderDraftSession {
  OrderDraftSession._();

  static int? orderId;
  static int? customerId;
  static LocalOrderDraft? local;
  static final cartRevision = ValueNotifier<int>(0);
  static List<OrderItem>? cartItems;
  static String? cartStatus;
  static bool mutating = false;
  static bool refreshNeeded = false;
  static String? mutationError;
  static Object _binding = Object();

  static Future<void> mutate({
    required int draftId,
    required List<OrderItem> before,
    required List<OrderItem> optimistic,
    required Future<List<OrderItem>?> Function() write,
  }) async {
    if (orderId != draftId ||
        mutating ||
        refreshNeeded ||
        ApiClient.commercialRefreshPending) return;
    final binding = _binding;
    final scope = ApiClient.commercialReadRevision.value;
    bool current() =>
        identical(binding, _binding) &&
        scope == ApiClient.commercialReadRevision.value;
    mutating = true;
    mutationError = null;
    cartItems = optimistic;
    Perf.start('tap:order-cart-change', restart: true);
    cartRevision.value++;
    try {
      final confirmed = await write();
      if (!current()) return;
      if (confirmed == null) {
        requireReconciliation();
      } else {
        cartItems = confirmed;
      }
    } catch (error) {
      if (!current()) return;
      final failure = ApiClient.mapError(error);
      final uncertain = failure.isNetwork ||
          failure.statusCode == null ||
          (failure.statusCode ?? 0) >= 500;
      if (!uncertain) cartItems = before;
      if (uncertain || {401, 403, 404, 409}.contains(failure.statusCode)) {
        requireReconciliation(failure);
      } else {
        mutationError = failure.message;
      }
    } finally {
      if (identical(binding, _binding)) {
        mutating = false;
        cartRevision.value++;
      }
    }
  }

  static void requireReconciliation([ApiException? failure]) {
    refreshNeeded = true;
    mutationError = failure?.statusCode == 409 ? failure!.message : null;
    if (!mutating) cartRevision.value++;
  }

  static void replaceCart(List<OrderItem> items, {String? status}) {
    cartItems = items;
    cartStatus = status ?? cartStatus;
    refreshNeeded = false;
  }

  static void _resetCart() {
    _binding = Object();
    cartItems = null;
    cartStatus = null;
    mutating = false;
    refreshNeeded = false;
    mutationError = null;
  }

  static LocalOrderDraft? localFor(int customer) =>
      customer == customerId ? local : null;

  static void startLocal(LocalOrderDraft draft) {
    _resetCart();
    orderId = null;
    customerId = draft.customer.id;
    local = draft;
  }

  static void start({required int orderId, required int customerId}) {
    if (OrderDraftSession.orderId != orderId) _resetCart();
    OrderDraftSession.orderId = orderId;
    OrderDraftSession.customerId = customerId;
    local = null;
  }

  static void clear() {
    _resetCart();
    orderId = null;
    customerId = null;
    local = null;
  }
}

/// Size groups (from the order-creation table) the variant fully covers.
List<String> availableSizeRanges(
  ItemVariantQR? variant,
  String? itemType,
  List<String> orderGroups,
) {
  if (variant == null || itemType == null) return const [];
  final variantSizes =
      variant.sizes.map((s) => s.sizeRange).where((s) => s.isNotEmpty).toSet();
  if (variantSizes.isEmpty) return const [];

  if (itemType == 'gents') {
    for (final range in orderGroups) {
      final rangeSizes = kSizeRangeToSizes[range] ?? const <String>[];
      final rangeSet = rangeSizes.toSet();
      if (rangeSet.length == variantSizes.length &&
          rangeSet.every(variantSizes.contains)) {
        return [range];
      }
    }
    return variantSizes.toList();
  }

  return orderGroups.where((range) {
    final required = kSizeRangeToSizes[range] ?? const <String>[];
    return required.isNotEmpty && required.every(variantSizes.contains);
  }).toList();
}

/// Stock available for [sizeGroup] after subtracting already-added items for
/// the same variant (matching the web `getAvailableStockForSizeGroup`).
int availableStockForSizeGroup(
  ItemVariantQR? variant,
  String? sizeGroup,
  List<({String sizeGroup, int quantity})> reserved,
) {
  if (variant == null || sizeGroup == null) return 0;
  final selectedSizes = kSizeRangeToSizes[sizeGroup] ?? const <String>[];
  if (selectedSizes.isEmpty) return 0;

  final remaining = selectedSizes.map((size) {
    final base = variant.sizes
        .firstWhere((s) => s.sizeRange == size,
            orElse: () => VariantSize(sizeRange: size, stock: 0))
        .stock;
    final reservedForSize = reserved
        .where((r) =>
            (kSizeRangeToSizes[r.sizeGroup] ?? const <String>[]).contains(size))
        .fold<int>(0, (sum, r) => sum + r.quantity);
    return base - reservedForSize;
  }).toList();

  final minRemaining = remaining.reduce((a, b) => a < b ? a : b);
  return minRemaining < 0 ? 0 : minRemaining;
}

/// A set of rows that share item+variant+size group and should be merged.
class OrderMergeGroup {
  const OrderMergeGroup({
    required this.itemName,
    required this.sizeGroup,
    required this.items,
    required this.total,
  });

  final String itemName;
  final String sizeGroup;
  final List<({int id, int quantity})> items;
  final int total;
}

List<OrderMergeGroup> computeDuplicateGroups(List<OrderItem> items) {
  final map = <String, List<OrderItem>>{};
  for (final item in items) {
    if (item.item == null || item.variant == null) continue;
    final key =
        '${item.item!.id}-${item.variant}-${item.sizeGroup}-${item.itemPrice}';
    (map[key] ??= []).add(item);
  }
  final groups = <OrderMergeGroup>[];
  for (final group in map.values) {
    if (group.length < 2) continue;
    groups.add(OrderMergeGroup(
      itemName: group.first.displayName,
      sizeGroup: group.first.sizeGroup ?? '',
      items: [for (final g in group) (id: g.id, quantity: g.quantity)],
      total: group.fold<int>(0, (sum, g) => sum + g.quantity),
    ));
  }
  return groups;
}
