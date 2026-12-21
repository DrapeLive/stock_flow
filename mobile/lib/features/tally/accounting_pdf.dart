import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/utils/formatters.dart';
import 'tally_ui.dart';

typedef AccountingData = Map<String, dynamic>;

AccountingData accountingMap(Object? value) =>
    value is Map<String, dynamic> ? value : const {};

List<AccountingData> accountingRows(Object? value) =>
    value is List ? value.whereType<AccountingData>().toList() : const [];

String accountingText(Object? value) => value?.toString().trim() ?? '';

// Format the API's decimal string without converting money to a double.
String accountingMoney(Object? amount, Object? currency,
    {bool balance = false}) {
  final value = accountingText(amount);
  final match = RegExp(r'^(-?)(\d+)(?:\.(\d{1,2}))?$').firstMatch(value);
  if (match == null) return 'Unavailable';
  final digits = match[2]!;
  final indian = currency == 'INR';
  final firstGroup = digits.length > 3 ? digits.length - 3 : 0;
  final head = digits.substring(0, firstGroup);
  final separator = indian ? 2 : 3;
  final formatted = StringBuffer();
  for (var i = 0; i < head.length; i++) {
    if (i > 0 && (head.length - i) % separator == 0) formatted.write(',');
    formatted.write(head[i]);
  }
  if (head.isNotEmpty) formatted.write(',');
  formatted.write(digits.substring(firstGroup));
  formatted.write('.${(match[3] ?? '').padRight(2, '0')}');
  final sign = match[1] == '-' && !balance ? '-' : '';
  final prefix = indian ? '₹' : (currency == null ? '' : '$currency ');
  final zero = RegExp(r'^-?0+(?:\.0+)?$').hasMatch(value);
  final side = balance && !zero ? (match[1] == '-' ? ' Dr' : ' Cr') : '';
  return '$sign$prefix$formatted$side';
}

bool hasAmount(Object? amount) =>
    amount != null && accountingText(amount).isNotEmpty;

String voucherTitle(AccountingData data) => switch (data['category']) {
      'sales' => data['state'] == 'OPTIONAL'
          ? 'Optional Sales Voucher'
          : 'Sales Invoice',
      'purchases' => 'Purchase Invoice',
      'receipts' => 'Receipt Voucher',
      'payments' => 'Payment Voucher',
      'credit_notes' => 'Credit Note',
      'debit_notes' => 'Debit Note',
      'journals' => 'Journal Voucher',
      _ => hasAmount(data['voucher_type'])
          ? accountingText(data['voucher_type'])
          : 'Voucher Details',
    };

String voucherStatus(AccountingData data) => switch (data['state']) {
      'OPTIONAL' => 'Optional · Non-posting',
      'CANCELLED' => 'Cancelled · Non-posting',
      'REGULAR' => data['accounting_effect'] == 'NON_ACCOUNTING'
          ? 'Non-posting'
          : data['accounting_effect'] == 'UNKNOWN'
              ? 'Accounting amount unavailable'
              : 'Regular',
      _ => 'Status unavailable',
    };

String? voucherDetailNotice(AccountingData data) =>
    switch (data['source_detail_state']) {
      'PENDING' => 'Original voucher details will be retrieved by Tally sync.',
      'SOURCE_UNAVAILABLE' =>
        'The last Tally sync did not return the original voucher details.',
      'RESTRICTED' => 'Only entries for this ledger can be displayed.',
      _ => null,
    };

class AccountingTableData {
  const AccountingTableData(this.title, this.headers, this.rows,
      {this.numeric = const {}});
  final String title;
  final List<String> headers;
  final List<List<String>> rows;
  final Set<int> numeric;
}

String _cell(Object? value) =>
    accountingText(value).isEmpty ? '-' : accountingText(value);

String _moneyCell(Object? value, Object? currency, {bool balance = false}) =>
    hasAmount(value) ? accountingMoney(value, currency, balance: balance) : '-';

