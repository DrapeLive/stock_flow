import 'package:flutter/material.dart';

import '../../core/utils/formatters.dart';

const invoiceCanvas = Color(0xfff7f2ec);
const invoiceAccent = Color(0xffba4d20);

ButtonStyle invoiceActionStyle() => FilledButton.styleFrom(
      backgroundColor: invoiceAccent,
      minimumSize: const Size.fromHeight(50),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );

String invoiceMoney(Object? value) => switch (num.tryParse('$value')) {
      final num amount => formatInr(amount),
      _ => '—',
    };

class InvoiceDetailRow extends StatelessWidget {
  const InvoiceDetailRow(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 10),
          Flexible(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Text(value, textAlign: TextAlign.end),
            ),
          ),
        ]),
      );
}

class InvoiceItemsTable extends StatelessWidget {
  const InvoiceItemsTable({
    super.key,
    required this.lines,
    this.preview = false,
  });

  final List<Map> lines;
  final bool preview;

  Widget _cell(String text, {bool numeric = false, bool heading = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 9),
        child: Text(text,
            textAlign: numeric ? TextAlign.end : TextAlign.start,
            style:
                heading ? const TextStyle(fontWeight: FontWeight.w700) : null),
      );

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Table(
          columnWidths: {
            0: const FlexColumnWidth(3),
            1: const FlexColumnWidth(1.25),
            2: const FlexColumnWidth(1.45),
            if (!preview) 3: const FlexColumnWidth(1.6),
          },
          border: TableBorder.all(color: Theme.of(context).dividerColor),
          children: [
            TableRow(
              decoration: const BoxDecoration(color: Color(0xffedeae7)),
              children: [
                _cell(preview ? 'Item' : 'Description', heading: true),
                _cell('Qty', numeric: true, heading: true),
                _cell('Rate', numeric: true, heading: true),
                if (!preview) _cell('Amount', numeric: true, heading: true),
              ],
            ),
            for (final line in lines)
              TableRow(children: [
                _cell([
                  if (line['description'] case final String name
                      when name.isNotEmpty)
                    name,
                  if (line['hsn'] case final String hsn when hsn.isNotEmpty)
                    'HSN $hsn',
                  if (line['description']?.toString().isNotEmpty != true)
                    for (final item
                        in (line['original_items'] as List? ?? const [])
                            .whereType<Map>())
                      if (item['item_name'] case final String name
                          when name.isNotEmpty)
                        name,
                ].join('\n')),
                _cell(
                    [
                      line['quantity_pieces'],
                      line['unit'],
                    ]
                        .where((value) => value?.toString().isNotEmpty == true)
                        .join(' '),
                    numeric: true),
                _cell(invoiceMoney(line['rate']), numeric: true),
                if (!preview)
                  _cell(invoiceMoney(line['amount']), numeric: true),
              ]),
          ],
        ),
      );
}
