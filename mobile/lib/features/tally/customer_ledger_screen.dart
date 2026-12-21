import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/ledger_mirror.dart';
import '../../core/sync/offline_entitlement.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/perf.dart';
import '../../data/repositories.dart';
import '../../providers.dart';
import '../../shared/loading_skeleton.dart';
import '../items/catalogue_sync.dart';
import 'accounting_pdf.dart';
import 'customer_ledger_orders.dart';
import 'tally_ui.dart';
import 'tally_financial_panel.dart';

const _voucherFilters = {
  'all': 'All',
  'sales': 'Sales',
  'payment_activity': 'Receipts & payments',
  'receipts': 'Receipts',
  'payments': 'Payments',
  'credit_notes': 'Credit Notes',
  'debit_notes': 'Debit Notes',
  'journals': 'Journals',
  'contra': 'Contra',
  'purchases': 'Purchases',
  'other': 'Other',
};

const _orange = Color(0xFFFF6500);
const _inkOrange = Color(0xFFB34400);
const _pageBackground = Color(0xFFFBFBFC);
const _line = Color(0xFFE7E8EB);

IconData voucherIcon(Object? category) => switch (category) {
      'sales' || 'purchases' => Icons.receipt_long_outlined,
      'receipts' => Icons.south_west,
      'payments' => Icons.north_east,
      'credit_notes' => Icons.keyboard_return,
      'debit_notes' => Icons.note_add_outlined,
      'journals' => Icons.menu_book_outlined,
      _ => Icons.description_outlined,
    };

DateTimeRange? ledgerPreset(String label, DateTime localDate) {
  final today = DateUtils.dateOnly(localDate);
  final start = switch (label) {
    'Today' => today,
    'Last 7 days' => DateTime(today.year, today.month, today.day - 6),
    'Last 30 days' => DateTime(today.year, today.month, today.day - 29),
    'This Month' => DateTime(today.year, today.month),
    'This Financial Year' =>
      DateTime(today.month < 4 ? today.year - 1 : today.year, 4),
    _ => null,
  };
  return start == null ? null : DateTimeRange(start: start, end: today);
}

class CustomerLedgerScreen extends StatefulWidget {
  const CustomerLedgerScreen(
      {super.key,
      required this.ledgerId,
      this.customerId,
      this.embedded = false});
  final int ledgerId;
  final int? customerId;
  final bool embedded;

  @override
  State<CustomerLedgerScreen> createState() => _CustomerLedgerScreenState();
}

class _CustomerLedgerScreenState extends State<CustomerLedgerScreen> {
  final _firstContent = FirstContentTiming();
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _orderTab = GlobalKey<CustomerLedgerOrdersState>();
  Timer? _debounce;
  Timer? _updates;
  Timer? _savedLease;
  late final AppLifecycleListener _lifecycle;
  AccountingData _data = {};
  DateTimeRange? _range;
  String _category = 'all';
  int _page = 1;
  int _generation = 0;
  bool _loading = true;
  bool _offline = false;
  String? _error;
  String? _session;
  bool _showOrders = false;
  bool _ordersOpened = false;
  bool _showFilters = false;
  bool _showTransactions = true;