List<AccountingTableData> voucherTables(AccountingData data,
    {bool includeAccounting = false}) {
  final items = accountingRows(data['item_lines']);
  final postings = accountingRows(data['postings']);
  final allocations = accountingRows(data['allocations']);
  final hasDueDates = allocations.any((row) => row['due_date'] != null);
  final particulars = accountingRows(data['particulars']);
  final currency = data['currency'];
  final invoice = {'sales', 'purchases', 'credit_notes', 'debit_notes'}
      .contains(data['category']);
  return [
    if (items.isNotEmpty)
      AccountingTableData('Items', [
        'No.',
        'Item',
        'Qty',
        'Rate',
        'Amount'
      ], [
        for (final (index, item) in items.indexed)
          [
            '${index + 1}',
            [
              if (hasAmount(item['tally_stock_item_name']))
                item['tally_stock_item_name']
              else
                'Item name unavailable',
              if (hasAmount(item['hsn'])) 'HSN ${item['hsn']}',
              item['size_details'],
              if (hasAmount(item['actual_quantity']) &&
                  hasAmount(item['billed_quantity']) &&
                  item['actual_quantity'] != item['billed_quantity'])
                'Actual quantity ${item['actual_quantity']}',
              if (hasAmount(item['discount']) &&
                  double.tryParse(accountingText(item['discount'])) != 0)
                'Discount ${item['discount']}',
              if (item['direction'] == 'IN') 'Inward quantity',
              if (item['direction'] == 'OUT') 'Outward quantity',
            ].map(accountingText).where((part) => part.isNotEmpty).join('\n'),
            [item['quantity_pieces'], item['unit']]
                .map(accountingText)
                .join(' ')
                .trim(),
            hasAmount(item['source_rate'])
                ? accountingText(item['source_rate'])
                : _moneyCell(item['rate'], currency),
            hasAmount(item['source_amount'])
                ? accountingText(item['source_amount'])
                : _moneyCell(item['amount'], currency),
          ],
        if ((data['total_quantity'] as String? ?? itemQuantityTotal(items))
            case final String total)
          ['', 'Total quantity', total, '', ''],
      ], numeric: {
        2,
        3,
        4
      }),
    if (particulars.isNotEmpty)
      AccountingTableData(
          invoice ? 'Invoice particulars' : 'Voucher particulars', [
        'Particulars',
        'Amount'
      ], [
        for (final line in particulars)
          [
            _cell(line['ledger']),
            hasAmount(line['amount'])
                ? _moneyCell(line['amount'], currency)
                : _cell(line['source_amount']),
          ],
      ],
          numeric: {
            1
          }),
    if (postings.isNotEmpty &&
        ((!invoice && items.isEmpty) || includeAccounting) &&
        (items.isEmpty ||
            data['source_item_detail'] == true ||
            includeAccounting))
      AccountingTableData('Ledger entries', [
        'Particulars',
        'Debit',
        'Credit'
      ], [
        for (final posting in postings)
          [
            _cell(posting['ledger_name']),
            _moneyCell(posting['debit'], posting['currency'] ?? currency),
            _moneyCell(posting['credit'], posting['currency'] ?? currency)
          ],
      ], numeric: {
        1,
        2
      }),
    if (allocations.isNotEmpty &&
        (data['category'] != 'sales' || includeAccounting))
      AccountingTableData(
          data['allocation_coverage'] == 'VOUCHER_OBSERVATIONS'
              ? 'Tally allocation observations'
              : 'Verified bill allocations',
          [
            'Bill reference',
            'Type',
            if (hasDueDates) 'Due date',
            'Amount'
          ],
          [
            for (final a in allocations)
              [
                _cell(a['bill_reference']),
                _cell(a['bill_type']),
                if (hasDueDates) _cell(a['due_date']),
                _moneyCell(a['amount'], a['currency'] ?? currency)
              ],
          ],
          numeric: {
            hasDueDates ? 3 : 2
          }),
  ];
}

String? itemQuantityTotal(List<AccountingData> items) {
  final units = {for (final item in items) accountingText(item['unit'])};
  final quantities = items
      .map((item) => double.tryParse(accountingText(item['quantity_pieces'])))
      .toList();
  if (units.length != 1 || units.single.isEmpty || quantities.contains(null)) {
    return null;
  }
  final total =
      quantities.whereType<double>().fold(0.0, (sum, value) => sum + value);
  if (!total.isFinite) return null;
  return '${total.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '')} ${units.single}';
}

