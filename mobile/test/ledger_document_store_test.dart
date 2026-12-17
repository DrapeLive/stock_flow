import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:stock_flow_admin/core/sync/ledger_document_store.dart';

void main() {
  const scope = 'session|ledger:1|history:owner|voucher:12:4';

  test('keeps a large itemized document in bounded storage rows',
      () async {
    final invoice = <String, dynamic>{
      'currency': 'INR',
      'items': List.generate(
        1800,
        (index) => {
          'sequence': index + 1,
          'name': 'ഷർട്ട് ₹ ' * 12,
          'qty': '2',
          'unit': 'pcs',
          'rate': '123.55',
        },
      ),
      'totals': {'amount': '444780.00'},
    };
    final bytes = LedgerDocumentStore.encode(invoice)!;

    expect(bytes.fold<int>(0, (total, chunk) => total + chunk.length),
        greaterThan(200 * 1024));
    expect(
        bytes.every((chunk) => chunk.length <= LedgerDocumentStore.chunkBytes),
        isTrue);
    final database = _DocumentRows(scope, bytes);

    expect(await LedgerDocumentStore.read(database, scope), invoice);
    expect(database.chunkReads, greaterThan(1));
    expect(await LedgerDocumentStore.read(database, 'other-company'), isNull);
  });

  test('continues to open an existing text document after upgrading', () async {
    final invoice = <String, dynamic>{'id': 12, 'grand_total': '234.50'};
    final database = _DocumentRows(scope, [], legacy: jsonEncode(invoice));

    expect(await LedgerDocumentStore.read(database, scope), invoice);
    expect(database.chunkReads, 0);
  });

  test('does not return partial or malformed document rows', () async {
    final chunks = LedgerDocumentStore.encode({'narration': '₹' * 100000})!;
    final missingMiddle = _DocumentRows(scope, chunks)..omitOrdinal = 1;
    final missingEnd = _DocumentRows(scope, chunks.take(2).toList());
    final unavailable = _DocumentRows(scope, []);

    expect(await LedgerDocumentStore.read(missingMiddle, scope), isNull);
    expect(await LedgerDocumentStore.read(missingEnd, scope), isNull);
    expect(await LedgerDocumentStore.read(unavailable, scope), isNull);
  });

  test('rejects documents above the explicit byte limit', () {
    final narration = '₹' * (LedgerDocumentStore.maxBytes ~/ 3);

    expect(LedgerDocumentStore.encode({'narration': narration}), isNull);
  });
}

class _DocumentRows extends Fake implements DatabaseExecutor {
  _DocumentRows(this.scope, this.chunks, {this.legacy});

  final String scope;
  final List<Uint8List> chunks;
  final String? legacy;
  int? omitOrdinal;
  int chunkReads = 0;

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (whereArgs?.first != scope) return [];
    if (table == 'ledger_documents') {
      return legacy == null
          ? []
          : [
              {'payload': legacy}
            ];
    }
    expect(table, 'ledger_document_chunks');
    expect(limit, lessThanOrEqualTo(4));
    chunkReads++;
    final first = whereArgs![1] as int;
    return [
      for (var ordinal = first; ordinal < chunks.length; ordinal++)
        if (ordinal != omitOrdinal)
          {'ordinal': ordinal, 'payload': chunks[ordinal]},
    ].take(limit!).toList();
  }
}
