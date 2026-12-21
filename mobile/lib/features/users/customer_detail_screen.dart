import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/customer_gst.dart';
import '../../core/utils/perf.dart';
import '../../core/utils/text_symbols.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../providers.dart';
import '../../shared/admin_shell.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/widgets.dart';
import '../items/catalogue_sync.dart';
import '../tally/customer_ledger_screen.dart';
import '../tally/tally_ui.dart';
import '../tally/tally_financial_panel.dart';

Color _colorFromId(int id) {
  if (id <= 0) return const HSLColor.fromAHSL(1, 0, 0, 0.85).toColor();
  final hue = (id * 137.508) % 360;
  return HSLColor.fromAHSL(1, hue, 0.65, 0.85).toColor();
}

/// Mirrors `app/(admin)/admin/users/customers/[id]/page.tsx`.
class CustomerDetailScreen extends ConsumerStatefulWidget {
  const CustomerDetailScreen(
      {super.key, required this.customerId, this.profileOnly = false});

  final int customerId;
  final bool profileOnly;

  @override
  ConsumerState<CustomerDetailScreen> createState() =>
      _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends ConsumerState<CustomerDetailScreen> {
  final _workspace = ApiClient.pinWorkspace(ApiClient.workspace);
  final _nameCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _gstCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _stateCodeCtrl = TextEditingController();
  final _pincodeCtrl = TextEditingController();
  final _panCtrl = TextEditingController();
  final _firstProfile = FirstContentTiming();

  Customer? _customer;
  List<Agent> _agents = const [];
  List<Order> _orders = const [];
  int? _agent;
  String? _gstRegistrationType;
  bool _loading = true;
  ApiException? _customerError;
  bool _loadingAgents = false;
  bool _loadingOrders = true;
  bool _loadingMoreOrders = false;
  bool _hasOrderHistory = false;
  bool _orderHistoryUnavailable = false;
  bool _saving = false;
  bool _isEditing = false;
  int _page = 1;
  int _totalOrders = 0;
  Timer? _publicationRefresh;
  Timer? _retainedLease;
  Timer? _historyLease;
  int _read = 0;
  int _historyRead = 0;
  bool _retained = false;
  int? _retainedSavedAt;
  String? _retainedGroup;
  bool _customerRefreshPending = false;

  @override
  void initState() {
    super.initState();
    SyncSignals.instance.customers.addListener(_onCustomersPublished);
    SyncSignals.instance.customerAccessRemoved.addListener(_customerAccessRemoved);
    if (CatalogueSync.directoryEnabled) {
      ApiClient.commercialReadRevision.addListener(_changeScope);
      CatalogueSync.orders.directoryRevision.addListener(_refreshRetainedOrders);
      ref.listenManual(connectivityProvider, (before, after) {
        if (after.valueOrNull == false && before?.valueOrNull != false) {
          // A live profile has no offline lease. Reopen it through the
          // permission-checked projection, including when a GET is in flight.
          _changeScope(preserveHistoryPage: true);
        } else if (before?.valueOrNull == false && after.valueOrNull == true) {
          _load();
        }
      });
    }
    Perf.start('cust');
    _load();
  }

  @override
  void didUpdateWidget(covariant CustomerDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customerId != widget.customerId ||
        oldWidget.profileOnly != widget.profileOnly) {
      _changeScope();
    }
  }

  @override
  void dispose() {
    SyncSignals.instance.customers.removeListener(_onCustomersPublished);
    SyncSignals.instance.customerAccessRemoved.removeListener(_customerAccessRemoved);
    ApiClient.commercialReadRevision.removeListener(_changeScope);
    CatalogueSync.orders.directoryRevision.removeListener(_refreshRetainedOrders);
    _retainedLease?.cancel();
    _historyLease?.cancel();
    _publicationRefresh?.cancel();
    _nameCtrl.dispose();
    _addressCtrl.dispose();
    _contactCtrl.dispose();
    _gstCtrl.dispose();
    _stateCtrl.dispose();
    _stateCodeCtrl.dispose();
    _pincodeCtrl.dispose();
    _panCtrl.dispose();
    super.dispose();
  }

  void _onCustomersPublished() {
    _customerRefreshPending = true;
    if (_isEditing || _saving || _loading || _loadingAgents) return;
    _publicationRefresh?.cancel();
    _publicationRefresh = Timer(const Duration(milliseconds: 200), () {
      if (!mounted || _isEditing || _saving || _loading || _loadingAgents) {
        return;
      }
      _customerRefreshPending = false;
      _load(customerOnly: _customer != null);
    });
  }

