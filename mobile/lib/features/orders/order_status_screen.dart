import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/sync/sync_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/order_item_sort.dart';
import '../../core/utils/perf.dart';
import '../../core/utils/status_maps.dart';
import '../../core/utils/text_symbols.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../providers.dart';
import '../../shared/scan_beep.dart';
import '../../core/api/api_client.dart';
import '../../core/utils/tally_invoice_status.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/widgets.dart';
import '../items/catalogue_sync.dart';
import 'order_flow_utils.dart';
import 'tally_invoice_preparation_screen.dart';

enum _OrderTab { packing, dispatching }

class OrderStatusScreen extends ConsumerStatefulWidget {
  const OrderStatusScreen(
      {super.key, required this.orderId, this.archiveDataset});
  final int orderId;
  final int? archiveDataset;

  @override
  ConsumerState<OrderStatusScreen> createState() => _OrderStatusScreenState();
}

class RetainedOrderInvoiceLink extends StatelessWidget {
  const RetainedOrderInvoiceLink({
    super.key,
    required this.invoice,
    required this.customerId,
  });

  final Map invoice;
  final int customerId;

  @override
  Widget build(BuildContext context) {
    final title = [
      "Invoice ${invoice['invoice_number']}",
      if (invoice['sync_status'] != null)
        tallyInvoiceStatus(invoice['sync_status']?.toString()),
      if (invoice['voucher_number'] case final String number
          when number.isNotEmpty)
        number,
    ].join(' · ');
    final document = invoice['retained_document'];
    if (document is! Map ||
        document['version'] is! int ||
        document['voucher'] is! int ||
        document['ledger'] is! int) {
      return Text(title);
    }
    final location = Uri(
      path: '/admin/tally/voucher/${document['voucher']}',
      queryParameters: {
        'ledger': '${document['ledger']}',
        'version': '${document['version']}',
        'kind': 'capture',
        'customer': '$customerId',
      },
    );
    return TextButton(
      onPressed: () => context.push(location.toString()),
      child: Text(title),
    );
  }
}

class _OrderStatusScreenState extends ConsumerState<OrderStatusScreen> {
  CatalogueSync get _projection => widget.archiveDataset == null
      ? CatalogueSync.orders
      : CatalogueSync.orderArchives;
  final _firstContent = FirstContentTiming();
  final _firstPacking = FirstContentTiming();
  _OrderTab _tab = _OrderTab.packing;
  Order? _order;
  ({Order order, Map<String, dynamic> payload, int savedAt})? _retained;
  Timer? _retainedExpiry;
  bool _loading = true;
  bool _packingMode = false;
  bool _packingBusy = false;
  bool _completingPacking = false;
  bool _dispatching = false;
  int? _remainingOrderId;
  final Set<int> _savingPacking = {};
  bool _packingRefreshPending = false;
  int _read = 0;
  ({int read, (int, String?, int, int) scope})? _activeLoad;
  // Row order frozen at the start of a packing session (snapshot of the sorted
  // server list). Ticking boxes updates checkbox state but never reshuffles.
  List<OrderItem>? _packingItems;
  bool _deleting = false;
  bool _editStarting = false;
  bool _logsExpanded = false;
  bool _logsLoading = false;
  List<OrderLog> _logs = const [];
  final _transportOptions = ValueNotifier<List<Transport>>(const []);
  List<Transport> get _transports => _transportOptions.value;
  int? _dispatchTransport;
  String _lrNumber = '';
  String? _error;
  final _invoiceSyncJob = ValueNotifier<Map<String, dynamic>?>(null);
  (int, int, int)? _activeInvoiceRead;
  bool _invoiceRefreshPending = false;

  bool get _anyItemPacked => (_order?.items ?? const [])
      .any((item) => (item.packedQuantity ?? 0) >= (item.pieceCount ?? 1));

  @override
  void initState() {
    super.initState();
    Perf.start('ostatus');
    _load();
    SyncSignals.instance.transports.addListener(_refreshTransportOptions);
    CatalogueSync.transports.directoryRevision
        .addListener(_readTransportOptions);
    SyncSignals.instance.orderDetails.addListener(_onOrderChanged);
    SyncSignals.instance.invoice.addListener(_onInvoiceChanged);
    if (CatalogueSync.ordersEnabled) {
      _projection.directoryRevision.addListener(_onRetainedChanged);
      ApiClient.commercialReadRevision.addListener(_onScopeChanged);
      ref.listenManual(connectivityProvider, (previous, next) {
        if (previous?.valueOrNull == false && next.valueOrNull == true) {
          _load(keepTab: true, coalesce: true);
        } else if (previous?.valueOrNull == true &&
            next.valueOrNull == false &&
            _order != null) {
          _onScopeChanged();
        }
      });
    }
  }

  @override
  void dispose() {
    SyncSignals.instance.orderDetails.removeListener(_onOrderChanged);
    SyncSignals.instance.transports.removeListener(_refreshTransportOptions);
    CatalogueSync.transports.directoryRevision
        .removeListener(_readTransportOptions);
    SyncSignals.instance.invoice.removeListener(_onInvoiceChanged);
    _transportOptions.dispose();
    _invoiceSyncJob.dispose();
    ApiClient.commercialReadRevision.removeListener(_onScopeChanged);
    _projection.directoryRevision.removeListener(_onRetainedChanged);
    _retainedExpiry?.cancel();
    super.dispose();
  }

  void _onScopeChanged() {
    _read++;
    _retainedExpiry?.cancel();
    setState(() {
      _retained = null;
      _order = null;
      _logs = const [];
      _logsLoading = false;
      _logsExpanded = false;
      _invoiceSyncJob.value = null;
      _packingMode = false;
      _packingItems = null;
      _loading = true;
    });
    if (!ApiClient.commercialRefreshPending && ApiClient.hasToken) _load();
  }

  void _onRetainedChanged() {
    if (_order == null && !ApiClient.commercialRefreshPending) {
      _load(keepTab: true, coalesce: true);
    }
  }

  void _onOrderChanged() {
    final affected = SyncSignals.instance.orderDetails.value;
    if (affected.isNotEmpty && !affected.contains(widget.orderId)) return;
    if (ApiClient.commercialRefreshPending) {
      _onScopeChanged();
    } else if (_savingPacking.isNotEmpty) {
      _packingRefreshPending = true;
    } else {
      _load(keepTab: true, showRetained: false, coalesce: true);
    }
  }

  void _onInvoiceChanged() {
    final order = _order;
    if (order != null &&
        order.dispatchInvoiceId != null &&
        order.dispatchInvoiceId ==
            SyncSignals.instance.invoice.value?.entityId) {
      unawaited(_loadInvoiceSync(order));
    }
  }

