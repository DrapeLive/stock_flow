import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/offline_entitlement.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import '../items/catalogue_sync.dart';
import 'accounting_pdf.dart';
import 'tally_ui.dart';

class VoucherDocumentScreen extends StatefulWidget {
  const VoucherDocumentScreen(
      {super.key,
      required this.ledgerId,
      required this.voucherId,
      required this.version,
      required this.kind,
      this.customerId})
      : archivedLoader = null;

  const VoucherDocumentScreen.archived(
      {super.key, required this.archivedLoader})
      : ledgerId = null,
        voucherId = null,
        version = null,
        kind = null,
        customerId = null;

  final int? ledgerId;
  final int? voucherId;
  final int? version;
  final String? kind;
  final int? customerId;
  final Future<AccountingData> Function()? archivedLoader;

  @override
  State<VoucherDocumentScreen> createState() => _VoucherDocumentScreenState();
}

class _VoucherDocumentScreenState extends State<VoucherDocumentScreen> {
  late Future<AccountingData> _document;
  Timer? _expiry;
  int _loadId = 0;
  int? _loadedId;
  int _displayGeneration = 0;
  bool _keepVisible = false;
  bool _expired = false;
  bool _followLatest = false;
  Timer? _publicationRefresh;
  late final AppLifecycleListener _lifecycle;
  bool _retained = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () {
      if (_retained) _refresh();
    });
    _document = _loadVisible(preferRetained: true);
    ApiClient.commercialReadRevision.addListener(_scopeChanged);
    if (widget.customerId != null) {
      SyncSignals.instance.customers.addListener(_refresh);
      SyncSignals.instance.financial.addListener(_financialChanged);
      SyncSignals.instance.customerAccessRemoved.addListener(_customerAccessRemoved);
    }
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_scopeChanged);
    if (widget.customerId != null) {
      SyncSignals.instance.customers.removeListener(_refresh);
      SyncSignals.instance.financial.removeListener(_financialChanged);
      SyncSignals.instance.customerAccessRemoved.removeListener(_customerAccessRemoved);
    }
    _publicationRefresh?.cancel();
    _expiry?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh({bool keepVisible = false}) => setState(() {
        _publicationRefresh?.cancel();
        _keepVisible =
            keepVisible && !_expired && (_keepVisible || _loadedId == _loadId);
        if (!_keepVisible) _displayGeneration++;
        _document = _loadVisible(keepVisible: _keepVisible);
      });

  void _financialChanged() {
    _followLatest = true;
    _publicationRefresh?.cancel();
    _publicationRefresh = Timer(
        const Duration(milliseconds: 250), () => _refresh(keepVisible: true));
  }

  void _customerAccessRemoved() {
    if (SyncSignals.instance.customerAccessRemoved.value?.entityId ==
        widget.customerId) _refresh();
  }

  void _scopeChanged() {
    _publicationRefresh?.cancel();
    if (widget.archivedLoader == null) {
      _refresh();
    } else {
      _loadId++;
      _expiry?.cancel();
      setState(() => _expired = true);
    }
  }

  Future<AccountingData> _loadVisible({
    bool keepVisible = false,
    bool preferRetained = false,
  }) async {
    final loadId = ++_loadId;
    if (!keepVisible) {
      _expiry?.cancel();
      _expired = false;
    }
    final saved = preferRetained && widget.archivedLoader == null
        ? await repos.tally.retainedLedgerVoucherDocument(
            widget.ledgerId!, widget.voucherId!,
            version: widget.version!, kind: widget.kind!,
            customerId: widget.customerId).catchError((Object _) => null)
        : null;
    final data = saved ?? await _load();
    final target = widget.customerId == null || data['_retained_until'] is int
        ? null
        : await CatalogueSync.finance.retainedLedger(widget.customerId!);
    final expiry = data['_retained_until'] ??
        (target?.ledger == widget.ledgerId ? target?.expiresAt : null);
    if (mounted && loadId == _loadId) {
      _loadedId = loadId;
      _expiry?.cancel();
      _expired = false;
      _retained = expiry is int;
      if (expiry is int) {
        final remaining = expiry - DateTime.now().millisecondsSinceEpoch;
        _expired = remaining <= 0;
        if (!_expired) {
          _expiry = Timer(Duration(milliseconds: remaining), () {
            if (mounted) setState(() => _expired = true);
          });
        }
      }
      if (saved != null && !_expired) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && loadId == _loadId) _refresh(keepVisible: true);
        });
      }
    }
    return expiry is int ? {...data, '_retained_until': expiry} : data;
  }

  Future<AccountingData> _load({bool allowOffline = true}) =>
      widget.archivedLoader?.call() ??
      repos.tally.ledgerVoucherDocument(widget.ledgerId!, widget.voucherId!,
          version: widget.version!,
          kind: widget.kind!,
          customerId: widget.customerId,
          allowOffline: allowOffline,
          followLatest: _followLatest);

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountingData>(
        key: ValueKey(_displayGeneration),
        future: _document,
        builder: (context, snapshot) {
          final data = snapshot.data;
          final expiry = data?['_retained_until'];
          final expired = _expired ||
              (expiry is int && expiry <= DateTime.now().millisecondsSinceEpoch);
          final waiting = snapshot.connectionState != ConnectionState.done;
          final ready = data != null &&
              !expired &&
              (!waiting || _keepVisible) &&
              !snapshot.hasError;
          return TallyPage(
            title: ready ? voucherTitle(data) : 'Voucher Details',
            backgroundColor: _voucherBackground,
            footer: ready && !waiting && data['available_offline'] != true
                ? Theme(
                    data: Theme.of(context).copyWith(
                      outlinedButtonTheme: OutlinedButtonThemeData(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _voucherOrange,
                          side: const BorderSide(color: AppColors.primary),
                          minimumSize: const Size(0, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: const StadiumBorder(),
                        ),
                      ),
                      filledButtonTheme: FilledButtonThemeData(
                        style: FilledButton.styleFrom(
                          backgroundColor: _voucherOrange,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: const StadiumBorder(),
                        ),
                      ),
                    ),
                    child: AccountingPdfActions(
                        customerId: widget.customerId,
                        load: () => _load(allowOffline: false)),
                  )
                : null,
            actions: [
              IconButton(
                  tooltip: 'Refresh voucher',
                  icon: const Icon(Icons.refresh),
                  onPressed: snapshot.connectionState == ConnectionState.waiting
                      ? null
                      : _refresh)
            ],
            body: expired
                ? const Center(
                    child: TallyErrorBox(OfflineEntitlement.expiredMessage),
                  )
                : snapshot.hasError
                    ? Center(
                        child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TallyErrorBox(
                                    ApiClient.mapError(snapshot.error!).message),
                                TextButton(
                                    onPressed: () => Navigator.maybePop(context),
                                    child: const Text('Back to ledger')),
                              ],
                            )))
                    : ready
                        ? VoucherDocument(data: data)
                        : const LoadingSkeleton(layout: LoadingSkeletonLayout.invoiceDetail),
          );
        },
      );
}