  @override
  void initState() {
    super.initState();
    // Release the search input on the preceding route on ledger entry only.
    FocusManager.instance.primaryFocus?.unfocus();
    _lifecycle = AppLifecycleListener(onResume: () {
      if (_data['_retained_until'] case final int expiry
          when expiry <= DateTime.now().millisecondsSinceEpoch) {
        _expireDisplayedLedger(_data);
      }
      if (_offline || _data.isEmpty) unawaited(_load(page: _page));
    });
    _session = LedgerMirror.sessionScope();
    ApiClient.commercialReadRevision.addListener(_workspaceChanged);
    SyncSignals.instance.financial.addListener(_scheduleReload);
    SyncSignals.instance.customers.addListener(_scheduleReload);
    SyncSignals.instance.customerAccessRemoved
        .addListener(_customerAccessRemoved);
    repos.tally.ledgerStatementPublished.addListener(_statementPublished);
    if (widget.customerId case final int customer) {
      repos.tally.prioritizeLedger(customer);
    }
    _load();
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_workspaceChanged);
    SyncSignals.instance.financial.removeListener(_scheduleReload);
    SyncSignals.instance.customers.removeListener(_scheduleReload);
    SyncSignals.instance.customerAccessRemoved
        .removeListener(_customerAccessRemoved);
    repos.tally.ledgerStatementPublished.removeListener(_statementPublished);
    _debounce?.cancel();
    _updates?.cancel();
    _savedLease?.cancel();
    _lifecycle.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _reload() => unawaited(_load(forceOnline: true));

  void _statementPublished() {
    if (widget.customerId != null &&
        repos.tally.ledgerStatementPublished.value?.customer ==
            widget.customerId) {
      unawaited(_load(page: _page, retainedOnly: _range == null));
    }
  }

  void _customerAccessRemoved() {
    if (SyncSignals.instance.customerAccessRemoved.value?.entityId !=
        widget.customerId || widget.customerId == null) return;
    _generation++;
    _updates?.cancel();
    _debounce?.cancel();
    _savedLease?.cancel();
    setState(() {
      _data = {};
      _offline = false;
      _loading = false;
      _ordersOpened = _showOrders = false;
      _error = 'Access to this customer ledger has changed.';
    });
  }

  void _scheduleReload() {
    _updates?.cancel();
    _updates = Timer(const Duration(milliseconds: 250), () {
      final history =
          LedgerMirror.enabled && widget.customerId != null && _range == null;
      unawaited(_load(
          page: _page,
          refresh: false,
          forceOnline: !history,
          retainedOnly: history && _data['_retained_until'] is int));
    });
  }

  void _expireDisplayedLedger(AccountingData data) {
    if (!mounted || !identical(_data, data)) return;
    setState(() {
      _data = {};
      _error = OfflineEntitlement.expiredMessage;
    });
  }

  void _workspaceChanged() {
    final session = LedgerMirror.sessionScope();
    if (session == _session) return;
    _savedLease?.cancel();
    _session = session;
    setState(() {
      _data = {};
      _ordersOpened = _showOrders = false;
    });
    if (widget.customerId case final int customer) {
      repos.tally.prioritizeLedger(customer);
    }
    unawaited(_load());
  }