  @override
  void didUpdateWidget(covariant OrderStatusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.archiveDataset != widget.archiveDataset &&
        CatalogueSync.ordersEnabled) {
      final previous = oldWidget.archiveDataset == null
          ? CatalogueSync.orders
          : CatalogueSync.orderArchives;
      previous.directoryRevision.removeListener(_onRetainedChanged);
      _projection.directoryRevision.addListener(_onRetainedChanged);
    }
    if (oldWidget.orderId != widget.orderId ||
        oldWidget.archiveDataset != widget.archiveDataset) {
      setState(() {
        _order = null;
        _retained = null;
        _loading = true;
        _error = null;
        _tab = _OrderTab.packing;
        _packingMode = false;
        _packingItems = null;
        _logs = const [];
        _invoiceSyncJob.value = null;
      });
      _load();
    }
  }

  bool _needsTransportLabels(Order order) =>
      (order.preferredTransport != null &&
          (order.preferredTransportName ?? '').isEmpty) ||
      (order.transportCompany != null &&
          (order.transportCompanyName ?? '').isEmpty);

  ({int order, int revision})? _viewRecorded;

  void _recordView(Order order, int revision) {
    if (widget.archiveDataset != null ||
        !const {'PENDING', 'PACKED'}.contains(order.status)) return;
    final view = (order: order.id, revision: revision);
    if (_viewRecorded == view) return;
    _viewRecorded = view;
    unawaited(repos.order.markViewed(order.id).catchError((Object _) {
      if (_viewRecorded == view) _viewRecorded = null;
    }));
  }

  void _refreshTransportOptions() => _readTransportOptions(forceRefresh: true);

  void _readTransportOptions({bool forceRefresh = false}) {
    final order = _order;
    if (_dispatching || (order != null && _needsTransportLabels(order))) {
      unawaited(_loadTransports(forceRefresh: forceRefresh));
    }
  }

  Future<void> _loadTransports({bool forceRefresh = false}) async {
    final orderId = widget.orderId;
    final revision = ApiClient.commercialReadRevision.value;
    try {
      final transports =
          await repos.transport.active(forceRefresh: forceRefresh);
      if (mounted &&
          orderId == widget.orderId &&
          revision == ApiClient.commercialReadRevision.value) {
        _transportOptions.value = transports;
        setState(() {
          final pref = _order?.preferredTransport;
          if (_dispatchTransport == null &&
              pref != null &&
              transports.any((t) => t.id == pref)) {
            _dispatchTransport = pref;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _load({
    bool keepTab = false,
    bool showRetained = true,
    bool coalesce = false,
  }) async {
    final scope = ApiClient.workspace;
    final revision = ApiClient.commercialReadRevision.value;
    final readScope = (
      widget.orderId,
      scope,
      revision,
      CatalogueSync.orders.orderDetailRevision,
    );
    final pending = _activeLoad;
    if (coalesce && pending?.read == _read && pending?.scope == readScope) {
      return;
    }
    final read = ++_read;
    _activeLoad = (read: read, scope: readScope);
    bool current() =>
        mounted &&
        read == _read &&
        revision == ApiClient.commercialReadRevision.value &&
        (scope == null || scope == ApiClient.workspace);
    final localOnly = widget.archiveDataset != null ||
        (CatalogueSync.ordersEnabled &&
            ref.read(connectivityProvider).valueOrNull == false);
    Future<void> loadSaved() async {
      try {
        final saved = await _projection.readOrderDetail(widget.orderId,
            archiveDataset: widget.archiveDataset);
        if (!current() ||
            _order != null ||
            revision != ApiClient.commercialReadRevision.value) {
          return;
        }
        _retainedExpiry?.cancel();
        final retained = saved == null
            ? null
            : (
                order: Order.fromJson(saved.payload),
                payload: saved.payload,
                savedAt: saved.savedAt,
              );
        setState(() {
          _retained = retained;
          if (!keepTab &&
              _tab == _OrderTab.packing &&
              {'PACKED', 'DISPATCHED'}.contains(retained?.order.status)) {
            _tab = _OrderTab.dispatching;
          }
          if (localOnly) {
            _loading = false;
            _error = saved == null
                ? 'This order has not been saved for offline viewing or access has expired.'
                : null;
          }
        });
        if (saved == null) return;
        _retainedExpiry = Timer(
          Duration(
              milliseconds:
                  saved.expiresAt - DateTime.now().millisecondsSinceEpoch),
          () {
            if (mounted && identical(_retained, retained)) {
              setState(() {
                _retained = null;
                _error = 'Reconnect to verify access to this order.';
                _loading = false;
              });
            }
          },
        );
      } catch (_) {
        if (current() && localOnly)
          setState(() {
            _retained = null;
            _loading = false;
            _error = 'Saved order details are unavailable.';
          });
      }
    }

    if (localOnly) {
      if (_order != null) setState(() => _order = null);
      await loadSaved();
      if (_activeLoad?.read == read) _activeLoad = null;
      return;
    }
    if (showRetained && _order == null && CatalogueSync.ordersEnabled)
      unawaited(loadSaved());
    try {
      final order =
          await repos.order.getOne(widget.orderId, retainDetail: true);
      if (current()) {
        _retainedExpiry?.cancel();
        setState(() {
          _retained = null;
          if (_order?.dispatchInvoiceId != order.dispatchInvoiceId) {
            _invoiceSyncJob.value = null;
          }
          _order = order;
          _error = null;
          if (!keepTab &&
              _tab == _OrderTab.packing &&
              (order.status == 'PACKED' || order.status == 'DISPATCHED')) {
            _tab = _OrderTab.dispatching;
          }
          final pref = order.preferredTransport;
          if (pref != null && _dispatchTransport == null) {
            _dispatchTransport = pref;
          }
          _loading = false;
        });
        _recordView(order, revision);
        _readTransportOptions();
        _loadInvoiceSync(order);
        Perf.end('ostatus', 'TTC');
      }
    } catch (e) {
      if (current()) {
        final error = ApiClient.mapError(e);
        setState(() {
          if ([401, 403, 404, 409].contains(error.statusCode)) {
            _read++;
            _order = null;
            _retained = null;
          }
          _error = error.message;
          _loading = false;
        });
      }
    } finally {
      if (_activeLoad?.read == read) _activeLoad = null;
    }
  }

  Future<void> _loadInvoiceSync(Order order) async {
    final invoiceId = order.dispatchInvoiceId;
    if (invoiceId == null ||
        CatalogueSync.isAgent ||
        ApiClient.commercialRefreshPending) return;
    final revision = ApiClient.commercialReadRevision.value;
    final read = _read;
    final invoiceRead = (invoiceId, read, revision);
    if (_activeInvoiceRead == invoiceRead) {
      _invoiceRefreshPending = true;
      return;
    }
    _activeInvoiceRead = invoiceRead;
    bool current() =>
        mounted &&
        order.id == widget.orderId &&
        _order?.dispatchInvoiceId == invoiceId &&
        read == _read &&
        !ApiClient.commercialRefreshPending &&
        revision == ApiClient.commercialReadRevision.value;
    try {
      do {
        _invoiceRefreshPending = false;
        try {
          final invoice = await repos.invoice.getOne(invoiceId);
          if (current() && !_invoiceRefreshPending) {
            _invoiceSyncJob.value = {
              ...((invoice['tally_mapping'] as Map?)?.cast<String, dynamic>() ??
                  {}),
              'review_status': invoice['review_status'],
              'operating_mode': invoice['operating_mode'],
            };
          }
        } catch (e) {
          if (current() && !_invoiceRefreshPending) {
            _invoiceSyncJob.value = {
              'status': 'NEEDS_REVIEW',
              'error_message': ApiClient.mapError(e).message,
            };
          }
        }
      } while (current() && _invoiceRefreshPending);
    } finally {
      if (_activeInvoiceRead == invoiceRead) _activeInvoiceRead = null;
    }
  }

  Future<void> _loadLogs() async {
    final id = widget.orderId;
    final revision = ApiClient.commercialReadRevision.value;
    bool current() =>
        mounted &&
        id == widget.orderId &&
        revision == ApiClient.commercialReadRevision.value;
    setState(() => _logsLoading = true);
    try {
      final logs = await repos.order.getLogs(id);
      if (current()) setState(() => _logs = logs);
    } catch (_) {}
    if (current()) setState(() => _logsLoading = false);
  }

  void _togglePackingMode() async {
    if (_packingBusy) return;
    final entering = !_packingMode;
    setState(() => _packingBusy = true);
    try {
      // Reload fresh server state. When ENTERING packing mode keep the current
      // tab; otherwise a PACKED order would be yanked to the Dispatching tab
      // here (see _load) and the packing checkboxes would never appear.
      await _load(keepTab: entering);
      if (mounted) {
        setState(() {
          if (_tab == _OrderTab.packing) {
            _packingMode = entering;
            // Freeze the row order ONCE from the freshly saved server state.
            // Per-toggle reloads are gone, so this snapshot is what keeps the
            // list stable while the admin ticks / unticks boxes.
            _packingItems = entering
                ? sortOrderItemsUnpackedFirst(_order?.items ?? const [])
                : null;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _packingBusy = false);
    }
  }

  Future<void> _togglePacked(OrderItem item) async {
    if (_savingPacking.contains(item.id)) return;
    final order = _order;
    if (order == null) return;
    final totalPieces = (item.pieceCount ?? 1) * item.quantity;
    final currentPacked = item.packedQuantity ?? 0;
    final newPacked = currentPacked >= totalPieces ? 0 : totalPieces;
    final wasPacked = order.status == 'PACKED';

    if (wasPacked && newPacked < currentPacked) {
      final ok = await confirmDialog(
        context,
        title: 'Unpack Items?',
        message:
            'Order is currently marked as packed. Unpacking items will change the order status back to PENDING. Continue?',
        confirmLabel: 'Unpack',
      );
      if (!ok) return;
    }

    _savingPacking.add(item.id);
    // Optimistic local toggle: the checkbox flips instantly and the list order
    // stays put while the admin keeps ticking. The unpacked-first sort is only
    // recomputed from server state when the packing session is saved/reloaded
    // (leaving packing mode reloads; the screen also reloads on reopen).
    setState(() {
      _order = order.copyWith(
        status: wasPacked ? 'PENDING' : order.status,
        items: [
          for (final it in order.items)
            it.id == item.id ? it.copyWith(packedQuantity: newPacked) : it,
        ],
      );
    });

    try {
      await repos.order.updateItem(item.id, {'packed_quantity': newPacked});
      if (wasPacked) {
        await repos.order.update(widget.orderId, {'status': 'PENDING'});
        if (mounted) {
          AppToast.success(context, 'Order status changed to PENDING');
        }
      }
    } catch (e) {
      // Save failed: roll the optimistic toggle back.
      if (mounted) {
        setState(() {
          _order = order.copyWith(
            status: order.status,
            items: [
              for (final it in (_order?.items ?? order.items))
                it.id == item.id
                    ? it.copyWith(packedQuantity: currentPacked)
                    : it,
            ],
          );
        });
        AppToast.error(context, ApiClient.mapError(e).message);
      }
    } finally {
      if (mounted) setState(() => _savingPacking.remove(item.id));
      if (mounted && _packingRefreshPending && _savingPacking.isEmpty) {
        _packingRefreshPending = false;
        _onOrderChanged();
      }
    }
  }

  Future<void> _completePacking() async {
    if (_completingPacking || _savingPacking.isNotEmpty) return;
    playConfirmBeep();
    HapticFeedback.mediumImpact();
    setState(() => _completingPacking = true);
    try {
      await repos.order.update(widget.orderId, {'status': 'PACKED'});
      await _load();
      if (mounted) {
        setState(() {
          _packingMode = false;
          _packingItems = null;
        });
        AppToast.success(context, 'Order marked as packed');
      }
    } catch (e) {
      if (mounted) AppToast.error(context, e.toString());
    } finally {
      if (mounted) setState(() => _completingPacking = false);
    }
  }

  Future<void> _showDispatchDialog() async {
    if (_dispatching || _savingPacking.isNotEmpty) return;
    setState(() => _dispatching = true);
    try {
      final orderId = widget.orderId;
      await SyncClient.instance.confirmCommercialWorkspace();
      if (!mounted || orderId != widget.orderId) return;
      final workspace = ApiClient.workspace;
      if (workspace == null || ApiClient.commercialRefreshPending) {
        AppToast.error(context,
            'Could not verify the active workspace. Open Dispatch again.');
        return;
      }
      var dispatchType = 'full';
      final order = _order;
      final hasUnpackedItems = order != null &&
          order.items.any((item) => !isOrderItemFullyPacked(item));
      if (hasUnpackedItems) {
        final selectedType = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Some items are still unpacked'),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Choose whether to dispatch only packed items or dispatch '
                    'the full order and return unpacked stock.',
                  ),
                  const SizedBox(height: 20),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(ctx, 'partial'),
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: const Text('Partial Dispatch'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: () => Navigator.pop(ctx, 'full'),
                    icon: const Icon(Icons.local_shipping_outlined),
                    label: const Text('Full Dispatch'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
            ],
          ),
        );
        if (selectedType == null) return;
        dispatchType = selectedType;
      }

      if (!mounted || orderId != widget.orderId) return;
      final loadingTransports = _loadTransports();
      final salesOptions =
          await repos.order.dispatchSalesLedgers(orderId, workspace);
      await loadingTransports;
      if (!mounted ||
          orderId != widget.orderId ||
          workspace != ApiClient.workspace ||
          ApiClient.commercialRefreshPending) return;
      var transport = _dispatchTransport;
      var transportLabel =
          _transports.where((row) => row.id == transport).firstOrNull?.name;
      var lr = _lrNumber;
      final salesLedgerRequired = salesOptions['required'] == true;
      final stockFlowOnlyAvailable =
          salesOptions['stockflow_only_available'] == true;
      final prepareAfterDispatch =
          salesLedgerRequired && stockFlowOnlyAvailable;
      final dispatchRule =
          prepareAfterDispatch ? null : salesOptions['sales_rule'];
      final partyLedger =
          prepareAfterDispatch ? null : salesOptions['party_ledger'];
      final invoiceHold = salesOptions['invoice_hold_reason'] as String?;
      final savedLedger = salesOptions['saved_ledger'] as Map?;
      final salesLedgers = (salesOptions['ledgers'] as List).cast<Map>();
      final voucherTypes =
          (salesOptions['voucher_types'] as List? ?? []).cast<Map>();
      final voucherChoiceRequired =
          salesLedgerRequired && salesOptions.containsKey('voucher_types');
      final stockItem = salesOptions['stock_item'] as Map?;
      var salesLedgerId =
          (savedLedger?['id'] ?? salesOptions['default_ledger_id']) as int?;
      var voucherTypeId =
          ((salesOptions['saved_voucher_type'] as Map?)?['id'] ??
              salesOptions['default_voucher_type_id']) as int?;
      final classesReady = salesOptions['voucher_classes_ready'] == true;
      String? voucherClass;
      Map? selectedVoucherType() =>
          voucherTypes.where((type) => type['id'] == voucherTypeId).firstOrNull;
      bool voucherTypeSelectable() =>
          selectedVoucherType()?['selectable'] != false;
      List<Map> voucherClasses() =>
          (selectedVoucherType()?['classes'] as List? ?? []).cast<Map>();
      List<Map> selectableClasses() => voucherClasses()
          .where((entry) => entry['selectable'] != false)
          .toList();
      if (classesReady) {
        final selectedLedger =
            salesLedgers.where((row) => row['id'] == salesLedgerId).firstOrNull;
        final matchingClasses = selectableClasses()
            .where((entry) => entry['sales_ledger'] == selectedLedger?['name'])
            .toList();
        final preferredClass = salesOptions['default_voucher_class'];
        voucherClass =
            matchingClasses.any((entry) => entry['name'] == preferredClass)
                ? preferredClass as String
                : (matchingClasses.length == 1
                    ? matchingClasses.single['name'] as String
                    : null);
      }
      String? classSalesLedger() {
        for (final entry in voucherClasses()) {
          if (entry['name'] == voucherClass)
            return entry['sales_ledger'] as String?;
        }
        return null;
      }

      bool classLedgerMatches() =>
          voucherClass == null ||
          salesLedgers.any(
            (row) =>
                row['id'] == salesLedgerId && row['name'] == classSalesLedger(),
          );
      String? defaultsMessage;
      Map<String, dynamic>? verification;
      String? verificationError;
      var verifying = false;
      final canVerify = !prepareAfterDispatch &&
          salesOptions['can_verify_invoice_setup'] == true;
      final verifyAutomatically =
          canVerify && salesOptions['can_prepare_verified_dispatch'] == true;
      bool canPrepareWithDispatch() =>
          !prepareAfterDispatch &&
          (invoiceHold == null ||
              (verifyAutomatically && verification?['status'] == 'VERIFIED'));
      bool canCheckSelection() =>
          canVerify &&
          stockItem != null &&
          !verifying &&
          salesLedgerId != null &&
          voucherTypeId != null &&
          voucherClass != null &&
          voucherTypeSelectable() &&
          classLedgerMatches();
      void clearVerification() {
        verification = null;
        verificationError = null;
      }

      void selectVoucherClass(String? value) {
        voucherClass = value;
        final matches =
            salesLedgers.where((row) => row['name'] == classSalesLedger());
        if (matches.length == 1) salesLedgerId = matches.single['id'] as int;
        defaultsMessage = null;
        clearVerification();
      }

      Future<void> verifySelection(
          BuildContext dialog, StateSetter update) async {
        bool stillCurrent() =>
            mounted &&
            dialog.mounted &&
            workspace == ApiClient.workspace &&
            orderId == widget.orderId;
        if (!stillCurrent() || !canCheckSelection()) return;
        update(() {
          verifying = true;
          clearVerification();
        });
        try {
          var result = await repos.order.verifyTallyInvoiceSetup(
            orderId,
            salesLedgerId!,
            voucherTypeId!,
            voucherClass!,
            workspace,
          );
          var checks = 0;
          while (stillCurrent()) {
            update(() => verification = result);
            if (!['QUEUED', 'READING'].contains(result['status'])) break;
            if (++checks == 30) {
              update(() => verificationError =
                  'The check is still pending. Refresh its status.');
              break;
            }
            await Future<void>.delayed(const Duration(seconds: 2));
            if (!stillCurrent()) break;
            result = await repos.order.tallyInvoiceSetupStatus(
                orderId, result['request'] as int, workspace);
          }
        } catch (error) {
          verificationError = ApiClient.mapError(error).message;
        } finally {
          if (dialog.mounted) update(() => verifying = false);
        }
      }

      String? verificationStatus() {
        if (verificationError != null) return verificationError;
        final result = verification;
        if (result == null)
          return verifying ? 'Checking the selected Tally setup…' : null;
        switch (result['status']) {
          case 'VERIFIED':
            final taxes = (result['tax_ledgers'] as List).join(', ');
            return "Verified in Tally for ${result['date']}\n"
                "HSN ${result['hsn']} · Unit ${result['unit']} · GST ${result['gst_rate']}%\n$taxes";
          case 'QUEUED':
            return 'Waiting for the paired Windows connector. Keep it open with the selected company.';
          case 'READING':
            return 'Reading the item, GST class and ledgers from Tally…';
          default:
            return result['message'] as String?;
        }
      }

      String? invoiceHoldMessage() {
        if (prepareAfterDispatch || invoiceHold == null) return null;
        if (verification?['status'] == 'VERIFIED') {
          return 'The item and GST class passed. Review the invoice before sending.';
        }
        return invoiceHold;
      }

      var savingDefaults = false;
      if (!mounted) return;
      final syncInvoice = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            if (verifyAutomatically &&
                canCheckSelection() &&
                verification == null &&
                verificationError == null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (verification == null && verificationError == null) {
                  verifySelection(ctx, setDialogState);
                }
              });
            }
            return AlertDialog(
              title: Text(
                dispatchType == 'partial'
                    ? 'Dispatch Packed Items'
                    : 'Dispatch Order',
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              content: SingleChildScrollView(
                  child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (invoiceHoldMessage() case final String hold) ...[
                    Text(hold),
                    const SizedBox(height: 12),
                  ],
                  if (dispatchRule case {'name': final String name})
                    Text('Sales rule · $name'),
                  if (order != null)
                    ...order.items
                        .where((item) =>
                            (item.packedQuantity ?? 0) >=
                            (item.pieceCount ?? 1))
                        .map((item) {
                      final pieces = item.pieceCount ?? 1;
                      final ready =
                          ((item.packedQuantity ?? 0) ~/ pieces) * pieces;
                      return ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(item.displayNameWithColor),
                          subtitle: Text(item.displaySizeGroup ?? ''),
                          trailing: Text('$ready pcs'));
                    }),
                  Text(
                    dispatchType == 'partial'
                        ? 'Packed quantities will be dispatched. Remaining items will stay pending.'
                        : 'Unpacked items will be returned to the warehouse.',
                    style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                  ),
                  const SizedBox(height: 16),
                  if (!prepareAfterDispatch && voucherChoiceRequired) ...[
                    DropdownButtonFormField<int>(
                      key: ValueKey(('voucher', voucherTypeId)),
                      value: voucherTypeId,
                      isExpanded: true,
                      decoration: _fieldDecoration('Sales voucher type'),
                      items: [
                        for (final row in voucherTypes)
                          DropdownMenuItem<int>(
                              value: row['id'] as int,
                              child: Text(
                                  row['selectable'] == false
                                      ? "${row['name']} (preview only)"
                                      : row['name'] as String,
                                  overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: savingDefaults || verifying
                          ? null
                          : (value) => setDialogState(() {
                                voucherTypeId = value;
                                final available = selectableClasses();
                                selectVoucherClass(
                                    classesReady && available.length == 1
                                        ? available.single['name'] as String
                                        : null);
                              }),
                    ),
                    if (!voucherTypeSelectable())
                      const Text(
                          'This voucher type needs verification for the saved invoice format.'),
                    if (voucherTypeId != null &&
                        (classesReady || voucherClasses().isNotEmpty)) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: ValueKey((voucherTypeId, voucherClass)),
                        value: voucherClass ?? '',
                        isExpanded: true,
                        decoration: _fieldDecoration('GST voucher class'),
                        items: [
                          const DropdownMenuItem(
                              value: '', child: Text('No class')),
                          for (final entry in voucherClasses())
                            DropdownMenuItem(
                              value: entry['name'] as String,
                              enabled: classesReady &&
                                  voucherTypeSelectable() &&
                                  entry['selectable'] != false,
                              child: Text(
                                entry['selectable'] == false
                                    ? "${entry['name']} (verification pending)"
                                    : entry['name'] as String,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: savingDefaults ||
                                verifying ||
                                voucherClasses().isEmpty
                            ? null
                            : (value) => setDialogState(() {
                                  selectVoucherClass(
                                      value == '' ? null : value);
                                }),
                      ),
                      if (!classesReady)
                        const Text('GST classes apply to GST Item Invoices.')
                      else if (voucherClasses().isEmpty)
                        const Text(
                            'No named GST classes reported for this voucher type.'),
                      if (!classLedgerMatches())
                        Text(
                            'Sales ledger for this class: ${classSalesLedger()}'),
                    ],
                    const SizedBox(height: 12),
                  ],
                  if (partyLedger case final String party)
                    Text('Party account: $party'),
                  if (!prepareAfterDispatch && salesLedgerRequired) ...[
                    if (savedLedger != null && salesLedgers.isEmpty)
                      Text('Sales ledger: ${savedLedger['name']}')
                    else
                      DropdownButtonFormField<int>(
                        key: ValueKey(salesLedgerId),
                        value: salesLedgerId,
                        isExpanded: true,
                        decoration: _fieldDecoration('Sales ledger'),
                        items: [
                          for (final row in salesLedgers)
                            DropdownMenuItem<int>(
                              value: row['id'] as int,
                              child: Text(row['name'] as String,
                                  overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: savingDefaults || verifying
                            ? null
                            : (value) => setDialogState(() {
                                  salesLedgerId = value;
                                  defaultsMessage = null;
                                  clearVerification();
                                }),
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (!prepareAfterDispatch && voucherChoiceRequired) ...[
                    TextButton(
                      onPressed: savingDefaults ||
                              salesLedgerId == null ||
                              voucherTypeId == null ||
                              !voucherTypeSelectable() ||
                              !classLedgerMatches()
                          ? null
                          : () async {
                              if (workspace != ApiClient.workspace ||
                                  orderId != widget.orderId) {
                                setDialogState(() => defaultsMessage =
                                    'The workspace or order changed. Open Dispatch again.');
                                return;
                              }
                              setDialogState(() => savingDefaults = true);
                              try {
                                await repos.order.saveDispatchDefaults(orderId,
                                    salesLedgerId!, voucherTypeId!, workspace);
                                defaultsMessage = 'Saved for this customer';
                              } catch (e) {
                                defaultsMessage = ApiClient.mapError(e).message;
                              } finally {
                                if (ctx.mounted)
                                  setDialogState(() => savingDefaults = false);
                              }
                            },
                      child: Text(savingDefaults
                          ? 'Saving…'
                          : 'Save for this customer'),
                    ),
                    if (defaultsMessage != null) Text(defaultsMessage!),
                  ],
                  if (!prepareAfterDispatch && stockItem != null) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text('Invoice stock item: ${stockItem['name']}'
                          '${stockItem['catalog_draft'] == true && verification?['status'] != 'VERIFIED' ? ' (catalog draft)' : ''}'),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (canVerify && stockItem != null) ...[
                    if (!verifyAutomatically ||
                        verificationError != null ||
                        (verification != null &&
                            !['VERIFIED', 'QUEUED', 'READING']
                                .contains(verification!['status'])))
                      OutlinedButton.icon(
                        icon: const Icon(Icons.verified_outlined),
                        label: Text(
                            verifying ? 'Checking Tally…' : 'Verify in Tally'),
                        onPressed: canCheckSelection()
                            ? () => verifySelection(ctx, setDialogState)
                            : null,
                      ),
                    if (verificationStatus() case final String status)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(status),
                      ),
                  ],
                  ValueListenableBuilder<List<Transport>>(
                    valueListenable: _transportOptions,
                    builder: (_, options, __) => DropdownButtonFormField<int?>(
                      value: transport,
                      isExpanded: true,
                      decoration: _fieldDecoration('Transport Company'),
                      hint: const Text('Select Transport',
                          style: TextStyle(fontSize: 13)),
                      items: [
                        const DropdownMenuItem<int?>(
                            value: null, child: Text('Select Transport')),
                        for (final choice in options)
                          DropdownMenuItem<int?>(
                              value: choice.id, child: Text(choice.name)),
                        if (transport != null &&
                            !options.any((choice) => choice.id == transport))
                          DropdownMenuItem<int?>(
                              value: transport,
                              enabled: false,
                              child:
                                  Text(transportLabel ?? 'Selected transport')),
                      ],
                      onChanged: (value) => setDialogState(() {
                        transport = value;
                        transportLabel = options
                            .where((choice) => choice.id == value)
                            .firstOrNull
                            ?.name;
                      }),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    onChanged: (v) => setDialogState(() => lr = v),
                    decoration: _fieldDecoration('LR Number')
                        .copyWith(hintText: 'Enter LR number'),
                  ),
                  if (prepareAfterDispatch) ...[
                    const SizedBox(height: 12),
                    const Text('Prepare the Tally invoice after dispatch.'),
                  ],
                ],
              )),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                if (stockFlowOnlyAvailable && !canPrepareWithDispatch())
                  FilledButton(
                    onPressed:
                        savingDefaults ? null : () => Navigator.pop(ctx, false),
                    child: const Text('Dispatch'),
                  )
                else if (stockFlowOnlyAvailable)
                  OutlinedButton(
                    onPressed:
                        savingDefaults ? null : () => Navigator.pop(ctx, false),
                    child: const Text('Dispatch without invoice'),
                  ),
                if (canPrepareWithDispatch())
                  FilledButton(
                    onPressed: savingDefaults ||
                            (salesLedgerRequired && salesLedgerId == null) ||
                            (voucherChoiceRequired && voucherTypeId == null) ||
                            !voucherTypeSelectable() ||
                            !classLedgerMatches() ||
                            (classesReady &&
                                voucherClasses().isNotEmpty &&
                                voucherClass == null)
                        ? null
                        : () => Navigator.pop(ctx, true),
                    child: Text(salesLedgerRequired
                        ? 'Dispatch and prepare invoice'
                        : 'Dispatch'),
                  ),
              ],
            );
          },
        ),
      );
      if (!mounted || syncInvoice == null) return;
      if (workspace != ApiClient.workspace || orderId != widget.orderId) {
        AppToast.error(
            context, 'The workspace or order changed. Open Dispatch again.');
        return;
      }
      setState(() {
        _dispatchTransport = transport;
        _lrNumber = lr;
      });
      try {
        final result = await repos.order.dispatch(
          orderId,
          transportCompany: transport,
          lrNumber: lr.isEmpty ? null : lr,
          dispatchType: dispatchType,
          salesLedgerId: syncInvoice ? salesLedgerId : null,
          voucherTypeId: syncInvoice ? voucherTypeId : null,
          voucherClass: syncInvoice ? voucherClass : null,
          stockFlowOnly: !syncInvoice,
          workspace: workspace,
        );
        if (mounted) {
          final remainingOrderId =
              int.tryParse('${result['remaining_order_id'] ?? ''}');
          AppToast.success(
            context,
            !syncInvoice
                ? 'Order dispatched'
                : dispatchType == 'partial'
                    ? 'Packed items dispatched; opening the remaining pending order'
                    : 'Order dispatched',
          );
          _remainingOrderId = remainingOrderId;
          await _load(keepTab: true);
          if (mounted) {
            setState(() => _tab = _OrderTab.dispatching);
            if (result['invoice_id'] case final int invoiceId
                when salesLedgerRequired) {
              context.push('/admin/invoice/$invoiceId');
            } else if (!syncInvoice && prepareAfterDispatch) {
              _openTallyInvoicePreparation();
            }
          }
        }
      } catch (e) {
        if (mounted) AppToast.error(context, ApiClient.mapError(e).message);
      }
    } catch (e) {
      if (mounted) AppToast.error(context, ApiClient.mapError(e).message);
    } finally {
      if (mounted) setState(() => _dispatching = false);
    }
  }

  Future<void> _openTallyInvoicePreparation() async {
    final orderId = widget.orderId;
    await SyncClient.instance.confirmCommercialWorkspace();
    if (!mounted || orderId != widget.orderId) return;
    final workspace = ApiClient.workspace;
    if (workspace == null || ApiClient.commercialRefreshPending) {
      AppToast.error(
          context, 'Refresh the workspace before preparing the invoice.');
      return;
    }
    final invoiceId = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => TallyInvoicePreparationScreen(
          orderId: orderId,
          workspace: workspace,
        ),
      ),
    );
    if (!mounted ||
        invoiceId == null ||
        widget.orderId != orderId ||
        ApiClient.workspace != workspace) return;
    await _load(keepTab: true);
    if (mounted &&
        orderId == widget.orderId &&
        ApiClient.workspace == workspace) {
      context.push('/admin/invoice/$invoiceId');
    }
  }

  Future<void> _openEdit() async {
    final order = _order;
    if (order == null || _editStarting) return;
    setState(() {
      _packingMode = false;
      _packingItems = null;
      _editStarting = true;
    });
    // Enter edit mode on the backend first: it atomically snapshots the
    // current items and sets status=EDITING so concurrent admins/agents
    // cannot edit the same order. Item stock stays reserved while editing.
    String status;
    try {
      status = await repos.order.startEdit(order.id);
    } catch (e) {
      if (mounted) {
        setState(() => _editStarting = false);
        AppToast.error(context, e.toString());
      }
      return;
    }
    if (status != 'EDITING') {
      // A 200 alone is not proof the order was claimed; without this the item
      // cart would post add-item to an order still in its pre-edit status.
      if (mounted) {
        setState(() => _editStarting = false);
        AppToast.error(context, 'Could not start editing: still $status');
      }
      return;
    }
    // Point the shared draft session at this order so the reused
    // scanner/search item-picker screens add items to it.
    OrderDraftSession.start(
      orderId: order.id,
      customerId: order.customer.id,
    );
    if (mounted) setState(() => _editStarting = false);
    if (!mounted) return;
    await context.push('/admin/order/status/${order.id}/edit');
    OrderDraftSession.clear();
    if (mounted) {
      await _load();
      if (_packingMode && _tab == _OrderTab.packing) {
        setState(() {
          _packingItems =
              sortOrderItemsUnpackedFirst(_order?.items ?? const []);
        });
      }
    }
  }

  Future<void> _deleteOrder() async {
    final pin = await PinDialog.show(
      context,
      title: 'Delete Order',
      message: 'Stock will be returned to inventory. This cannot be undone.',
    );
    if (pin == null) return;
    setState(() => _deleting = true);
    try {
      await repos.order.delete(widget.orderId, pin);
      if (mounted) AppToast.success(context, 'Order deleted successfully');
      if (mounted) context.go('/admin');
    } catch (e) {
      if (mounted) AppToast.error(context, e.toString());
      if (mounted) setState(() => _deleting = false);
    }
  }

// Rows shown on the current tab. While in an active packing session the row
  // order is the snapshot taken when the session started (sorted from the saved
  // server state once); ticking checkboxes updates state, never positions.
  List<OrderItem> _shownItems(List<OrderItem> items) {
    if (_packingMode && _tab == _OrderTab.packing && _packingItems != null) {
      final current = {for (final item in items) item.id: item};
      return [
        for (final snapshot in _packingItems!)
          if (current.remove(snapshot.id) case final item?) item,
        ...current.values,
      ];
    }
    final packedItems = items.where(isOrderItemFullyPacked).toList();
    return sortOrderItemsUnpackedFirst(
        _tab == _OrderTab.dispatching ? packedItems : items);
  }

  void _backToOrders() {
    context.canPop() ? context.pop() : context.go('/admin');
  }

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(sessionProvider.select((s) => s?.user.role));
    final saved = _order == null ? _retained : null;
    if (role == null || (_loading && _order == null && saved == null)) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: Column(
          children: [
            _OrderDetailHeader(orderId: widget.orderId, onBack: _backToOrders),
            const OfflineBanner(),
            const Expanded(
              child: LoadingSkeleton(
                layout: LoadingSkeletonLayout.orderDetail,
                label: 'Loading order details',
              ),
            ),
          ],
        ),
      );
    }
    final order = _order ?? saved?.order;
    if (order == null) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: EmptyState(
            icon: Icons.error_outline,
            title: 'Could not load order',
            subtitle: _error,
            action: Align(
              child: StockFlowButton(
                label: 'Retry',
                onPressed: _load,
                expand: false,
              ),
            ),
          ),
        ),
      );
    }
    final isAgent = role == 'AGENT';
    final knownRole = isAgent || role == 'ADMIN';
    final activeOrder = widget.archiveDataset == null;
    final editable = knownRole &&
        activeOrder &&
        {'PENDING', 'PACKED'}.contains(order.status);
    final showForm = knownRole && activeOrder && order.status != 'DRAFT';
    final live = saved == null && !ApiClient.commercialRefreshPending;
    final shownItems = isAgent ? order.items : _shownItems(order.items);
    _firstContent.submit('order-detail', context,
        navigationTag: 'tap:order-detail');
    if (!isAgent && _tab == _OrderTab.packing && shownItems.isNotEmpty) {
      _firstPacking.submit('packing', context);
    }
    final savedLogs = saved == null
        ? null
        : (saved.payload['history'] as List?)
            ?.map((log) =>
                OrderLog.fromJson(Map<String, dynamic>.from(log as Map)))
            .toList();

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          _OrderDetailHeader(orderId: widget.orderId, onBack: _backToOrders),
          OfflineBanner(),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, isAgent ? 24 : 110),
              children: [
                if (!isAgent)
                  _OrderTabs(
                    active: _tab,
                    onChanged: (t) => setState(() {
                      _tab = t;
                      _packingMode = false;
                      _packingItems = null;
                    }),
                  ),
                if (saved != null &&
                    (widget.archiveDataset != null ||
                        ref.watch(connectivityProvider).valueOrNull == false))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                        'Last synced order · ${formatDateTime(DateTime.fromMillisecondsSinceEpoch(saved.savedAt).toIso8601String())}. Reconnect to make changes.'),
                  ),
                if (editable || showForm)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (editable)
                            _OrderSummaryButton(
                              label: 'Edit',
                              icon: Icons.edit_outlined,
                              loading: _editStarting,
                              onTap: live ? _openEdit : null,
                            ),
                          if (showForm)
                            _OrderSummaryButton(
                              label: 'Order form',
                              icon: Icons.description_outlined,
                              onTap: live
                                  ? () => context.push(
                                      '/admin/order/status/${order.id}/form')
                                  : null,
                            ),
                          if (editable && role == 'ADMIN')
                            _OrderDeleteButton(
                              loading: _deleting,
                              onTap: live ? _deleteOrder : null,
                            ),
                        ],
                      ),
                    ),
                  ),
                _OrderSummaryCard(
                    order: order,
                    transports: saved == null ? _transports : const [],
                    archiveDataset: widget.archiveDataset),
                if (saved != null)
                  for (final invoice
                      in (saved.payload['dispatch_invoices'] as List? ??
                              const [])
                          .whereType<Map>())
                    RetainedOrderInvoiceLink(
                      invoice: invoice,
                      customerId: order.customer.id,
                    ),
                Builder(builder: (context) {
                  final ordered = order.items.fold<int>(
                      0, (n, i) => n + i.quantity * (i.pieceCount ?? 1));
                  final packed = order.items
                      .fold<int>(0, (n, i) => n + (i.packedQuantity ?? 0));
                  return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Wrap(spacing: 12, runSpacing: 6, children: [
                        Text('Ordered: $ordered pcs'),
                        Text('Packed: $packed pcs'),
                        Text('Remaining: ${ordered - packed} pcs'),
                        if (!isAgent && _tab == _OrderTab.dispatching)
                          Text(
                              'Ready: ${order.status == 'DISPATCHED' ? 0 : packed} pcs'),
                        if (order.status == 'DISPATCHED')
                          Text('Dispatched: $packed pcs')
                      ]));
                }),
                if (shownItems.isEmpty)
                  const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('No items in this order.')),
                _ItemsHeader(
                  title: isAgent
                      ? 'Order items'
                      : _tab == _OrderTab.packing
                          ? 'Items to Packing'
                          : 'Items to Dispatching',
                  showPackingInstructions: !isAgent,
                  activeTab: _tab,
                  status: order.status,
                  isPackingMode: _packingMode,
                  busy: _packingBusy,
                  onTogglePackingMode:
                      saved == null && !isAgent ? _togglePackingMode : null,
                ),
                ...shownItems.map(
                  (item) => _OrderItemRowView(
                    item: item,
                    isPacking: saved == null &&
                        !isAgent &&
                        _packingMode &&
                        _tab == _OrderTab.packing,
                    onTogglePacked: () {
                      if (!_savingPacking.contains(item.id)) {
                        _togglePacked(item);
                      }
                    },
                  ),
                ),
                _OrderLogsSection(
                  expanded: _logsExpanded,
                  loading: saved == null && _logsLoading,
                  logs: saved == null ? _logs : savedLogs ?? const [],
                  retained: saved != null,
                  onToggle: () {
                    setState(() => _logsExpanded = !_logsExpanded);
                    if (saved == null && !_logsExpanded) _loadLogs();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: saved == null && !isAgent
          ? ValueListenableBuilder(
              valueListenable: _invoiceSyncJob,
              builder: (context, invoice, child) => _footer(order, invoice))
          : null,
    );
  }

  Widget _footer(Order order, Map<String, dynamic>? invoice) {
    final canDispatch = _anyItemPacked &&
        (order.status == 'PACKED' || order.status == 'PENDING');
    Widget? content;
    if (_tab == _OrderTab.packing &&
        _anyItemPacked &&
        order.status == 'PENDING' &&
        !_packingMode) {
      content = StockFlowButton(
        label: 'Complete Packing',
        loading: _completingPacking,
        icon: const Icon(Icons.assignment_turned_in_outlined,
            size: 18, color: Colors.white),
        onPressed: _completePacking,
      );
    } else if (_tab == _OrderTab.dispatching && canDispatch) {
      content = StockFlowButton(
        label: 'Confirm Dispatch',
        loading: _dispatching,
        icon: const Icon(Icons.local_shipping_outlined,
            size: 18, color: Colors.white),
        onPressed: _showDispatchDialog,
      );
    } else if (_tab == _OrderTab.dispatching && order.status == 'DISPATCHED') {
      final standalone = invoice?['operating_mode'] == 'STANDALONE';
      final currentTally = invoice?['current_tally_voucher'] as Map?;
      final syncStatus = currentTally?['state'] is String
          ? (currentTally!['state'] as String).toLowerCase()
          : tallyInvoiceSendingHeld(invoice)
              ? 'Sending on hold'
              : tallyInvoiceStatus(invoice?['status']?.toString(),
                  reconciliation: invoice?['reconciliation_status']?.toString(),
                  review: invoice?['review_status']?.toString());
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_remainingOrderId != null)
            TextButton(
                onPressed: () =>
                    context.push('/admin/order/status/$_remainingOrderId'),
                child: Text('Open remaining order #$_remainingOrderId')),
          const _FooterPill(
            color: Color(0xFF16A34A),
            bg: Color(0xFFF0FDF4),
            border: Color(0xFFBBF7D0),
            icon: Icons.check_circle_outline,
            label: 'Order has been dispatched',
          ),
          if (order.dispatchInvoiceId != null) ...[
            const SizedBox(height: 6),
            Text(
                'Invoice ${order.dispatchInvoiceNumber ?? '#${order.dispatchInvoiceId}'}'
                '${standalone ? '' : ' · Tally: $syncStatus'}'),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: () => context.push(
                '/admin/invoice/${order.dispatchInvoiceId}',
              ),
              icon: Icon(standalone ? Icons.receipt_long : Icons.sync),
              label: const Text('View Invoice'),
            ),
          ],
          if (order.dispatchInvoices.length > 1)
            PopupMenuButton<int>(
              tooltip: 'Earlier invoices',
              onSelected: (id) => context.push('/admin/invoice/$id'),
              itemBuilder: (_) => [
                for (final invoice in order.dispatchInvoices)
                  if (invoice.id != order.dispatchInvoiceId)
                    PopupMenuItem(
                        value: invoice.id, child: Text(invoice.number)),
              ],
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Text('Earlier invoices'),
              ),
            ),
          if (order.canPrepareDispatchedInvoice)
            OutlinedButton.icon(
              onPressed: _dispatching ? null : _openTallyInvoicePreparation,
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text(order.dispatchInvoiceId == null
                  ? 'Prepare Tally Invoice'
                  : 'Prepare Remaining Invoice'),
            ),
        ],
      );
    } else if (_tab == _OrderTab.dispatching && order.status == 'PENDING') {
      content = const _FooterPill(
        color: Color(0xFFD97706),
        bg: Color(0xFFFEFCE8),
        border: Color(0xFFFDE68A),
        icon: Icons.info_outline,
        label: 'Pack some items before dispatching',
      );
    }
    if (content == null) return const SizedBox.shrink();
    final child = content is StockFlowButton ? content : Center(child: content);
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: child,
      ),
    );
  }

  InputDecoration _fieldDecoration(String label) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: Color(0xFF9CA3AF),
        ),
        filled: true,
        fillColor: const Color(0xFFF9FAFB),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFFF3F4F6)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFFF3F4F6)),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      );
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------