const _voucherBackground = Color(0xFFFAF7F5);
const _voucherTint = Color(0xFFFFF4E9);
const _voucherOrange = Color(0xFFC44B00);

class VoucherDocument extends StatelessWidget {
  const VoucherDocument({super.key, required this.data});
  final AccountingData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final business = accountingMap(data['business']);
    final customer = accountingMap(data['customer']);
    final totals = voucherTotals(data);
    final headline =
        data['category'] == 'receipts' ? 'Receipt amount' : 'Grand total';
    final amount = totals.remove(headline);
    final tables = voucherTables(data);
    final notice = voucherDetailNotice(data);
    final status = voucherStatus(data);
    final notes = [
      for (final (label, key) in [
        ('Narration', 'narration'),
        ('Payment reference', 'payment_reference'),
        ('Cash or bank ledger', 'bank_ledger'),
        ('Due date', 'due_date'),
        ('Payment terms', 'payment_terms'),
        ('Amount in words', 'amount_in_words'),
        ('StockFlow order', 'order_reference')
      ])
        if (hasAmount(data[key])) (label, accountingText(data[key]))
    ];
    final party = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          switch (data['category']) {
            'receipts' => 'Received from',
            'payments' => 'Paid to',
            'sales' => 'Bill to',
            _ => 'Party ledger',
          },
          style: const TextStyle(color: AppColors.grayFg),
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            const TallyHubIcon(Icons.person_outline, size: 28),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                tallyText(customer['name'],
                    tallyText(data['ledger_name'], 'Unavailable')),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        if (hasAmount(customer['address']))
          Text(accountingText(customer['address'])),
        if (hasAmount(customer['gstin'])) Text("GSTIN ${customer['gstin']}"),
        if (amount != null) ...[
          const Divider(height: 20),
          Text(headline, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(amount,
              style: theme.textTheme.headlineSmall?.copyWith(
                  color: _voucherOrange, fontWeight: FontWeight.w800)),
        ],
      ],
    );
    final details = Column(
      children: [
        for (final (label, value) in [
          ('Voucher no.', tallyText(data['voucher_number'], 'Unavailable')),
          ('Voucher date', formatDate(accountingText(data['voucher_date']))),
          if (hasAmount(data['observed_at']))
            (
              'Verified on',
              formatDateTime(accountingText(data['observed_at']))
            ),
          for (final (label, key) in [
            ('Voucher type', 'voucher_type'),
            ('Voucher class', 'voucher_class'),
            ('Voucher format', 'voucher_format'),
            ('Reference', 'reference'),
            ('StockFlow reference', 'invoice_reference'),
          ])
            if (hasAmount(data[key])) (label, accountingText(data[key])),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: Text(label,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.grayFg)),
                ),
                const SizedBox(width: 5),
                Expanded(
                  flex: 7,
                  child: Text(value,
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.heading,
                          fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
      ],
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 20),
      children: [
        if (data['available_offline'] == true)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              data['_retained_at'] is int
                  ? 'Last synced ${formatDateTime(DateTime.fromMillisecondsSinceEpoch(data['_retained_at'] as int).toIso8601String())}'
                  : 'Offline · saved voucher',
            ),
          ),
        TallyCard(
          color: _voucherTint,
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              TallyHubIcon(
                data['category'] == 'receipts'
                    ? Icons.move_to_inbox_outlined
                    : Icons.receipt_long_outlined,
                size: 38,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tallyText(business['name'], 'Business unavailable'),
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(voucherTitle(data)),
                    if (hasAmount(business['address']))
                      Text(accountingText(business['address'])),
                    if (hasAmount(business['gstin']))
                      Text("GSTIN ${business['gstin']}"),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 96),
                child: _VoucherPill(status, positive: status == 'Regular'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        TallyCard(
          padding: const EdgeInsets.all(12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(290)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [party, const Divider(height: 24), details],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 6, child: party),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 5,
                    child: Container(
                      padding: const EdgeInsets.only(left: 10),
                      decoration: const BoxDecoration(
                        border: Border(
                            left: BorderSide(color: AppColors.cardBorder)),
                      ),
                      child: details,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        for (final table in tables) ...[
          const SizedBox(height: 10),
          _tableCard(table),
        ],
        if (notice != null || tables.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: TallyCard(
                child: Text(
                    notice ?? 'Verified voucher entries are unavailable.')),
          ),
        if (totals.isNotEmpty || notes.isNotEmpty) ...[
          const SizedBox(height: 10),
          TallyCard(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              for (final entry in totals.entries)
                TallyDetailRow(entry.key, entry.value),
              for (final (label, value) in notes) TallyDetailRow(label, value),
            ]),
          ),
        ],
        if (voucherTables(data, includeAccounting: true)
                .where((table) =>
                    !tables.any((shown) => shown.title == table.title))
                .toList()
            case final hidden when hidden.isNotEmpty)
          ExpansionTile(
            title: const Text('Accounting Details'),
            children: hidden.map(_tableCard).toList(),
          ),
      ],
    );
  }

  Widget _tableCard(AccountingTableData table) {
    final ledger = table.title == 'Ledger entries';
    final items = table.headers.length == 5;
    final particulars = table.title.endsWith('particulars');
    final count = table.rows.length;
    final countLabel = ledger
        ? (count == 1 ? 'entry' : 'entries')
        : (count == 1 ? 'allocation' : 'allocations');
    return TallyCard(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                ledger ? Icons.layers_outlined : Icons.description_outlined,
                color: _voucherOrange,
                size: 20,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TallySectionTitle(
                  table.title,
                  trailing: items || particulars
                      ? null
                      : _VoucherPill('$count $countLabel'),
                ),
              ),
            ],
          ),
          VoucherAccountingTable(
            table: table,
            ledger: ledger,
            total: ledger ? _postingTotal(data) : null,
          ),
        ],
      ),
    );
  }
}