  void _customerAccessRemoved() {
    if (SyncSignals.instance.customerAccessRemoved.value?.entityId ==
        widget.customerId) _changeScope();
  }

  void _changeScope({bool preserveHistoryPage = false}) {
    _read++;
    _historyLease?.cancel();
    _retainedLease?.cancel();
    _customer = null;
    _customerError = null;
    _loading = true;
    _retained = false;
    _retainedLedgerId = null;
    _pendingRetainedLedgerLink = false;
    _isEditing = false;
    _agents = const [];
    _agent = null;
    _loadingAgents = false;
    _orders = const [];
    _totalOrders = 0;
    if (!preserveHistoryPage) _page = 1;
    _loadingOrders = true;
    _loadingMoreOrders = false;
    _hasOrderHistory = false;
    _orderHistoryUnavailable = false;
    final revision = ApiClient.commercialReadRevision.value;
    // Session restoration can notify synchronously during the first build.
    scheduleMicrotask(() {
      if (!mounted || revision != ApiClient.commercialReadRevision.value) return;
      setState(() {});
      if (!ApiClient.commercialRefreshPending) _load();
    });
  }

  int? _retainedLedgerId;
  bool _pendingRetainedLedgerLink = false;

  Future<void> _load({bool customerOnly = false}) async {
    final read = ++_read;
    bool current() => mounted && read == _read;
    setState(() {
      _loading = true;
      _customerError = null;
    });
    if (CatalogueSync.directoryEnabled && (_customer == null || _retained)) {
      final (saved, ledger) = await (
        CatalogueSync.directory
            .retainedCustomerDetail(widget.customerId)
            .catchError((Object _) => null),
        widget.profileOnly
            ? Future<RetainedLedgerTarget?>.value(null)
            : CatalogueSync.finance.retainedLedger(widget.customerId)
                .catchError((Object _) => null),
      ).wait;
      if (!current()) return;
      if (saved != null) {
        _retainedLease?.cancel();
        _retainedLease = Timer(Duration(milliseconds: saved.expiresAt - DateTime.now().millisecondsSinceEpoch), () {
          if (mounted && _retained) {
            setState(() {
              _customer = null;
              _retained = false;
              _retainedLedgerId = null;
            });
          }
        });
        setState(() {
          _customer = CustomerRepo.fromSelection(saved.row);
          _retained = true;
          _retainedSavedAt = saved.savedAt;
          _retainedGroup = saved.row['group_path'] as String?;
          _retainedLedgerId = ledger?.ledger;
          // Resolve the live link before showing a different screen when the
          // retained profile names a ledger but its statement is unavailable.
          _pendingRetainedLedgerLink = !widget.profileOnly &&
              ledger == null &&
              saved.row['tally_ledger_id'] != null &&
              ref.read(connectivityProvider).valueOrNull != false;
          _loading = _pendingRetainedLedgerLink;
        });
        _refreshRetainedOrders();
      } else if (_retained) {
        _retainedLease?.cancel();
        setState(() {
          _customer = null;
          _retained = false;
          _retainedLedgerId = null;
        });
      }
    }
    if (CatalogueSync.directoryEnabled &&
        ref.read(connectivityProvider).valueOrNull == false) {
      setState(() {
        _loading = false;
        if (_customer == null) {
          _customerError = ApiException(
              'Reconnect to verify access to this customer profile.');
        }
      });
      return;
    }
    try {
      final c = await repos.customer.getOne(widget.customerId);
      if (!current()) return;
      _retainedLease?.cancel();
      setState(() {
        _customer = c;
        _retained = false;
        _retainedLedgerId = null;
        _agent = c.agent == 0 ? null : c.agent;
        _gstRegistrationType = c.gstRegistrationType;
        _nameCtrl.text = c.name;
        _addressCtrl.text = c.address ?? '';
        _contactCtrl.text = c.contact ?? '';
        _gstCtrl.text = c.gst ?? '';
        _stateCtrl.text = c.state ?? '';
        _stateCodeCtrl.text = c.stateCode ?? '';
        _pincodeCtrl.text = c.pincode ?? '';
        _panCtrl.text = c.pan ?? '';
        _loading = false;
      });
      Perf.end('cust', 'TTC');
      if (!customerOnly && (widget.profileOnly || c.tallyLedgerId == null)) {
        await _loadOrders();
      }
    } catch (error) {
      if (!current()) return;
      final failure = ApiClient.mapError(error);
      setState(() {
        if (!_retained || !failure.isNetwork) {
          _customerError = failure;
          if (CatalogueSync.directoryEnabled) _customer = null;
          _retained = false;
          _retainedLedgerId = null;
        }
        _loading = false;
      });
    } finally {
      if (mounted && _customerRefreshPending) _onCustomersPublished();
    }
  }