class _OrderDetailHeader extends StatelessWidget {
  const _OrderDetailHeader({required this.orderId, required this.onBack});
  final int orderId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 14, 16, 10),
      child: Row(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onBack,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: const [
                  Icon(Icons.chevron_left, size: 20, color: AppColors.primary),
                  SizedBox(width: 2),
                  Text(
                    'Back',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: Color(0xFFF3F4F6),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              'Order #$orderId',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF6B7280),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderDeleteButton extends StatelessWidget {
  const _OrderDeleteButton({required this.loading, required this.onTap});
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: loading ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFFECACA)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Color(0xFFEF4444)),
              )
            else
              const Icon(Icons.delete_outline,
                  size: 16, color: Color(0xFFEF4444)),
            const SizedBox(width: 6),
            const Text(
              'Delete',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFFEF4444),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderSummaryButton extends StatelessWidget {
  const _OrderSummaryButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.loading = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? Theme.of(context).disabledColor
        : Theme.of(context).colorScheme.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: loading ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tabs
// ---------------------------------------------------------------------------

class _OrderTabs extends StatelessWidget {
  const _OrderTabs({required this.active, required this.onChanged});
  final _OrderTab active;
  final ValueChanged<_OrderTab> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (final tab in _OrderTab.values)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => onChanged(tab),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color:
                        active == tab ? AppColors.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        tab == _OrderTab.packing
                            ? Icons.inventory_2_outlined
                            : Icons.local_shipping_outlined,
                        size: 14,
                        color: active == tab
                            ? Colors.white
                            : const Color(0xFF6B7280),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        tab == _OrderTab.packing ? 'Packing' : 'Dispatching',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: active == tab
                              ? Colors.white
                              : const Color(0xFF6B7280),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Summary card
// ---------------------------------------------------------------------------

class _OrderSummaryCard extends StatelessWidget {
  const _OrderSummaryCard(
      {required this.order, required this.transports, this.archiveDataset});
  final Order order;
  final List<Transport> transports;
  final int? archiveDataset;

  void _openBundle(BuildContext context, int id) {
    if (archiveDataset == null) {
      context.push('/admin/order/status/$id');
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) =>
              OrderStatusScreen(orderId: id, archiveDataset: archiveDataset)));
    }
  }

  String _label(int? id, String? recordedName) =>
      transports.where((t) => t.id == id).firstOrNull?.name ??
      recordedName ??
      '';

  @override
  Widget build(BuildContext context) {
    final customer = order.customer;
    final agent = order.agent;
    final status = OrderStatus.from(order.status);
    final expected = order.expectedDeliveryDate ?? '';
    final preferred =
        _label(order.preferredTransport, order.preferredTransportName);
    final dispatchTransport =
        _label(order.transportCompany, order.transportCompanyName);
    final lrNumber = order.lrNumber ?? '';

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFF3F4F6)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x0D000000), blurRadius: 10, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Order Summary',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Color(0xFF111827),
            ),
          ),
          const SizedBox(height: 14),
          if (order.hasPartialDispatchRemainder) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0xFFFFF7ED),
                border: Border(
                  left: BorderSide(color: Color(0xFFF97316), width: 4),
                ),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'PARTIALLY DISPATCHED',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                      color: Color(0xFF9A3412),
                    ),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'Some items have shipped; the remaining items stay pending.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF9A3412)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          if (order.dispatchHistory.isNotEmpty || order.splitFrom != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F9FF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFBAE6FD)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Dispatched bundles',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF075985),
                    ),
                  ),
                  if (order.dispatchHistory.isNotEmpty)
                    for (var i = 0; i < order.dispatchHistory.length; i++)
                      TextButton(
                        onPressed: () =>
                            _openBundle(context, order.dispatchHistory[i].id),
                        child: Text(
                          'Bundle ${i + 1} · order #${order.dispatchHistory[i].id} · '
                          '${formatInrInt(num.tryParse(order.dispatchHistory[i].totalPrice ?? '') ?? 0)}',
                        ),
                      )
                  else
                    TextButton(
                      onPressed: () => _openBundle(context, order.splitFrom!),
                      child: Text('View dispatched order #${order.splitFrom}'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _SummaryColumn(
                  label: 'Customer',
                  lines: [
                    customer.name,
                    customer.address ?? '',
                    customer.contact ?? '',
                    customer.gst ?? '',
                  ]..removeWhere((e) => e.isEmpty),
                ),
              ),
              Expanded(
                child: _SummaryColumn(
                  label: 'Agent',
                  lines: [agent.name, agent.contact ?? '']
                    ..removeWhere((e) => e.isEmpty),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _SummaryColumn(
                  label: 'Order Date',
                  lines: [
                    order.createdAt.length >= 10
                        ? order.createdAt.substring(0, 10)
                        : order.createdAt
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _SummaryLabel('Current Status'),
                    const SizedBox(height: 4),
                    StatusBadge(status),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 28, color: Color(0xFFF3F4F6)),
          Row(
            children: [
              Expanded(
                child: _SummaryColumn(
                  label: 'Expected Delivery',
                  lines: [
                    expected.isEmpty ? 'Not specified' : formatDate(expected)
                  ],
                ),
              ),
              Expanded(
                child: _SummaryColumn(
                  label: 'Preferred Transport',
                  lines: [preferred.isEmpty ? 'Not specified' : preferred],
                ),
              ),
            ],
          ),
          if ((order.notes ?? '').isNotEmpty) ...[
            const SizedBox(height: 14),
            _SummaryColumn(label: 'Notes', lines: [order.notes!]),
          ],
          if (dispatchTransport.isNotEmpty || lrNumber.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(16),
                border:
                    Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
              ),
              child: Column(
                children: [
                  if (dispatchTransport.isNotEmpty)
                    Text.rich(TextSpan(
                      text: 'Transported by ',
                      style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF6B7280),
                          fontWeight: FontWeight.w500),
                      children: [
                        TextSpan(
                          text: dispatchTransport,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1F2937)),
                        ),
                      ],
                    )),
                  if (dispatchTransport.isNotEmpty && lrNumber.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Divider(height: 1, color: Color(0x1A000000)),
                    ),
                  if (lrNumber.isNotEmpty)
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('LR number copied')),
                        );
                      },
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.15)),
                        ),
                        child: Column(
                          children: [
                            const Text(
                              'LR NUMBER',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 2,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              lrNumber,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5,
                                color: Color(0xFF111827),
                              ),
                            ),
                            const Text('Tap to copy',
                                style: TextStyle(
                                    fontSize: 10, color: Color(0xFF9CA3AF))),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryLabel extends StatelessWidget {
  const _SummaryLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
          fontSize: 10,
          color: Color(0xFF9CA3AF),
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      );
}