Map<String, String> voucherTotals(AccountingData data) {
  final totals = accountingMap(data['totals']);
  final currency = data['currency'];
  return {
    if (hasAmount(data['receipt_amount']))
      'Receipt amount': accountingMoney(data['receipt_amount'], currency),
    for (final (key, label) in [
      ('subtotal', 'Subtotal'),
      ('discount', 'Discount'),
      ('taxable_value', 'Taxable value'),
    ])
      if (hasAmount(totals[key]) &&
          (key != 'discount' || totals[key] != '0.00'))
        label: accountingMoney(totals[key], currency),
    for (final row in [
      ...accountingRows(data['taxes']),
      ...accountingRows(data['charges']),
      ...accountingRows(data['rounding']),
    ])
      if (hasAmount(row['ledger']) && hasAmount(row['amount']))
        '${row['ledger']}${hasAmount(row['rate']) && !accountingText(row['ledger']).contains('%') ? " ${row['rate']}%" : ""}':
            accountingMoney(row['amount'], currency),
    if (accountingRows(data['taxes']).isEmpty && hasAmount(totals['tax']))
      'Tax': accountingMoney(totals['tax'], currency),
    if (hasAmount(totals['other_charges']))
      'Other charges': accountingMoney(totals['other_charges'], currency),
    if (hasAmount(totals['round_off']))
      'Round-off': accountingMoney(totals['round_off'], currency),
    if (hasAmount(totals['total']) && !hasAmount(data['receipt_amount']))
      'Grand total': accountingMoney(totals['total'], currency),
  };
}

String accountingFilename(AccountingData data, {required bool statement}) {
  final period = accountingMap(data['period']);
  final raw = statement
      ? "${accountingMap(data['customer'])['name']}_Ledger_${period['from']}_to_${period['to']}"
      : "${voucherTitle(data)}_${_cell(data['voucher_number'])}";
  final safe = raw
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  final base = safe.isEmpty ? 'Accounting_document' : safe;
  return '${base.length > 110 ? base.substring(0, 110) : base}.pdf';
}

Future<Uint8List> renderAccountingPdf(AccountingData data,
    {required bool statement, Uint8List? logo}) async {
  final regular = await rootBundle.load('assets/fonts/roboto-regular.ttf');
  final bold = await rootBundle.load('assets/fonts/roboto-bold.ttf');
  return compute(_pdfWorker, (
    data: data,
    statement: statement,
    regular: regular,
    bold: bold,
    logo: logo
  ));
}

