import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/ledger_mirror.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/utils/formatters.dart';
import '../../data/repositories.dart';
import 'accounting_pdf.dart';
import 'tally_ui.dart';

const _voucherFilters = {
  'all': 'All',
  'sales': 'Sales',
  'receipts': 'Receipts',
  'payments': 'Payments',
  'credit_notes': 'Credit Notes',
  'debit_notes': 'Debit Notes',
  'journals': 'Journals',
  'purchases': 'Purchases',
  'other': 'Other',
};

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
  final _scroll = ScrollController();
  final _search = TextEditingController();
  Timer? _debounce;
  Timer? _updates;
  AccountingData _data = {};
  DateTimeRange? _range;
  String _category = 'all';
  int _page = 1;
  int _generation = 0;
  bool _loading = true;
  bool _offline = false;
  String? _error;
  String? _session;

  @override
  void initState() {
    super.initState();
    _session = LedgerMirror.sessionScope();
    ApiClient.commercialReadRevision.addListener(_workspaceChanged);
    SyncSignals.instance.financial.addListener(_scheduleReload);
    SyncSignals.instance.customers.addListener(_scheduleReload);
    _load();
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_workspaceChanged);
    SyncSignals.instance.financial.removeListener(_scheduleReload);
    SyncSignals.instance.customers.removeListener(_scheduleReload);
    _debounce?.cancel();
    _updates?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _reload() => unawaited(_load());

  void _scheduleReload() {
    _updates?.cancel();
    _updates = Timer(const Duration(milliseconds: 250), _reload);
  }

  void _workspaceChanged() {
    final session = LedgerMirror.sessionScope();
    if (session == _session) return;
    _session = session;
    setState(() => _data = {});
    _reload();
  }

  Future<void> _load({int page = 1, bool refresh = true}) async {
    final generation = ++_generation;
    final session = LedgerMirror.sessionScope();
    _session = session;
    final from = _range == null ? null : toApiDate(_range!.start);
    final to = _range == null ? null : toApiDate(_range!.end);
    final (category, search) = (_category, _search.text.trim());
    final scope = session == null
        ? null
        : '${LedgerMirror.ledgerScope(session, widget.ledgerId, widget.customerId)}$from:$to';
    final mirror = LedgerMirror.instance;
    AccountingData? saved;

    bool getActive() =>
        mounted &&
        generation == _generation &&
        session == LedgerMirror.sessionScope();
    void show(AccountingData data, {bool offline = false}) {
      if (!getActive()) return;
      setState(() {
        _data = data;
        _page = page;
        _offline = offline;
      });
    }

    Future<AccountingData> fetchOnline() => repos.tally.ledgerStatement(
          widget.ledgerId,
          customerId: widget.customerId,
          version: page == 1 ? null : _data['version'] as String?,
          page: page,
          category: category,
          search: search,
          from: from,
          to: to,
        );

    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      if (scope != null && session != null) {
        try {
          saved =
              await mirror.read(scope, page, category, search.toLowerCase());
        } catch (_) {
          // A local storage error can still fall back to the online ledger.
        }
        if (!getActive()) return;
        if (saved != null) {
          show(saved, offline: _offline);
        } else {
          show(await fetchOnline());
          if (!getActive()) return;
        }
        if (!refresh) return;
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
      show(await fetchOnline());
    } catch (error) {
      if (!getActive()) return;
      final failure = ApiClient.mapError(error);
      if (saved != null && failure.isNetwork) {
        show(saved, offline: true);
      } else {
        if (session != null && {401, 403, 404}.contains(failure.statusCode)) {
          setState(() => _data = {});
          await mirror.forgetLedger(
              session, widget.ledgerId, widget.customerId);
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
    final period = accountingMap(_data['period']);
    final rows = accountingRows(_data['results']);
    final source = accountingMap(_data['source']);
    final complete = _data['complete'] == true;
    final theme = Theme.of(context);
    final body = RefreshIndicator(
      onRefresh: () => _load(),
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
              child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_data.isNotEmpty) ...[
                    _LedgerHeader(data: _data),
                    const SizedBox(height: 12),
                  ],
                  if (_offline)
                    const Text('Offline · showing the last saved ledger'),
                  OutlinedButton.icon(
                      onPressed: _loading ? null : _choosePeriod,
                      icon: const Icon(Icons.date_range_outlined),
                      label: Text(period.isEmpty
                          ? 'Choose statement period'
                          : "${formatDate(period['from'] as String?)} – ${formatDate(period['to'] as String?)}")),
                  if (source['provider_observation'] == true)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                          'Totals cover posted vouchers synced from Tally for the selected dates. Ledger PDF sharing requires a verified statement.'),
                    )
                  else if (source.isNotEmpty && !complete)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                          'This period extends beyond the complete verified records. Choose a covered period to share.'),
                    ),
                  if (_data.isNotEmpty && source.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                          'Verified statement coverage is unavailable. Individual verified vouchers can still be opened.'),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                      controller: _search,
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Search vouchers',
                          isDense: true),
                      onChanged: (_) {
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 300),
                            () => _load(refresh: false));
                      }),
                ]),
          )),
          SliverToBoxAdapter(
              child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final filter in _voucherFilters.entries)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                      label: Text(filter.value),
                      selected: _category == filter.key,
                      onSelected: (_) {
                        setState(() => _category = filter.key);
                        _load(refresh: false);
                      }),
                ),
            ]),
          )),
          if (_loading)
            const SliverToBoxAdapter(child: LinearProgressIndicator()),
          if (_loading && _data.isEmpty)
            SliverList(
                delegate: SliverChildBuilderDelegate(
                    (context, index) => Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 6),
                        child: DecoratedBox(
                            decoration: BoxDecoration(
                                color:
                                    theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(8)),
                            child: const SizedBox(height: 46))),
                    childCount: 4)),
          if (_error != null)
            SliverToBoxAdapter(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(children: [
                      TallyErrorBox(_error!),
                      TextButton(
                          onPressed: () => _load(),
                          child: const Text('Try again'))
                    ]))),
          if (!_loading && rows.isEmpty && _error == null)
            const SliverToBoxAdapter(
                child: TallyEmpty('No vouchers in this selection.',
                    icon: Icons.receipt_long_outlined)),
          SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
            final row = rows[index];
            final newDay = index == 0 ||
                rows[index - 1]['voucher_date'] != row['voucher_date'];
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (newDay)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 3),
                      child: Text(formatDate(row['voucher_date'] as String?),
                          style: theme.textTheme.labelLarge),
                    ),
                  _LedgerVoucherRow(row: row, onTap: () => _openVoucher(row)),
                  const Divider(height: 1, indent: 58, endIndent: 16),
                ]);
          }, childCount: rows.length)),
          if (_data.isNotEmpty)
            SliverToBoxAdapter(
                child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text("${_data['count'] ?? 0} vouchers"),
                    if (_data['previous'] != null)
                      TextButton(
                          onPressed: _loading
                              ? null
                              : () => _load(page: _page - 1, refresh: false),
                          child: const Text('Previous')),
                    if (_data['next'] != null)
                      TextButton(
                          onPressed: _loading
                              ? null
                              : () => _load(page: _page + 1, refresh: false),
                          child: const Text('Next')),
                  ]),
            )),
        ],
      ),
    );
    final refresh = IconButton(
      tooltip: 'Refresh ledger',
      onPressed: _loading ? null : () => _load(),
      icon: const Icon(Icons.refresh),
    );
    final footer = AccountingPdfActions(
      load: _statementPdfData,
      statement: true,
      enabled: complete && !_offline && !_loading && _error == null,
    );
    if (widget.embedded) {
      return Column(children: [
        Align(alignment: Alignment.centerRight, child: refresh),
        Expanded(child: body),
        footer,
      ]);
    }
    return TallyPage(
      title: widget.customerId == null ? 'Ledger' : 'Customer Ledger',
      actions: [refresh],
      footer: footer,
      body: body,
    );
  }
}