class _SummaryColumn extends StatelessWidget {
  const _SummaryColumn({required this.label, required this.lines});
  final String label;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SummaryLabel(label),
        const SizedBox(height: 3),
        for (final line in lines)
          Text(
            line,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF374151)),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Items section
// ---------------------------------------------------------------------------

class _ItemsHeader extends StatelessWidget {
  const _ItemsHeader({
    required this.title,
    required this.activeTab,
    required this.status,
    required this.isPackingMode,
    required this.busy,
    required this.onTogglePackingMode,
    required this.showPackingInstructions,
  });
  final String title;
  final _OrderTab activeTab;
  final String? status;
  final bool isPackingMode;
  final bool busy;
  final VoidCallback? onTogglePackingMode;
  final bool showPackingInstructions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF111827),
                  ),
                ),
                if (showPackingInstructions)
                  const Text(
                    'Manage order items below',
                    style: TextStyle(fontSize: 11, color: Color(0xFF9CA3AF)),
                  ),
              ],
            ),
          ),
          if (onTogglePackingMode != null &&
              activeTab == _OrderTab.packing &&
              status != 'DISPATCHED')
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: busy ? null : onTogglePackingMode,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: isPackingMode
                      ? const Color(0xFF16A34A)
                      : AppColors.primary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (busy)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    else
                      Icon(
                        isPackingMode
                            ? Icons.check_circle_outline
                            : Icons.inventory_2_outlined,
                        size: 16,
                        color: Colors.white,
                      ),
                    const SizedBox(width: 6),
                    Text(
                      isPackingMode ? 'Done Selecting' : 'Update Packing',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _OrderItemRowView extends StatelessWidget {
  const _OrderItemRowView({
    required this.item,
    required this.isPacking,
    required this.onTogglePacked,
  });
  final OrderItem item;
  final bool isPacking;
  final VoidCallback onTogglePacked;

  @override
  Widget build(BuildContext context) {
    final pieceCount = item.pieceCount ?? 1;
    final quantity = item.quantity;
    final totalPieces = quantity * pieceCount;
    final isPacked = (item.packedQuantity ?? 0) >= totalPieces;
    final price = num.tryParse(item.itemPrice ?? '') ?? 0;
    final image = item.toVariantImage();

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      decoration: BoxDecoration(
        color: isPacked ? const Color(0xFFF0FDF4) : Colors.white,
        border: const Border(bottom: BorderSide(color: Color(0xFFF9FAFB))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (isPacking)
            InkWell(
              onTap: onTogglePacked,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Icon(
                  isPacked ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 24,
                  color: isPacked
                      ? const Color(0xFF16A34A)
                      : const Color(0xFFD1D5DB),
                ),
              ),
            ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: (image?.isNotEmpty ?? false)
                ? () => showImagePreview(context, image)
                : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 48,
                height: 48,
                child: AppImage(
                  image,
                  iconSize: 18,
                ),
              ),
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
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isPacked
                        ? const Color(0xFF15803D)
                        : const Color(0xFF111827),
                  ),
                ),
                Text(
                  'Size: ${item.displaySizeGroup ?? item.sizeGroup ?? 'N/A'}',
                  style:
                      const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF)),
                ),
                const SizedBox(height: 4),
                Text('Packed ${item.packedQuantity ?? 0} / $totalPieces pcs',
                    style: const TextStyle(fontSize: 11)),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                    value: totalPieces == 0
                        ? 0
                        : ((item.packedQuantity ?? 0) / totalPieces)
                            .clamp(0.0, 1.0)),
                Text.rich(TextSpan(
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: isPacked
                        ? const Color(0xFF16A34A)
                        : const Color(0xFF4B5563),
                  ),
                  children: [
                    TextSpan(
                        text:
                            '${formatSets(quantity)} $kMultiply ${formatPieces(pieceCount)} = '),
                    TextSpan(
                      text: '$totalPieces',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const TextSpan(text: ' pcs'),
                  ],
                )),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                formatInrInt(price),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF111827),
                ),
              ),
              Text(
                formatInrInt(price * quantity * pieceCount),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF111827),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Logs
