import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_store.dart';
import '../../core/utils/piece_counts.dart';
import '../../data/catalogue_database.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../items/catalogue_sync.dart';

/// Data source for the existing order screens. The stored keys are also used
/// by drafts saved before the screens were unified.
class LocalOrderDraft {
  LocalOrderDraft._(this._owner, this.workspace, this.customer, this._data,
      {String? storedKey})
      : _key = storedKey ?? jsonEncode([_owner, workspace]);

  final String _owner;
  final String workspace;
  final Customer customer;
  final String _key;
  CatalogueRow _data;
  Future<void> _write = Future.value();
  static final _store = CatalogueDatabase.directory;
  static final revision = ValueNotifier<int>(0);
  bool get pending => _data['pending'] == true;
  CatalogueRow get fields => (_data['fields'] as CatalogueRow?) ?? const {};
  List<CatalogueRow> get _lines =>
      (_data['items'] as List).cast<CatalogueRow>();

  bool get sameScope =>
      CatalogueSync.retainedOwner() == _owner &&
      SyncStore.instance.workspace == workspace &&
      !ApiClient.commercialRefreshPending &&
      (ApiClient.workspace == null || ApiClient.workspace == workspace);

  static Future<LocalOrderDraft?> open(Customer customer) async {
    if (!CatalogueSync.ordersEnabled) return null;
    final owner = CatalogueSync.retainedOwner();
    final workspace = SyncStore.instance.workspace;
    if (owner == null || workspace == null) return null;
    final draft = LocalOrderDraft._(owner, workspace, customer, {});
    if (await draft.lease() == null) return null;
    final saved = (await _store.readLocalOrderDrafts(
      owner,
      workspace,
      customer: customer.id,
    )).singleOrNull;
    if (!draft.sameScope) return null;
    if (saved != null) {
      return LocalOrderDraft._(owner, workspace, customer, saved.data,
          storedKey: saved.key);
    }
    return draft
      .._data = {
        'operation': _newOperation(),
        'pending': false,
        'items': <CatalogueRow>[]
      };
  }

  static Future<({List<Order> orders, int? expiresAt})> summaries() async {
    final owner = CatalogueSync.retainedOwner();
    final workspace = SyncStore.instance.workspace;
    const empty = (orders: <Order>[], expiresAt: null);
    if (!CatalogueSync.ordersEnabled || owner == null || workspace == null)
      return empty;
    final saved = await _store.readLocalOrderDrafts(owner, workspace);
    final summaries = <Order>[];
    int? expiresAt;
    for (final entry in saved) {
      if ((entry.data['items'] as List).isEmpty && entry.data['fields'] == null)
        continue;
      final customer =
          await CatalogueSync.directory.retainedCustomer(entry.customer);
      if (customer == null) continue;
      final draft = LocalOrderDraft._(owner, workspace,
          CustomerRepo.fromSelection(customer.row), entry.data,
          storedKey: entry.key);
      if (!draft.sameScope) return empty;
      final items = await draft.items();
      expiresAt = min(expiresAt ?? customer.expiresAt, customer.expiresAt);
      summaries.add(Order(
        id: -entry.customer,
        status: 'DRAFT',
        items: items,
        createdAt: entry.data['saved_at'] as String? ?? '',
        agent: SimpleAgent(
            id: draft.customer.agent, username: draft.customer.agentName),
        customer: SimpleCustomer(id: entry.customer, name: draft.customer.name),
        totalSets: items.fold(0, (sum, line) => sum + line.quantity),
        totalPieces: items.fold(
            0, (sum, line) => sum + line.quantity * (line.pieceCount ?? 1)),
      ));
    }
    return owner == CatalogueSync.retainedOwner() &&
            workspace == SyncStore.instance.workspace
        ? (orders: summaries, expiresAt: expiresAt)
        : empty;
  }

  Future<int?> lease() async {
    if (!sameScope) return null;
    final expiry = await CatalogueSync.directory.customerLease(customer.id);
    return sameScope ? expiry : null;
  }

  Future<void> requireAccess() async {
    if (await lease() == null) {
      throw Exception('Reconnect to refresh access to this customer.');
    }
  }