class _LedgerHeader extends StatelessWidget {
  const _LedgerHeader({required this.data});
  final AccountingData data;

  @override
  Widget build(BuildContext context) {
    final customer = accountingMap(data['customer']);
    final summary = accountingMap(data['summary']);
    final syncedTotals = summary['totals_basis'] == 'SYNCED_VOUCHERS';
    final booksDate = summary['books_opening_as_of'] as String?;
    final source = accountingMap(data['source']);
    final outstanding = accountingMap(summary['outstanding']);
    final publishedAt =
        (source['published_at'] ?? summary['latest_published_at']) as String?;
    final ledger = accountingText(data['ledger_name']);
    final name = accountingText(customer['name']);
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(name,
          style: theme.textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700)),
      if (ledger.isNotEmpty && ledger != name) Text('Tally ledger  $ledger'),
      if (hasAmount(customer['agent'])) Text("Agent  ${customer['agent']}"),
      Text(
          [
            if (publishedAt != null)
              'Financial sync  ${formatDateTime(publishedAt)}'
            else
              'Financial sync unavailable',
            if (data['sync_running'] == true) 'Sync in progress',
            if (source['freshness'] == 'STALE') 'Verification due',
          ].join(' · '),
          style: theme.textTheme.bodySmall),
      const Divider(height: 18),
      Text('Closing balance', style: theme.textTheme.labelLarge),
      Text(
          accountingMoney(summary['closing'], summary['currency'],
              balance: true),
          style: theme.textTheme.headlineSmall
              ?.copyWith(fontWeight: FontWeight.w800)),
      if (!hasAmount(summary['closing']) &&
          hasAmount(summary['latest_closing']))
        Text(
            "Last verified closing  ${accountingMoney(summary['latest_closing'], summary['latest_currency'], balance: true)}"
            "  ·  ${formatDate(summary['latest_as_of'] as String?)}",
            style: theme.textTheme.bodySmall),
      const SizedBox(height: 6),
      Wrap(spacing: 18, runSpacing: 5, children: [
        _metric(
            summary['opening_basis'] == 'TALLY_BOOKS'
                ? 'Tally books opening'
                : 'Opening balance',
            accountingMoney(summary['opening'], summary['currency'],
                balance: true),
            theme),
        _metric(syncedTotals ? 'Synced debits' : 'Total debits',
            accountingMoney(summary['debit'], summary['currency']), theme),
        _metric(syncedTotals ? 'Synced credits' : 'Total credits',
            accountingMoney(summary['credit'], summary['currency']), theme),
        if (!hasAmount(summary['opening']) && booksDate != null)
          _metric(
              'Tally books opening · ${formatDate(booksDate)}',
              accountingMoney(summary['books_opening'], null, balance: true),
              theme),
        if (outstanding.isNotEmpty) ...[
          _metric(
              'Outstanding',
              accountingMoney(outstanding['amount'], outstanding['currency']),
              theme),
          _metric(
              'Overdue',
              accountingMoney(outstanding['overdue'], outstanding['currency']),
              theme),
        ],
      ]),
      if (outstanding.isNotEmpty)
        Text("Outstanding as of ${formatDate(outstanding['as_of'] as String?)}",
            style: theme.textTheme.bodySmall),
    ]);
  }

  Widget _metric(String label, String amount, ThemeData theme) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.bodySmall),
        Text(amount, style: theme.textTheme.titleSmall),
      ]);
}