// ---------------------------------------------------------------------------

const Map<String, ({String label, Color bg, Color fg})> _actionStyles = {
  'ORDER_ADJUSTED': (
    label: 'Submitted with adjustments',
    bg: Color(0xFFFFEDD5),
    fg: Color(0xFF9A3412),
  ),
  'ITEM_DELETED': (
    label: 'Item Deleted',
    bg: Color(0xFFFEF2F2),
    fg: Color(0xFFDC2626)
  ),
  'ORDER_DELETED': (
    label: 'Order Deleted',
    bg: Color(0xFFFEF2F2),
    fg: Color(0xFFDC2626)
  ),
  'ORDER_EDITED': (
    label: 'Order Edited',
    bg: Color(0xFFEFF6FF),
    fg: Color(0xFF2563EB)
  ),
  'DISPATCHED': (
    label: 'Dispatched',
    bg: Color(0xFFF0FDF4),
    fg: Color(0xFF16A34A)
  ),
};

class _OrderLogsSection extends StatelessWidget {
  const _OrderLogsSection({
    required this.expanded,
    required this.loading,
    required this.logs,
    required this.onToggle,
    required this.retained,
  });
  final bool expanded;
  final bool loading;
  final List<OrderLog> logs;
  final VoidCallback onToggle;
  final bool retained;

