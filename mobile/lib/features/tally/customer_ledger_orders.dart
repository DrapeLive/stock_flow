import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/utils/formatters.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_ui.dart';

const _statuses = {
  '': 'All',
  'PENDING': 'Pending',
  'PACKED': 'Packed',
  'DISPATCHED': 'Dispatched',
  'CANCELLED': 'Cancelled',
};

String? _orderAmount(Order order) {
  if (order.items.isEmpty) return null;
  var total = 0.0;
  for (final item in order.items) {
    final price = double.tryParse(item.itemPrice ?? '');
    if (price == null || !price.isFinite) return null;
    total += price * item.quantity * (item.pieceCount ?? 1);
  }
  return formatInr(total);
}

class CustomerLedgerOrders extends StatefulWidget {
  const CustomerLedgerOrders({super.key, required this.customerId});

  final int customerId;

  @override
  State<CustomerLedgerOrders> createState() => CustomerLedgerOrdersState();
}

class CustomerLedgerOrdersState extends State<CustomerLedgerOrders> {
  final _orders = <Order>[];
  var _nextPage = 1;
  var _hasMore = true;
  var _loading = false;
  var _generation = 0;
  int? _ordersRevision;
  bool _loadingAdditional = false;
  Timer? _searchTimer;
  String _search = '';
  String _status = '';
  String? _error;

  bool get _filtering => _search.isNotEmpty || _status.isNotEmpty;

  @override
  void initState() {
    super.initState();
    SyncSignals.instance.orders.addListener(refresh);
    refresh();
  }

  @override
  void dispose() {
    SyncSignals.instance.orders.removeListener(refresh);
    _searchTimer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    _generation++;
    _nextPage = 1;
    _hasMore = true;
    if (_ordersRevision != ApiClient.commercialReadRevision.value) {
      _orders.clear();
    }
    await _load(reset: true);
  }

  Future<void> _load({bool reset = false}) async {
    if (!_hasMore || (_loading && !reset)) return;
    final generation = _generation;
    final workspace = ApiClient.commercialReadRevision.value;
    bool isCurrent() =>
        mounted &&
        _generation == generation &&
        ApiClient.commercialReadRevision.value == workspace;

    setState(() {
      _loading = true;
      _loadingAdditional = !reset && _nextPage > 1;
      _error = null;
    });
    try {
      do {
        final response =
            await repos.order.byCustomer(widget.customerId, page: _nextPage);
        if (!isCurrent()) return;
        setState(() {
          if (_nextPage == 1) _orders.clear();
          _ordersRevision = workspace;
          _orders
              .addAll(response.results.where((row) => row.status != 'DRAFT'));
          _nextPage++;
          _hasMore = response.next != null && response.results.isNotEmpty;
        });
      } while (_hasMore && _filtering);
    } catch (error) {
      if (isCurrent()) {
        final failure = ApiClient.mapError(error);
        setState(() {
          if ({401, 403, 404}.contains(failure.statusCode)) {
            _orders.clear();
            _ordersRevision = null;
          }
          _error = failure.message;
        });
      }
    } finally {
      if (isCurrent()) setState(() => _loading = false);
    }
  }

  bool _matches(Order order) {
    if (_status.isNotEmpty && _status != order.status) return false;
    if (_search.isEmpty) return true;
    final term = _search.replaceAll(RegExp(r'[,₹#]'), '').trim();
    return (term.isNotEmpty &&
            ('${order.id}'.contains(term) ||
                (_orderAmount(order)
                        ?.replaceAll(RegExp(r'[,₹]'), '')
                        .contains(term) ??
                    false))) ||
        order.items.any((item) =>
            item.displayName.toLowerCase().contains(_search) ||
            (item.itemName ?? '').toLowerCase().contains(_search));
  }

  @override
  Widget build(BuildContext context) {
    final current = _ordersRevision == ApiClient.commercialReadRevision.value;
    final matches = current ? _orders.where(_matches).toList() : <Order>[];
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                    _hasMore || _error != null || !current
                        ? 'Orders'
                        : 'Orders (${_orders.length})',
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
              ),
              FilledButton.icon(
                onPressed: () => context
                    .push('/admin/order/new?customer=${widget.customerId}'),
                icon: const Icon(Icons.add),
                label: const Text('Add Order'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            onChanged: (value) {
              setState(() => _search = value.trim().toLowerCase());
              _searchTimer?.cancel();
              if (_filtering) {
                _searchTimer = Timer(const Duration(milliseconds: 300), _load);
              }
            },
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'Search by order no., item or amount',
              prefixIcon: Icon(Icons.search),
              filled: true,
              fillColor: Color(0xFFF3F5F9),
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final filter in _statuses.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      selectedColor: const Color(0xFFFFE7D2),
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      label: Text(filter.value),
                      selected: filter.key == _status,
                      onSelected: (_) {
                        setState(() => _status = filter.key);
                        if (_filtering) _load();
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          for (final order in matches) _CustomerOrderRow(order: order),
          if (_loading &&
              (_loadingAdditional || !current))
            LoadingSkeleton(
              layout: LoadingSkeletonLayout.cards,
              inline: true,
              count: _loadingAdditional ? 2 : null,
            ),
          if (_error != null) ...[
            TallyErrorBox(_error!),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ] else if (!_loading && matches.isEmpty)
            TallyEmpty(_filtering ? 'No matching orders.' : 'No orders yet.',
                icon: Icons.inventory_2_outlined),
          if (_hasMore && !_loading && _error == null)
            TextButton(onPressed: _load, child: const Text('Show more orders')),
        ],
      ),
    );
  }
}

class _CustomerOrderRow extends StatelessWidget {
  const _CustomerOrderRow({required this.order});

  final Order order;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = theme.textTheme.titleSmall?.copyWith(
        color: theme.colorScheme.onSurface, fontWeight: FontWeight.w800);
    final secondary = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final amount = _orderAmount(order);
    final status = order.status ?? '';
    final caption = _statuses[status] ?? (status.isEmpty ? '' : status);
    final (background, foreground) = switch (status) {
      'DISPATCHED' => (const Color(0xFFDCFCE0), const Color(0xFF177327)),
      'PACKED' => (const Color(0xFFDBEAFE), const Color(0xFF1846BC)),
      'PENDING' => (const Color(0xFFFFF1C3), const Color(0xFF92400E)),
      'CANCELLED' => (const Color(0xFFFEE2E2), const Color(0xFF9B221A)),
      _ => (const Color(0xFFF0F1F3), const Color(0xFF414754)),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      elevation: 0,
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: () => context.push('/admin/order/status/${order.id}'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          child: Row(
            children: [
              const TallyHubIcon(Icons.inventory_2_outlined, size: 36),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('#${order.id}', style: title),
                    Text(
                        '${formatDateTime(order.createdAt)} · ${order.items.length} ${order.items.length == 1 ? 'item' : 'items'}',
                        style: secondary),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(amount ?? 'Unavailable',
                        textAlign: TextAlign.end, style: title),
                    if (caption.isNotEmpty)
                      Container(
                        margin: const EdgeInsets.only(top: 2),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: background,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(caption,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: foreground)),
                      ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