class _LedgerVoucherRow extends StatelessWidget {
  const _LedgerVoucherRow({required this.row, required this.onTap});
  final AccountingData row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = [row['voucher_type'], row['voucher_number']]
        .map(accountingText)
        .where((part) => part.isNotEmpty)
        .join(' · ');
    final theme = Theme.of(context);
    final details = [
      formatDate(row['voucher_date'] as String?),
      if (row['state'] != 'REGULAR' ||
          row['accounting_effect'] == 'NON_ACCOUNTING' ||
          row['accounting_effect'] == 'UNKNOWN')
        voucherStatus(row),
      if (hasAmount(row['balance']))
        'Balance ${accountingMoney(row['balance'], row['currency'], balance: true)}',
    ];
    return Material(
        color: theme.colorScheme.surface,
        child: ListTile(
          onTap: onTap,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          visualDensity: const VisualDensity(vertical: -1),
          leading: Icon(voucherIcon(row['category']),
              color: theme.colorScheme.onSurfaceVariant),
          title: Text(title.isEmpty ? 'Voucher' : title,
              style: theme.textTheme.titleSmall),
          subtitle: Text(details.join(' · '), style: theme.textTheme.bodySmall),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
                child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (hasAmount(row['debit']) && row['debit'] != '0.00')
                  Text("${accountingMoney(row['debit'], row['currency'])} Dr",
                      style: theme.textTheme.labelMedium
                          ?.copyWith(color: const Color(0xFF7B4337))),
                if (hasAmount(row['credit']) && row['credit'] != '0.00')
                  Text("${accountingMoney(row['credit'], row['currency'])} Cr",
                      style: theme.textTheme.labelMedium
                          ?.copyWith(color: const Color(0xFF2E6455))),
              ],
            )),
            const Icon(Icons.chevron_right, size: 20),
          ]),
        ));
  }
}
