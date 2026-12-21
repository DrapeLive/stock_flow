import 'dart:async';
import 'dart:convert';
import 'dart:math' show max, min;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/api/api_client.dart';
import '../core/cache/app_cache.dart';
import '../core/config/app_config.dart';
import '../core/sync/ledger_mirror.dart';
import '../core/sync/sync_signals.dart';
import '../core/sync/sync_store.dart';
import '../features/items/item_sync_service.dart';
import '../features/items/catalogue_sync.dart';
import '../models/models.dart';

/// Converts raw JSON lists into typed models.
List<T> _fromList<T>(dynamic data, T Function(Map<String, dynamic>) map) =>
    asList(data, (e) => map((e as Map).cast<String, dynamic>()));

List<int> _ints(dynamic data) {
  if (data is! List) return <int>[];
  return data
      .map((e) => e is num ? e.toInt() : int.parse(e.toString()))
      .toList();
}

Map<String, dynamic> _asMap(dynamic data) =>
    (data as Map).cast<String, dynamic>();

/// API repositories mirroring `frontend/lib/api/*`.
///
/// Read paths are wrapped with the offline-aware cache (see [AppCache]);
/// every write invalidates the affected cache namespaces.
final class Repositories {
  Repositories({
    AuthRepo? auth,
    OrderRepo? order,
    ItemRepo? item,
    CustomerRepo? customer,
    AgentRepo? agent,
    TransportRepo? transport,
    DashboardRepo? dashboard,
    TallyRepo? tally,
    DispatchInvoiceRepo? invoice,
  })  : auth = auth ?? AuthRepo(),
        order = order ?? OrderRepo(),
        item = item ?? ItemRepo(),
        customer = customer ?? CustomerRepo(),
        agent = agent ?? AgentRepo(),
        transport = transport ?? TransportRepo(),
        dashboard = dashboard ?? DashboardRepo(),
        tally = tally ?? TallyRepo(),
        invoice = invoice ?? DispatchInvoiceRepo();

  final AuthRepo auth;
  final OrderRepo order;
  final ItemRepo item;
  final CustomerRepo customer;
  final AgentRepo agent;
  final TransportRepo transport;
  final DashboardRepo dashboard;
  final TallyRepo tally;
  final DispatchInvoiceRepo invoice;
}

final Repositories repos = Repositories();

// ---------------------------------------------------------------------------
// Auth
// ---------------------------------------------------------------------------

class AuthRepo {
  /// Accepts the administrator and agent accounts supported by StockFlow.
  Future<Session> login(String login, String password) async {
    try {
      final res = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/auth/login/',
        data: {
          'email': login,
          'username': login,
          'password': password,
          if (AppConfig.rotatingSessions) 'session_mode': 'rotating',
        },
      );
      final data = res.data ?? const <String, dynamic>{};
      final role = data['role']?.toString().toUpperCase() ?? '';
      if (!const {'ADMIN', 'AGENT'}.contains(role)) {
        throw ApiException('Sign in with a StockFlow administrator or agent account.');
      }
      final user = AuthUser(
        id: (data['user_id'] as num?)?.toInt() ?? 0,
        role: role,
        username: data['username'] as String?,
        email: data['email'] as String?,
        business: data['business'] as String?,
        brandId: (data['brand_id'] as num?)?.toInt(),
        isSuperuser: data['is_superuser'] == true,
      );
      return Session(
        access: (data['access'] ?? '').toString(),
        refresh: (data['refresh'] ?? '').toString(),
        user: user,
      );
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<({String access, String refresh})> renew(String refresh) async {
    try {
      final response = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/auth/refresh/',
        data: {'refresh': refresh},
      );
      final data = response.data!;
      return (
        access: data['access'] as String,
        refresh: data['refresh'] as String
      );
    } catch (error) {
      throw ApiClient.mapError(error);
    }
  }

