import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/utils/formatters.dart';
import '../../core/utils/status_maps.dart';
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
  String get address => [
        s(brand['address_line1']),
        s(brand['address_line2']),
      ].where((line) => line.isNotEmpty).join(', ');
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

  List<String> cells(OrderItem line) {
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
      '${line.quantity}×$perSet',
      if (rate == null) '—' else number.format(rate * line.quantity * perSet),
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
  pw.Widget contact(String label, String name, String? number) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(label, style: const pw.TextStyle(color: PdfColors.grey700)),
          pw.Text(name, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          if ((number ?? '').isNotEmpty) pw.Text(number!),
        ],
      );
  pw.Widget amount(String label, String value, {bool emphasis = false}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 3),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(label,
                style: pw.TextStyle(
                    fontWeight:
                        emphasis ? pw.FontWeight.bold : pw.FontWeight.normal)),
            pw.Text(value,
                style: pw.TextStyle(
                    fontWeight:
                        emphasis ? pw.FontWeight.bold : pw.FontWeight.normal)),
          ],
        ),
      );
  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    // The table paginates across the entire order.
    maxPages: form.order.items.length + 2,
    margin: const pw.EdgeInsets.all(34),
    theme: pw.ThemeData.withFont(
        base: pw.Font.ttf(regular), bold: pw.Font.ttf(bold)),
    footer: (context) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text('${context.pageNumber} / ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
    ),
    build: (_) => [
      pw.Row(children: [
        if (mark != null)
          pw.Padding(
            padding: const pw.EdgeInsets.only(right: 16),
            child:
                pw.Image(mark, width: 58, height: 58, fit: pw.BoxFit.contain),
          ),
        pw.Expanded(
            child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(form.brandName,
                style:
                    pw.TextStyle(fontSize: 21, fontWeight: pw.FontWeight.bold)),
            if (form.address.isNotEmpty) pw.Text(form.address),
            if (s(form.brand['phone']).isNotEmpty)
              pw.Text(s(form.brand['phone'])),
            if (s(form.brand['email']).isNotEmpty)
              pw.Text(s(form.brand['email'])),
          ],
        )),
      ]),
      pw.Divider(height: 24, color: PdfColors.grey400),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text('Purchase order #${form.order.id}',
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
        pw.Text(form.date),
      ]),
      if (OrderStatus.from(form.order.status) != OrderStatus.unknown)
        pw.Text(OrderStatus.from(form.order.status).label),
      pw.SizedBox(height: 14),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
            child: contact('Customer', form.order.customer.name,
                form.order.customer.contact)),
        if (form.order.agent.id != 0)
          pw.Expanded(
              child: contact(
                  'Agent', form.order.agent.name, form.order.agent.contact)),
      ]),
      pw.SizedBox(height: 16),
      pw.TableHelper.fromTextArray(
        headers: OrderForm.columns,
        data: form.order.items.map(form.cells).toList(),
        columnWidths: const {0: pw.FlexColumnWidth(2.4)},
        cellAlignments: const {
          2: pw.Alignment.centerRight,
          3: pw.Alignment.centerRight,
          4: pw.Alignment.centerRight,
        },
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
        border: const pw.TableBorder(
          horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: .5),
        ),
      ),
      pw.SizedBox(height: 12),
      pw.Container(
        alignment: pw.Alignment.centerRight,
        child: pw.SizedBox(
            width: 225,
            child: pw.Column(children: [
              amount('Subtotal', form.subtotal),
              amount(form.taxLabel, form.tax),
              pw.Divider(color: PdfColors.grey400),
              amount('Order total', form.total, emphasis: true),
            ])),
      ),
    ],
  ));
  return pdf.save();
}