  Future<void> _load({
    int page = 1,
    bool refresh = true,
    bool retainedOnly = false,
    bool forceOnline = false,
  }) async {
    final generation = ++_generation;
    final session = LedgerMirror.sessionScope();
    _session = session;
    final from = _range == null ? null : toApiDate(_range!.start);
    final to = _range == null ? null : toApiDate(_range!.end);
    final (category, search) = (_category, _search.text.trim());
    final scope = session == null || !LedgerMirror.enabled
        ? null
        : '${LedgerMirror.ledgerScope(session, widget.ledgerId, widget.customerId)}$from:$to';
    final mirror = LedgerMirror.instance;
    AccountingData? saved;
    var accessMissing = false;

    bool getActive() =>
        mounted &&
        generation == _generation &&
        session == LedgerMirror.sessionScope();
    void show(AccountingData data, {bool offline = false}) {
      if (!getActive()) return;
      _savedLease?.cancel();
      if (data['_retained_until'] case final int expiry) {
        final remaining = expiry - DateTime.now().millisecondsSinceEpoch;
        if (remaining <= 0) {
          setState(() {
            _data = {};
            _error = OfflineEntitlement.expiredMessage;
          });
          return;
        }
        _savedLease = Timer(
          Duration(milliseconds: remaining),
          () => _expireDisplayedLedger(data),
        );
      }
      setState(() {
        _data = data;
        _error = null;
        _page = page;
        _offline = offline;
      });
    }

    Future<AccountingData> fetchOnline() async {
      final result = await repos.tally.ledgerStatement(
          widget.ledgerId,
          customerId: widget.customerId,
          version: page == 1 || refresh ? null : _data['version'] as String?,
          page: page,
          category: category,
          search: search,
          from: from,
          to: to,
        );
      final customer = widget.customerId;
      final target = customer == null
          ? null : await CatalogueSync.finance.retainedLedger(customer);
      return target?.ledger == widget.ledgerId
          ? {...result, '_retained_until': target!.expiresAt}
          : result;
    }

    if (!retainedOnly) {
      setState(() {
        _error = null;
        _loading = true;
      });
    }
    try {
      if (scope != null && session != null) {
        try {
          if ((from, widget.customerId) case (null, final int customer)) {
            saved = await mirror.readHistory(widget.ledgerId, customer, page,
                category, search.toLowerCase());
          }
          if (saved == null) {
            final customer = widget.customerId;
            final target = customer == null
                ? null
                : await CatalogueSync.finance.retainedLedger(customer);
            accessMissing =
                customer != null && target?.ledger != widget.ledgerId;
            if (customer == null || target?.ledger == widget.ledgerId) {
              saved = await mirror.read(scope, page, category, search.toLowerCase());
              if (saved != null && target != null) {
                saved['_retained_until'] = min(
                    saved['_retained_until'] as int, target.expiresAt);
              }
            }
          }
        } catch (_) {
          // A local storage error can still fall back to the online ledger.
        }
        if (!getActive()) return;
        if (saved != null) {
          show(saved, offline: true);
        } else if (retainedOnly && accessMissing) {
          _savedLease?.cancel();
          setState(() {
            _data = {};
            _error = 'Reconnect to verify access to this customer ledger.';
          });
        }
        if (retainedOnly ||
            (from == null &&
                widget.customerId != null &&
                !forceOnline &&
                saved != null)) return;
        if (from == null && widget.customerId != null) {
          show(await fetchOnline());
          return;
        }
        if (!refresh) {
          if (forceOnline || saved == null) show(await fetchOnline());
          return;
        }
        setState(() => _loading = false);
        final updated = await mirror.refresh(
            scope,
            session,
            (query) => repos.tally.ledgerStatement(widget.ledgerId,
                customerId: widget.customerId,
                from: from,
                to: to,
                mirror: query));
        if (updated) {
          final current =
              await mirror.read(scope, page, category, search.toLowerCase());
          if (current != null) {
            show(current);
            return;
          }
        }
        if (saved == null) return;
      }
      if (retainedOnly) return;
      show(await fetchOnline());
    } catch (error) {
      if (!getActive()) return;
      final failure = ApiClient.mapError(error);
      if (saved != null && failure.isNetwork) {
        show(saved, offline: true);
      } else {
        if (session != null && {401, 403, 404}.contains(failure.statusCode)) {
          setState(() => _data = {});
          if (LedgerMirror.enabled) {
            await mirror.forgetLedger(session, widget.ledgerId, widget.customerId);
          }
        }
        if (getActive()) setState(() => _error = failure.message);
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _choosePeriod() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (context) => SingleChildScrollView(
          child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final label in [
            'Verified period',
            'Today',
            'Last 7 days',
            'Last 30 days',
            'This Month',
            'This Financial Year',
            'Custom date range'
          ])
            ListTile(
                title: Text(label), onTap: () => Navigator.pop(context, label)),
        ],
      )),
    );
    if (!mounted || choice == null) return;
    final now = DateTime.now();
    final range = choice == 'Custom date range'
        ? await showDateRangePicker(
            context: context,
            firstDate: DateTime(1900),
            lastDate: DateTime(now.year + 1, 12, 31),
            initialDateRange: _range)
        : ledgerPreset(choice, now);
    if (!mounted || (range == null && choice == 'Custom date range')) return;
    _range = range;
    await _load();
  }

  Future<AccountingData> _statementPdfData() {
    final period = accountingMap(_data['period']);
    return repos.tally.ledgerStatement(widget.ledgerId,
        customerId: widget.customerId,
        version: _data['version'] as String?,
        from: period['from'] as String?,
        to: period['to'] as String?,
        export: true);
  }

  void _openVoucher(AccountingData row) {
    final args = {
      'ledger': '${widget.ledgerId}',
      'version': '${row['version']}',
      'kind': '${row['kind']}',
      if (widget.customerId != null) 'customer': '${widget.customerId}',
    };
    context.push(
        Uri(path: '/admin/tally/voucher/${row['id']}', queryParameters: args)
            .toString());
  }

  @override
  Widget build(BuildContext context) {
    if (!_showOrders && _data.isNotEmpty && _error == null) {
      _firstContent.submit('customer-ledger', context,
          navigationTag: 'tap:customer-detail');
    }
    final linked = widget.customerId != null && !widget.embedded;
    final complete = _data['complete'] == true;
    Widget pdfActions(bool connected) => AccountingPdfActions(
          load: _statementPdfData,
          customerId: widget.customerId,
          statement: true,
          enabled: complete && connected && !_loading && _error == null,
        );
    final summary = _summary();
    final refresh = IconButton(
      tooltip: _showOrders ? 'Refresh orders' : 'Refresh ledger',
      onPressed: _showOrders
          ? () => _orderTab.currentState?.refresh()
          : _loading
              ? null
              : _reload,
      icon: const Icon(Icons.refresh),
    );
    final footer = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (linked && _data.isNotEmpty) ...[
          _closingBalance(accountingMap(_data['summary'])),
          const SizedBox(height: 8),
        ],
        FilledButtonTheme(
          data: FilledButtonThemeData(style: _orangeButton()),
          child: _offline
              ? Consumer(
                  builder: (_, ref, __) => pdfActions(
                        ref.watch(connectivityProvider).valueOrNull == true,
                      ))
              : pdfActions(true),
        ),
      ],
    );
    if (widget.embedded) {
      return Column(children: [
        Align(alignment: Alignment.centerRight, child: refresh),
        Expanded(child: summary),
        footer,
      ]);
    }
    return TallyPage(
      title: linked ? 'Customer Ledger' : 'Ledger',
      backgroundColor: _pageBackground,
      actions: [
        refresh,
        if (linked)
          PopupMenuButton<String>(
            tooltip: 'Customer ledger options',
            onSelected: (action) {
              switch (action) {
                case 'profile':
                  context.push(
                      '/admin/users/customers/${widget.customerId}?profile=1');
                case 'finances':
                  _showFinancialDetails();
                case 'filter':
                  setState(() {
                    _showOrders = false;
                    _showFilters = !_showFilters;
                  });
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'profile', child: Text('Customer details')),
              if (_data.isNotEmpty) ...const [
                PopupMenuItem(
                  value: 'finances', child: Text('Customer finances')),
                PopupMenuItem(value: 'filter', child: Text('Filter vouchers')),
              ],
            ],
          ),
      ],
      footer: _showOrders ? null : footer,
      body: Column(
        children: [
          if (_data.isNotEmpty)
            _LedgerHeader(
                data: _data, active: linked && !_offline && _error == null),
          if (linked && (_data.isNotEmpty || _ordersOpened))
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 2),
              child: Row(
                children: [
                  _tab('Summary', Icons.bar_chart_rounded, false),
                  const SizedBox(width: 6),
                  _tab('Orders', Icons.inventory_2_outlined, true),
                ],
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _showOrders ? 1 : 0,
              children: [
                TickerMode(enabled: !_showOrders, child: summary),
                if (_ordersOpened)
                  TickerMode(
                    enabled: _showOrders,
                    child: FilledButtonTheme(
                      data: FilledButtonThemeData(style: _orangeButton()),
                      child: CustomerLedgerOrders(
                        key: _orderTab,
                        customerId: widget.customerId!,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tab(String label, IconData icon, bool orders) {
    final selected = _showOrders == orders;
    void select() {
      if (selected) return;
      setState(() {
        _showOrders = orders;
        _ordersOpened = _ordersOpened || orders;
      });
    }

    return Expanded(
      child: Semantics(
        selected: selected,
        child: selected
            ? FilledButton.icon(
                style: _orangeButton(radius: 12),
                onPressed: select,
                icon: Icon(icon, size: 19),
                label: Text(label),
              )
            : OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _inkOrange,
                  side: const BorderSide(color: Color(0xFFE6D5CC)),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: select,
                icon: Icon(icon, size: 19),
                label: Text(label),
              ),
      ),
    );
  }

  Widget _summary() {
    final period = accountingMap(_data['period']);
    final source = accountingMap(_data['source']);
    final summary = accountingMap(_data['summary']);
    final rows = accountingRows(_data['results']);
    final complete = _data['complete'] == true;
    final showFilters = _showFilters || widget.customerId == null;
    final savedAt = _data['_retained_at'];
    return RefreshIndicator(
      onRefresh: () => _load(forceOnline: true),
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.embedded && _data.isNotEmpty)
                    _LedgerHeader(data: _data, active: false),
                  if (_offline && savedAt is int)
                    Text('Last synced ${formatDateTime(DateTime.fromMillisecondsSinceEpoch(savedAt).toIso8601String())}'),
                  OutlinedButton(
                    onPressed: _loading ? null : _choosePeriod,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _inkOrange,
                      side: const BorderSide(color: Color(0xFFE6D5CC)),
                      minimumSize: const Size.fromHeight(40),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: Row(children: [
                      const Icon(Icons.calendar_today_outlined, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          period.isEmpty
                              ? 'Choose statement period'
                              : "${formatDate(period['from'] as String?)} – ${formatDate(period['to'] as String?)}",
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const Icon(Icons.expand_more),
                    ]),
                  ),
                  if (!complete && _data.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _offline
                            ? 'The saved statement has incomplete coverage.'
                            : source.isEmpty
                            ? 'Statement coverage is unavailable.'
                            : 'Choose a verified period to share this ledger.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  if (showFilters) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _search,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search vouchers',
                        isDense: true,
                      ),
                      onChanged: (_) {
                        _debounce?.cancel();
                        _debounce = Timer(
                            Duration(milliseconds: _offline ? 50 : 300),
                            () => _load(refresh: false));
                      },
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final filter in _voucherFilters.entries)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(filter.value),
                              selected: _category == filter.key,
                              onSelected: (_) {
                                setState(() => _category = filter.key);
                                _load(refresh: false);
                              },
                            ),
                          ),
                      ]),
                    ),
                  ],
                  if (_loading && _data.isEmpty && _error == null)
                    const LoadingSkeleton(layout: LoadingSkeletonLayout.ledger, inline: true),
                  if (_error != null) ...[
                    TallyErrorBox(_error!),
                    TextButton(
                        onPressed: _reload, child: const Text('Try again')),
                  ],
                  if (_data.isNotEmpty)
                    _balanceBar(
                      summary['opening_basis'] == 'TALLY_BOOKS'
                          ? 'Tally books opening'
                          : 'Opening Balance',
                      summary['opening'],
                      summary['currency'],
                      icon: _showTransactions
                          ? Icons.expand_less
                          : Icons.expand_more,
                      onTap: () => setState(
                          () => _showTransactions = !_showTransactions),
                    ),
                ],
              ),
            ),
          ),
          if (_showTransactions && !_loading && rows.isEmpty && _error == null)
            SliverToBoxAdapter(
              child: TallyEmpty(
                  complete ? 'No vouchers in this selection.'
                      : 'Voucher coverage is incomplete for this period.',
                  icon: Icons.receipt_long_outlined),
            ),
          if (_showTransactions)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              sliver: SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) => _LedgerVoucherRow(
                  row: rows[index],
                  onTap: () => _openVoucher(rows[index]),
                ),
              ),
            ),
          if (_data.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_showTransactions &&
                        (_data['previous'] != null || _data['next'] != null))
                      OverflowBar(children: [
                        if (_data['previous'] != null)
                          TextButton(
                            onPressed: _loading
                                ? null
                                : () => _load(page: _page - 1, refresh: false),
                            child: const Text('Previous'),
                          ),
                        if (_data['next'] != null)
                          TextButton(
                            onPressed: _loading
                                ? null
                                : () => _load(page: _page + 1, refresh: false),
                            child: const Text('Next'),
                          ),
                      ]),
                    if (widget.customerId == null) ...[
                      _closingBalance(summary),
                      const SizedBox(height: 6),
                      _balanceBar(
                          'Total debits', summary['debit'], summary['currency'],
                          balance: false),
                      const SizedBox(height: 6),
                      _balanceBar('Total credits', summary['credit'],
                          summary['currency'],
                          balance: false),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _closingBalance(AccountingData summary) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _balanceBar(
              'Closing Balance', summary['closing'], summary['currency']),
          if (accountingMap(summary['outstanding']) case final outstanding
              when hasAmount(outstanding['amount']))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _balanceBar(
                  'Outstanding', outstanding['amount'], outstanding['currency'],
                  balance: false),
            ),
          if (accountingMap(summary['outstanding']) case final outstanding
              when hasAmount(outstanding['credit']) && outstanding['credit'] != '0.00')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _balanceBar('Outstanding credit', outstanding['credit'],
                  outstanding['currency'], balance: false),
            ),
          if (!hasAmount(summary['closing']) &&
              hasAmount(summary['latest_closing']))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                "Last verified closing ${_ledgerMoney(summary['latest_closing'], summary['latest_currency'], balance: true)} · ${formatDate(summary['latest_as_of'] as String?)}",
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.end,
              ),
            ),
        ],
      );

  Future<void> _showFinancialDetails() => showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) {
          final summary = accountingMap(_data['summary']);
          return FractionallySizedBox(
            heightFactor: 0.85,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (hasAmount(_data['ledger_name']))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text("Tally ledger: ${_data['ledger_name']}"),
                  ),
                if (!hasAmount(summary['opening']) &&
                    hasAmount(summary['books_opening_as_of'])) ...[
                  _balanceBar(
                    "Tally books opening · ${formatDate(summary['books_opening_as_of'] as String?)}",
                    summary['books_opening'],
                    summary['currency'],
                  ),
                  const SizedBox(height: 6),
                ],
                _balanceBar(
                    summary['totals_basis'] == 'SYNCED_VOUCHERS'
                        ? 'Synced debits'
                        : 'Total debits',
                    summary['debit'],
                    summary['currency'],
                    balance: false),
                const SizedBox(height: 6),
                _balanceBar(
                    'Total credits', summary['credit'], summary['currency'],
                    balance: false),
                const SizedBox(height: 10),
                TallyFinancialPanel(customerId: widget.customerId),
              ],
            ),
          );
        },
      );
}

