import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/router/route_observer.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/perf.dart';
import '../../core/utils/text_symbols.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../providers.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/widgets.dart';
import '../items/catalogue_sync.dart';
import 'local_order_draft.dart';
import 'order_flow_utils.dart';

class _LoadError {
  const _LoadError.notfound()
      : notfound = true,
        message = null;
  const _LoadError.error(this.message) : notfound = false;
  final bool notfound;
  final String? message;
}

/// Step 2 - order details + item list. Mirrors the agent
/// `order/new/[id]/page.tsx` shared by the admin flow.
///
/// When [editOrderId] is set the same cart is reused to edit an existing
/// (placed) order instead of building a draft: the order details + item rows
/// + totals all behave identically, only the footer action ("Save Order") and
/// the header differ.
class OrderCreateScreen extends ConsumerStatefulWidget {
  const OrderCreateScreen({
    super.key,
    required this.customerId,
    this.editOrderId,
  });

  final int customerId;

  /// When set, this screen edits the given existing order instead of the
  /// draft in [OrderDraftSession]. [customerId] is ignored in this mode (the
  /// order's own customer is used).
  final int? editOrderId;

  @override
  ConsumerState<OrderCreateScreen> createState() => _OrderCreateScreenState();
}

class _OrderCreateScreenState extends ConsumerState<OrderCreateScreen>
    with RouteAware {
  final _notesController = TextEditingController();
  Timer? _saveDebounce;
  Future<void> _deliveryWrites = Future.value();
  int? _detailsRevision;
  int? _draftScope;
  Timer? _draftLease;
  late final _local =
      _isEdit ? null : OrderDraftSession.localFor(widget.customerId);
  List<OrderItem> _localItems = const [];
  int _draftRead = 0;
  bool _checkingCart = false;
  bool get _cartBusy =>
      _local == null &&
      (OrderDraftSession.mutating || OrderDraftSession.refreshNeeded);

  Customer? _customer;
  Order? _order;
  List<Transport> _transports = const [];
  bool? _transportsAvailable;
  _LoadError? _loadError;
  bool _loading = true;
  bool _placing = false;

  DateTime? _expectedDate;
  int? _preferredTransport;
  String _notes = '';
  bool _ready = false;
  bool _editCommitted = false;

  bool get _isEdit => widget.editOrderId != null;

  /// Order id the cart operates on: the draft in the session (create flow) or
  /// the fixed order id (edit flow).
  int? get _orderId => _isEdit ? widget.editOrderId : OrderDraftSession.orderId;

  /// Customer id used to build the scanner/search/picker routes. For edits the
  /// route's [Widget.customerId] is a placeholder, so the order's own customer
  /// is used.
  int get _effectiveCustomerId =>
      _isEdit ? (_order?.customer.id ?? 0) : widget.customerId;

  @override
  void initState() {
    super.initState();
    Perf.start('ocreate');
    if (_local != null) {
      ApiClient.commercialReadRevision.addListener(_refreshLocal);
      CatalogueSync.directory.directoryRevision.addListener(_refreshLocal);
      SyncSignals.instance.customers.addListener(_refreshLocal);
    } else {
      OrderDraftSession.cartRevision.addListener(_onCartMutation);
      ApiClient.commercialReadRevision.addListener(_onCartScopeChanged);
      ref.listenManual(connectivityProvider, (before, after) {
        if (before?.valueOrNull == false && after.valueOrNull == true) {
          _reloadOrder();
        }
      });
    }
    _load();
    _loadTransports();
    SyncSignals.instance.transports.addListener(_refreshTransportOptions);
    CatalogueSync.transports.directoryRevision
        .addListener(_readTransportOptions);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) routeObserver.subscribe(this, route);
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _saveDebounce?.cancel();
    _draftLease?.cancel();
    ApiClient.commercialReadRevision.removeListener(_refreshLocal);
    CatalogueSync.directory.directoryRevision.removeListener(_refreshLocal);
    SyncSignals.instance.customers.removeListener(_refreshLocal);
    OrderDraftSession.cartRevision.removeListener(_onCartMutation);
    ApiClient.commercialReadRevision.removeListener(_onCartScopeChanged);
    SyncSignals.instance.transports.removeListener(_refreshTransportOptions);
    CatalogueSync.transports.directoryRevision
        .removeListener(_readTransportOptions);
    _notesController.dispose();
    super.dispose();
  }

  @override
  void didPopNext() {
    if (_local != null) _loadLocal();
  }

  void _onCartScopeChanged() {
    if (_draftScope == null ||
        _draftScope == ApiClient.commercialReadRevision.value) return;
    OrderDraftSession.clear();
    setState(() {
      _customer = null;
      _order = null;
      _ready = false;
      _loadError =
          const _LoadError.error('Reopen the draft in the current workspace.');
    });
  }

  void _onCartMutation() {
    if (!mounted || _order == null || _order!.id != OrderDraftSession.orderId)
      return;
    setState(() {});
    if (OrderDraftSession.mutating && Perf.isRunning('tap:order-cart-change')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Perf.end('tap:order-cart-change', 'accepted action to cart frame');
        }
      });
    }
    if (OrderDraftSession.refreshNeeded) _reloadOrder();
  }

  void _refreshTransportOptions() => _loadTransports(forceRefresh: true);
  void _readTransportOptions() => unawaited(_loadTransports());

  Future<void> _loadTransports({bool forceRefresh = false}) async {
    try {
      final transports =
          await repos.transport.active(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        _transports = transports;
        _transportsAvailable = true;
        if (_preferredTransport != null &&
            !transports
                .any((transport) => transport.id == _preferredTransport)) {
          _preferredTransport = null;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _transportsAvailable = false);
    }
  }

  Future<void> _refreshLocal() => _loadLocal();

  Future<void> _loadLocal({bool initial = false}) async {
    final local = _local!;
    final read = ++_draftRead;
    _draftLease?.cancel();
    try {
      final expiry = await local.lease();
      if (expiry == null)
        throw Exception('Reconnect to refresh access to this customer.');
      final items = await local.items();
      if (!mounted || read != _draftRead) return;
      final remaining = expiry - DateTime.now().millisecondsSinceEpoch;
      _draftLease = Timer(
          Duration(milliseconds: remaining > 0 ? remaining : 0), _refreshLocal);
      setState(() {
        _customer = local.customer;
        _localItems = items;
        if (initial || !_ready) {
          _expectedDate =
              DateTime.tryParse('${local.fields['expected_delivery_date']}');
          _preferredTransport = local.fields.containsKey('preferred_transport')
              ? local.fields['preferred_transport'] as int?
              : local.customer.preferredTransport;
          _notes = local.fields['notes'] as String? ?? '';
          _notesController.text = _notes;
        }
        _loading = false;
        _ready = true;
        _loadError = null;
      });
    } catch (error) {
      if (!mounted || read != _draftRead) return;
      setState(() {
        _customer = null;
        _localItems = const [];
        _loading = false;
        _loadError =
            _LoadError.error(error.toString().replaceFirst('Exception: ', ''));
      });
    }
  }

  Future<void> _load() async {
    if (_local != null) return _loadLocal(initial: true);
    final orderId = _orderId;
    final scope = ApiClient.commercialReadRevision.value;
    if (orderId == null) {
      setState(() {
        _loadError = const _LoadError.notfound();
        _loading = false;
      });
      return;
    }
    try {
      // In edit mode the customer is resolved from the order itself (the route
      // only carries the order id), so fetch it first.
      final editOrder = _isEdit ? await repos.order.getOne(orderId) : null;
      if (!mounted || scope != ApiClient.commercialReadRevision.value) return;
      final customerId = _isEdit ? editOrder!.customer.id : widget.customerId;
      OrderDraftSession.start(orderId: orderId, customerId: customerId);

      final results = await Future.wait([
        repos.customer.getOne(customerId),
        _isEdit ? Future<Order>.value(editOrder!) : repos.order.getOne(orderId),
      ]);
      if (!mounted || scope != ApiClient.commercialReadRevision.value) return;
      final customer = results[0] as Customer;
      final order = results[1] as Order;
      if (!_isEdit && customerId != order.customer.id) {
        throw const FormatException(
            'This draft belongs to a different customer.');
      }
      OrderDraftSession.replaceCart(order.items, status: order.status);
      setState(() {
        _customer = customer;
        _order = order;
        _draftScope = scope;
        _detailsRevision = order.detailsRevision;
        _preferredTransport =
            order.preferredTransport ?? customer.preferredTransport;
        _expectedDate = DateTime.tryParse(order.expectedDeliveryDate ?? '');
        _notes = order.notes ?? '';
        _notesController.text = _notes;
        _ready = true;
        _loading = false;
        _loadError = null;
      });
      Perf.end('ocreate', 'TTC');
    } catch (e) {
      if (!mounted) return;
      final api = ApiClient.mapError(e);
      setState(() {
        _loadError = api.statusCode == 404
            ? const _LoadError.notfound()
            : _LoadError.error(api.message);
        _loading = false;
      });
    }
  }

  void _scheduleSave() {
    if (!_ready || _placing) return;
    _saveDebounce?.cancel();
    if (_local != null) {
      unawaited(_saveFields().catchError((Object error) {
        if (mounted)
          AppToast.error(
              context, error.toString().replaceFirst('Exception: ', ''));
      }));
    } else {
      _saveDebounce = Timer(const Duration(milliseconds: 600), _saveFields);
    }
  }

  Future<void> _saveFields() async {
    // In edit mode fields are committed through save-edit (which restores and
    // re-deducts stock in one request); a PATCH here would round-trip an
    // already-EDITING order's fields separately.
    if (_isEdit) return;
    if (_local case final LocalOrderDraft draft) {
      if (!draft.pending)
        await draft.saveFields({
          'expected_delivery_date':
              _expectedDate == null ? null : toApiDate(_expectedDate!),
          'preferred_transport': _preferredTransport,
          'notes': _notes.isEmpty ? null : _notes,
        });
      return;
    }
    final orderId = _order?.id;
    final draftScope = _draftScope;
    if (orderId == null) return;
    final fields = {
      'expected_delivery_date':
          _expectedDate == null ? null : toApiDate(_expectedDate!),
      'preferred_transport': _preferredTransport,
      'notes': _notes.isEmpty ? null : _notes,
    };
    _deliveryWrites = _deliveryWrites.then((_) async {
      if (!mounted ||
          !_ready ||
          _placing ||
          orderId != _orderId ||
          draftScope != ApiClient.commercialReadRevision.value) return;
      try {
        _detailsRevision = await repos.order.saveDraftDetails(orderId, {
          ...fields,
          if (_detailsRevision != null) 'details_revision': _detailsRevision,
        });
      } catch (error) {
        if (mounted &&
            !_placing &&
            orderId == _orderId &&
            draftScope == ApiClient.commercialReadRevision.value &&
            ApiClient.mapError(error).statusCode == 409) {
          AppToast.error(context,
              'Order details changed. Reload before saving these changes.');
        }
      }
    });
    await _deliveryWrites;
  }

  List<OutOfStockItem> _outOfStockItems(dynamic data) {
    if (data is Map && data['out_of_stock_items'] is List) {
      return asList(data['out_of_stock_items'], OutOfStockItem.fromJson);
    }
    return const [];
  }

  /// Finishes editing an existing order by committing edit mode via save-edit
  /// (restores snapshot stock, re-deducts the final items and applies the
  /// order fields in one request). On success the draft session is released and
  /// control returns to the order status screen (which reloads).
  Future<void> _finishEdit() async {
    final orderId = OrderDraftSession.orderId;
    if (orderId == null || _placing || _cartBusy) return;
    _saveDebounce?.cancel();
    setState(() => _placing = true);
    try {
      await repos.order.saveEdit(
        orderId,
        expectedDeliveryDate:
            _expectedDate == null ? null : toApiDate(_expectedDate!),
        preferredTransport: _preferredTransport,
        notes: _notes.isEmpty ? null : _notes,
        detailsRevision: _detailsRevision,
      );
      _editCommitted = true;
      OrderDraftSession.clear();
      if (!mounted) return;
      AppToast.success(context, 'Order updated successfully!');
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/admin/order/status/$orderId');
      }
    } on ApiException catch (e) {
      final items = _outOfStockItems(e.data);
      if (items.isNotEmpty) {
        await _showOutOfStock(items);
      } else if (mounted) {
        AppToast.error(context, e.message);
      }
      if (mounted) setState(() => _placing = false);
    } catch (e) {
      if (mounted) {
        AppToast.error(context, e.toString().replaceFirst('Exception: ', ''));
        setState(() => _placing = false);
      }
    }
  }

  Future<void> _footerAction() => _isEdit ? _finishEdit() : _placeOrder();

  Future<void> _placeOrder() async {
    if (_local case final LocalOrderDraft draft) {
      if (_placing) return;
      final offline = ref.read(connectivityProvider).valueOrNull == false;
      _saveDebounce?.cancel();
      setState(() => _placing = true);
      try {
        await _saveFields();
        if (offline) {
          await draft.queue();
          if (identical(OrderDraftSession.localFor(widget.customerId), draft)) {
            OrderDraftSession.clear();
          }
          if (mounted && draft.sameScope) {
            AppToast.success(context, 'Order queued for automatic submission');
            context.go('/admin');
          }
          return;
        }
        final orderId = await draft.submit();
        if (identical(OrderDraftSession.localFor(widget.customerId), draft)) {
          OrderDraftSession.clear();
        }
        if (mounted && draft.sameScope) {
          AppToast.success(context, 'Order placed successfully!');
          context.go('/admin/order/status/$orderId/form');
        }
      } catch (error) {
        if (mounted)
          AppToast.error(
              context,
              error is ApiException
                  ? error.message
                  : error.toString().replaceFirst('Exception: ', ''));
      } finally {
        if (mounted) setState(() => _placing = false);
      }
      return;
    }
    final orderId = _order?.id;
    if (_placing || _cartBusy || orderId == null || orderId != _orderId) return;
    final duplicates =
        computeDuplicateGroups(OrderDraftSession.cartItems ?? _order!.items);
    if (duplicates.isNotEmpty) {
      final proceed = await _confirmMerge(duplicates);
      if (proceed != true || !mounted || _placing) return;
      await _place(orderId, mergeDuplicates: true);
      return;
    }
    await _place(orderId);
  }

  Future<void> _place(int orderId, {bool mergeDuplicates = false}) async {
    if (_placing || _cartBusy || orderId != _orderId) return;
    setState(() => _placing = true);
    try {
      _saveDebounce?.cancel();
      await _deliveryWrites;
      if (!mounted ||
          orderId != _orderId ||
          _draftScope != ApiClient.commercialReadRevision.value) {
        throw const FormatException(
            'Reopen the draft in the current workspace.');
      }
      await repos.order.place(
        orderId,
        expectedDeliveryDate:
            _expectedDate == null ? null : toApiDate(_expectedDate!),
        preferredTransport: _preferredTransport,
        notes: _notes.isEmpty ? null : _notes,
        detailsRevision: _detailsRevision,
        mergeDuplicates: mergeDuplicates,
      );
      _ready = false;
      if (orderId != _orderId ||
          _draftScope != ApiClient.commercialReadRevision.value) {
        if (mounted) setState(() => _placing = false);
        return;
      }
      OrderDraftSession.clear();
      if (!mounted) return;
      AppToast.success(context, 'Order placed successfully!');
      context.go('/admin/order/status/$orderId/form');
    } on ApiException catch (e) {
      final items = _outOfStockItems(e.data);
      if (items.isNotEmpty) {
        await _showOutOfStock(items);
      } else if (mounted) {
        AppToast.error(context, e.message);
      }
      if (mounted) setState(() => _placing = false);
      if (mounted &&
          (e.isNetwork || e.statusCode == null || (e.statusCode ?? 0) >= 500)) {
        OrderDraftSession.requireReconciliation();
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, e.toString().replaceFirst('Exception: ', ''));
        setState(() => _placing = false);
      }
    }
  }

  Future<void> _deleteItem(OrderItem item) async {
    final orderId = OrderDraftSession.orderId;
    if (_cartBusy ||
        _placing ||
        _local?.pending == true ||
        (orderId == null && _local == null)) return;
    final ok = await confirmDialog(
      context,
      title: 'Remove item?',
      message: 'This action cannot be undone.',
      confirmLabel: 'Remove',
      destructive: true,
      animationStyle: const AnimationStyle(reverseDuration: Duration.zero),
    );
    if (!ok || !mounted || _cartBusy || orderId != _orderId && orderId != null)
      return;
    try {
      if (_local case final LocalOrderDraft draft) {
        await draft.remove(item.id);
        await _loadLocal();
      } else {
        final before = OrderDraftSession.cartItems ?? _order!.items;
        final remaining = before.where((line) => line.id != item.id).toList();
        final draftId = orderId!;
        await OrderDraftSession.mutate(
          draftId: draftId,
          before: before,
          optimistic: remaining,
          write: () async {
            await repos.order.deleteItem(draftId, item.id,
                expected: item, expectedStatus: _order?.status);
            return remaining;
          },
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _reloadOrder() async {
    if (_local != null) return _loadLocal();
    final orderId = _orderId;
    if (orderId == null || _checkingCart || OrderDraftSession.mutating) return;
    final scope = ApiClient.commercialReadRevision.value;
    final cartRevision = OrderDraftSession.cartRevision.value;
    bool current() =>
        mounted &&
        orderId == _orderId &&
        scope == ApiClient.commercialReadRevision.value;
    _checkingCart = true;
    try {
      final order = await repos.order.getOne(orderId);
      if (!current() || cartRevision != OrderDraftSession.cartRevision.value)
        return;
      if (order.status != (_isEdit ? 'EDITING' : 'DRAFT')) {
        _editCommitted = true;
        OrderDraftSession.clear();
        context.go('/admin/order/status/$orderId');
        return;
      }
      OrderDraftSession.replaceCart(order.items, status: order.status);
      setState(() => _order = order);
    } catch (error) {
      if (!current()) return;
      final failure = ApiClient.mapError(error);
      if ({401, 403, 404, 409}.contains(failure.statusCode)) {
        OrderDraftSession.clear();
        setState(() {
          _order = null;
          _ready = false;
          _loadError = failure.statusCode == 404
              ? const _LoadError.notfound()
              : _LoadError.error(failure.message);
        });
      }
    } finally {
      _checkingCart = false;
    }
  }

  void _addItem() {
    if (_cartBusy || _placing) return;
    context.push('/admin/order/new/$_effectiveCustomerId/scan');
  }

  void _editItem(OrderItem item) {
    if (_cartBusy || _placing) return;
    final qr = item.variantQrCode ??
        item.item?.variants
            .where((variant) => variant.id == item.variant)
            .map((variant) => variant.qrCode)
            .firstWhere((code) => code != null && code.isNotEmpty,
                orElse: () => null);
    if (qr == null) {
      AppToast.error(context, 'This item has no QR code to edit.');
      return;
    }
    context.push(
        '/admin/order/new/$_effectiveCustomerId/item/${Uri.encodeComponent(qr)}');
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expectedDate ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 3),
    );
    if (picked != null) {
      setState(() => _expectedDate = picked);
      _scheduleSave();
    }
  }

  Future<void> _handleLeave() async {
    if (_placing || OrderDraftSession.mutating) return;
    if (_local != null) {
      try {
        if (_saveDebounce?.isActive == true) {
          _saveDebounce!.cancel();
          await _saveFields();
        }
      } catch (error) {
        if (mounted) AppToast.error(context, ApiClient.mapError(error).message);
        return;
      }
      if (mounted) context.go('/admin');
      return;
    }
    // Editing an existing order entered edit mode via start-edit; leaving
    // without saving must cancel the backend edit so the order goes back to
    // its previous status (not stuck in EDITING).
    if (_isEdit) {
      if (OrderDraftSession.refreshNeeded) {
        await _reloadOrder();
        return;
      }
      if (!_editCommitted) {
        final orderId = OrderDraftSession.orderId;
        if (orderId != null) {
          try {
            await repos.order.cancelEdit(orderId);
          } catch (_) {
            // Best effort: if the edit already committed or another user
            // finished it, the backend 400 is treated as a no-op.
          }
        }
      }
      OrderDraftSession.clear();
      if (!mounted) return;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/admin');
      }
      return;
    }
    final items =
        OrderDraftSession.cartItems ?? _order?.items ?? const <OrderItem>[];
    if (items.isNotEmpty) {
      final leave = await confirmDialog(
        context,
        title: 'Leave Order?',
        message: 'The draft stays saved for 30 minutes.',
        confirmLabel: 'Leave',
        destructive: true,
      );
      if (leave != true) return;
    }
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/admin');
    }
  }

  Widget _guard(Widget child) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _handleLeave();
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return _guard(const Scaffold(
        backgroundColor: Colors.white,
        body: LoadingSkeleton(layout: LoadingSkeletonLayout.orderDetail),
      ));
    }
    if (_loadError != null) return _guard(_errorScaffold(_loadError!));

    final order = _order;
    final customer = _customer;
    if ((order == null && _local == null) ||
        customer == null ||
        _local?.sameScope == false) {
      return _guard(
          _errorScaffold(const _LoadError.error('Order unavailable.')));
    }

    final items = _local == null
        ? OrderDraftSession.cartItems ?? order!.items
        : _localItems;
    final totalSets = items.fold<int>(0, (sum, i) => sum + i.quantity);
    final totalPieces =
        items.fold<int>(0, (sum, i) => sum + i.quantity * (i.pieceCount ?? 1));
    final totalMoney = items.fold<num>(
        0,
        (sum, i) =>
            sum +
            (num.tryParse(i.displayPrice) ?? 0) *
                i.quantity *
                (i.pieceCount ?? 1));

    return _guard(
      Scaffold(
        backgroundColor: const Color(0xFFF9FAFB),
        body: Column(
          children: [
            _header(items.length),
            const OfflineBanner(),
            if (_local == null && OrderDraftSession.mutating)
              const LinearProgressIndicator(minHeight: 2),
            if (_local == null &&
                (OrderDraftSession.mutationError != null ||
                    OrderDraftSession.refreshNeeded))
              ListTile(
                title: Text(OrderDraftSession.mutationError ??
                    'Checking the last change. Confirm the latest order before continuing.'),
                trailing: OrderDraftSession.refreshNeeded
                    ? TextButton(
                        onPressed: _reloadOrder,
                        child: const Text('Check draft'))
                    : null,
              ),
            if (_local != null &&
                (ref.watch(connectivityProvider).valueOrNull == false ||
                    _local.pending))
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Text(_local.pending
                    ? 'Submission unconfirmed. Use Place Order to check the same submission.'
                    : 'Queued orders submit automatically when connected. '
                        'Unavailable quantities may be reduced or removed.'),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
                children: [
                  _customerCard(customer),
                  const SizedBox(height: 16),
                  _itemsSection(items),
                  if (items.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _totalsCard(totalSets, totalPieces, totalMoney),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorScaffold(_LoadError error) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFBFBFA),
        elevation: 0,
        leading: IconButton(
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/admin'),
          icon: const Icon(Icons.arrow_back, color: Color(0xFF9CA3AF)),
        ),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                error.notfound
                    ? Icons.warning_amber_outlined
                    : Icons.error_outline,
                size: 44,
                color: error.notfound
                    ? const Color(0xFFD97706)
                    : AppColors.textMuted,
              ),
              const SizedBox(height: 12),
              Text(
                error.notfound ? 'Order unavailable' : 'Something went wrong',
                style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF111827)),
              ),
              const SizedBox(height: 6),
              Text(
                error.notfound
                    ? (_isEdit
                        ? 'This order no longer exists or has been deleted.'
                        : 'This order draft has expired or was removed. You can start a new order for this customer.')
                    : (error.message ?? 'Something went wrong'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
              ),
              const SizedBox(height: 20),
              if (error.notfound)
                StockFlowButton(
                  label: _isEdit ? 'Back' : 'Start new order',
                  onPressed: () {
                    OrderDraftSession.clear();
                    if (_isEdit) {
                      if (context.canPop()) {
                        context.pop();
                        return;
                      }
                      context.go('/admin');
                      return;
                    }
                    context.pushReplacement(
                        '/admin/order/new?customer=$_effectiveCustomerId');
                  },
                )
              else
                StockFlowButton(
                  label: 'Retry',
                  onPressed: () {
                    setState(() {
                      _loading = true;
                      _loadError = null;
                    });
                    _load();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(int itemCount) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(6, 14, 16, 14),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                onPressed: _handleLeave,
                icon: const Icon(Icons.arrow_back, color: Color(0xFF9CA3AF)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_isEdit ? 'Edit Order' : 'Order Details',
                        style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF111827))),
                    Text(_isEdit ? 'EDIT ITEMS' : 'STEP 2 $kEmDash ADD ITEMS',
                        style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.3,
                            color: Color(0xFF9CA3AF))),
                  ],
                ),
              ),
              if (itemCount > 0)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: AppColors.primary.withValues(alpha: 0.15)),
                  ),
                  child: Text('$itemCount',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primary)),
                ),
            ],
          ),
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(8),
              border:
                  Border.all(color: AppColors.primary.withValues(alpha: 0.10)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text('Order for ${_customer?.name ?? kEmDash}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF374151))),
                ),
                Text('Agent: ${_customer?.agentName ?? kEmDash}',
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF9CA3AF))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _customerCard(Customer customer) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.person_outline,
                    size: 20, color: AppColors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('CUSTOMER',
                        style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.3,
                            color: Color(0xFF9CA3AF))),
                    Text(customer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF111827))),
                  ],
                ),
              ),
            ],
          ),
          if ((customer.address ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(customer.address!,
                  style:
                      const TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
            ),
          const Divider(height: 28, color: Color(0xFFF3F4F6)),
          const Text('Delivery Options',
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF111827))),
          const SizedBox(height: 12),
          _dateField(),
          const SizedBox(height: 12),
          _transportField(),
          const SizedBox(height: 12),
          const Text('NOTES',
              style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.3,
                  color: Color(0xFF9CA3AF))),
          const SizedBox(height: 4),
          TextField(
            controller: _notesController,
            maxLines: 3,
            onChanged: (v) {
              _notes = v;
              _scheduleSave();
            },
            decoration: _fieldDecoration('Any special instructions...'),
          ),
        ],
      ),
    );
  }

  Widget _dateField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('EXPECTED DELIVERY DATE',
            style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.3,
                color: Color(0xFF9CA3AF))),
        const SizedBox(height: 4),
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: _pickDate,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFF3F4F6)),
            ),
            child: Row(
              children: [
                const Icon(Icons.calendar_today_outlined,
                    size: 16, color: Color(0xFF9CA3AF)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _expectedDate == null
                        ? 'Whenever'
                        : toApiDate(_expectedDate!),
                    style:
                        const TextStyle(fontSize: 14, color: Color(0xFF374151)),
                  ),
                ),
                if (_expectedDate != null)
                  InkWell(
                    onTap: () {
                      setState(() => _expectedDate = null);
                      _scheduleSave();
                    },
                    child: const Icon(Icons.close,
                        size: 16, color: Color(0xFF9CA3AF)),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _transportField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('PREFERRED TRANSPORT',
            style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.3,
                color: Color(0xFF9CA3AF))),
        const SizedBox(height: 4),
        DropdownButtonFormField<int?>(
          value: _transports.any((t) => t.id == _preferredTransport)
              ? _preferredTransport
              : null,
          isExpanded: true,
          decoration: _fieldDecoration('None').copyWith(
              helperText: switch (_transportsAvailable) {
            null => 'Loading transport options…',
            false => 'Transport options are unavailable.',
            true => null,
          }),
          items: [
            const DropdownMenuItem<int?>(value: null, child: Text('None')),
            for (final t in _transports)
              DropdownMenuItem<int?>(value: t.id, child: Text(t.name)),
          ],
          onChanged: _transportsAvailable != true
              ? null
              : (v) {
                  setState(() => _preferredTransport = v);
                  _scheduleSave();
                },
        ),
      ],
    );
  }

  Widget _itemsSection(List<OrderItem> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Order Items',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF111827))),
                  Text(
                    items.isEmpty
                        ? 'No items yet'
                        : '${items.length} item${items.length == 1 ? '' : 's'} added',
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1,
                        color: Color(0xFF9CA3AF)),
                  ),
                ],
              ),
            ),
            StockFlowButton(
              label: 'Add Item',
              icon: const Icon(Icons.add, size: 16, color: Colors.white),
              onPressed: _local?.pending == true || _cartBusy ? null : _addItem,
              expand: false,
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (items.isEmpty)
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: _local?.pending == true ? null : _addItem,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 40),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: const Color(0xFFE5E7EB), style: BorderStyle.solid),
              ),
              child: Column(
                children: const [
                  Icon(Icons.shopping_bag_outlined,
                      size: 30, color: Color(0xFFD1D5DB)),
                  SizedBox(height: 8),
                  Text('No items added yet',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF6B7280))),
                  SizedBox(height: 2),
                  Text('Tap to scan items',
                      style: TextStyle(fontSize: 11, color: Color(0xFF9CA3AF))),
                ],
              ),
            ),
          )
        else
          Container(
            decoration: _cardDecoration(),
            child: Column(
              children: [
                for (final item in items)
                  _OrderItemRow(
                    item: item,
                    onEdit: () {
                      if (_local?.pending != true) _editItem(item);
                    },
                    onDelete: () {
                      if (_local?.pending != true) _deleteItem(item);
                    },
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _totalsCard(int sets, int pieces, num money) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _totalStat('Total Sets', '$sets'),
              _totalStat('Total Pieces', '$pieces'),
              _totalStat('Total Value', formatInrInt(money)),
            ],
          ),
          const SizedBox(height: 16),
          StockFlowButton(
            label: _isEdit
                ? 'Save Order'
                : _local != null &&
                        ref.watch(connectivityProvider).valueOrNull == false
                    ? 'Queue for submission'
                    : 'Place Order',
            loading: _placing,
            icon: const Icon(Icons.check_circle_outline,
                size: 18, color: Colors.white),
            onPressed: _placing || _cartBusy ? null : _footerAction,
          ),
        ],
      ),
    );
  }

  Widget _totalStat(String label, String value) {
    return Column(
      children: [
        Text(label.toUpperCase(),
            style: const TextStyle(
                fontSize: 8,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
                color: Color(0xFF9CA3AF))),
        const SizedBox(height: 2),
        Text(value,
            style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: Color(0xFF111827))),
      ],
    );
  }

  Future<bool?> _confirmMerge(List<OrderMergeGroup> groups) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Duplicate Items',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "Some items share the same colour and size range. They'll be combined into one entry with the total quantity.",
              style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
            ),
            const SizedBox(height: 12),
            for (final group in groups)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Text(
                    '${group.itemName} $kMiddleDot ${group.sizeGroup} $kArrow ${group.total} sets',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF92400E)),
                  ),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Proceed'),
          ),
        ],
      ),
    );
  }

  Future<void> _showOutOfStock(List<OutOfStockItem> items) {
    final grouped = <int, OutOfStockItem>{};
    for (final item in items) {
      final existing = grouped[item.orderItemId];
      grouped[item.orderItemId] = existing == null
          ? item
          : OutOfStockItem(
              itemName: item.itemName,
              sizeGroup: item.sizeGroup,
              size: item.size,
              requiredQty: existing.requiredQty,
              available: existing.available < item.available
                  ? existing.available
                  : item.available,
              orderItemId: item.orderItemId,
            );
    }
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Out of Stock',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Some items are unavailable. Stock may have been taken by another agent.',
                style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
              ),
              const SizedBox(height: 12),
              for (final item in grouped.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.itemName,
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF111827))),
                        Text(item.sizeGroup,
                            style: const TextStyle(
                                fontSize: 11, color: Color(0xFF6B7280))),
                        Text(
                          'Requested: ${item.requiredQty}   Available: ${item.available}',
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFF6B7280)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  BoxDecoration _cardDecoration() => BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF3F4F6)),
      );

  InputDecoration _fieldDecoration(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF9CA3AF)),
        filled: true,
        fillColor: const Color(0xFFF9FAFB),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFFF3F4F6)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFFF3F4F6)),
        ),
      );
}

class _OrderItemRow extends StatelessWidget {
  const _OrderItemRow({
    required this.item,
    required this.onEdit,
    required this.onDelete,
  });

  final OrderItem item;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final pieceCount = item.pieceCount ?? 1;
    final price = num.tryParse(item.displayPrice) ?? 0;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF9FAFB))),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 46,
              height: 46,
              child: AppImage(item.toVariantImage(), iconSize: 18),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.displayNameWithColor,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF111827)),
                ),
                Text(
                  'Size: ${item.displaySizeGroup ?? kEmDash}',
                  style:
                      const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF)),
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.quantity} Set${item.quantity == 1 ? '' : 's'} $kMultiply $pieceCount pcs = ${item.quantity * pieceCount} pcs',
                  style:
                      const TextStyle(fontSize: 11, color: Color(0xFF4B5563)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(formatInrInt(price * item.quantity * pieceCount),
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF111827))),
              Row(
                children: [
                  IconButton(
                    onPressed: onEdit,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.edit_outlined,
                        size: 16, color: AppColors.primary),
                  ),
                  IconButton(
                    onPressed: onDelete,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.delete_outline,
                        size: 16, color: Color(0xFFEF4444)),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
