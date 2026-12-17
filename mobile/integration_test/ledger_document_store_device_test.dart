import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'package:stock_flow_admin/core/sync/ledger_document_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'persists large documents atomically in the Android SQLCipher store',
      (tester) async {
    expect(Platform.isAndroid, isTrue);
    await tester.runAsync(() async {
      final scratch = await Directory.systemTemp.createTemp('voucher-chunks-');
      final path = '${scratch.path}/documents.db';
      const fixturePassword = 'synthetic-db-test-key';
      const scope = 'workspace:1|ledger:1|history:owner|voucher:12:4';
      const legacy = 'workspace:1|ledger:1|history:owner|voucher:13:1';
      const oversized = 'workspace:1|ledger:1|history:owner|voucher:14:1';
      const missing = 'workspace:1|ledger:1|history:owner|voucher:15:1';
      final invoice = {'narration': '₹ കേരളം ' * 36000, 'amount': '21.50'};
      final earlier = {'narration': 'Existing invoice', 'amount': '19.75'};
      final encoded = LedgerDocumentStore.encode(invoice)!;
      expect(
        encoded.fold(0, (int count, chunk) => count + chunk.length),
        greaterThan(200 * 1024),
      );

      final db = await cipher.openDatabase(path, password: fixturePassword);
      try {
        expect(await db.rawQuery('PRAGMA cipher_version'), isNotEmpty);
        await db.execute(
            'CREATE TABLE ledger_documents (scope TEXT PRIMARY KEY, payload TEXT NOT NULL)');
        await db.insert('ledger_documents',
            {'scope': legacy, 'payload': jsonEncode(earlier)});
        await LedgerDocumentStore.create(db);
        await db.transaction((tx) async {
          await LedgerDocumentStore.replace(tx, scope, encoded);
          await LedgerDocumentStore.replace(tx, oversized, null);
        });
        await expectLater(
          db.transaction((tx) async {
            await LedgerDocumentStore.replace(tx, scope, null);
            throw StateError('Simulated interruption');
          }),
          throwsStateError,
        );
      } finally {
        await db.close();
      }

      final reopened = await cipher.openDatabase(path,
          password: fixturePassword, readOnly: true, singleInstance: false);
      try {
        expect(await LedgerDocumentStore.read(reopened, scope), invoice);
        expect(await LedgerDocumentStore.read(reopened, legacy), earlier);
        expect(await LedgerDocumentStore.read(reopened, oversized), isNull);
        expect(
          await LedgerDocumentStore.availability(
              reopened, [scope, legacy, oversized, missing]),
          {scope: true, legacy: true, oversized: false},
        );
        expect(await LedgerDocumentStore.countHistory(
            reopened, 'workspace:1|ledger:1|history:owner|'), 3);
        expect(await LedgerDocumentStore.countHistory(
            reopened, 'workspace:2|ledger:1|history:owner|'), 0);
      } finally {
        await reopened.close();
        await cipher.deleteDatabase(path);
        await scratch.delete();
      }
    });
  });
}