class _VoucherPill extends StatelessWidget {
  const _VoucherPill(this.label, {this.positive = false});

  final String label;
  final bool positive;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: positive ? const Color(0xFFE4F2D8) : _voucherTint,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Text(label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: positive ? const Color(0xFF295920) : _voucherOrange,
                  fontWeight: FontWeight.w800,
                )),
      );
}

List<String>? _postingTotal(AccountingData data) {
  final currency = accountingText(data['currency']);
  var debit = BigInt.zero;
  var credit = BigInt.zero;
  final minorUnits = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$');
  BigInt? parse(Object? value) {
    final match = minorUnits.firstMatch(accountingText(value));
    return match == null
        ? null
        : BigInt.parse("${match[1]}${(match[2] ?? '').padRight(2, '0')}");
  }

  for (final posting in accountingRows(data['postings'])) {
    if (accountingText(posting['currency'] ?? currency) != currency) {
      return null;
    }
    final dr = parse(posting['debit']);
    final cr = parse(posting['credit']);
    if (dr == null || cr == null) return null;
    debit += dr;
    credit += cr;
  }

  String money(BigInt amount) {
    final digits = amount.toString().padLeft(3, '0');
    final i = digits.length - 2;
    return accountingMoney('${digits.substring(0, i)}.${digits.substring(i)}',
        currency.isEmpty ? null : currency);
  }

  return [
    '',
    debit == credit ? 'Total' : 'Shown total',
    money(debit),
    money(credit)
  ];
}