  void _refreshRetainedOrders() {
    if (CatalogueSync.ordersEnabled && _retained) unawaited(_loadOrders());
  }

  Future<void> _loadOrders({bool nextPage = false}) async {
    final read = ++_historyRead;
    final retained = _retained;
    final workspace = ApiClient.commercialReadRevision.value;
    final pageNumber = _page;
    final customer = widget.customerId;
    bool current() => mounted && read == _historyRead && retained == _retained &&
        workspace == ApiClient.commercialReadRevision.value &&
        pageNumber == _page && customer == widget.customerId;
    setState(() {
      _loadingOrders = true;
      _loadingMoreOrders = nextPage;
      _orderHistoryUnavailable = false;
    });
    try {
      if (_retained && CatalogueSync.ordersEnabled) {
        final saved = await CatalogueSync.orders.readOrders(
            customer: customer, page: pageNumber);
        if (!current() || !_retained) return;
        _historyLease?.cancel();
        setState(() {
          _orderHistoryUnavailable = saved == null;
          _orders = saved?.rows
                  .where((row) => row['status'] != 'DRAFT')
                  .map(Order.fromJson)
                  .toList() ??
              const [];
          _totalOrders = saved?.count ?? 0;
          _loadingOrders = false;
          _loadingMoreOrders = false;
          _hasOrderHistory = saved != null;
        });
        if (saved != null) {
          _historyLease = Timer(
            DateTime.fromMillisecondsSinceEpoch(saved.expiresAt).difference(DateTime.now()),
            () {
              if (!mounted || !_retained) return;
              setState(() {
                _orders = const [];
                _totalOrders = 0;
                _orderHistoryUnavailable = true;
              });
            },
          );
        }
        return;
      }
      final page = await repos.order.byCustomer(customer, page: pageNumber);
      if (!current()) return;
      setState(() {
        _orders = page.results.where((o) => o.status != 'DRAFT').toList();
        _totalOrders = page.count;
        _loadingOrders = false;
        _loadingMoreOrders = false;
        _hasOrderHistory = true;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _orderHistoryUnavailable = true;
        _loadingOrders = false;
        _loadingMoreOrders = false;
      });
    }
  }

  bool get _hasNext => _totalOrders > _page * 50;