  Future<AuthUser> profile() async {
    try {
      final res =
          await ApiClient.dio.get<Map<String, dynamic>>('/api/auth/profile/');
      return AuthUser.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> forgotPassword(String email) async {
    try {
      await ApiClient.dio
          .post('/api/auth/forgot-password/', data: {'email': email});
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> resetPassword(String token, String password) async {
    try {
      await ApiClient.dio.post(
        '/api/auth/reset-password/',
        data: {'token': token, 'password': password},
      );
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Verifies the admin PIN via `/api/auth/verify-pin/` (same PIN used for
  /// destructive actions) without deleting anything.
  Future<void> verifyPin(String pin) async {
    try {
      await ApiClient.dio.post('/api/auth/verify-pin/', data: {'pin': pin});
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }
}

// ---------------------------------------------------------------------------
// Orders
// ---------------------------------------------------------------------------

class OrderFilters {
  const OrderFilters({
    this.page = 1,
    this.pageSize = 50,
    this.search,
    this.fromDate,
    this.toDate,
    this.agent,
    this.customer,
    this.statuses = const [],
  });

  final int page;
  final int pageSize;
  final String? search;
  final String? fromDate;
  final String? toDate;
  final int? agent;
  final int? customer;
  final List<String> statuses;

  Map<String, dynamic> toQuery() => {
        'page': page,
        'page_size': pageSize,
        if (search != null && search!.isNotEmpty) 'search': search,
        if (fromDate != null && fromDate!.isNotEmpty) 'from_date': fromDate,
        if (toDate != null && toDate!.isNotEmpty) 'to_date': toDate,
        if (agent != null) 'agent': agent,
        if (customer != null) 'customer': customer,
        if (statuses.isNotEmpty) 'status': statuses,
      };

  String cacheKey() => jsonEncode(toQuery());
}

class OrderRepo {
  Future<Paginated<Order>> getAll(
    OrderFilters filters, {
    bool forceRefresh = false,
  }) async {
    Map<String, dynamic> data;
    Future<dynamic> fetch() async {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/orders/',
        queryParameters: {...filters.toQuery(), if (CatalogueSync.ordersEnabled) 'history': '1'},
      );
      return res.data;
    }

    if (CatalogueSync.ordersEnabled) {
      final revision = ApiClient.commercialReadRevision.value;
      final result = _asMap(await fetch());
      if (revision != ApiClient.commercialReadRevision.value) {
        throw ApiException('Refresh the commercial workspace before retrying.',
            statusCode: 409);
      }
      return Paginated.fromJson(result, Order.fromJson);
    }

    try {
      // Short TTL: any order write (local or via sync events) invalidates the
      // whole namespace, so within the TTL the cache is provably fresh.
      data = _asMap(await (forceRefresh
          ? AppCache.networkFirst('orders', filters.cacheKey(), fetch)
          : AppCache.staleWhileRevalidate(
              'orders',
              filters.cacheKey(),
              fetch,
              ttl: const Duration(seconds: 60),
            )));
    } catch (error) {
      if (!AppCache.isNetworkFailure(error)) rethrow;
      final mirror = SyncStore.instance.page('order');
      if (mirror == null || !_isDefaultOrderPage(filters)) rethrow;
      return Paginated.fromJson(mirror, Order.fromJson);
    }
    if (_isDefaultOrderPage(filters)) {
      for (final row in asList(data['results'], _asMap)) {
        final id = (row['id'] as num?)?.toInt();
        if (id != null) await SyncStore.instance.save('order', id, row);
      }
    }
    return Paginated.fromJson(data, Order.fromJson);
  }

  static bool _isDefaultOrderPage(OrderFilters filters) =>
      filters.page == 1 &&
      filters.search == null &&
      filters.fromDate == null &&
      filters.toDate == null &&
      filters.agent == null &&
      filters.customer == null &&
      filters.statuses.isEmpty;

  Future<Order> getOne(int id, {bool retainDetail = false}) async {
    final workspace = ApiClient.workspace;
    bool scopeChanged() =>
        workspace != null && workspace != ApiClient.workspace;
    final retain =
        retainDetail && CatalogueSync.ordersEnabled && workspace != null;
    final detailRevision = CatalogueSync.orders.orderDetailRevision;
    Map<String, dynamic> data;
    Future<Map<String, dynamic>?> fetch() async {
      final path = '/api/orders/$id/';
      return (retain
              ? await ApiClient.getCommercial<Map<String, dynamic>>(path,
                  workspace: workspace, queryParameters: const {'retain': '1'})
              : await ApiClient.dio.get<Map<String, dynamic>>(path))
          .data;
    }

    try {
      data = _asMap(await (CatalogueSync.ordersEnabled
          ? fetch()
          : AppCache.networkFirst('order', '$id', fetch)));
    } catch (error) {
      if (retain &&
          [401, 403, 404, 409].contains(ApiClient.mapError(error).statusCode)) {
        try {
          await CatalogueSync.orders.invalidateOrderDetail(id);
        } catch (_) {}
      }
      if (CatalogueSync.ordersEnabled ||
          !AppCache.isNetworkFailure(error) ||
          scopeChanged()) {
        rethrow;
      }
      final mirror = SyncStore.instance.read('order', id);
      if (mirror == null) rethrow;
      return Order.fromJson(mirror);
    }
    if (scopeChanged()) {
      throw ApiException('Refresh the commercial workspace before retrying.',
          statusCode: 409);
    }
    if (retain && data['retained_detail'] is Map<String, dynamic>) {
      unawaited(CatalogueSync.orders
          .saveOrderDetail(data['retained_detail'] as Map<String, dynamic>, id,
              detailRevision)
          .catchError((Object _) {}));
    }
    if (!CatalogueSync.ordersEnabled) {
      await SyncStore.instance.save('order', id, data);
    }
    return Order.fromJson(data);
  }

  /// Creates a DRAFT order for a customer. Admins must send the customer's
  /// assigned [agent] — the backend validates it (mirrors `orderApi.create`).
  Future<Order> create({
    required int customer,
    required int agent,
    Options? workspace,
  }) async {
    final request = workspace ?? ApiClient.pinWorkspace(ApiClient.workspace);
    try {
      final res = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/orders/',
        options: request,
        data: {'customer': customer, 'status': 'DRAFT', 'agent': agent},
      );
      final order = Order.fromJson(_asMap(res.data));
      await AppCache.prefs.put(
        'draft-workspace:${order.id}',
        request.extra?['commercialWorkspace'] ?? '',
      );
      await _invalidateOrders();
      return order;
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Options? _draftWorkspace(int orderId) {
    final stored = AppCache.prefJson('draft-workspace:$orderId');
    if (stored is! String) return null;
    return ApiClient.pinWorkspace(stored.isEmpty ? null : stored);
  }

  /// Adds a scanned variant to a DRAFT order (mirrors `orderApi.addItem`).
  Future<OrderItem?> addItem(
    int orderId, {
    required String qrCode,
    required int quantity,
    required String sizeGroup,
    bool expectedAbsent = false,
    String? expectedStatus,
  }) async {
    try {
      final response = await ApiClient.dio.post(
        '/api/orders/$orderId/add-item/',
        options: _draftWorkspace(orderId),
        data: {
          'qr_code': qrCode,
          'quantity': quantity,
          'size_group': sizeGroup,
          if (expectedAbsent) 'expected_absent': true,
          if (expectedStatus != null) 'expected_status': expectedStatus,
        },
      );
      await _invalidateOrders();
      final item = (response.data as Map?)?['item'];
      return item is Map<String, dynamic> ? OrderItem.fromJson(item) : null;
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Places a DRAFT order. Stock is deducted here, so item caches are also
  /// invalidated (mirrors `orderApi.placeOrder`).
  Future<void> place(
    int orderId, {
    String? expectedDeliveryDate,
    int? preferredTransport,
    String? notes,
    int? detailsRevision,
    bool mergeDuplicates = false,
  }) async {
    try {
      await ApiClient.dio.post(
        '/api/orders/$orderId/place-order/',
        options: _draftWorkspace(orderId),
        data: {
          'expected_delivery_date': expectedDeliveryDate,
          'preferred_transport': preferredTransport,
          'notes': notes,
          if (detailsRevision != null) 'details_revision': detailsRevision,
          if (mergeDuplicates) 'merge_duplicates': true,
        },
      );
      await _invalidateOrders();
      await AppCache.invalidate('items');
      await AppCache.invalidate('item');
      await AppCache.invalidate('summary');
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Abandoned agent drafts awaiting admin review: DRAFT, agent-owned,
  /// non-empty, created within the last 30 minutes. Each order carries the
  /// server-derived `expiresAt` (see `AdminDraftOrderSerializer`).
  ///
  /// Deliberately NOT cached: the window is 30 minutes, so a stale cache
  /// would show drafts the server has already expired, accepted or rejected
  /// elsewhere. The banner and the Drafts tab share one call site
  /// (`DashboardScreen._loadDrafts`).
  Future<Paginated<Order>> getAdminDrafts() async {
    try {
      final res = await ApiClient.dio
          .get<Map<String, dynamic>>('/api/orders/admin-drafts/');
      return Paginated.fromJson(_asMap(res.data), Order.fromJson);
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// The signed-in admin's own drafts, including empty drafts that can be
  /// resumed from the dashboard. This is intentionally a fresh request.
  Future<Paginated<Order>> getOwnDrafts() async {
    try {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/orders/',
        queryParameters: {'status': 'DRAFT', 'page_size': 200},
      );
      return Paginated.fromJson(_asMap(res.data), Order.fromJson);
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Accepts an abandoned draft with the admin PIN.
  Future<void> acceptDraft(int orderId, String pin) async {
    try {
      await ApiClient.dio.post(
        '/api/orders/$orderId/admin-accept-draft/',
        data: {'pin': pin},
      );
      await _invalidateOrders();
      await AppCache.invalidate('items');
      await AppCache.invalidate('item');
      await AppCache.invalidate('summary');
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Rejects an abandoned draft with the admin PIN; the backend deletes the
  /// order and notifies the agent "Draft Discarded".
  Future<void> rejectDraft(int orderId, String pin) async {
    try {
      await ApiClient.dio.post(
        '/api/orders/$orderId/admin-reject-draft/',
        data: {'pin': pin},
      );
      await _invalidateOrders();
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Reads the status out of an edit-flow response, falling back to a
  /// `GET /api/orders/<id>/` for a backend that answers without one.
  Future<String> _editStatus(dynamic data, int orderId) async {
    final status = data is Map ? data['status'] : null;
    if (status is String && status.isNotEmpty) return status;
    return (await getOne(orderId)).status ?? 'UNKNOWN';
  }

  /// Enters edit mode for a PENDING/PACKED order. The backend snapshots the
  /// captured items and sets status=EDITING atomically (mirrors
  /// `orderApi.startEdit`). Item stock stays reserved while editing.
  ///
  /// Returns the status the server reports. A 200 alone is not proof the order
  /// was claimed, so a backend that answers `{"message": ...}` without a status
  /// falls back to re-reading the order.
  Future<String> startEdit(int orderId) async {
    final workspace = ApiClient.workspace;
    try {
      final res = await ApiClient.dio.post(
        '/api/orders/$orderId/start-edit/',
        options: ApiClient.pinWorkspace(workspace),
      );
      final status = await _editStatus(res.data, orderId);
      if (status == 'EDITING') {
        await AppCache.prefs.put('draft-workspace:$orderId', workspace ?? '');
      }
      return status;
    } catch (e) {
      throw ApiClient.mapError(e);
    } finally {
      await _invalidateOrders();
    }
  }

  /// Commits an in-progress edit. The backend restores snapshot stock,
  /// re-deducts the final items, and returns the order to its pre-edit status
  /// (mirrors `orderApi.saveEdit`). [expectedDeliveryDate], [preferredTransport]
  /// and [notes] are applied to the order in the same request.
  Future<String> saveEdit(
    int orderId, {
    String? expectedDeliveryDate,
    int? preferredTransport,
    String? notes,
    int? detailsRevision,
  }) async {
    try {
      final res = await ApiClient.dio.post(
        '/api/orders/$orderId/save-edit/',
        options: _draftWorkspace(orderId),
        data: {
          'expected_delivery_date': expectedDeliveryDate,
          'preferred_transport': preferredTransport,
          'notes': notes,
          if (detailsRevision != null) 'details_revision': detailsRevision,
        },
      );
      final data = res.data;
      final status = await _editStatus(data, orderId);
      // The backend reverts an edit to the status it was started from.
      if (status != 'PENDING' && status != 'PACKED') {
        throw ApiException('The order did not finish saving (still $status)');
      }
      return status;
    } catch (e) {
      throw ApiClient.mapError(e);
    } finally {
      await _invalidateOrders();
      await AppCache.invalidate('items');
      await AppCache.invalidate('item');
      await AppCache.invalidate('summary');
    }
  }

  /// Aborts an in-progress edit, restoring the captured snapshot and the
  /// pre-edit status (mirrors `orderApi.cancelEdit`). Safe to call even if no
  /// edit is active — the backend then returns 400 which is treated as a no-op.
  Future<String> cancelEdit(int orderId) async {
    try {
      final res = await ApiClient.dio.post(
        '/api/orders/$orderId/cancel-edit/',
        options: _draftWorkspace(orderId),
      );
      return await _editStatus(res.data, orderId);
    } catch (e) {
      throw ApiClient.mapError(e);
    } finally {
      await _invalidateOrders();
    }
  }

  /// Order history for a customer detail page (mirrors `orderApi.getByCustomer`).
  Future<Paginated<Order>> byCustomer(int customerId,
      {int page = 1, int pageSize = 50}) async {
    if (CatalogueSync.ordersEnabled) {
      try {
        return await getAll(OrderFilters(customer: customerId, page: page, pageSize: pageSize));
      } on DioException catch (error) {
        if (!AppCache.isNetworkFailure(error)) rethrow;
        final saved = await CatalogueSync.orders.readOrders(customer: customerId, page: page, pageSize: pageSize);
        if (saved == null) rethrow;
        return Paginated.fromJson({'results': saved.rows, 'count': saved.count,
          'next': page * pageSize < saved.count ? 'local' : null,
          'previous': page > 1 ? 'local' : null}, Order.fromJson);
      }
    }
    final query = {'customer': customerId, 'page': page, 'page_size': pageSize};
    final data =
        await AppCache.networkFirst('orders', jsonEncode(query), () async {
      final res = await ApiClient.dio
          .get<Map<String, dynamic>>('/api/orders/', queryParameters: query);
      return res.data;
    });
    return Paginated.fromJson(_asMap(data), Order.fromJson);
  }

  /// Archived orders (mirrors `orderApi.getArchived`).
  Future<Paginated<Order>> archived({int page = 1, int pageSize = 50}) async {
    final query = {'page': page, 'page_size': pageSize};
    if (CatalogueSync.ordersEnabled) {
      final saved = await CatalogueSync.orders.readOrders(page: page, pageSize: pageSize,
          statuses: const ['DISPATCHED'], dispatchedArchive: true);
      if (saved != null) {
        return Paginated.fromJson({'results': saved.rows, 'count': saved.count,
          'next': page * pageSize < saved.count ? 'local' : null,
          'previous': page > 1 ? 'local' : null}, Order.fromJson);
      }
      final result = await ApiClient.getCommercial<Map<String, dynamic>>('/api/orders/archived/', queryParameters: query);
      return Paginated.fromJson(_asMap(result.data), Order.fromJson);
    }
    final data = await AppCache.networkFirst('orders', 'archived', () async {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
          '/api/orders/archived/',
          queryParameters: query);
      return res.data;
    });
    return Paginated.fromJson(_asMap(data), Order.fromJson);
  }

  Future<List<OrderLog>> getLogs(int id) async {
    final response =
        await ApiClient.getCommercial<List<dynamic>>('/api/orders/$id/logs/');
    return _fromList(response.data, OrderLog.fromJson);
  }

  final Map<int, int> _pendingViewed = {};

  Iterable<int> get pendingViewedIds => _pendingViewed.entries
      .where((entry) => entry.value == ApiClient.commercialReadRevision.value)
      .map((entry) => entry.key);

  Future<List<int>> getViewedIds() async {
    final data = await AppCache.staleWhileRevalidate(
      'order-views',
      'viewed',
      () async {
        final res = await ApiClient.dio
            .get<List<dynamic>>('/api/orders/my-viewed-ids/');
        return res.data;
      },
      ttl: const Duration(minutes: 5),
    );
    return {..._ints(data), ...pendingViewedIds}.toList();
  }

  /// Cheap `{id, status}` snapshot for per-tab unread counts (mirrors
  /// `orderApi.getAllIds()`).
  Future<List<({int id, String status})>> allIds() async {
    final data = await AppCache.staleWhileRevalidate(
      'orders',
      'allIds',
      () async {
        final res =
            await ApiClient.dio.get<List<dynamic>>('/api/orders/order-ids/');
        return res.data;
      },
      ttl: const Duration(minutes: 2),
    );
    return (data as List).map((e) {
      final m = (e as Map).cast<String, dynamic>();
      return (id: asInt(m['id']) ?? 0, status: s(m['status']));
    }).toList();
  }

  Future<void> markViewed(int orderId) async {
    final revision = ApiClient.commercialReadRevision.value;
    if (_pendingViewed[orderId] == revision || ApiClient.commercialRefreshPending) return;
    final workspace = ApiClient.workspace;
    _pendingViewed[orderId] = revision;
    SyncSignals.instance.viewedOrders.value++;
    try {
      await ApiClient.dio.post('/api/orders/$orderId/mark-viewed/',
          options: ApiClient.pinWorkspace(workspace));
      if (ApiClient.commercialReadRevision.value != revision) return;
      final cached = await AppCache.read('order-views', 'viewed');
      if (ApiClient.commercialReadRevision.value == revision) {
        await AppCache.write('order-views', 'viewed', {..._ints(cached), orderId}.toList());
      }
    } finally {
      if (_pendingViewed[orderId] == revision) _pendingViewed.remove(orderId);
      if (ApiClient.commercialReadRevision.value == revision) {
        SyncSignals.instance.viewedOrders.value++;
      }
    }
  }

  Future<void> update(int id, Map<String, dynamic> body,
      {bool draft = false}) async {
    try {
      await ApiClient.dio.patch(
        '/api/orders/$id/',
        data: body,
        options: draft ? _draftWorkspace(id) : null,
      );
      await _invalidateOrders();
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<int?> saveDraftDetails(int id, Map<String, dynamic> body) async {
    final response = await ApiClient.dio.patch<Map<String, dynamic>>(
      '/api/orders/$id/',
      data: body,
      options: _draftWorkspace(id),
    );
    return asInt(response.data?['details_revision']);
  }

  Future<OrderItem?> updateItem(int itemId, Map<String, dynamic> body,
      {int? draftOrderId}) async {
    try {
      final response = await ApiClient.dio.patch(
        '/api/orders/order-items/$itemId/',
        data: body,
        options: draftOrderId == null ? null : _draftWorkspace(draftOrderId),
      );
      await _invalidateOrders();
      final line = response.data;
      return line is Map<String, dynamic> && asInt(line['id']) == itemId
          ? OrderItem.fromJson(line)
          : null;
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> deleteItem(int orderId, int itemId,
      {OrderItem? expected, String? expectedStatus}) async {
    try {
      await ApiClient.dio.delete(
        '/api/orders/$orderId/delete-item/$itemId/',
        options: _draftWorkspace(orderId),
        queryParameters: {
          if (expected != null) ...{
            'expected_quantity': expected.quantity,
            'expected_size_group': expected.sizeGroup,
          },
          if (expectedStatus != null) 'expected_status': expectedStatus,
        },
      );
      await _invalidateOrders();
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Map<String, dynamic>> dispatch(
    int id, {
    int? transportCompany,
    String? lrNumber,
    String dispatchType = 'full',
    int? salesLedgerId,
    int? voucherTypeId,
    String? voucherClass,
    bool stockFlowOnly = false,
    String? workspace,
  }) async {
    try {
      final response = await ApiClient.dio.post(
        '/api/orders/$id/dispatch/',
        data: {
          'transport_company': transportCompany,
          'lr_number': lrNumber,
          'dispatch_type': dispatchType,
          if (salesLedgerId != null) 'sales_ledger_id': salesLedgerId,
          if (voucherTypeId != null) 'voucher_type_id': voucherTypeId,
          if (voucherClass != null) 'voucher_class': voucherClass,
          if (stockFlowOnly) 'stockflow_only': true,
        },
        options: workspace == null ? null : ApiClient.pinWorkspace(workspace),
      );
      await _invalidateOrders();
      if (response.data is Map<String, dynamic>) {
        return response.data as Map<String, dynamic>;
      }
      return const {};
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Map<String, dynamic>> dispatchSalesLedgers(
      int id, String workspace) async {
    try {
      final response = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/orders/$id/dispatch-sales-ledgers/',
        options: ApiClient.pinWorkspace(workspace),
      );
      return response.data ??
          (throw StateError('Dispatch accounting options are unavailable.'));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> saveDispatchDefaults(
      int id, int salesLedgerId, int voucherTypeId, String workspace) async {
    try {
      await ApiClient.dio.patch(
        '/api/orders/$id/dispatch-sales-ledgers/',
        data: {
          'sales_ledger_id': salesLedgerId,
          'voucher_type_id': voucherTypeId
        },
        options: ApiClient.pinWorkspace(workspace),
      );
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Map<String, dynamic>> verifyTallyInvoiceSetup(
    int id,
    int? salesLedgerId,
    int? voucherTypeId,
    String? voucherClass,
    String workspace, {String? salesRuleId}
  ) async {
    try {
      final response = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/orders/$id/verify-tally-invoice-setup/',
        data: {
          if (salesLedgerId != null) 'sales_ledger_id': salesLedgerId,
          if (voucherTypeId != null) 'voucher_type_id': voucherTypeId,
          if (voucherClass != null) 'voucher_class': voucherClass,
          if (salesRuleId != null) 'sales_rule_id': salesRuleId,
        },
        options: ApiClient.pinWorkspace(workspace),
      );
      return response.data!;
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Map<String, dynamic>> tallyInvoiceSetupStatus(
    int id,
    int requestId,
    String workspace,
  ) async {
    try {
      final response = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/orders/$id/verify-tally-invoice-setup/',
        queryParameters: {'request': requestId},
        options: ApiClient.pinWorkspace(workspace),
      );
      return response.data!;
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Map<String, dynamic>> dispatchedInvoicePreview(
    int id, {
    required String workspace,
    int? salesLedgerId,
    int? voucherTypeId,
    String? voucherClass,
    String? salesRuleId,
    Map<String, int>? quantities,
  }) async {
    try {
      final response = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/orders/$id/prepare-dispatch-invoice/',
        queryParameters: {
          if (salesLedgerId != null) 'sales_ledger_id': salesLedgerId,
          if (voucherTypeId != null) 'voucher_type_id': voucherTypeId,
          if (voucherClass != null) 'voucher_class': voucherClass,
          if (salesRuleId != null) 'sales_rule_id': salesRuleId,
          if (quantities != null) 'quantities': jsonEncode(quantities),
        },
        options: ApiClient.pinWorkspace(workspace),
      );
      return response.data!;
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<int> prepareDispatchedInvoice(
    int id, {
    int? salesLedgerId,
    int? voucherTypeId,
    String? voucherClass,
    String? salesRuleId,
    required String previewDigest,
    required String workspace,
    Map<String, int>? quantities,
  }) async {
    try {
      final res = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/orders/$id/prepare-dispatch-invoice/',
        data: {
          if (salesLedgerId != null) 'sales_ledger_id': salesLedgerId,
          if (voucherTypeId != null) 'voucher_type_id': voucherTypeId,
          if (voucherClass != null) 'voucher_class': voucherClass,
          if (salesRuleId != null) 'sales_rule_id': salesRuleId,
          'preview_digest': previewDigest,
          if (quantities != null) 'quantities': quantities,
        },
        options: ApiClient.pinWorkspace(workspace),
      );
      await _invalidateOrders();
      return res.data!['invoice_id'] as int;
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> delete(int id, String pin) async {
    try {
      await ApiClient.dio.delete('/api/orders/$id/', data: {'pin': pin});
      await _invalidateOrders();
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Unpacked order items (packing screen warning data).
  Future<List<Map<String, dynamic>>> unpacked() async {
    try {
      final data = await AppCache.networkFirst('unpacked', 'all', () async {
        final res = await ApiClient.dio
            .get<List<dynamic>>('/api/orders/order-items/unpacked/');
        return res.data;
      });
      return (data as List)
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> _invalidateOrders() async {
    await AppCache.invalidate('orders');
    await AppCache.invalidate('order');
    await AppCache.invalidate('unpacked');
    await AppCache.invalidate('dash');
    await AppCache.invalidate('dash-v4');
    SyncSignals.instance.orders.value++;
  }
}

// ---------------------------------------------------------------------------
// Items
// ---------------------------------------------------------------------------

/// A variant for the item-create multipart body — mirrors the web wizard's
/// `ColorVariant` flattened into per-size stock rows.
class ItemVariantPayload {
  const ItemVariantPayload({
    this.imagePath,
    required this.sizes,
    required this.displayOrder,
  });

  final String? imagePath;
  final List<({String size, int stock})> sizes;
  final String displayOrder;
}

class ItemRepo {
  Future<List<ItemCategory>> categories() async {
    if (CatalogueSync.directoryEnabled) {
      final retained = await CatalogueSync.itemCategories.allDirectoryRows();
      if (retained != null) return retained.map(ItemCategory.fromJson).toList();
      final response = await ApiClient.dio.get<List<dynamic>>('/api/items/categories/');
      if (response.data == null) throw StateError('Category options are unavailable.');
      return _fromList(response.data, ItemCategory.fromJson);
    }
    final owner = CatalogueSync.owner();
    final revision = SyncSignals.instance.categories.value;
    const namespace = 'item-categories';
    bool current() => owner != null && owner == CatalogueSync.owner() &&
        revision == SyncSignals.instance.categories.value;
    try {
      final res =
          await ApiClient.dio.get<List<dynamic>>('/api/items/categories/');
      if (owner != null && !current()) {
        throw StateError('Catalogue session changed.');
      }
      if (current() && res.data != null) {
        await AppCache.write(namespace, owner!, res.data);
        if (!current()) throw StateError('Catalogue session changed.');
      }
      return _fromList(res.data, ItemCategory.fromJson);
    } on DioException catch (error) {
      if (current() && AppCache.isNetworkFailure(error)) {
        final retained = await AppCache.read(namespace, owner!);
        if (retained is List && current()) {
          return _fromList(retained, ItemCategory.fromJson);
        }
      }
      if (current() && {401, 403}.contains(error.response?.statusCode)) {
        await AppCache.invalidate(namespace);
      }
      rethrow;
    }
  }

  Future<ItemCategory> createCategory(String name) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/items/categories/',
      data: {'name': name},
    );
    await AppCache.invalidate('item-categories');
    await CatalogueSync.itemCategories.refreshDirectory();
    return ItemCategory.fromJson(_asMap(res.data));
  }

  Future<ItemCategory> updateCategory(int id, String name) async {
    final res = await ApiClient.dio.patch<Map<String, dynamic>>(
      '/api/items/categories/$id/',
      data: {'name': name},
    );
    await AppCache.invalidate('item-categories');
    await CatalogueSync.itemCategories.refreshDirectory();
    return ItemCategory.fromJson(_asMap(res.data));
  }

  Future<void> deleteCategory(int id) async {
    await ApiClient.dio.delete<void>('/api/items/categories/$id/');
    await AppCache.invalidate('item-categories');
    await CatalogueSync.itemCategories.refreshDirectory();
  }

  /// The published catalogue already carries the same size definitions.
  Future<Map<String, dynamic>> sizeRanges() async {
    if (AppConfig.localCatalogue) {
      final retained = await CatalogueSync.instance.retainedOptions();
      if (retained?['order_creation_sizes_by_type'] is Map &&
          retained?['item_creation_sizes_by_type'] is Map) return retained!;
    }
    final data = await AppCache.staleWhileRevalidate(
      'sizeRanges',
      'all',
      () async {
        final res = await ApiClient.dio
            .get<Map<String, dynamic>>('/api/items/size-ranges');
        return res.data;
      },
      ttl: const Duration(days: 7),
    );
    return _asMap(data);
  }

  Future<List<ItemStockEntry>> stockList() async {
    final data = await AppCache.networkFirst('items', 'stock', () async {
      final res =
          await ApiClient.dio.get<List<dynamic>>('/api/items/stock-list/');
      return res.data;
    });
    return _fromList(data, ItemStockEntry.fromJson);
  }

  Future<List<ItemStockEntry>> liveStockList({int? itemId}) async {
    final response = await ApiClient.dio.get<List<dynamic>>(
        '/api/items/stock-list/',
        queryParameters: {if (itemId != null) 'item': itemId});
    return _fromList(response.data, ItemStockEntry.fromJson);
  }

  /// `GET /api/items/archived/` — used by the profile Archives tab.
  Future<List<Item>> archived() async {
    final data = await AppCache.networkFirst('items', 'archived', () async {
      final res =
          await ApiClient.dio.get<List<dynamic>>('/api/items/archived/');
      return res.data;
    });
    return _fromList(data, Item.fromJson);
  }

  Future<Item> getOne(int id) async {
    final data = await AppCache.networkFirst('item', '$id', () async {
      final res =
          await ApiClient.dio.get<Map<String, dynamic>>('/api/items/$id/');
      return res.data;
    });
    return Item.fromJson(_asMap(data));
  }

  /// `GET /api/items/by-qr/?qr_code=...` — used by the QR label printer.
  Future<Map<String, dynamic>> byqrcode(String qrCode) async {
    final data =
        await AppCache.networkFirst('items', 'byqr::$qrCode', () async {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/items/by-qr/',
        queryParameters: {'qr_code': qrCode},
      );
      return res.data;
    });
    return _asMap(data);
  }

  /// Live (uncached) by-QR lookup for the order flow. Admins omit [agentId]
  /// so no assignment restriction is applied.
  Future<ItemQR> byQr(String qrCode, {int? agentId}) async {
    try {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/items/by-qr/',
        queryParameters: {
          'qr_code': qrCode,
          if (agentId != null) 'agent_id': agentId,
        },
      );
      return ItemQR.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Live per-order availability check for a scanned QR.
  Future<CheckStockResult> checkOutOfStock(String qrCode,
      {int? orderId}) async {
    try {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/items/by-qr/out-of-stock/',
        queryParameters: {
          'qr_code': qrCode,
          if (orderId != null) 'order_id': orderId,
        },
      );
      return CheckStockResult.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Every variant across all items — used by agent item assignment.
  Future<List<VariantAllItem>> allVariants() async {
    if (CatalogueSync.directoryEnabled && AppConfig.localCatalogue && !CatalogueSync.isAgent) {
      final rows = await CatalogueSync.instance.allDirectoryRows();
      if (rows != null) {
        final items = rows.map(ItemStockEntry.fromJson);
        return [
          for (final item in items)
            for (final variant in item.variants)
              VariantAllItem(
                id: variant.id, itemId: item.id, itemName: item.name,
                itemType: item.type ?? '', itemPrice: item.price, qrCode: variant.qrCode,
                image: variant.image, sizes: variant.sizes,
                totalStock: variant.sizes.fold(0, (total, size) => total + size.stock),
                uniqueSizes: variant.sizes.map((size) => size.sizeRange).toSet().toList(),
              ),
        ];
      }
    }
    final data = await AppCache.staleWhileRevalidate(
      'items',
      'variants',
      () async {
        final res =
            await ApiClient.dio.get<List<dynamic>>('/api/items/variants/all/');
        return res.data;
      },
      ttl: const Duration(minutes: 15),
    );
    return _fromList(data, VariantAllItem.fromJson);
  }

  Future<Map<String, dynamic>> customerRequirements(int itemId) async {
    try {
      final data =
          await AppCache.networkFirst('items', 'reqs::$itemId', () async {
        final res = await ApiClient.dio.get<Map<String, dynamic>>(
          '/api/items/customer-requirements/',
          queryParameters: {'item_id': itemId},
        );
        return res.data;
      });
      return _asMap(data);
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Creates an item (JSON). Returns the parsed item so variant images can be
  /// uploaded afterwards via [patchVariantImage].
  Future<Item> create(Map<String, dynamic> body) async {
    try {
      final res = await ApiClient.dio
          .post<Map<String, dynamic>>('/api/items/', data: body);
      await _invalidateItems();
      return Item.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// One variant's payload for the item-create multipart body (mirrors
  /// `itemToFormData` in the web app).
  Future<Item> createMultipart({
    required String name,
    required String description,
    required double price,
    required String type,
    required String category,
    required String fabric,
    required List<ItemVariantPayload> variants,
  }) async {
    try {
      final fd = FormData();
      fd.fields.add(MapEntry('name', name));
      fd.fields.add(MapEntry('description', description));
      fd.fields.add(MapEntry('price', price.toString()));
      fd.fields.add(MapEntry('type', type));
      fd.fields.add(MapEntry('category', category));
      fd.fields.add(MapEntry('fabric', fabric));
      for (var i = 0; i < variants.length; i++) {
        final v = variants[i];
        if (v.imagePath != null) {
          final fileName = v.imagePath!.split('/').last.split('\\').last;
          fd.files.add(MapEntry(
            'variants[$i]image',
            await MultipartFile.fromFile(v.imagePath!, filename: fileName),
          ));
        }
        fd.fields.add(MapEntry('variants[$i]display_order', v.displayOrder));
        for (var j = 0; j < v.sizes.length; j++) {
          fd.fields.add(MapEntry('variants[$i]sizes[$j]size', v.sizes[j].size));
          fd.fields.add(MapEntry(
              'variants[$i]sizes[$j]stock', v.sizes[j].stock.toString()));
        }
      }
      final res = await ApiClient.dio
          .post<Map<String, dynamic>>('/api/items/', data: fd);
      await _invalidateItems();
      return Item.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Deletes an item (superuser/PIN-gated) — mirrors `itemApi.delete(id, pin)`.
  Future<void> deleteWithPin(int id, String pin) async {
    try {
      await ApiClient.dio.delete<void>('/api/items/$id/', data: {'pin': pin});
      await _invalidateItems();
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Item> update(int id, Map<String, dynamic> body) async {
    try {
      final res = await ApiClient.dio
          .put<Map<String, dynamic>>('/api/items/$id/', data: body);
      await _invalidateItems();
      return Item.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  /// Multipart image upload for a variant (keeps `/api` prefix parity with the
  /// web's editItem/updateItem helpers).
  Future<void> patchVariantImage(int variantId, String filePath,
      {String? filename}) async {
    try {
      final name = filename ?? filePath.split('/').last.split('\\').last;
      final form = FormData.fromMap({
        'image': await MultipartFile.fromFile(filePath, filename: name),
      });
      await ApiClient.dio.patch('/api/items/variants/$variantId/', data: form);
      await _invalidateItems();
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> delete(int id, String pin) async {
    try {
      await ApiClient.dio.delete('/api/items/$id/', data: {'pin': pin});
      await _invalidateItems();
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> _invalidateItems() async {
    await AppCache.invalidate('items');
    await AppCache.invalidate('item');
    await AppCache.invalidate('summary');
    ItemSyncService.instance.trigger(force: true);
  }
}

// ---------------------------------------------------------------------------
// Customers
// ---------------------------------------------------------------------------

class CustomerRepo {
  static Customer fromSelection(Map<String, dynamic> row) => Customer.fromJson({
        if (row['profile'] case final Map<String, dynamic> profile) ...profile,
        ...row,
        'agent': row['agent_id'],
        'tally_ledger': row['tally_ledger_id']
      }, navigationLedgerId: asInt(row['navigation_ledger_id']));

  Future<({Paginated<Customer> page, int expiresAt})?> retainedSelection(
      {required int page,
      required int pageSize,
      required String search}) async {
    if (!CatalogueSync.directoryEnabled) return null;
    final saved = await CatalogueSync.directory
        .readDirectory(
            limit: pageSize, offset: (page - 1) * pageSize, search: search)
        .catchError((Object _) => null);
    if (saved == null) return null;
    return (
      page: Paginated(
        count: saved.count,
        results: saved.rows.map(fromSelection).toList(),
      ),
      expiresAt: saved.expiresAt,
    );
  }

  Future<({Paginated<Customer> page, int? expiresAt})> selection(
      {required int page,
      required int pageSize,
      required String search}) async {
    final saved = await retainedSelection(
        page: page, pageSize: pageSize, search: search);
    if (saved != null) return saved;
    return (
      page: await list(page: page, pageSize: pageSize, search: search),
      expiresAt: null
    );
  }

  Future<Paginated<Customer>> list(
      {int page = 1, int pageSize = 50, String? search}) async {
    final query = {
      'page': page,
      'page_size': pageSize,
      if (search != null && search.isNotEmpty) 'search': search
    };
    if (CatalogueSync.directoryEnabled) {
      final response = await ApiClient.dio
          .get<Map<String, dynamic>>('/api/customers/', queryParameters: query);
      return Paginated.fromJson(_asMap(response.data), Customer.fromJson);
    }
    final key = jsonEncode(query);
    Map<String, dynamic> data;
    try {
      data = _asMap(await AppCache.staleWhileRevalidate(
        'customers',
        key,
        () async {
          final res = await ApiClient.dio.get<Map<String, dynamic>>(
              '/api/customers/',
              queryParameters: query);
          return res.data;
        },
        ttl: const Duration(minutes: 10),
      ));
    } catch (error) {
      if (!AppCache.isNetworkFailure(error)) rethrow;
      final mirror = SyncStore.instance.page('customer');
      if (mirror == null ||
          page != 1 ||
          (search != null && search.isNotEmpty)) {
        rethrow;
      }
      return Paginated.fromJson(mirror, Customer.fromJson);
    }
    if (page == 1 && (search == null || search.isEmpty)) {
      for (final row in asList(data['results'], _asMap)) {
        final id = (row['id'] as num?)?.toInt();
        if (id != null) await SyncStore.instance.save('customer', id, row);
      }
    }
    return Paginated.fromJson(data, Customer.fromJson);
  }

  /// Mirrors `customerApi.bulkImport` — `POST /api/customers/bulk-import/`.
  /// Returns `{created, errors: [{row, name, error}]}`.
  Future<({int created, List<(int row, String name, String error)> errors})>
      bulkImport(List<Map<String, dynamic>> customers) async {
    try {
      final res = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/customers/bulk-import/',
        data: {'customers': customers},
      );
      await _invalidateCustomers();
      final data = _asMap(res.data);
      final created = asInt(data['created']) ?? 0;
      final errors = <(int, String, String)>[];
      for (final e in asList(data['errors'], _asMap)) {
        errors.add((
          asInt(e['row']) ?? 0,
          s(e['name']),
          s(e['error']),
        ));
      }
      return (created: created, errors: errors);
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Customer> getOne(int id) async {
    if (CatalogueSync.directoryEnabled) {
      final revision = ApiClient.commercialReadRevision.value;
      final directory = CatalogueSync.directory;
      final detailRevision = directory.customerDetailRevision;
      try {
        final response =
            await ApiClient.dio.get<Map<String, dynamic>>('/api/customers/$id/');
        final detail = _asMap(response.data);
        await directory
            .saveCustomerDetail(id, detail, revision, detailRevision)
            .catchError((Object _) {});
        return Customer.fromJson(detail);
      } on DioException catch (error) {
        if (const [401, 403, 404].contains(error.response?.statusCode) &&
            revision == ApiClient.commercialReadRevision.value) {
          await directory.forgetCustomerDetail(id).catchError((Object _) {});
        }
        rethrow;
      }
    }
    Map<String, dynamic> data;
    try {
      data = _asMap(await AppCache.staleWhileRevalidate(
        'customer',
        '$id',
        () async {
          final res = await ApiClient.dio
              .get<Map<String, dynamic>>('/api/customers/$id/');
          return res.data;
        },
        ttl: const Duration(minutes: 10),
      ));
    } catch (error) {
      if (!AppCache.isNetworkFailure(error)) rethrow;
      final mirror = SyncStore.instance.read('customer', id);
      if (mirror == null) rethrow;
      return Customer.fromJson(mirror);
    }
    await SyncStore.instance.save('customer', id, data);
    return Customer.fromJson(data);
  }

  Future<Customer> create(Map<String, dynamic> body,
      {Options? workspace}) async {
    try {
      final res = await ApiClient.dio.post<Map<String, dynamic>>(
          '/api/customers/',
          data: body,
          options: workspace);
      await _invalidateCustomers();
      return Customer.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Customer> update(int id, Map<String, dynamic> body,
      {Options? workspace}) async {
    try {
      final res = await ApiClient.dio.patch<Map<String, dynamic>>(
          '/api/customers/$id/',
          data: body,
          options: workspace);
      await _invalidateCustomers();
      return Customer.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Map<String, dynamic>> deleteInfo(int id) async {
    final res = await ApiClient.dio
        .get<Map<String, dynamic>>('/api/customers/$id/delete_info/');
    return _asMap(res.data);
  }

  Future<void> delete(int id, String pin, {String? action}) async {
    try {
      await ApiClient.dio.delete('/api/customers/$id/',
          data: {'pin': pin, if (action != null) 'action': action});
      await _invalidateCustomers();
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> _invalidateCustomers() async {
    await AppCache.invalidate('customers');
    await AppCache.invalidate('customer');
    SyncSignals.instance.customers.value++;
  }
}

// ---------------------------------------------------------------------------
// Agents
// ---------------------------------------------------------------------------

class AgentRepo {
  Future<List<Agent>> list({bool live = false, bool options = false}) async {
    Future<List<dynamic>?> fetch() async =>
        (await ApiClient.dio.get<List<dynamic>>('/api/agents/')).data;
    if (live) return _fromList(await fetch(), Agent.fromJson);
    if (options && CatalogueSync.directoryEnabled) {
      final retained = await CatalogueSync.agents.allDirectoryRows();
      if (retained != null) {
        return [
          for (final row in retained)
            Agent.fromJson({...row, 'user': {
              'id': row['user_id'], 'username': row['username'], 'display_name': row['name'],
            }}),
        ];
      }
      if (CatalogueSync.isAgent) throw StateError('Agent options require administrator access.');
      final response = await fetch();
      if (response == null) throw StateError('Agent options are unavailable.');
      return _fromList(response, Agent.fromJson);
    }
    final data = await AppCache.networkFirst(
      'agents',
      'all',
      fetch,
    );
    return _fromList(data, Agent.fromJson);
  }

  Future<Agent> getOne(int id) async {
    try {
      final data = await AppCache.staleWhileRevalidate(
        'agent',
        '$id',
        () async {
          final res =
              await ApiClient.dio.get<Map<String, dynamic>>('/api/agents/$id/');
          return res.data;
        },
        ttl: const Duration(minutes: 10),
      );
      return Agent.fromJson(_asMap(data));
    } catch (_) {
      final cachedList = await AppCache.read('agents', 'all');
      if (cachedList is List) {
        for (final e in cachedList) {
          if (e is Map && asInt(e['id']) == id) {
            return Agent.fromJson(_asMap(e));
          }
        }
      }
      rethrow;
    }
  }

  Future<Agent> create(Map<String, dynamic> body) async {
    try {
      final res = await ApiClient.dio
          .post<Map<String, dynamic>>('/api/agents/', data: body);
      await AppCache.invalidate('agents');
      return Agent.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Agent> update(int id, Map<String, dynamic> body) async {
    try {
      final res = await ApiClient.dio
          .patch<Map<String, dynamic>>('/api/agents/$id/', data: body);
      await AppCache.invalidate('agents');
      await AppCache.invalidate('agent');
      return Agent.fromJson(_asMap(res.data));
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<Map<String, dynamic>> deleteInfo(int id) async {
    final res = await ApiClient.dio
        .get<Map<String, dynamic>>('/api/agents/$id/delete_info/');
    return _asMap(res.data);
  }

  Future<void> delete(int id, String pin,
      {String? action, int? transferToId}) async {
    try {
      await ApiClient.dio.delete('/api/agents/$id/', data: {
        'pin': pin,
        if (action != null) 'action': action,
        if (transferToId != null) 'transfer_to_id': transferToId,
      });
      await AppCache.invalidate('agents');
      await AppCache.invalidate('agent');
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> updateItems(int agentId, List<int> variantIds) async {
    try {
      await ApiClient.dio.post(
        '/api/agents/$agentId/items/',
        data: {'variant_ids': variantIds},
      );
      await AppCache.invalidate('agents');
      await AppCache.invalidate('agent');
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> transferItems(int agentId, int targetAgentId) async {
    try {
      await ApiClient.dio.post(
        '/api/agents/$agentId/items/transfer/',
        data: {'target_agent_id': targetAgentId},
      );
      await AppCache.invalidate('agents');
      await AppCache.invalidate('agent');
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> copyItems(int agentId, int targetAgentId) async {
    try {
      await ApiClient.dio.post(
        '/api/agents/$agentId/items/copy/',
        data: {'target_agent_id': targetAgentId},
      );
      await AppCache.invalidate('agents');
      await AppCache.invalidate('agent');
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }

  Future<void> deleteAllItems(int agentId) async {
    try {
      await ApiClient.dio.delete('/api/agents/$agentId/items/');
      await AppCache.invalidate('agents');
      await AppCache.invalidate('agent');
    } catch (e) {
      throw ApiClient.mapError(e);
    }
  }
}

// ---------------------------------------------------------------------------
// Transports
// ---------------------------------------------------------------------------

class TransportRepo {
  Future<List<Transport>> active({bool forceRefresh = false}) async {
    Future<List<dynamic>?> fetch() async =>
        (await ApiClient.dio.get<List<dynamic>>('/api/transports/active/')).data;

    if (CatalogueSync.directoryEnabled) {
      if (forceRefresh) await CatalogueSync.transports.refreshDirectory();
      final retained = await CatalogueSync.transports.allDirectoryRows();
      if (retained != null) return retained.map(Transport.fromJson).toList();
      final response = await fetch();
      if (response == null) throw StateError('Transport options are unavailable.');
      return _fromList(response, Transport.fromJson);
    }

    final data = forceRefresh
        ? await AppCache.networkFirst('transports', 'active', fetch)
        : await AppCache.staleWhileRevalidate('transports', 'active', fetch,
            ttl: const Duration(hours: 24));
    return _fromList(data, Transport.fromJson);
  }
}

// ---------------------------------------------------------------------------
// Dashboard
// ---------------------------------------------------------------------------

typedef DashboardOverview = ({
  AnalyticsData data,
  DateTime? savedAt,
  DateTime? expiresAt,
});

class DashboardRepo {
  Future<DashboardOverview> overview(
    String from,
    String to, {
    bool forceRefresh = false,
    void Function(DashboardOverview)? onRetained,
    bool offline = false,
    bool agentOnly = false,
  }) async {
    if (!LedgerMirror.enabled && !agentOnly) {
      return (
        data: await analytics(from, to, forceRefresh: forceRefresh),
        savedAt: null,
        expiresAt: null,
      );
    }
    final workspace = ApiClient.workspace;
    final revision = ApiClient.commercialReadRevision.value;
    final session = LedgerMirror.sessionScope();
    final owner = CatalogueSync.owner();
    final scope = !LedgerMirror.enabled || session == null || owner == null
        ? null
        : LedgerMirror.reportScope(session, ['dashboard', owner, from, to]);
    final store = LedgerMirror.instance;
    bool current() =>
        revision == ApiClient.commercialReadRevision.value &&
        !ApiClient.commercialRefreshPending &&
        LedgerMirror.sessionScope() == session &&
        CatalogueSync.owner() == owner;

    Future<({AnalyticsData data, DateTime savedAt, DateTime expiresAt})?>
        retained() async {
      if (scope == null || session == null || !current()) return null;
      try {
        final saved = await store.readDocument(scope, session);
        if (saved == null || !current()) return null;
        return (
          data: AnalyticsData.fromJson(saved),
          savedAt:
              DateTime.fromMillisecondsSinceEpoch(saved['_retained_at'] as int),
          expiresAt: DateTime.fromMillisecondsSinceEpoch(
            min(saved['_retained_until'] as int, CatalogueSync.sessionExpiry()),
          ),
        );
      } catch (_) {
        return null;
      }
    }

    if (workspace == null || offline || onRetained != null) {
      final saved = await retained();
      if (saved != null && saved.expiresAt.isAfter(DateTime.now())) {
        if (workspace == null || offline) return saved;
        onRetained?.call(saved);
      }
    }
    if (offline) {
      throw ApiException('Reconnect to verify access to this analytics report.');
    }

    try {
      final response = await ApiClient.getCommercial<Map<String, dynamic>>(
        agentOnly ? '/api/dashboard/agent-analytics/' : '/api/dashboard/analytics/',
        workspace: workspace,
        queryParameters: {'from': from, 'to': to},
      );
      final payload = _asMap(response.data);
      final data = AnalyticsData.fromJson(payload);
      final kpis = payload['kpis'];
      final metrics = payload['time_metrics'];
      if (workspace != null &&
          session != null &&
          scope != null &&
          kpis is Map &&
          current()) {
        try {
          await store.saveDocument(scope, session, {
            'kpis': {
              for (final status in const [
                'draft',
                'pending',
                'editing',
                'packed',
                'dispatched',
              ])
                if (kpis[status] is int) status: kpis[status],
            },
            'trend': [
              for (final point in data.trend)
                {'day': point.day, 'count': point.count},
            ],
            if (metrics is Map)
              'time_metrics': {
                for (final metric in const [
                  'avg_dispatch_hours',
                  'median_dispatch_hours',
                  'dispatched_within_24h_pct',
                ])
                  if (metrics[metric] is num) metric: metrics[metric],
              },
          });
        } catch (_) {
          // A live report can still be rendered when the retained store is unavailable.
        }
      }
      if (!current()) {
        throw ApiException('Refresh the commercial workspace before retrying.',
            statusCode: 409);
      }
      return (data: data, savedAt: null, expiresAt: null);
    } on DioException catch (error) {
      if (AppCache.isNetworkFailure(error)) {
        final saved = await retained();
        if (saved != null) return saved;
      } else if (scope != null &&
          {401, 403, 404}.contains(error.response?.statusCode)) {
        try {
          await store.forgetDocument(scope);
        } catch (_) {
          // Keep the server denial even when local storage is unavailable.
        }
      }
      rethrow;
    }
  }

  Future<AnalyticsData> analytics(String from, String to,
      {bool forceRefresh = false}) async {
    Future<dynamic> fetch() async {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/dashboard/analytics/',
        queryParameters: {'from': from, 'to': to},
      );
      return res.data;
    }

    final data = forceRefresh
        ? await AppCache.networkFirst('dash-v4', '$from::$to', fetch)
        : await AppCache.staleWhileRevalidate(
            'dash-v4',
            '$from::$to',
            fetch,
            ttl: const Duration(minutes: 15),
          );
    return AnalyticsData.fromJson(_asMap(data));
  }
}

// ---------------------------------------------------------------------------
// Tally
// ---------------------------------------------------------------------------

class TallyRepo {
  Future<void>? _historySync;
  bool _historyPending = false;
  ({String scope, int customer})? _visibleLedger;
  final ledgerStatementPublished =
      ValueNotifier<({int customer, String revision})?>(null);
  final ledgerHistoryStatus = ValueNotifier<({String scope, String text})?>(null);
  Timer? _historyStatusExpiry;

  void clearLedgerHistoryStatus() {
    _historyStatusExpiry?.cancel();
    ledgerHistoryStatus.value = null;
  }

  void prioritizeLedger(int customer) {
    final scope = LedgerMirror.sessionScope();
    if (scope != null) _visibleLedger = (scope: scope, customer: customer);
  }

  Future<Map<String, dynamic>> _referenceList(CatalogueSync projection,
      String path, Map<String, dynamic> query, {bool preferRetained = false}) async {
    Future<Map<String, dynamic>?> retained() async {
      final options = await projection.retainedOptions();
      if (options == null ||
          (query['connection'] != null && options['connection_id'] != query['connection']) ||
          (options['catalog_only'] == true && query['catalog'] != 'true')) return null;
      return projection.accountingPage(
        connectionId: query['connection'] as int?,
        search: query['search'] as String?,
        page: query['page'] as int? ?? 1,
        pageSize: query['page_size'] as int? ?? 500);
    }
    if (preferRetained) {
      final saved = await retained();
      if (saved != null) return saved;
    }
    try {
      final res = await ApiClient.dio.get<Map<String, dynamic>>(path, queryParameters: query);
      return res.data ?? {};
    } on DioException catch (error) {
      if (AppCache.isNetworkFailure(error)) {
        final saved = await retained();
        if (saved != null) return saved;
      }
      rethrow;
    }
  }

  Future<void> syncLedgerHistory() {
    if (!LedgerMirror.enabled ||
        ApiClient.workspace == null || CatalogueSync.owner() == null) {
      return Future.value();
    }
    if (_historySync case final pending?) {
      _historyPending = true;
      return pending;
    }
    return _historySync = _syncLedgerHistory().whenComplete(() {
      _historySync = null;
      if (_historyPending) {
        _historyPending = false;
        unawaited(syncLedgerHistory());
      }
    });
  }

  Future<void> _syncLedgerHistory() async {
    final owner = CatalogueSync.owner();
    final workspace = ApiClient.workspace;
    final revision = ApiClient.commercialReadRevision.value;
    bool current() => workspace != null && ApiClient.workspace == workspace &&
        CatalogueSync.owner() == owner &&
        ApiClient.commercialReadRevision.value == revision &&
        !ApiClient.commercialRefreshPending;

    Future<LedgerBackfillCoverage?> syncCustomer(int id) async {
      try {
        final target = await CatalogueSync.finance.retainedLedger(id);
        if (target == null || !current()) return null;
        return await LedgerMirror.instance.prefetch(
            id,
            target,
            (query) => ledgerStatement(target.ledger, customerId: id, mirror: query),
            (row) async {
          try {
            return await ledgerVoucherDocument(target.ledger, row['id'] as int,
                version: row['version'] as int, kind: row['kind'] as String,
                customerId: id, allowOffline: false, retain: false,
                requireExactVersion: true);
          } on DioException catch (error) {
            // A replaced document remains pending until the ledger index
            // catches up. Other documents and ledgers can still be retained.
            if (current() && {404, 409}.contains(error.response?.statusCode)) {
              return {};
            }
            rethrow;
          }
        }, onStatementReady: () {
          if (current()) {
            ledgerStatementPublished.value =
                (customer: id, revision: target.revision);
          }
        });
      } on DioException catch (error) {
        if (AppCache.isNetworkFailure(error) ||
            {401, 429, 503}.contains(error.response?.statusCode)) rethrow;
        if ({403, 404}.contains(error.response?.statusCode) && current()) {
          final session = LedgerMirror.sessionScope();
          if (session != null) await LedgerMirror.instance.forgetCustomer(session, id);
        }
        return null;
      } catch (_) {
        return null;
      }
    }

    const chunk = 48;
    var last = 0;
    var attempted = 0;
    var statements = 0;
    var incomplete = 0;
    var rows = 0;
    var documents = 0;
    int? expiresAt;
    final prioritized = <int, LedgerBackfillCoverage?>{};
    void status(String prefix) {
      final session = LedgerMirror.sessionScope();
      if (!current() || expiresAt == null || session == null) return;
      _historyStatusExpiry?.cancel();
      ledgerHistoryStatus.value = (scope: session,
          text: '$prefix. $statements of $attempted statements saved, '
          '$documents of $rows voucher documents saved'
          '${incomplete == 0 ? '.' : '. $incomplete statements have incomplete source coverage.'}');
      _historyStatusExpiry = Timer(Duration(milliseconds: max(0, expiresAt -
          DateTime.now().millisecondsSinceEpoch)),
          clearLedgerHistoryStatus);
    }
    try {
      while (current()) {
        final saved = await CatalogueSync.finance.readDirectory(
            limit: chunk, offset: 0, search: '', afterId: last);
        if (saved == null || !current()) return;
        expiresAt = saved.expiresAt;
        if (saved.rows.isEmpty) {
          if (attempted == 0) {
            clearLedgerHistoryStatus();
            return;
          }
          status(statements == attempted && documents == rows && incomplete == 0
              ? 'Offline financial backfill complete' : 'Offline financial coverage is incomplete');
          return;
        }
        last = saved.rows.last['id'] as int;
        final customers = saved.rows
            .where((row) => row['ledger_history'] is Map)
            .map((row) => row['id'] as int);
        for (final group in _customerBatches(customers)) {
          if (!current()) return;
          final visible = _visibleLedger;
          if (visible != null &&
              visible.scope == LedgerMirror.sessionScope() &&
              visible.customer > group.last &&
              !prioritized.containsKey(visible.customer)) {
            prioritized[visible.customer] = await syncCustomer(visible.customer);
          }
          final results = await Future.wait(group.map((id) =>
              prioritized.containsKey(id)
                  ? Future.value(prioritized.remove(id))
                  : syncCustomer(id)));
          attempted += group.length;
          for (final result in results.nonNulls) {
            statements++;
            rows += result.rows;
            documents += result.documents;
            if (!result.sourceComplete) incomplete++;
          }
          status('Saving offline financial history');
        }
      }
    } catch (_) {
      status('Offline financial backfill paused');
    }
  }

  Iterable<List<int>> _customerBatches(Iterable<int> customers) sync* {
    var batch = <int>[];
    for (final id in customers) {
      batch.add(id);
      if (batch.length == 3) {
        yield batch;
        batch = [];
      }
    }
    if (batch.isNotEmpty) yield batch;
  }

  Future<Map<String, dynamic>> workspaces(
      {int? datasetId, CancelToken? cancelToken}) async {
    final path = datasetId == null
        ? '/api/tally/workspaces/'
        : '/api/tally/workspaces/$datasetId/';
    final res = await ApiClient.dio.get<Map<String, dynamic>>(path,
        cancelToken: cancelToken);
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> companyOnboarding(int datasetId,
      {CancelToken? cancelToken}) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/workspaces/$datasetId/onboarding/',
      options: ApiClient.pinWorkspace(ApiClient.workspace),
      cancelToken: cancelToken,
    );
    return res.data ?? {};
  }

  Future<void> reviewTallyCompany(
      int datasetId, String workspace, String action,
      {Map<String, dynamic>? evidence}) async {
    await ApiClient.dio.post(
      '/api/tally/workspaces/$datasetId/onboarding/',
      data: {...?evidence, 'action': action},
      options: ApiClient.pinWorkspace(workspace),
    );
  }

  Future<void> switchWorkspace(
      int datasetId, String workspace, String confirmation, {String? pin}) async {
    await ApiClient.dio.post(
      '/api/tally/workspaces/$datasetId/',
      data: {
        'confirmation': confirmation,
        'archive_current': true,
        if (pin != null) 'pin': pin,
      },
      options: ApiClient.pinWorkspace(workspace),
    );
  }

  Future<void> manageWorkspaceSwitch(
      int datasetId, String workspace, Map<String, dynamic> data) async {
    await ApiClient.dio.post('/api/tally/workspaces/$datasetId/',
        data: data, options: ApiClient.pinWorkspace(workspace));
  }

  Future<Map<String, dynamic>> requestSync({required int connectionId, String? workspace}) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/sync-requests/',
      data: {'connection': connectionId},
      options: workspace == null ? null : ApiClient.pinWorkspace(workspace),
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> syncSchedule(int connectionId) async {
    final response = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/schedule/',
    );
    return response.data ?? {};
  }

  Future<void> saveSyncSchedule(
      int connectionId, String workspace, Map<String, int?> intervals) async {
    await ApiClient.dio.patch(
      '/api/tally/connections/$connectionId/schedule/',
      data: {'intervals': intervals},
      options: ApiClient.pinWorkspace(workspace),
    );
  }

  Future<Map<String, dynamic>> syncRequests({
    int? connectionId,
    int? requestId,
    String? workspace,
    int page = 1,
    int pageSize = 20,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/sync-requests/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
        if (requestId != null) 'request_id': requestId,
        'page': page,
        'page_size': pageSize,
      },
      options: workspace == null ? null : ApiClient.pinWorkspace(workspace),
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> invoiceSyncJobs({
    String? status,
    String? search,
    bool pending = false,
    int page = 1,
    int pageSize = 20,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/invoice-sync/',
      queryParameters: {
        if (pending) 'view': 'pending',
        if (status != null) 'status': status,
        if (search != null && search.isNotEmpty) 'search': search,
        'page': page,
        'page_size': pageSize,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> requestInvoiceSync({
    required int invoiceId,
    int? connectionId,
    bool execute = false,
    String? reviewedDraft,
    String? workspace,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/invoice-sync/',
      options: workspace == null ? null : ApiClient.pinWorkspace(workspace),
      data: {
        'invoice': invoiceId,
        if (execute) 'execute': true,
        if (reviewedDraft != null) 'reviewed_draft': reviewedDraft,
        if (connectionId != null) 'connection': connectionId,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> retryInvoiceSync(int jobId,
      {bool reconcileOnly = false}) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/invoice-sync/$jobId/retry/',
      data: {if (reconcileOnly) 'reconcile_only': true},
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> validateInvoiceSync(int jobId) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/invoice-sync/$jobId/validate/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> testImportInvoice({
    required int invoiceId,
    required int connectionId,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/invoice-sync/$invoiceId/test-import/',
      data: {'connection': connectionId, 'confirmation': true},
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> reconcileTestImport({
    required int jobId,
    required bool matched,
    Map<String, dynamic>? readback,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/invoice-sync/$jobId/reconcile/',
      data: {'matched': matched, if (readback != null) 'readback': readback},
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> invoiceReviewEvidence(int jobId) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/invoice-sync/$jobId/reconcile/',
    );
    return res.data ?? {};
  }

  Future<void> recordInvoiceReview(
      int jobId, Map<String, dynamic> decision) async {
    await ApiClient.dio.post<void>(
      '/api/tally/invoice-sync/$jobId/reconcile/',
      data: decision,
    );
  }

  Future<Map<String, dynamic>> ledgerSyncJobs({
    String? status,
    String? search,
    int page = 1,
    int pageSize = 20,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/ledger-sync/',
      queryParameters: {
        if (status != null) 'status': status,
        if (search != null && search.isNotEmpty) 'search': search,
        'page': page,
        'page_size': pageSize,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> requestLedgerSync({
    required int customerId,
    int? connectionId,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/ledger-sync/',
      data: {
        'customer': customerId,
        if (connectionId != null) 'connection': connectionId,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> approveLedgerSync(int jobId) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/ledger-sync/$jobId/approve/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> retryLedgerSync(int jobId) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/ledger-sync/$jobId/retry/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> reconcileLedgerSync({
    required int jobId,
    required bool matched,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/ledger-sync/$jobId/reconcile/',
      data: {'matched': matched},
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> stockMasterConfigurations({
    int? connectionId,
    String? search,
    String? status,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/stock-master-configurations/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
        if (search != null && search.isNotEmpty) 'search': search,
        if (status != null) 'status': status,
        'page_size': 100,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> stockMasters({
    int? connectionId,
    String? search,
    int pageSize = 100,
    bool catalog = false,
    bool preferRetained = false,
  }) async {
    return _referenceList(CatalogueSync.stockItems, '/api/tally/stock-masters/', {
        if (connectionId != null) 'connection': connectionId,
        if (catalog) 'catalog': 'true',
        if (search != null && search.isNotEmpty) 'search': search,
        'page_size': pageSize,
      }, preferRetained: preferRetained);
  }

  Future<Map<String, dynamic>> createStockMasterConfiguration(
      Map<String, dynamic> data) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/stock-master-configurations/',
      data: data,
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> updateStockMasterConfiguration(
      int id, Map<String, dynamic> data) async {
    final res = await ApiClient.dio.patch<Map<String, dynamic>>(
      '/api/tally/stock-master-configurations/$id/',
      data: data,
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> verifyStockMasterConfiguration({
    required int configurationId,
    required int stockMasterId,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/stock-master-configurations/$configurationId/verify/',
      data: {'stock_master': stockMasterId},
    );
    return res.data ?? {};
  }

  Future<void> deleteStockMasterConfiguration(int id) async {
    await ApiClient.dio.delete(
      '/api/tally/stock-master-configurations/$id/',
    );
  }

  Future<Map<String, dynamic>> autoMatchStockMasterConfigurations(
    int connectionId, {
    bool apply = false,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/stock-master-configurations/auto-match/',
      data: {'connection': connectionId, 'apply': apply},
    );
    return res.data ?? {};
  }

  ({String owner, int revision})? get _overviewScope {
    final owner = CatalogueSync.owner();
    if (owner == null || ApiClient.commercialRefreshPending) return null;
    return (owner: owner, revision: ApiClient.commercialReadRevision.value);
  }

  ({String owner, int revision})? _savedOverviewScope;
  Map<String, dynamic>? _savedOverview;
  ({String owner, int revision})? _pendingOverviewScope;
  Future<Map<String, dynamic>>? _pendingOverview;

  Map<String, dynamic>? retainedOverview() =>
      _overviewScope != null && _overviewScope == _savedOverviewScope
          ? _savedOverview : null;

  Future<Map<String, dynamic>> overview() {
    final scope = _overviewScope;
    if (scope != null && scope == _pendingOverviewScope && _pendingOverview != null) {
      return _pendingOverview!;
    }
    _pendingOverviewScope = scope;
    late final Future<Map<String, dynamic>> pending;
    pending = ApiClient.dio.get<Map<String, dynamic>>('/api/tally/overview/',
        options: ApiClient.pinWorkspace(ApiClient.workspace)).then((response) {
      final data = response.data ?? <String, dynamic>{};
      if (scope != null && scope == _overviewScope) {
        _savedOverviewScope = scope;
        _savedOverview = data;
      }
      return data;
    }).catchError((Object error) {
      if (scope != null && scope == _savedOverviewScope &&
          !AppCache.isNetworkFailure(error)) _savedOverview = null;
      throw error;
    }).whenComplete(() {
      if (identical(_pendingOverview, pending)) _pendingOverview = null;
    });
    return _pendingOverview = pending;
  }

  Future<List<dynamic>> connections({bool allowRetained = false}) async {
    try {
      final res = await ApiClient.dio.get<List<dynamic>>('/api/tally/connections/');
      return res.data ?? [];
    } on DioException catch (error) {
      if (allowRetained && AppCache.isNetworkFailure(error)) {
        Map<String, dynamic>? connection;
        for (final projection in [CatalogueSync.ledgerGroups, CatalogueSync.units, CatalogueSync.stockItems]) {
          final options = await projection.retainedOptions();
          final id = options?['connection_id'];
          final name = options?['connection_name'];
          if (id is int && name is String) {
            connection ??= {'id': id, 'name': name};
            if (options?['master_profile'] case final String profile) {
              connection['master_profile'] = profile;
            }
          }
        }
        if (connection != null) return [connection];
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> preparedLedgers(int connectionId,
      {int page = 1}) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/ledgers/',
      queryParameters: {
        'connection': connectionId,
        'prepared': 'true',
        'page': page,
        'page_size': 50,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> updateAccountingConfig(
    int connectionId,
    Map<String, dynamic> config,
  ) async {
    final res = await ApiClient.dio.patch<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/',
      data: {'accounting_config': config},
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> salesRules(int connectionId) async =>
      (await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/tally/connections/$connectionId/sales-rules/',
      ))
          .data ??
      {};

  Future<void> saveSalesRule(int connectionId, Map<String, dynamic> rule,
      {String? ruleId, bool preferences = false, String? workspace}) async {
    final path = '/api/tally/connections/$connectionId/sales-rules/';
    final options = workspace == null ? null : ApiClient.pinWorkspace(workspace);
    if (ruleId != null || preferences) {
      await ApiClient.dio.patch(ruleId == null ? path : '$path$ruleId/',
          data: rule, options: options);
    } else {
      await ApiClient.dio.post(path, data: rule, options: options);
    }
  }

  Future<Map<String, dynamic>> autoConfigureAccounting(int connectionId) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/accounting/auto-configure/',
      data: {'connection': connectionId},
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> accountingReadiness(
    int connectionId, {
    bool preview = false,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/accounting-readiness/',
      queryParameters: preview ? {'preview': 'true'} : null,
    );
    return res.data ?? {};
  }

  Future<void> deleteConnection(int connectionId, String pin,
      {String? workspace}) async {
    await ApiClient.dio.delete('/api/tally/connections/$connectionId/',
        data: {'pin': pin},
        options: workspace == null ? null : ApiClient.pinWorkspace(workspace));
  }

  Future<Map<String, dynamic>> customerGroups(
      {int? connectionId, bool allowRetained = false}) async {
    try {
      final res = await ApiClient.dio.get<Map<String, dynamic>>('/api/tally/customer-groups/',
          queryParameters: {if (connectionId != null) 'connection': connectionId});
      return res.data ?? {};
    } on DioException catch (error) {
      if (allowRetained && AppCache.isNetworkFailure(error)) {
        final revision = ApiClient.commercialReadRevision.value;
        final options = await CatalogueSync.ledgerGroups.retainedOptions();
        final groups = await CatalogueSync.ledgerGroups.allDirectoryRows();
        final customers = await CatalogueSync.directory.allDirectoryRows();
        final groupsUntil = await CatalogueSync.ledgerGroups.retainedDeadline();
        final customersUntil = await CatalogueSync.directory.retainedDeadline();
        if (groups != null && customers != null &&
            groupsUntil != null && customersUntil != null &&
            (connectionId == null || options?['connection_id'] == connectionId) &&
            revision == ApiClient.commercialReadRevision.value) {
          final byGroup = <int, List<Map<String, dynamic>>>{};
          for (final customer in customers) {
            if (customer['group_id'] case final int id) {
              byGroup.putIfAbsent(id, () => []).add({
                'id': customer['id'], 'name': customer['name'], 'group': id,
                'ledger': customer['tally_ledger_id'], 'gst': (customer['profile'] as Map?)?['gst'],
                'is_active': customer['is_active'],
              });
            }
          }
          return {'_retained_until': min(groupsUntil, customersUntil), 'results': [
            for (final group in groups)
              if (byGroup.containsKey(group['id']))
                {...group, 'customers': byGroup[group['id']]},
          ]};
        }
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> managementAudit({
    int? connectionId,
    int page = 1,
    int pageSize = 50,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/management-audit/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
        'page': page,
        'page_size': pageSize,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> outstandingSummary({
    int? connectionId,
  }) async {
    final res = await ApiClient.getCommercial<Map<String, dynamic>>(
      '/api/tally/outstanding/summary/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> financialReport({
    required String workspace,
    int? customerId,
    int? connectionId,
    required String part,
    required int page,
    String? nativeId,
    String? from,
    String? to,
  }) async {
    final path = customerId == null
        ? '/api/tally/outstanding/summary/'
        : '/api/tally/customers/$customerId/outstanding/';
    final response = await ApiClient.getCommercial<Map<String, dynamic>>(
      path,
      workspace: workspace,
      queryParameters: {
        'report': 'financial',
        'part': part,
        'page': page,
        'page_size': 15,
        if (connectionId != null) 'connection': connectionId,
        if (nativeId != null) 'id': nativeId,
        if (from != null && to != null) 'from': from,
        if (from != null && to != null) 'to': to,
      },
    );
    final data = response.data;
    return data?['workspace'] == workspace ? data! : {};
  }

  Stream<Map<String, dynamic>> retainedFinancialReport({
    required String workspace,
    required bool online,
    int? customerId,
    int? connectionId,
    required String part,
    required int page,
    String? nativeId,
    String? from,
    String? to,
  }) async* {
    final session = LedgerMirror.enabled ? LedgerMirror.sessionScope() : null;
    final projectedBills = customerId != null && connectionId == null &&
        nativeId == null && from == null && to == null && part == 'bills';
    final scope = session == null
        ? null
        : LedgerMirror.reportScope(
            session,
            [customerId, connectionId, part, page, nativeId, from, to],
          );
    final revision = ApiClient.commercialReadRevision.value;
    bool current() =>
        revision == ApiClient.commercialReadRevision.value &&
        (ApiClient.workspace == null || ApiClient.workspace == workspace) &&
        (session == null || LedgerMirror.sessionScope() == session);
    Map<String, dynamic>? saved;
    if (scope != null && session != null) {
      if (!projectedBills) {
        try {
          saved = await LedgerMirror.instance.readDocument(scope, session);
        } catch (_) {}
      }
      if (customerId != null &&
          connectionId == null &&
          nativeId == null &&
          from == null &&
          to == null &&
          (part == 'overview' || part == 'bills')) {
        try {
          final projected = await CatalogueSync.finance
              .readCustomerFinance(customerId, part, page);
          if (projected != null &&
              (projected['_retained_at'] as int) >
                  ((saved?['_retained_at'] as int?) ?? 0)) {
            saved = {...projected, 'workspace': workspace};
          }
        } catch (_) {
          // The existing on-demand cache and authorized online report still apply.
        }
      }
      if (!current()) return;
      if (saved?['workspace'] == workspace) yield saved!;
    }
    if (!current()) return;
    if (!online) {
      if (saved?['workspace'] != workspace) yield {};
      return;
    }
    try {
      final result = await financialReport(
          workspace: workspace,
          customerId: customerId,
          connectionId: connectionId,
          part: part,
          page: page,
          nativeId: nativeId,
          from: from,
          to: to);
      if (!current()) return;
      yield result;
      if (scope != null && session != null && !projectedBills) {
        try {
          if (result['mode'] == 'TALLY') {
            await LedgerMirror.instance.saveDocument(scope, session, result);
          } else {
            await LedgerMirror.instance.forgetDocument(scope);
          }
        } catch (_) {}
      }
    } catch (error) {
      if (!current()) return;
      if (!ApiClient.mapError(error).isNetwork) {
        if (scope != null) {
          try {
            await LedgerMirror.instance.forgetDocument(scope);
          } catch (_) {}
        }
        yield {};
      } else if (saved?['workspace'] != workspace) {
        yield {};
      }
    }
  }

  Stream<Map<String, dynamic>> archivedFinancePages({
    required String workspace,
    required Map<String, Object> filters,
  }) async* {
    Future<Map<String, dynamic>?> retained() async {
      if (!CatalogueSync.ordersEnabled || workspace != (ApiClient.workspace ?? SyncStore.instance.workspace)) return null;
      final part = filters['part'];
      final page = filters['page'] as int? ?? 1;
      final dataset = filters['dataset'] as int?;
      const size = 15;
      if (part == 'generations') {
        final options = await CatalogueSync.orderArchives.retainedOptions();
        final expiry = await CatalogueSync.orderArchives.retainedDeadline();
        if (options == null || expiry == null) return null;
        final sources = (options['generations'] as List).where((row) => dataset == null || row['dataset_id'] == dataset).toList();
        return {'results': sources.skip((page - 1) * size).take(size).toList(), '_retained_until': expiry,
          'previous': page > 1 ? 'local' : null, 'next': page * size < sources.length ? 'local' : null};
      }
      if (part != 'orders' || dataset == null) return null;
      final records = await CatalogueSync.orderArchives.readOrders(page: page, pageSize: size, dataset: dataset);
      if (records == null) return null;
      return {'results': [for (final order in records.rows) {...order, 'customer': order['name'],
          'invoices': order['dispatch_invoices']}], '_retained_until': records.expiresAt,
        'previous': page > 1 ? 'local' : null, 'next': page * size < records.count ? 'local' : null};
    }

    final revision = ApiClient.commercialReadRevision.value;
    bool current() => revision == ApiClient.commercialReadRevision.value &&
        !ApiClient.commercialRefreshPending &&
        workspace == (ApiClient.workspace ?? SyncStore.instance.workspace);
    if (!current()) return;
    Map<String, dynamic>? saved;
    try {
      saved = await retained();
    } catch (_) {
      // A missing or unavailable projection can still use the authorized API.
    }
    if (!current()) return;
    if (saved != null &&
        (saved['_retained_until'] as int) > DateTime.now().millisecondsSinceEpoch) {
      yield saved;
      if (!current() || ApiClient.workspace == null) return;
    } else {
      saved = null;
    }
    try {
      final response = await ApiClient.getCommercial<Map<String, dynamic>>(
        '/api/tally/outstanding/summary/', workspace: workspace,
        queryParameters: {'report': 'archive', 'company': workspace.split(':').first, 'page_size': 15, ...filters},
      );
      if (!current()) return;
      final data = response.data;
      yield data?['workspace'] == workspace && data?['historical'] == true ? data! : {};
    } on DioException catch (error) {
      if (!current()) return;
      if (saved != null && AppCache.isNetworkFailure(error)) return;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> archivedFinance({
    required String workspace,
    required Map<String, Object> filters,
  }) => archivedFinancePages(workspace: workspace, filters: filters).last;

  Future<Map<String, dynamic>> outstandingCustomers({
    int? connectionId,
    String? search,
    int page = 1,
    int pageSize = 50,
  }) async {
    final res = await ApiClient.getCommercial<Map<String, dynamic>>(
      '/api/tally/outstanding/customers/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
        if (search != null && search.isNotEmpty) 'search': search,
        'page': page,
        'page_size': pageSize,
      },
    );
    return res.data ?? {};
  }

  /// Provisions a Tally connection + agent and returns its one-time
  /// registration key and agent identifier.
  Future<Map<String, dynamic>> provision({
    required String externalId,
    String companyName = '',
    String agentName = '',
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/registration-keys/',
      data: {
        'external_id': externalId,
        'tally_company_name': companyName,
        'agent_name': agentName,
      },
    );
    return res.data ?? {};
  }

  Future<List<dynamic>> connectorKeys() async {
    final res =
        await ApiClient.dio.get<List<dynamic>>('/api/tally/connector-keys/');
    return res.data ?? [];
  }

  Future<List<Map>> connectedTallyDevices(String workspace) async {
    final result = await ApiClient.getCommercial<dynamic>(
      '/api/tally/connections/',
      workspace: workspace,
      queryParameters: {'view': 'connector'},
    );
    if (result.data case final Map data) {
      return (data['devices'] as List? ?? []).whereType<Map>().toList();
    }
    // Earlier backends expose company-level connector observations in overview.
    final overview = await ApiClient.getCommercial<Map<String, dynamic>>(
      '/api/tally/overview/', workspace: workspace,
    );
    return [
      for (final connection in (overview.data?['connections'] as List? ?? []).whereType<Map>())
        if (connection['agent'] case final Map agent when agent['last_seen_at'] != null)
          {
            'company': connection['name'],
            'name': agent['name'],
            'last_seen_at': agent['last_seen_at'],
            'status': 'UNKNOWN',
          },
    ];
  }

  Future<Map<String, dynamic>> createDevicePairingCode({
    required String workspace,
    required int companyId,
    required String deviceId,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/device-pairing/',
      options: ApiClient.pinWorkspace(workspace),
      queryParameters: {'company': companyId},
      data: {'device': deviceId},
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> createConnectorKey({
    String name = '',
    int? expiresInDays,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/connector-keys/',
      data: {
        'name': name,
        if (expiresInDays != null) 'expires_in_days': expiresInDays,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> revokeConnectorKey(int id) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/connector-keys/$id/revoke/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> rotateConnectorKey(int id) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/connector-keys/$id/rotate/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> groups({
    int? connectionId,
    String? search,
    int page = 1,
    int pageSize = 50,
    bool preferRetained = false,
  }) async {
    if (preferRetained) {
      final saved = await CatalogueSync.ledgerGroups.accountingPage(
          connectionId: connectionId,
          search: search,
          page: page,
          pageSize: pageSize);
      if (saved != null) return saved;
    }
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/groups/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
        if (search != null && search.isNotEmpty) 'search': search,
        'page': page,
        'page_size': pageSize,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> groupDetail(int id) async {
    final res =
        await ApiClient.dio.get<Map<String, dynamic>>('/api/tally/groups/$id/');
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> voucherTypes({
    int? connectionId,
    String? search,
    int pageSize = 500,
  }) async {
    return _referenceList(CatalogueSync.voucherTypes, '/api/tally/voucher-types/', {
        if (connectionId != null) 'connection': connectionId,
        if (search != null && search.isNotEmpty) 'search': search,
        'page_size': pageSize,
      });
  }

  Future<List<dynamic>> indianStates() async {
    final options = await CatalogueSync.units.retainedOptions();
    if (options?['indian_states'] case final List<dynamic> states) return states;
    final res = await ApiClient.dio.get<List<dynamic>>('/api/tally/indian-states/');
    return res.data ?? [];
  }

  Future<Map<String, dynamic>> units(
      {int? connectionId, String? search, bool catalog = false, bool preferRetained = false}) async {
    return _referenceList(CatalogueSync.units, '/api/tally/units/', {
        if (connectionId != null) 'connection': connectionId,
        if (catalog) 'catalog': 'true',
        if (search != null && search.isNotEmpty) 'search': search,
        'page_size': 500,
      }, preferRetained: preferRetained);
  }

  Future<Map<String, dynamic>> gstRegistrations({int? connectionId}) async {
    return _referenceList(CatalogueSync.gstRegistrations, '/api/tally/gst-registrations/', {
        if (connectionId != null) 'connection': connectionId,
      });
  }

  Future<Map<String, dynamic>> testCompanyAuthorization(
      int connectionId) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/test-authorization/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> updateTestCompanyAuthorization(
    int connectionId, {
    required bool isTestCompany,
    int? agentId,
    bool confirmation = false,
  }) async {
    final res = await ApiClient.dio.patch<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/test-authorization/',
      data: {
        'is_test_company': isTestCompany,
        if (agentId != null) 'agent': agentId,
        if (confirmation) 'confirmation': true,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> mappingRules(int connectionId) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/mapping-rules/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> createMappingRule(
      int connectionId, Map<String, dynamic> data) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/mapping-rules/create/',
      data: data,
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> updateMappingRule(
      int connectionId, int id, Map<String, dynamic> data) async {
    final res = await ApiClient.dio.patch<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/mapping-rules/$id/',
      data: data,
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> taxLedgerRules(int connectionId) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/tax-ledger-rules/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> createTaxLedgerRule(
      int connectionId, Map<String, dynamic> data) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/tax-ledger-rules/create/',
      data: data,
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> updateTaxLedgerRule(
      int connectionId, int id, Map<String, dynamic> data) async {
    final res = await ApiClient.dio.patch<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/tax-ledger-rules/$id/',
      data: data,
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> optionalVoucherPolicy(int connectionId) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/optional-voucher-policy/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> updateOptionalVoucherPolicy(
      int connectionId, Map<String, dynamic> data) async {
    final res = await ApiClient.dio.patch<Map<String, dynamic>>(
      '/api/tally/connections/$connectionId/optional-voucher-policy/',
      data: data,
    );
    return res.data ?? {};
  }

  Future<List<dynamic>> agents() async {
    try {
      final res = await ApiClient.dio.get<List<dynamic>>('/api/tally/agents/');
      return res.data ?? [];
    } on DioException catch (error) {
      if (AppCache.isNetworkFailure(error)) {
        final saved = await CatalogueSync.agents.allDirectoryRows();
        if (saved != null) {
          return [
            for (final row in saved) {...row, 'display_name': row['name'], 'is_active': true},
          ];
        }
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> assignGroup({
    required int agentId,
    required int groupId,
    bool includeNested = true,
    bool confirmChange = false,
    String? workspace,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/assignments/',
      options: workspace == null ? null : ApiClient.pinWorkspace(workspace),
      data: {
        'agent': agentId,
        'group': groupId,
        'include_nested': includeNested,
        if (confirmChange) 'confirm_change': true,
      },
    );
    await _refreshGroupAssignmentCaches();
    return res.data ?? {};
  }

  Future<void> removeGroupAssignment(int id, {String? workspace}) async {
    await ApiClient.dio.delete('/api/tally/assignments/$id/',
        options: workspace == null ? null : ApiClient.pinWorkspace(workspace));
    await _refreshGroupAssignmentCaches();
  }

  Future<void> _refreshGroupAssignmentCaches() async {
    for (final namespace in ['agents', 'agent', 'customers', 'customer']) {
      await AppCache.invalidate(namespace);
    }
    SyncSignals.instance.agents.value++;
    SyncSignals.instance.customers.value++;
  }

  Future<Map<String, dynamic>> ledgers({
    int? connectionId,
    String? search,
    String? purpose,
    bool? customers,
    bool? mapped,
    int? groupId,
    int? agentId,
    int page = 1,
    int pageSize = 50,
    bool preferRetained = false,
  }) async {
    if (preferRetained &&
        purpose == null &&
        customers == null &&
        mapped == null &&
        groupId == null &&
        agentId == null) {
      final saved = await CatalogueSync.ledgerMasters.accountingPage(
          connectionId: connectionId,
          search: search,
          page: page,
          pageSize: pageSize);
      if (saved != null) return saved;
    }
    final data = <String, dynamic>{'page': page, 'page_size': pageSize};
    if (connectionId != null) data['connection'] = connectionId;
    if (purpose != null) data['purpose'] = purpose;
    if (search != null && search.isNotEmpty) data['search'] = search;
    if (customers != null) data['customers'] = customers.toString();
    if (mapped != null) data['mapped'] = mapped.toString();
    if (groupId != null) data['group'] = groupId;
    if (agentId != null) data['agent'] = agentId;
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/ledgers/',
      queryParameters: data,
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> syncHistory({
    int? connectionId,
    String? status,
    int page = 1,
    int pageSize = 50,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/sync/history/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
        if (status != null) 'status': status,
        'page': page,
        'page_size': pageSize,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> syncRuns({
    int? connectionId,
    String? status,
    int page = 1,
    int pageSize = 50,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/sync-runs/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
        if (status != null) 'status': status,
        'page': page,
        'page_size': pageSize,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> vouchers({
    int? connectionId,
    String? search,
    int page = 1,
    int pageSize = 50,
  }) async {
    try {
      final res = await ApiClient.getCommercial<Map<String, dynamic>>(
        '/api/tally/vouchers/',
        queryParameters: {
          if (connectionId != null) 'connection': connectionId,
          if (search != null && search.isNotEmpty) 'search': search,
          'page': page,
          'page_size': pageSize,
        },
      );
      return res.data ?? {};
    } catch (error) {
      if (!ApiClient.mapError(error).isNetwork) rethrow;
      final retained = await CatalogueSync.voucherSummaries.accountingPage(
          connectionId: connectionId,
          page: page,
          pageSize: pageSize,
          search: search);
      if (retained != null) return retained;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> voucherDetail(int id,
      {int? postedVersion}) async {
    final res = await ApiClient.getCommercial<Map<String, dynamic>>(
      '/api/tally/vouchers/$id/',
      queryParameters: postedVersion == null
          ? null
          : {
              'part': 'postings',
              'version': postedVersion,
            },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> ledgerVouchers(
    int id, {
    int page = 1,
    int? customerId,
    String? capture,
    String? from,
    String? to,
  }) async {
    final res = await ApiClient.getCommercial<Map<String, dynamic>>(
      '/api/tally/ledgers/$id/',
      queryParameters: {
        'part': 'vouchers',
        'page': page,
        if (customerId != null) 'customer': customerId,
        if (capture != null) 'capture': capture,
        if (from != null) 'from': from,
        if (to != null) 'to': to,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> ledgerStatement(
    int ledgerId, {
    int? customerId,
    int page = 1,
    String? version,
    String? from,
    String? to,
    String? category,
    String? search,
    bool export = false,
    Map<String, dynamic>? mirror,
  }) async {
    final response = await ApiClient.getCommercial<Map<String, dynamic>>(
      '/api/tally/ledgers/$ledgerId/statement/',
      queryParameters: {
        if (customerId != null) 'customer': customerId,
        if (version != null) 'version': version,
        if (from != null && to != null) ...{'from': from, 'to': to},
        if (category != null) 'category': category,
        if (search != null && search.isNotEmpty) 'search': search,
        if (export) 'export': 'statement' else 'page': page,
        if (mirror != null) ...mirror,
      },
    );
    return response.data ?? {};
  }

  Future<Map<String, dynamic>?> retainedLedgerVoucherDocument(
      int ledgerId, int voucherId,
      {required int version,
      required String kind,
      int? customerId,
      bool followLatest = false}) async {
    if (!LedgerMirror.enabled) return null;
    final session = LedgerMirror.sessionScope();
    if (session == null) return null;
    final revision = ApiClient.commercialReadRevision.value;
    final mirror = LedgerMirror.instance;
    Map<String, dynamic>? saved;
    if (customerId != null) {
      saved = await mirror.readHistoryDocument(
          ledgerId, customerId, voucherId, version, kind, latest: followLatest);
    } else if (!followLatest) {
      final scope =
          '${LedgerMirror.ledgerScope(session, ledgerId, null)}$kind:$voucherId:$version';
      saved = await mirror.readDocument(scope, session);
    }
    return saved != null &&
            LedgerMirror.sessionScope() == session &&
            ApiClient.commercialReadRevision.value == revision
        ? {...saved, 'available_offline': true}
        : null;
  }

  Future<Map<String, dynamic>> ledgerVoucherDocument(
      int ledgerId, int voucherId,
      {required int version,
      required String kind,
      int? customerId,
      bool allowOffline = true,
      bool retain = true,
      bool followLatest = false,
      bool requireExactVersion = false}) async {
    final session = LedgerMirror.enabled ? LedgerMirror.sessionScope() : null;
    final revision = ApiClient.commercialReadRevision.value;
    final scope = session == null
        ? null
        : '${LedgerMirror.ledgerScope(session, ledgerId, customerId)}$kind:$voucherId:$version';
    try {
      final response = await ApiClient.getCommercial<Map<String, dynamic>>(
        '/api/tally/ledgers/$ledgerId/vouchers/$voucherId/',
        queryParameters: {
          'version': version,
          'kind': kind,
          if (requireExactVersion) 'exact': '1',
          if (followLatest && kind == 'capture') 'latest': '1',
          if (customerId != null) 'customer': customerId
        },
      );
      if (revision != ApiClient.commercialReadRevision.value) {
        throw ApiException('Refresh the commercial workspace before retrying.',
            statusCode: 409);
      }
      final document = response.data ?? <String, dynamic>{};
      final documentVersion = document['document_version'];
      if (requireExactVersion && documentVersion != version) {
        throw StateError('The voucher version changed during synchronization.');
      }
      if (retain && !followLatest && scope != null && session != null &&
          documentVersion == version) {
        if (LedgerMirror.sessionScope() != session) {
          throw StateError('The active workspace changed.');
        }
        try {
          await LedgerMirror.instance.saveDocument(scope, session, document);
        } catch (_) {
          // The verified online document is still available.
        }
      }
      if (revision != ApiClient.commercialReadRevision.value) {
        throw ApiException('Refresh the commercial workspace before retrying.',
            statusCode: 409);
      }
      return document;
    } on DioException catch (error) {
      if (allowOffline && session != null &&
          revision == ApiClient.commercialReadRevision.value &&
          LedgerMirror.sessionScope() == session &&
          AppCache.isNetworkFailure(error)) {
        final saved = await retainedLedgerVoucherDocument(
            ledgerId, voucherId, version: version, kind: kind,
            customerId: customerId, followLatest: followLatest);
        if (saved != null &&
            revision == ApiClient.commercialReadRevision.value) return saved;
      }
      if (retain && session != null &&
          {401, 403, 404}.contains(error.response?.statusCode)) {
        await LedgerMirror.instance.forgetLedger(session, ledgerId, customerId);
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> ledgerDetail(int id) async {
    final res = await ApiClient.getCommercial<Map<String, dynamic>>(
        '/api/tally/ledgers/$id/');
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> customerMapping({
    int? connectionId,
    String? customerSearch,
    String? ledgerSearch,
    bool? mapped,
    int pageSize = 50,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/customer-mapping/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
        if (customerSearch != null && customerSearch.isNotEmpty)
          'customer_search': customerSearch,
        if (ledgerSearch != null && ledgerSearch.isNotEmpty)
          'ledger_search': ledgerSearch,
        if (mapped != null) 'mapped': mapped.toString(),
        'page_size': pageSize,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> autoMatchCustomers({int? connectionId}) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/customer-mapping/auto-match/',
      data: {
        if (connectionId != null) 'connection': connectionId,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> unmatchedLedgers({
    int? connectionId,
    String? search,
    int pageSize = 50,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/ledgers/unmatched/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
        if (search != null && search.isNotEmpty) 'search': search,
        'page_size': pageSize,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> linkLedger(
    int ledgerId,
    int customerId, {
    bool confirmChange = false,
  }) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/ledgers/$ledgerId/link/',
      data: {
        'customer_id': customerId,
        if (confirmChange) 'confirm_change': true,
      },
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> unlinkLedger(int ledgerId) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/tally/ledgers/$ledgerId/unlink/',
    );
    return res.data ?? {};
  }
}

class DispatchInvoiceRepo {
  Future<Map<String, dynamic>> getOne(int invoiceId) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/orders/invoices/$invoiceId/',
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> approve(int invoiceId,
      {required String workspace, String? action}) async {
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/orders/invoices/$invoiceId/',
      data: action == null ? null : {'action': action},
      options: ApiClient.pinWorkspace(workspace),
    );
    return res.data ?? {};
  }

  Future<Map<String, dynamic>> readiness({
    required int invoiceId,
    int? connectionId,
  }) async {
    final res = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/tally/invoices/$invoiceId/readiness/',
      queryParameters: {
        if (connectionId != null) 'connection': connectionId,
      },
    );
    return res.data ?? {};
  }
}