Future<Uint8List> _pdfWorker(
    ({
      AccountingData data,
      bool statement,
      ByteData regular,
      ByteData bold,
      Uint8List? logo
    }) input) async {
  final (:data, :statement, :regular, :bold, :logo) = input;
  final doc = pw.Document();
  final theme = pw.ThemeData.withFont(
      base: pw.Font.ttf(regular), bold: pw.Font.ttf(bold));
  final business = accountingMap(data['business']);
  final customer = accountingMap(data['customer']);
  final period = accountingMap(data['period']);
  final summary = accountingMap(data['summary']);
  final source = accountingMap(data['source']);
  final title = statement ? 'Customer Ledger Statement' : voucherTitle(data);
  pw.MemoryImage? businessLogo;
  if (logo != null) {
    try {
      businessLogo = pw.MemoryImage(logo);
    } catch (_) {
      // The document remains readable if the configured logo cannot be decoded.
    }
  }
  final tables = statement
      ? [
          AccountingTableData('', [
            'Date',
            'Particulars',
            'Voucher Type',
            'Voucher No.',
            'Debit',
            'Credit',
            'Balance'
          ], [
            [
              '',
              'Opening balance',
              '',
              '',
              '',
              '',
              accountingMoney(summary['opening'], summary['currency'],
                  balance: true)
            ],
            for (final row in accountingRows(data['results']))
              [
                formatDate(accountingText(row['voucher_date'])),
                _cell(row['particulars']),
                [
                  row['voucher_type'],
                  if (row['state'] != 'REGULAR' ||
                      row['accounting_effect'] == 'NON_ACCOUNTING')
                    voucherStatus(row)
                ].whereType<String>().join('\n'),
                _cell(row['voucher_number']),
                _moneyCell(row['debit'], row['currency']),
                _moneyCell(row['credit'], row['currency']),
                _moneyCell(row['balance'], row['currency'], balance: true)
              ],
            [
              '',
              'Totals',
              '',
              '',
              accountingMoney(summary['debit'], summary['currency']),
              accountingMoney(summary['credit'], summary['currency']),
              ''
            ],
            [
              '',
              'Closing balance',
              '',
              '',
              '',
              '',
              accountingMoney(summary['closing'], summary['currency'],
                  balance: true)
            ],
          ], numeric: {
            4,
            5,
            6
          }),
        ]
      : voucherTables(data);
  pw.Widget line(String text, {bool bold = false, double size = 10}) =>
      pw.Text(text,
          style: pw.TextStyle(
              fontSize: size, fontWeight: bold ? pw.FontWeight.bold : null));
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(34),
    theme: theme,
    maxPages: 10 + tables.fold<int>(0, (sum, table) => sum + table.rows.length),
    footer: (context) => pw.Column(children: [
      pw.Divider(color: PdfColors.grey300),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        line(
            statement
                ? 'StockFlow accounting statement'
                : 'StockFlow accounting copy · ${voucherStatus(data)}',
            size: 8),
        line('Page ${context.pageNumber} of ${context.pagesCount}', size: 8),
      ]),
    ]),
    build: (context) => [
      pw.Row(children: [
        if (businessLogo != null)
          pw.Padding(
              padding: const pw.EdgeInsets.only(right: 12),
              child: pw.Image(businessLogo, width: 40, height: 40)),
        pw.Expanded(
            child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
              line(_cell(business['name']), bold: true, size: 13),
              for (final key in ['address', 'phone', 'email', 'gstin'])
                if (hasAmount(business[key]))
                  line(
                      key == 'gstin'
                          ? 'GSTIN ${business[key]}'
                          : accountingText(business[key]),
                      size: 9),
            ])),
      ]),
      pw.SizedBox(height: 12),
      line(title, bold: true, size: 18),
      pw.SizedBox(height: 7),
      line(_cell(customer['name']), bold: true, size: 11),
      if (hasAmount(customer['address']))
        line(accountingText(customer['address'])),
      if (hasAmount(customer['gstin'])) line("GSTIN ${customer['gstin']}"),
      if (statement) ...[
        line(
            "${formatDate(accountingText(period['from']))} to ${formatDate(accountingText(period['to']))}"),
        line(
            'Financial data as of ${formatDate(accountingText(source['accounting_as_of']))}'),
      ] else ...[
        line(
            "${_cell(data['voucher_number'])}  |  ${formatDate(accountingText(data['voucher_date']))}  |  ${voucherStatus(data)}"),
        if (data['category'] != 'sales' && hasAmount(data['invoice_reference']))
          line("StockFlow reference ${data['invoice_reference']}"),
        if (data['category'] != 'sales' && hasAmount(data['reference']))
          line("Reference ${data['reference']}"),
        for (final (label, field) in [
          ('Voucher type', 'voucher_type'),
          ('Voucher class', 'voucher_class'),
          ('Format', 'voucher_format'),
        ])
          if (hasAmount(data[field])) line('$label  ${data[field]}'),
        if (voucherDetailNotice(data) case final String notice) line(notice),
        line('Accounting copy generated by StockFlow.'),
      ],
      pw.SizedBox(height: 12),
      for (final table in tables) ...[
        if (table.title.isNotEmpty) line(table.title, bold: true),
        pw.TableHelper.fromTextArray(
          headers: table.headers,
          data: table.rows,
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
          headerStyle:
              pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
          cellStyle: const pw.TextStyle(fontSize: 8),
          cellPadding:
              const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
          cellAlignments: {
            for (final i in table.numeric) i: pw.Alignment.centerRight
          },
          border: const pw.TableBorder(
              horizontalInside:
                  pw.BorderSide(color: PdfColors.grey300, width: 0.35)),
        ),
        pw.SizedBox(height: 10),
      ],
      if (!statement)
        for (final total in voucherTotals(data).entries)
          pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 3),
              child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    line(total.key, bold: total.key == 'Grand total'),
                    line(total.value, bold: total.key == 'Grand total'),
                  ])),
      for (final (label, key) in [
        ('Narration', 'narration'),
        ('Payment reference', 'payment_reference'),
        ('Cash or bank ledger', 'bank_ledger'),
        ('Amount in words', 'amount_in_words'),
        ('Payment terms', 'payment_terms'),
        ('Due date', 'due_date'),
        ('StockFlow order', 'order_reference')
      ])
        if (hasAmount(data[key])) line('$label  ${data[key]}'),
    ],
  ));
  return doc.save();
}

