import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../core/utils/formatters.dart';
import '../../data/repositories.dart';
import 'accounting_pdf.dart';
import 'tally_ui.dart';

class VoucherDocumentScreen extends StatefulWidget {
  const VoucherDocumentScreen(
      {super.key,
      required this.ledgerId,
      required this.voucherId,
      required this.version,
      required this.kind,
      this.customerId});
  final int ledgerId;
  final int voucherId;
  final int version;
  final String kind;
  final int? customerId;

  @override
  State<VoucherDocumentScreen> createState() => _VoucherDocumentScreenState();
}

class _VoucherDocumentScreenState extends State<VoucherDocumentScreen> {
  late Future<AccountingData> _document = _load();

  Future<AccountingData> _load({bool allowOffline = true}) =>
      repos.tally.ledgerVoucherDocument(widget.ledgerId, widget.voucherId,
          version: widget.version,
          kind: widget.kind,
          customerId: widget.customerId,
          allowOffline: allowOffline);

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountingData>(
        future: _document,
        builder: (context, snapshot) {
          final data = snapshot.data;
          final ready = data != null &&
              snapshot.connectionState == ConnectionState.done &&
              !snapshot.hasError;
          return TallyPage(
            title: ready ? voucherTitle(data) : 'Voucher Details',
            footer: ready && data['available_offline'] != true
                ? AccountingPdfActions(load: () => _load(allowOffline: false))
                : null,
            actions: [
              IconButton(
                  tooltip: 'Refresh voucher',
                  icon: const Icon(Icons.refresh),
                  onPressed: snapshot.connectionState == ConnectionState.waiting
                      ? null
                      : () => setState(() => _document = _load()))
            ],
            body: snapshot.hasError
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
                    : const Center(child: CircularProgressIndicator()),
          );
        },
      );
}

class VoucherDocument extends StatelessWidget {
  const VoucherDocument({super.key, required this.data});
  final AccountingData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final business = accountingMap(data['business']);
    final customer = accountingMap(data['customer']);
    final totals = voucherTotals(data);
    final tables = voucherTables(data);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
      children: [
        if (data['available_offline'] == true)
          const Text('Offline · saved voucher'),
        Text(accountingText(business['name']),
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800)),
        if (hasAmount(business['address']))
          Text(accountingText(business['address'])),
        if (hasAmount(business['gstin'])) Text("GSTIN ${business['gstin']}"),
        const Divider(height: 22),
        Text(accountingText(customer['name']),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        if (hasAmount(customer['address']))
          Text(accountingText(customer['address'])),
        if (hasAmount(customer['gstin'])) Text("GSTIN ${customer['gstin']}"),
        const SizedBox(height: 6),
        Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                  accountingText(data['voucher_number']).isEmpty
                      ? 'Voucher number unavailable'
                      : accountingText(data['voucher_number']),
                  style: theme.textTheme.titleMedium),
              Text(formatDate(data['voucher_date'] as String?)),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: data['state'] == 'REGULAR'
                      ? theme.colorScheme.surfaceContainerHighest
                      : theme.colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(voucherStatus(data),
                        style: theme.textTheme.labelMedium)),
              ),
            ]),
        if (hasAmount(data['invoice_reference']))
          Text("StockFlow reference  ${data['invoice_reference']}"),
        if (hasAmount(data['reference']))
          Text("Reference  ${data['reference']}"),
        if (hasAmount(data['voucher_format']))
          Text(accountingText(data['voucher_format'])),
        if (data['source_item_detail'] == true &&
            data['voucher_format'] == 'Item Invoice' &&
            accountingRows(data['item_lines']).isEmpty)
          const Text('Item rows unavailable.'),
        if (hasAmount(data['observed_at']))
          Text("Verified ${formatDateTime(data['observed_at'] as String?)}",
              style: theme.textTheme.bodySmall),
        const SizedBox(height: 16),
        for (final table in tables) ...[
          Text(table.title,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          VoucherAccountingTable(table: table),
          const SizedBox(height: 12),
        ],
        if (tables.isEmpty)
          const Text('Verified voucher entries are unavailable.'),
        for (final row in totals.entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Expanded(child: Text(row.key)),
              Text(row.value,
                  style: row.key == 'Grand total' || row.key == 'Receipt amount'
                      ? theme.textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800)
                      : theme.textTheme.titleSmall),
            ]),
          ),
        for (final (label, key) in [
          ('Narration', 'narration'),
          ('Payment reference', 'payment_reference'),
          ('Cash or bank ledger', 'bank_ledger'),
          ('Due date', 'due_date'),
          ('Payment terms', 'payment_terms'),
          ('Amount in words', 'amount_in_words'),
          ('StockFlow order', 'order_reference')
        ])
          if (hasAmount(data[key]))
            TallyDetailRow(label, accountingText(data[key])),
      ],
    );
  }
}

class VoucherAccountingTable extends StatelessWidget {
  const VoucherAccountingTable({super.key, required this.table});
  final AccountingTableData table;
  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final theme = Theme.of(context);
        final width = constraints.maxWidth
            .clamp(table.headers.length == 5 ? 365.0 : 290.0, double.infinity);
        TableRow row(List<String> cells, {bool header = false}) => TableRow(
              decoration: header
                  ? BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest)
                  : null,
              children: [
                for (final (index, value) in cells.indexed)
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                    child: Text(value,
                        textAlign: table.numeric.contains(index)
                            ? TextAlign.end
                            : TextAlign.start,
                        style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: header ? FontWeight.w700 : null)),
                  ),
              ],
            );
        return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              child: Table(
                border: TableBorder(
                    horizontalInside: BorderSide(
                        color: theme.colorScheme.outlineVariant, width: 0.6)),
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: table.headers.length == 5
                    ? const {
                        0: FixedColumnWidth(32),
                        1: FlexColumnWidth(1),
                        2: FixedColumnWidth(54),
                        3: FixedColumnWidth(67),
                        4: FixedColumnWidth(84),
                      }
                    : const {
                        0: FlexColumnWidth(1.6),
                        1: FlexColumnWidth(1),
                        2: FlexColumnWidth(1)
                      },
                children: [
                  row(table.headers, header: true),
                  for (final cells in table.rows) row(cells)
                ],
              ),
            ));
      });
}
