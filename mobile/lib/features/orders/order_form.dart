import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/utils/formatters.dart';
import '../../models/models.dart';

class OrderForm {
  OrderForm.fromJson(Map<String, dynamic> json)
      : order = Order.fromJson({
          ...json,
          'customer_details': json['customer'],
          'agent_details': json['agent'],
        }),
        brand = (json['brand'] as Map<String, dynamic>?) ?? const {},
        subtotalPaise = (num.parse('${json['total_price']}') * 100).round(),
        gstRate = num.parse('${json['gst_rate']}');

  final Order order;
  final Map<String, dynamic> brand;
  final int subtotalPaise;
  final num gstRate;

  int get taxPaise => (subtotalPaise * gstRate / 100).round();
  String get brandName =>
      s(brand['name']).isEmpty ? 'StockFlow' : s(brand['name']);
  List<String> get addressLines => [
        s(brand['address_line1']),
        s(brand['address_line2']),
      ].where((line) => line.isNotEmpty).toList();
  String get address => addressLines.join(', ');
  String get date {
    final date = DateTime.tryParse(order.createdAt);
    return date == null ? '' : DateFormat('d MMM y').format(date.toLocal());
  }

  String get filename => 'Purchase-order-${order.id}.pdf';
  String get taxLabel => 'GST @ ${NumberFormat('0.##').format(gstRate)}%';
  String get subtotal => formatInr(subtotalPaise / 100);
  String get tax => formatInr(taxPaise / 100);
  String get total => formatInr((subtotalPaise + taxPaise) / 100);
  int get pieces => order.items
      .fold(0, (sum, line) => sum + line.quantity * (line.pieceCount ?? 1));

  static const columns = ['Item', 'Size', 'Price', 'Qty', 'Amount'];

  List<String> cells(OrderItem line, {bool forPdf = false}) {
    final rate = num.tryParse(line.itemPrice ?? '');
    final perSet = line.pieceCount ?? 1;
    final number =
        NumberFormat.decimalPatternDigits(locale: 'en_IN', decimalDigits: 2);
    return [
      [
        line.itemName ?? line.displayName,
        if (line.variantDisplayOrder.isNotEmpty)
          '(${line.variantDisplayOrder})',
      ].join(' '),
      line.displaySizeGroup ?? '—',
      if (rate == null) '—' else number.format(rate),
      forPdf ? '${line.quantity} x $perSet' : '${line.quantity}×$perSet',
      if (rate == null)
        '—'
      else if (forPdf)
        formatInr(rate * line.quantity * perSet)
      else
        number.format(rate * line.quantity * perSet),
    ];
  }
}

Future<Uint8List> renderOrderForm(OrderForm form, Uint8List? logo) async {
  final regular = await rootBundle.load('assets/fonts/roboto-regular.ttf');
  final bold = await rootBundle.load('assets/fonts/roboto-bold.ttf');
  return compute(
      _buildPdf, (form: form, logo: logo, regular: regular, bold: bold));
}

Future<Uint8List> _buildPdf(
  ({OrderForm form, Uint8List? logo, ByteData regular, ByteData bold}) input,
) {
  final (:form, :logo, :regular, :bold) = input;
  final pdf = pw.Document(title: 'Purchase order #${form.order.id}');
  pw.MemoryImage? mark;
  if (logo != null) {
    try {
      mark = pw.MemoryImage(logo);
    } catch (_) {
      // A missing or unsupported logo leaves the company name visible.
    }
  }
  final status = form.order.status;
  final date = DateTime.tryParse(form.order.createdAt)?.toLocal();
  final customer = form.order.customer;
  final agent = form.order.agent;
  final boldText = pw.TextStyle(fontWeight: pw.FontWeight.bold);

  pw.Widget contact(String label, String name, String? number) =>
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(label, style: boldText),
        pw.Text(name),
        if (number?.isNotEmpty ?? false) pw.Text(number!),
      ]);

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    maxPages: form.order.items.length + 2,
    margin: const pw.EdgeInsets.all(56),
    theme: pw.ThemeData.withFont(
      base: pw.Font.ttf(regular),
      bold: pw.Font.ttf(bold),
    ),
    build: (_) => [
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          if (mark != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(right: 16),
              child: pw.Image(mark,
                  width: 100, height: 100, fit: pw.BoxFit.contain),
            ),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(form.brandName,
                    textAlign: pw.TextAlign.right,
                    style: boldText.copyWith(fontSize: 22)),
                pw.SizedBox(height: 5),
                for (final line in form.addressLines)
                  pw.Text(line, textAlign: pw.TextAlign.right),
                if (s(form.brand['phone']).isNotEmpty)
                  pw.Text(s(form.brand['phone']),
                      textAlign: pw.TextAlign.right),
                if (s(form.brand['email']).isNotEmpty)
                  pw.Text(s(form.brand['email']),
                      textAlign: pw.TextAlign.right),
              ],
            ),
          ),
        ],
      ),
      pw.SizedBox(height: 15),
      pw.Divider(height: 18, color: PdfColors.black, thickness: .8),
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('ORDER FORM', style: boldText.copyWith(fontSize: 18)),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text('Order Form #${form.order.id}'),
            if (status != null && status.isNotEmpty)
              pw.Text('Status : $status'),
            if (date != null)
              pw.Text('Date : ${DateFormat('dd/MM/yyyy').format(date)}'),
          ]),
        ],
      ),
      pw.SizedBox(height: 22),
      contact('CUSTOMER', customer.name, customer.contact),
      if (agent.id != 0) ...[
        pw.SizedBox(height: 20),
        contact('AGENT', agent.name, agent.contact),
      ],
      pw.SizedBox(height: 20),
      pw.TableHelper.fromTextArray(
        headers: OrderForm.columns,
        data: form.order.items
            .map((line) => form.cells(line, forPdf: true))
            .toList(),
        columnWidths: const {
          0: pw.FlexColumnWidth(30),
          1: pw.FlexColumnWidth(15),
          2: pw.FlexColumnWidth(18),
          3: pw.FlexColumnWidth(13),
          4: pw.FlexColumnWidth(24),
        },
        cellAlignment: pw.Alignment.centerLeft,
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 6),
        border: pw.TableBorder.all(color: PdfColors.black, width: .65),
      ),
      pw.SizedBox(height: 20),
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Text('TOTAL PIECES : ${form.pieces}'),
            pw.Text('SUBTOTAL : ${form.subtotal}'),
            pw.Text('${form.taxLabel} : ${form.tax}'),
            pw.SizedBox(height: 5),
            pw.Text('TOTAL : ${form.total}',
                style: boldText.copyWith(fontSize: 16)),
          ],
        ),
      ),
      pw.SizedBox(height: 30),
      pw.Center(child: pw.Text('Thank you for your business!')),
    ],
  ));
  return pdf.save();
}