class VoucherAccountingTable extends StatelessWidget {
  const VoucherAccountingTable({
    super.key,
    required this.table,
    this.ledger = false,
    this.total,
  });

  final AccountingTableData table;
  final bool ledger;
  final List<String>? total;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final theme = Theme.of(context);
        final numbered = table.headers.length == 3;
        final minWidth =
            MediaQuery.textScalerOf(context).scale(numbered ? 290 : 365);
        final width = constraints.maxWidth.clamp(minWidth, double.infinity);
        final border =
            BorderSide(color: theme.colorScheme.outlineVariant, width: 0.65);
        TableRow row(List<String> cells,
                {bool header = false, bool footer = false}) =>
            TableRow(
              decoration: header || footer
                  ? BoxDecoration(
                      color: header
                          ? const Color(0xFFFCE7D6)
                          : const Color(0xFFF0F7EB))
                  : null,
              children: [
                for (final (index, value) in cells.indexed)
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    child: Text(
                      value,
                      textAlign: index == 0
                          ? TextAlign.center
                          : table.numeric.contains(index - (numbered ? 1 : 0))
                              ? TextAlign.end
                              : TextAlign.start,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: header || footer ? FontWeight.w800 : null,
                        color: footer
                            ? const Color(0xFF234522)
                            : AppColors.heading,
                      ),
                    ),
                  ),
              ],
            );
        return ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              child: Table(
                border: TableBorder(
                  top: border,
                  bottom: border,
                  left: border,
                  right: border,
                  horizontalInside: border,
                  verticalInside: border,
                  borderRadius: BorderRadius.circular(9),
                ),
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: numbered
                    ? {
                        0: const FlexColumnWidth(.5),
                        1: FlexColumnWidth(ledger ? 2.4 : 1.6),
                        2: const FlexColumnWidth(1.0),
                        3: const FlexColumnWidth(1.05),
                      }
                    : const {
                        0: FlexColumnWidth(.45),
                        1: FlexColumnWidth(2.2),
                        2: FlexColumnWidth(.8),
                        3: FlexColumnWidth(1),
                        4: FlexColumnWidth(1.15),
                      },
                children: [
                  row([if (numbered) 'No.', ...table.headers], header: true),
                  for (final (index, cells) in table.rows.indexed)
                    row([if (numbered) '${index + 1}', ...cells]),
                  if (total case final values?) row(values, footer: true),
                ],
              ),
            ),
          ),
        );
      });
}