  Future<void> _startEdit() async {
    final read = _read;
    setState(() => _loadingAgents = true);
    try {
      final agents = await repos.agent.list(options: true);
      if (!mounted || read != _read) return;
      setState(() {
        _agents = agents;
        _isEditing = true;
      });
    } catch (error) {
      if (mounted && read == _read) AppToast.error(context, ApiClient.mapError(error).message);
    } finally {
      if (mounted && read == _read) {
        setState(() => _loadingAgents = false);
        if (_customerRefreshPending) _onCustomersPublished();
      }
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await repos.customer.update(
          widget.customerId,
          {
            'name': _nameCtrl.text.trim(),
            'address': _addressCtrl.text.trim(),
            'contact': _contactCtrl.text.trim(),
            'agent': _agent,
            'gst': _gstCtrl.text.trim().toUpperCase(),
            'state': _stateCtrl.text.trim(),
            'state_code': customerStateCode(_stateCodeCtrl.text),
            'pincode': _pincodeCtrl.text.trim(),
            'pan': _panCtrl.text.trim().toUpperCase(),
            'gst_registration_type': _gstRegistrationType ?? '',
          },
          workspace: _workspace);
      if (!mounted) return;
      AppToast.success(context, 'Customer updated successfully');
      context.go('/admin/users');
    } catch (e) {
      if (mounted) {
        AppToast.error(context, e.toString().replaceFirst('Exception: ', ''));
      }
      setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final done = await showDialog<bool>(
      context: context,
      builder: (ctx) => DeleteWithTransferDialog(
        entityType: 'customer',
        entityName: _customer?.name ?? '',
        fetchDeleteInfo: () => repos.customer.deleteInfo(widget.customerId),
        onDelete: ({required pin, required action, transferToId}) async {
          await repos.customer.delete(widget.customerId, pin, action: action);
        },
      ),
    );
    if (mounted && done == true) {
      context.go('/admin/users');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAgent = ref.watch(sessionProvider.select((s) => s?.user.role == 'AGENT'));
    final linkedLedger = _retained ? _retainedLedgerId : _customer?.tallyLedgerId;
    if (linkedLedger case final int ledgerId
        when !widget.profileOnly && _customerError == null) {
      return TallyFinancialDetailScope(
        child: CustomerLedgerScreen(
          key: ValueKey(ledgerId),
          ledgerId: ledgerId,
          customerId: widget.customerId,
        ),
      );
    }
    if (!widget.profileOnly &&
        _loading &&
        (_customer == null || (_retained && _pendingRetainedLedgerLink))) {
      return const TallyPage(
        title: 'Customer Ledger',
        body: LoadingSkeleton(layout: LoadingSkeletonLayout.ledger),
      );
    }
    final missing = _customerError?.statusCode == 404;
    return AdminScaffold(
      activePath: '/admin/users',
      body: _loading && _customer == null
          ? const LoadingSkeleton(layout: LoadingSkeletonLayout.detail)
          : _customer == null
              ? EmptyState(
                  icon:
                      missing ? Icons.person_off_outlined : Icons.error_outline,
                  title: missing
                      ? 'Customer not found.'
                      : 'Could not load customer',
                  subtitle: missing ? null : _customerError?.message,
                  action: missing
                      ? null
                      : TextButton(
                          onPressed: _load, child: const Text('Retry')),
                )
              : _body(isAgent: isAgent),
    );
  }

  Widget _body({required bool isAgent}) {
    _firstProfile.submit('customer-profile', context,
        navigationTag: 'tap:customer-detail');
    if (_customer case final Customer saved when _retained) {
      return ListView(
        children: [
          const SizedBox(height: 16),
          Text(saved.name, style: Theme.of(context).textTheme.titleLarge),
          if (_retainedSavedAt case final int savedAt)
            Text('Last synced ${DateFormat.yMMMd().add_jm().format(DateTime.fromMillisecondsSinceEpoch(savedAt))}'),
          if (saved.address?.isNotEmpty == true)
            ListTile(title: const Text('Address'), subtitle: Text(saved.address!)),
          if (saved.contact?.isNotEmpty == true)
            ListTile(title: const Text('Contact'), subtitle: Text(saved.contact!)),
          if (saved.state?.isNotEmpty == true) Text(saved.state!),
          if (saved.pincode?.isNotEmpty == true)
            ListTile(title: const Text('PIN code'), subtitle: Text(saved.pincode!)),
          if (saved.gst?.isNotEmpty == true)
            ListTile(title: const Text('GSTIN'), subtitle: Text(saved.gst!)),
          if (saved.gstRegistrationType?.isNotEmpty == true)
            ListTile(title: const Text('GST registration'), subtitle: Text(saved.gstRegistrationType!)),
          if (saved.placeOfSupply?.isNotEmpty == true)
            ListTile(title: const Text('Place of supply'), subtitle: Text(saved.placeOfSupply!)),
          if (_retainedGroup?.isNotEmpty == true)
            ListTile(title: const Text('Customer group'), subtitle: Text(_retainedGroup!)),
          if (saved.agentName?.isNotEmpty == true)
            ListTile(title: const Text('Agent'), subtitle: Text(saved.agentName!)),
          TallyFinancialPanel(customerId: saved.id),
          if (CatalogueSync.ordersEnabled)
            StockFlowButton(
              label: 'Create order',
              onPressed: () =>
                  context.push('/admin/order/new?customer=${saved.id}'),
            ),
          if (CatalogueSync.ordersEnabled) ..._historyWidgets(),
        ],
      );
    }
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () =>
                  context.canPop() ? context.pop() : context.go('/admin/users'),
              icon: const Icon(Icons.arrow_back, color: AppColors.heading),
            ),
            Expanded(
              child: Center(
                child: Column(
                  children: const [
                    Text('Customer Profile',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF111827))),
                    Text('MANAGE CLIENT RECORDS',
                        style: TextStyle(
                            fontSize: 8,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.6,
                            color: Color(0xFF9CA3AF))),
                  ],
                ),
              ),
            ),
            if (!isAgent)
              IconButton(
                onPressed: _isEditing
                  ? () {
                      setState(() => _isEditing = false);
                      if (_customerRefreshPending) _onCustomersPublished();
                    }
                  : _loadingAgents
                      ? null
                      : _startEdit,
              icon: Icon(
                _isEditing ? Icons.visibility_outlined : Icons.edit_outlined,
                size: 20,
                color: AppColors.heading,
              ),
            ),
            if (!isAgent)
              IconButton(
                onPressed: _saving ? null : _delete,
              icon: const Icon(Icons.delete_outline,
                  size: 20, color: Color(0xFFDC2626)),
            ),
          ],
        ),
        Expanded(
          child: _isEditing && !isAgent ? _editForm() : _viewMode(),
        ),
      ],
    );
  }

  Widget _avatar(Color c, IconData icon, Color iconColor) {
    return Container(
      width: 76,
      height: 76,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Icon(icon, size: 38, color: iconColor),
    );
  }

  Widget _viewMode() {
    final c = _customer!;
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        Center(
          child: Column(
            children: [
              _avatar(_colorFromId(c.id), Icons.person_outline,
                  const Color(0xFF4B5563)),
              const SizedBox(height: 10),
              Text(c.name,
                  style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF111827))),
              Text('ID: #${c.id}',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF9CA3AF))),
              if (c.ledgerStatusLabel case final String status)
                Text(status, style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFF3F4F6)),
          ),
          child: Column(
            children: [
              InfoRow('CONTACT', c.contact ?? kEmDash),
              InfoRow('ADDRESS', c.address ?? kEmDash),
              InfoRow('GST', c.gst ?? kEmDash),
              InfoRow('STATE', c.state ?? kEmDash),
              InfoRow('GST REGISTRATION', c.gstRegistrationType ?? kEmDash),
              InfoRow('PLACE OF SUPPLY', c.placeOfSupply ?? kEmDash),
              InfoRow('AGENT', c.agentName ?? kEmDash),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if ((c.tallyLedgerId ?? _retainedLedgerId) case final int id)
          OutlinedButton.icon(
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Open Tally ledger'),
            onPressed: () {
              if (CatalogueSync.isAgent) {
                context.push('/admin/tally/ledger?ledger=$id&customer=${c.id}');
                return;
              }
              context.push('/admin/tally/ledger', extra: {
              'ledger': {
                'id': id,
                'name': c.name,
                'expected_customer_id': c.id
              },
              });
            },
          ),
        TallyFinancialPanel(
            key: ValueKey(widget.customerId), customerId: widget.customerId),
        StockFlowButton(
          label: 'Create order',
          icon: const Icon(Icons.add, size: 16, color: Colors.white),
          onPressed: () => context.push('/admin/order/new?customer=${c.id}'),
        ),
        const SizedBox(height: 20),
        ..._historyWidgets(),
      ],
    );
  }

  List<Widget> _historyWidgets() => [
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Icon(Icons.inventory_2_outlined,
                  size: 16, color: Color(0xFF9CA3AF)),
              SizedBox(width: 6),
              Text('ORDER HISTORY',
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1,
                      color: Color(0xFF9CA3AF))),
            ],
          ),
        ),
        if (_loadingOrders && !_hasOrderHistory)
          const LoadingSkeleton(
            layout: LoadingSkeletonLayout.cards,
            inline: true,
            count: 2,
          )
        else if (_orderHistoryUnavailable)
          ListTile(
            title: const Text('Order history unavailable'),
            trailing:
                TextButton(onPressed: _loadOrders, child: const Text('Retry')),
          )
        else if (_orders.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFF3F4F6)),
            ),
            child: const Center(
              child: Text('No orders yet',
                  style: TextStyle(fontSize: 13, color: Color(0xFF9CA3AF))),
            ),
          )
        else
          for (final o in _orders) _orderTile(o),
        if (_loadingMoreOrders && _orders.isNotEmpty)
          const LoadingSkeleton(
            layout: LoadingSkeletonLayout.cards,
            inline: true,
            count: 1,
          ),
        if (!_loadingOrders && !_orderHistoryUnavailable && _hasNext)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: OutlinedButton(
                onPressed: () {
                  setState(() => _page += 1);
                  _loadOrders(nextPage: true);
                },
                child: const Text('Show More'),
              ),
            ),
          ),
      ];

  Widget _orderTile(Order o) {
    final (dot, badgeBg, badgeFg) = switch (o.status) {
      'DISPATCHED' => (
          const Color(0xFF22C55E),
          const Color(0xFFDCFCE7),
          const Color(0xFF16A34A)
        ),
      'PACKED' => (
          const Color(0xFF3B82F6),
          const Color(0xFFDBEAFE),
          const Color(0xFF2563EB)
        ),
      'PENDING' => (
          const Color(0xFFEAB308),
          const Color(0xFFFEF9C3),
          const Color(0xFFCA8A04)
        ),
      _ => (
          const Color(0xFFD1D5DB),
          const Color(0xFFF3F4F6),
          const Color(0xFF4B5563)
        ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => context.push('/admin/order/status/${o.id}'),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFF3F4F6)),
            ),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    children: [
                      Text('Order #${o.id}',
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF111827))),
                      const SizedBox(width: 8),
                      Text(formatSets(o.totalSets),
                          style: const TextStyle(
                              fontSize: 12, color: Color(0xFF9CA3AF))),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(o.status ?? '',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: badgeFg)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _editForm() {
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        Center(
          child: Column(
            children: [
              _avatar(const HSLColor.fromAHSL(1, 150, 0.65, 0.92).toColor(),
                  Icons.person_outline, AppColors.primary),
              const SizedBox(height: 10),
              Text(_nameCtrl.text.isEmpty ? 'New Customer' : _nameCtrl.text,
                  style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF111827))),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFF3F4F6)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _editLabel('CUSTOMER NAME'),
              _editField(_nameCtrl),
              const SizedBox(height: 14),
              _editLabel('ASSIGNED AGENT'),
              DropdownButtonFormField<int?>(
                value: _agent,
                items: [
                  if (_agent case final int id
                      when !_agents.any((a) => a.id == id))
                    DropdownMenuItem(
                        value: id,
                        child: Text(_customer?.agentName ?? 'Assigned agent')),
                  for (final a in _agents)
                    DropdownMenuItem(value: a.id, child: Text(a.displayName)),
                ],
                onChanged: (v) => setState(() => _agent = v),
                decoration: _editDecoration(),
              ),
              const SizedBox(height: 14),
              _editLabel('SHIPPING ADDRESS'),
              _editField(_addressCtrl, minLines: 3, maxLines: 3),
              const SizedBox(height: 14),
              _editLabel('CONTACT DETAIL'),
              _editField(_contactCtrl),
              const SizedBox(height: 14),
              _editLabel(customerGstinIsOptional(_gstRegistrationType)
                  ? 'GSTIN (OPTIONAL)'
                  : 'GSTIN'),
              _editField(_gstCtrl),
              const SizedBox(height: 14),
              _editLabel('GST REGISTRATION TYPE'),
              DropdownButtonFormField<String?>(
                value: _gstRegistrationType,
                items: const [
                  DropdownMenuItem(value: '', child: Text('Not set')),
                  DropdownMenuItem(value: 'REGULAR', child: Text('Regular')),
                  DropdownMenuItem(
                      value: 'COMPOSITION', child: Text('Composition')),
                  DropdownMenuItem(
                      value: 'UNREGISTERED', child: Text('Unregistered')),
                  DropdownMenuItem(value: 'CONSUMER', child: Text('Consumer')),
                  DropdownMenuItem(
                      value: 'COMPOSITION_UNREGISTERED',
                      child: Text('Composition (unregistered)')),
                  DropdownMenuItem(value: 'OTHER', child: Text('Other')),
                ],
                onChanged: (v) => setState(() => _gstRegistrationType = v),
                decoration: _editDecoration(),
              ),
              const SizedBox(height: 14),
              _editLabel('STATE'),
              _editField(_stateCtrl),
              const SizedBox(height: 14),
              _editLabel('STATE CODE'),
              _editField(_stateCodeCtrl),
              const SizedBox(height: 14),
              _editLabel('PINCODE'),
              _editField(_pincodeCtrl),
              const SizedBox(height: 14),
              _editLabel('PAN'),
              _editField(_panCtrl),
            ],
          ),
        ),
        const SizedBox(height: 16),
        StockFlowButton(
          label: _saving ? 'Saving Changes...' : 'Save Changes',
          loading: _saving,
          onPressed: _save,
        ),
      ],
    );
  }

  Widget _editLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
                color: Color(0xFF9CA3AF))),
      );

  Widget _editField(TextEditingController c, {int? minLines, int? maxLines}) =>
      TextFormField(
        controller: c,
        minLines: minLines,
        maxLines: maxLines,
        decoration: _editDecoration(),
      );

  InputDecoration _editDecoration() => InputDecoration(
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB))),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB))),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: AppColors.primary)),
      );
}