class AccountingPdfActions extends StatefulWidget {
  const AccountingPdfActions(
      {super.key,
      required this.load,
      this.customerId,
      this.statement = false,
      this.enabled = true});
  final Future<AccountingData> Function() load;
  final int? customerId;
  final bool statement;
  final bool enabled;

  @override
  State<AccountingPdfActions> createState() => _AccountingPdfActionsState();
}

class _AccountingPdfActionsState extends State<AccountingPdfActions> {
  bool _busy = false;

  Future<void> _open({bool preview = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final scope = ApiClient.commercialReadRevision.value;
    final customerId = widget.customerId;
    final removed = SyncSignals.instance.customerAccessRemoved;
    final customerAccess = ValueNotifier(true);
    void revokeCustomerAccess() {
      if (removed.value?.entityId == customerId) customerAccess.value = false;
    }
    if (customerId != null) removed.addListener(revokeCustomerAccess);
    bool current() =>
        customerAccess.value &&
        scope == ApiClient.commercialReadRevision.value &&
        !ApiClient.commercialRefreshPending;
    try {
      final data = await widget.load();
      if (!mounted || !current()) return;
      Uint8List? logo;
      final path = accountingText(accountingMap(data['business'])['logo_path']);
      if (path.startsWith('/media/brands/') && !path.contains('..')) {
        try {
          final response = await ApiClient.dio.get<List<int>>(path,
              options: Options(responseType: ResponseType.bytes));
          final bytes = response.data;
          if (bytes != null && bytes.length <= 1024 * 1024) {
            logo = Uint8List.fromList(bytes);
          }
        } catch (_) {}
      }
      final bytes = await renderAccountingPdf(data,
          statement: widget.statement, logo: logo);
      if (!mounted || !current()) return;
      final filename = accountingFilename(data, statement: widget.statement);
      if (preview) {
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (context) => AnimatedBuilder(
                animation: Listenable.merge([
                  ApiClient.commercialReadRevision,
                  customerAccess,
                ]),
                builder: (context, child) => TallyPage(
                      title: 'PDF preview',
                      body: mounted && current()
                          ? PdfPreview(
                              build: (_) => bytes,
                              allowSharing: false,
                              canChangePageFormat: false,
                              canChangeOrientation: false,
                              pdfFileName: filename)
                          : const TallyEmpty(
                              'Reopen the voucher from the current workspace.'),
                    ))));
      } else {
        final directory = Directory(
            '${(await getTemporaryDirectory()).path}/stockflow-financial-pdf');
        await directory.create();
        final expires = DateTime.now().subtract(const Duration(days: 1));
        await for (final entity in directory.list(followLinks: false)) {
          if (entity is! Directory ||
              !(await entity.stat()).modified.isBefore(expires)) {
            continue;
          }
          try {
            await for (final file in entity.list(followLinks: false)) {
              if (file is File && file.path.endsWith('.pdf')) {
                await file.delete();
              }
            }
            await entity.delete();
          } on FileSystemException {
            // The receiving app may still be reading an earlier share.
          }
        }
        final share = await directory.createTemp('share-');
        final file = await File('${share.path}/$filename')
            .writeAsBytes(bytes, flush: true);
        if (!mounted || !current()) {
          await file.delete();
          await share.delete();
          return;
        }
        final box = context.findRenderObject() as RenderBox?;
        await Share.shareXFiles([XFile(file.path, mimeType: 'application/pdf')],
            sharePositionOrigin:
                box == null ? null : box.localToGlobal(Offset.zero) & box.size);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text('PDF unavailable. ${ApiClient.mapError(error).message}'),
        ));
      }
    } finally {
      if (customerId != null) removed.removeListener(revokeCustomerAccess);
      customerAccess.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final share = FilledButton.icon(
      onPressed: _busy || !widget.enabled ? null : () => _open(),
      icon: _busy
          ? const SizedBox.square(
              dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.share_outlined),
      label: Text(widget.statement ? 'Share Ledger PDF' : 'Share PDF'),
    );
    if (widget.statement) return share;
    return Row(children: [
      Expanded(
          child: OutlinedButton.icon(
        onPressed: _busy || !widget.enabled ? null : () => _open(preview: true),
        icon: const Icon(Icons.picture_as_pdf_outlined),
        label: const Text('Preview PDF'),
      )),
      const SizedBox(width: 8),
      Expanded(child: share),
    ]);
  }
}