ButtonStyle _orangeButton({double radius = 24}) => FilledButton.styleFrom(
      backgroundColor: _orange,
      foregroundColor: const Color(0xFF3D1900),
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
    );

String _ledgerMoney(Object? amount, Object? currency, {bool balance = false}) {
  final formatted = accountingMoney(amount, currency, balance: balance);
  return RegExp(r'^-?0+(?:\.0+)?$').hasMatch(accountingText(amount))
      ? formatted
      : formatted.replaceFirst(RegExp(r'\.00(?= |$)'), '');
}

Widget _balanceBar(String label, Object? amount, Object? currency,
    {IconData? icon, VoidCallback? onTap, bool balance = true}) {
  return Material(
    color: const Color(0xFFF3F5F9),
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: _line),
      borderRadius: BorderRadius.circular(12),
    ),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 19),
              const SizedBox(width: 8),
            ],
            Expanded(
                child: Text(label,
                    style: const TextStyle(fontWeight: FontWeight.w700))),
            Expanded(
              child: Text(_ledgerMoney(amount, currency, balance: balance),
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    ),
  );
}

class _LedgerHeader extends StatelessWidget {
  const _LedgerHeader({required this.data, required this.active});
  final AccountingData data;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final customer = accountingMap(data['customer']);
    final summary = accountingMap(data['summary']);
    final source = accountingMap(data['source']);
    final stamp =
        (source['published_at'] ?? summary['latest_published_at']) as String?;
    final name = accountingText(customer['name'] ?? data['ledger_name']);
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 5, 14, 9),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: _line)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const TallyHubIcon(Icons.storefront_outlined, size: 52),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(name.isEmpty ? 'Ledger' : name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800, height: 1.08)),
                        ),
                        if (active) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              color: const Color(0xFFD9F7DD),
                            ),
                            child: Text('Active',
                                style: theme.textTheme.labelSmall?.copyWith(
                                    color: const Color(0xFF146025),
                                    fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ],
                    ),
                    if (hasAmount(customer['agent'])) ...[
                      const SizedBox(height: 3),
                      Row(children: [
                        const Icon(Icons.person_outline, size: 15),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text("Agent: ${customer['agent']}",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: secondary),
                        ),
                      ]),
                    ],
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (stamp != null)
                          'Financial sync: ${formatDateTime(stamp)}'
                        else
                          'Financial sync unavailable',
                        if (data['sync_running'] == true) 'Sync in progress',
                        if (source['freshness'] == 'STALE') 'Verification due',
                      ].join(' · '),
                      style: secondary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LedgerVoucherRow extends StatelessWidget {
  const _LedgerVoucherRow({required this.row, required this.onTap});

  final AccountingData row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = theme.textTheme.titleSmall?.copyWith(
        color: theme.colorScheme.onSurface, fontWeight: FontWeight.w800);
    final secondary = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final number = accountingText(row['voucher_number']);
    final type = accountingText(row['voucher_type']);
    final currency = row['currency'];
    final debit = accountingText(row['debit']);
    final credit = accountingText(row['credit']);
    bool nonzero(String value) =>
        value.isNotEmpty && !RegExp(r'^0+(?:\.0+)?$').hasMatch(value);
    final detail = [
      formatDate(row['voucher_date'] as String?),
      if (type.isNotEmpty) type,
      if (voucherStatus(row) != 'Regular') voucherStatus(row),
    ].join(' · ');
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: _line))),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                flex: 3,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          number.isNotEmpty
                              ? number
                              : (type.isNotEmpty ? type : 'Voucher'),
                          style: title),
                      Text(detail, style: secondary),
                    ]),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (nonzero(debit))
                      _movement(context, _ledgerMoney(debit, currency), 'Debit',
                          const Color(0xFF167128)),
                    if (nonzero(credit))
                      _movement(context, _ledgerMoney('-$credit', currency),
                          'Credit', const Color(0xFFC4251D)),
                    if (hasAmount(row['balance']))
                      Text(
                          "(${_ledgerMoney(row['balance'], currency, balance: true)})",
                          textAlign: TextAlign.end,
                          style: secondary),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _movement(
          BuildContext context, String amount, String side, Color color) =>
      Semantics(
        label: '$side $amount',
        excludeSemantics: true,
        child: Text(amount,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: color,
                )),
      );
}