  static String _newOperation() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  // Resolve QR identities for drafts made by earlier builds, which did not
  // save the variant ID. The line remains usable if that item is unavailable.
  Future<List<OrderItem>> items() async {
    await requireAccess();
    final items = <OrderItem>[];
    for (final (index, line) in _lines.indexed) {
      final qr = line['qr_code'] as String;
      final group = line['size_group'] as String;
      final retained = line['variant_id'] == null
          ? (await products(qr: qr)).firstOrNull
          : null;
      final variant = retained?.variants
          .where((v) => v.qrCode?.toLowerCase() == qr.toLowerCase())
          .firstOrNull;
      items.add(OrderItem(
        id: index + 1,
        variant: line['variant_id'] as int? ?? variant?.id,
        variantQrCode: qr,
        variantImage: line['image'] as String? ?? variant?.image,
        variantDisplayOrder:
            '${line['variant'] ?? variant?.displayOrder ?? ''}',
        itemName: line['name'] as String?,
        itemPrice: '${line['expected_price']}',
        quantity: line['quantity'] as int,
        sizeGroup: group,
        pieceCount: pieceCountFor(group),
      ));
    }
    await requireAccess();
    return items;
  }

  Future<List<ItemStockEntry>> products(
      {String search = '', String qr = '', int? id}) async {
    await requireAccess();
    final saved = await CatalogueDatabase.instance.read(
      _owner,
      limit: qr.isNotEmpty || id != null ? 1 : 80,
      id: id,
      search: search.trim(),
      qr: qr,
    );
    if (!sameScope) throw Exception('The workspace changed.');
    return saved?.rows.map(ItemStockEntry.fromJson).toList() ?? [];
  }

  Future<void> _persist(CatalogueRow Function() update,
      {bool allowPending = false}) {
    final next = _write.then((_) async {
      await requireAccess();
      if (pending && !allowPending) {
        throw Exception('Confirm the previous submission before editing.');
      }
      final data = {
        ..._data,
        ...update(),
        'saved_at': DateTime.now().toIso8601String()
      };
      await _store.saveLocalOrderDraft(_key, customer.id, data);
      _data = data;
      revision.value++;
    });
    _write = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> saveFields(CatalogueRow fields) =>
      _persist(() => {'fields': fields});

  Future<void> remove(int id) => _persist(() => {
        'items': [
          for (final (i, line) in _lines.indexed)
            if (i + 1 != id) line
        ],
      });

  Future<void> saveItem(
          ItemQR item, ItemVariantQR variant, String group, int quantity) =>
      _persist(() {
        final lines = [..._lines];
        final index = lines.indexWhere((line) =>
            '${line['qr_code']}'.toLowerCase() ==
                variant.qrCode!.toLowerCase() &&
            line['size_group'] == group);
        final line = {
          'name': item.name,
          'variant_id': variant.id,
          'variant': variant.displayOrder,
          'image': variant.image,
          'qr_code': variant.qrCode,
          'size_group': group,
          'quantity': quantity,
          'expected_price': item.price,
        };
        if (index >= 0) {
          lines[index] = line;
        } else {
          if (lines.length >= 50)
            throw Exception('An order can contain up to 50 lines.');
          lines.add(line);
        }
        return {'items': lines};
      });

  Future<int> submit() async {
    if (ApiClient.workspace != workspace) {
      throw Exception(
          'Reconnect and refresh the order workspace before placing the order.');
    }
    await _persist(() {
      final original = (jsonDecode(_key) as List)[1];
      if (pending &&
          (_data['submission_workspace'] ?? original) != workspace) {
        throw Exception(
            'This draft has an unconfirmed submission from an earlier workspace revision.');
      }
      return {'pending': true, 'submission_workspace': workspace};
    }, allowPending: true);
    try {
      final result = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/orders/submit-local-draft/',
        options: ApiClient.pinWorkspace(workspace),
        data: {
          'customer': customer.id,
          'operation': _data['operation'],
          ...fields,
          'items': [
            for (final line in _lines)
              {
                for (final key in const [
                  'qr_code',
                  'size_group',
                  'expected_price',
                  'quantity'
                ])
                  key: line[key]
              },
          ],
        },
      );
      final id = result.data?['order_id'];
      if (id is! int) throw StateError('Unconfirmed order');
      await _store.removeLocalOrderDraft(_key, customer.id);
      revision.value++;
      return id;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      final problem = error.response?.data;
      // A previous committed UUID must never be edited or assigned a new payload.
      final canRevise = problem is Map &&
          (status == 400 &&
                  !problem.containsKey('workspace') &&
                  (problem.containsKey('items') || problem.containsKey('customer')) ||
              status == 409 &&
                  (const {'order_price_changed', 'order_stock_insufficient'}
                          .contains(problem['code']) ||
                      problem['current_price'] != null ||
                      problem['out_of_stock_items'] is List));
      if (canRevise && sameScope) {
        await _persist(() => {'pending': false}, allowPending: true);
        final price = problem is Map ? problem['current_price'] : null;
        if (price != null) {
          throw Exception(
              'The price of line ${problem['line']} changed to ₹$price. Open the item and save it at the current price.');
        }
        throw ApiClient.mapError(error);
      }
      throw Exception(
          'Submission is unconfirmed. Reconnect and use Place Order to check the same submission.');
    }
  }
}