  @override
  Widget build(BuildContext context) {
    if (logs.isEmpty && !loading) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(color: Color(0xFFF3F4F6)),
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.history, size: 16, color: Color(0xFF4B5563)),
                  const SizedBox(width: 8),
                  Text(
                    retained ? 'Latest saved activity' : 'View Activity Logs',
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF4B5563)),
                  ),
                  const Spacer(),
                  Icon(
                      expanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: 16,
                      color: Color(0xFF4B5563)),
                ],
              ),
            ),
          ),
          if (expanded)
            ...(loading
                ? [
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text('Loading logs...',
                          style: TextStyle(
                              fontSize: 12, color: Color(0xFF9CA3AF))),
                    ),
                  ]
                : logs.map((log) => _LogTile(log: log)).toList()),
        ],
      ),
    );
  }
}

class _LogTile extends StatelessWidget {
  const _LogTile({required this.log});
  final OrderLog log;

  @override
  Widget build(BuildContext context) {
    final style = _actionStyles[log.action] ??
        (
          label: log.action ?? '',
          bg: const Color(0xFFF9FAFB),
          fg: const Color(0xFF4B5563)
        );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: style.bg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  style.label,
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: style.fg),
                ),
              ),
              Text(
                formatDateTime(log.createdAt),
                style: const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF)),
              ),
            ],
          ),
          if ((log.performedBy ?? '').isNotEmpty)
            Text('By: ${log.performedBy}',
                style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280))),
          for (final line in log.stockAdjustments)
            Text('${line['name']} · ${line['size_group']} · '
                '${line['confirmed']} of ${line['requested']} confirmed'),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Footer pill
// ---------------------------------------------------------------------------

class _FooterPill extends StatelessWidget {
  const _FooterPill({
    required this.bg,
    required this.border,
    required this.icon,
    required this.label,
    this.color = const Color(0xFF16A34A),
  });
  final Color bg;
  final Color border;
  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: color,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}
