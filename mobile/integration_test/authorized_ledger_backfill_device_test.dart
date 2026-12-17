import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/core/sync/ledger_mirror.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/data/repositories.dart';
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';
import 'package:stock_flow_admin/features/tally/customer_ledger_screen.dart';
import 'package:stock_flow_admin/features/tally/voucher_document_screen.dart';

const workspace = '11:dataset:15@15';

class ServerEvidence extends Interceptor {
  final headers = <int, Map<String, dynamic>>{};
  final rows = <int, Map<String, dynamic>>{};
  final documents = <int, Map<String, dynamic>>{};
  final requests = <String, int>{};
  bool disconnect = false;
  bool interruptSnapshot = true;
  bool interruptLaterLedger = false;
  int interruptedSnapshots = 0;
  int interruptedLedgers = 0;
  int bytes = 0;

  @override
  void onRequest(RequestOptions request, RequestInterceptorHandler handler) {
    final type = request.queryParameters.containsKey('bill_customer')
        ? 'bill-projection'
        : request.path == '/api/sync/snapshot/'
        ? request.queryParameters.containsKey('snapshot')
            ? 'snapshot-continuation'
            : request.queryParameters.containsKey('since')
                ? 'delta'
                : 'snapshot-start'
        : request.queryParameters['mirror']?.toString() ?? 'document';
    requests.update(type, (count) => count + 1, ifAbsent: () => 1);
    if (disconnect ||
        (interruptSnapshot && type == 'snapshot-continuation') ||
        (interruptLaterLedger &&
            interruptedLedgers == 0 &&
            type == 'index' &&
            headers.length >= 45)) {
      if (!disconnect && type == 'snapshot-continuation') {
        interruptedSnapshots++;
        interruptSnapshot = false;
      } else if (!disconnect) {
        interruptedLedgers++;
      }
      handler.reject(DioException(
          requestOptions: request, type: DioExceptionType.connectionError));
      return;
    }
    handler.next(request);
  }

  @override
  void onResponse(
      Response<dynamic> response, ResponseInterceptorHandler handler) {
    final payload = (response.data as Map).cast<String, dynamic>();
    bytes += int.tryParse(response.headers.value('content-length') ?? '') ??
        utf8.encode(jsonEncode(payload)).length;
    final query = response.requestOptions.queryParameters;
    final customer = query['customer'] as int?;
    if (customer != null) {
      if (query['mirror'] == 'index' && payload['index'] is List) {
        headers[customer] = payload;
      } else if (query['mirror'] == 'rows') {
        final target = rows.putIfAbsent(customer, () => {});
        for (final row in payload['rows'] as List) {
          target[row['key'] as String] = row['record'];
        }
      } else if (payload['document_version'] != null) {
        final id = response.requestOptions.path
            .split('/')
            .where((p) => p.isNotEmpty)
            .last;
        documents.putIfAbsent(customer,
            () => {})["${query['kind']}:$id:${query['version']}"] = payload;
      }
    }
    handler.next(response);
  }
}

Future<void> waitForController(Directory root, String stage) async {
  debugPrint('P02_$stage');
  final flag = File('${root.path}/p02-$stage');
  final deadline = DateTime.now().add(const Duration(minutes: 2));
  while (!await flag.exists() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  expect(await flag.exists(), isTrue,
      reason: 'Device controller did not acknowledge $stage');
  await flag.delete();
}

Future<void> verifyMultiPageResume() async {
  final mirror = LedgerMirror.instance;
  final session = LedgerMirror.sessionScope()!;
  final scope = '${LedgerMirror.ledgerScope(session, 900000001, 900000001)}p02';
  final ids = {for (var id = 1; id <= 121; id++) 'capture:$id': id};
  final revisions = {for (final key in ids.keys) key: '1'};
  final downloaded = <String>[];
  var marker = 'initial';
  var interrupted = false;
  Future<LedgerData> fetch(LedgerData query) async {
    if (query['mirror'] == 'index') {
      return {
        'marker': marker,
        'version': marker,
        'complete': true,
        if (query['known'] == marker)
          'unchanged': true
        else
          'index': [
            for (final entry in revisions.entries)
              {'key': entry.key, 'revision': entry.value},
          ],
      };
    }
    final keys = (query['key'] as List).cast<String>();
    if (interrupted && downloaded.length == 100)
      throw const SocketException('Test interruption');
    downloaded.addAll(keys);
    return {
      'version': marker,
      'rows': [
        for (final key in keys)
          {
            'key': key,
            'revision': revisions[key],
            'record': {
              'id': ids[key],
              'kind': 'capture',
              'voucher_date': '2026-12-01',
              'category': 'sales',
              'version': int.parse(revisions[key]!),
              'credit': '25.00'
            },
          },
      ]
    };
  }

  try {
    interrupted = true;
    await expectLater(
        mirror.refresh(scope, session, fetch), throwsA(isA<SocketException>()));
    expect(downloaded.length, 100);
    expect(await mirror.read(scope, 1, 'all', ''), isNull);
    interrupted = false;
    await mirror.refresh(scope, session, fetch);
    expect(downloaded.toSet().length, 121);
    expect(downloaded.length, 121, reason: 'Reuse the 100 durably staged rows');
    expect((await mirror.read(scope, 3, 'all', ''))!['results'], hasLength(21));
    downloaded.clear();
    marker = 'delta';
    revisions['capture:4'] = '2';
    await mirror.refresh(scope, session, fetch);
    expect(downloaded, ['capture:4']);
    final third = (await mirror.read(scope, 3, 'all', ''))!['results'] as List;
    expect(third.singleWhere((row) => row['id'] == 4)['version'], 2);
  } finally {
    await mirror.forgetLedger(session, 900000001, 900000001);
  }
  debugPrint(
      'P02_MULTIPAGE 121 rows, 100 staged rows reused, 1 changed row downloaded');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
      'verified finance publication is retained on Android before first visit',
      (tester) async {
    late ({int customer, int ledger, Map<String, dynamic> row}) invoice;
    late Directory root;
    late ServerEvidence evidence;
    await tester.runAsync(() async {
      expect(Platform.isAndroid, isTrue);
      expect(AppConfig.baseUrl, 'http://127.0.0.1:19085');
      expect(AppConfig.localFinancial, isTrue);
      root = await getApplicationSupportDirectory();
      final auth = File('${root.path}/p02-authorization.json');
      final session = (jsonDecode(await auth.readAsString()) as Map)
          .cast<String, dynamic>();
      await auth.delete();
      await AppCache.init();
      await AppCache.saveSession(session);
      ApiClient.init();
      ApiClient.setToken(session['access'] as String);
      await SyncStore.instance.setWorkspace(workspace);
      ApiClient.setWorkspace(workspace);
      await verifyMultiPageResume();
      evidence = ServerEvidence();
      ApiClient.dio.interceptors.add(evidence);
      final elapsed = Stopwatch()..start();
      await CatalogueSync.finance.refreshDirectory();
      expect(evidence.interruptedSnapshots, 1);
      await CatalogueSync.finance.refreshDirectory();
      expect(evidence.requests['snapshot-start'], 1,
          reason: 'Resume the signed snapshot');
      final finance = await CatalogueSync.finance
          .readDirectory(limit: 1, offset: 0, search: '');
      expect(finance?.count, 1423);
      evidence.interruptLaterLedger = true;
      await repos.tally.syncLedgerHistory();
      expect(evidence.interruptedLedgers, 1);
      final committed = Map<int, Map<String, dynamic>>.of(evidence.headers);
      await repos.tally.syncLedgerHistory();
      expect(evidence.headers.length, 1423);
      expect(
          committed.keys
              .every((key) => identical(committed[key], evidence.headers[key])),
          isTrue);
      final initialMs = elapsed.elapsedMilliseconds;
      final initialBytes = evidence.bytes;

      await waitForController(root, 'OFFLINE');
      await expectLater(
          Socket.connect('127.0.0.1', 19085,
              timeout: const Duration(seconds: 3)),
          throwsA(isA<SocketException>()));
      var retainedRows = 0;
      var retainedDocs = 0;
      var invoices = 0;
      var itemizedDocuments = 0;
      var available = 0;
      var unavailable = 0;
      var opening = 0;
      var closing = 0;
      var maxRows = 0;
      final categories = <String, int>{};
      final sourceTypes = <String, int>{};
      final versions = <String>{};
      final itemizedVersions = <String>{};
      ({int customer, int ledger, Map<String, dynamic> row})? selected;
      for (final (customer, header)
          in evidence.headers.entries.map((e) => (e.key, e.value))) {
        final target = (await CatalogueSync.finance.retainedLedger(customer))!;
        Map<String, dynamic>? retained;
        final expected = evidence.rows[customer] ?? {};
        final seen = <String>{};
        var page = 1;
        do {
          retained = await LedgerMirror.instance
              .readHistory(target.ledger, customer, page++, 'all', '');
          expect(retained, isNotNull, reason: 'Authorized statement $customer');
          expect(retained!['summary'], header['summary']);
          expect(retained['period'], header['period']);
          expect(retained['complete'], header['complete']);
          for (final entry
              in (retained['results'] as List).cast<Map<String, dynamic>>()) {
            final key = "${entry['kind']}:${entry['id']}";
            expect(seen.add(key), isTrue);
            expect(entry, expected[key]);
            final version = entry['version'] as int;
            final document = await LedgerMirror.instance.readHistoryDocument(
                target.ledger,
                customer,
                entry['id'] as int,
                version,
                entry['kind'] as String);
            expect(document, isNotNull);
            final remote =
                evidence.documents[customer]!['$key:$version'] as Map;
            final content = Map<String, dynamic>.of(document!)
              ..removeWhere((key, value) =>
                  key.startsWith('_retained_') || key == 'available_offline');
            expect(content, remote);
            expect(content['document_version'], version);
            retainedDocs++;
            versions.add('$key:$version');
            final category = entry['category'] as String;
            categories.update(category, (n) => n + 1, ifAbsent: () => 1);
            final sourceType = content['voucher_type'] as String? ?? '';
            sourceTypes.update(sourceType, (n) => n + 1, ifAbsent: () => 1);
            if (category == 'sales') invoices++;
            if ((content['item_lines'] as List).isNotEmpty) {
              itemizedDocuments++;
              itemizedVersions.add('$key:$version');
              if (content['voucher_number'] == 'FY2627KER033') {
                selected =
                    (customer: customer, ledger: target.ledger, row: entry);
              }
            }
            if (content['source_detail_state'] == 'AVAILABLE') {
              available++;
            } else {
              unavailable++;
            }
          }
        } while (retained['next'] != null);
        expect(seen.length, (header['index'] as List).length);
        expect(seen, expected.keys.toSet());
        retainedRows += seen.length;
        if (seen.length > maxRows) maxRows = seen.length;
        final totals = retained['summary'] as Map;
        if (totals['opening'] != null) opening++;
        if (totals['closing'] != null) closing++;
      }
      expect(retainedRows, 1161);
      expect(retainedDocs, 1161);
      expect(available, 1160);
      expect(unavailable, 1);
      expect(versions.length, 1146);
      final dbPath =
          '${await cipher.getDatabasesPath()}/stockflow-directory.db';
      final storage = await File(dbPath).length();
      debugPrint('P02_BACKFILL ${jsonEncode({
            'ledgers': evidence.headers.length,
            'rows': retainedRows,
            'documents': retainedDocs,
            'originals': available,
            'unavailable': unavailable,
            'sales': invoices,
            'itemized_documents': itemizedDocuments,
            'unique_itemized_versions': itemizedVersions.length,
            'unique_versions': versions.length,
            'opening': opening,
            'closing': closing,
            'max_rows': maxRows,
            'categories': categories,
            'source_types': sourceTypes,
            'duration_ms': initialMs,
            'response_bytes': initialBytes,
            'database_bytes': storage,
          })}');
      expect(selected, isNotNull, reason: 'Original GST Sale fixture invoice');
      invoice = selected!;
      expect(
          await LedgerMirror.instance
              .readHistory(invoice.ledger, 9999999, 1, 'all', ''),
          isNull);
    });

    await tester.pumpWidget(MaterialApp(
        home: CustomerLedgerScreen(
            ledgerId: invoice.ledger, customerId: invoice.customer)));
    await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Last synced'), findsWidgets);
    await tester.pumpWidget(MaterialApp(
        home: VoucherDocumentScreen(
            ledgerId: invoice.ledger,
            customerId: invoice.customer,
            voucherId: invoice.row['id'] as int,
            version: invoice.row['version'] as int,
            kind: invoice.row['kind'] as String)));
    await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await tester.pumpAndSettle();
    expect(find.textContaining(invoice.row['voucher_number'] as String),
        findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());

    await tester.runAsync(() async {
      await waitForController(root, 'RECONNECT');
      evidence.requests.clear();
      evidence.bytes = 0;
      final elapsed = Stopwatch()..start();
      await CatalogueSync.finance.refreshDirectory();
      await repos.tally.syncLedgerHistory();
      expect(evidence.requests['delta'], 1);
      expect(evidence.requests['snapshot-start'], isNull);
      expect(evidence.requests['index'], isNull);
      expect(evidence.requests['rows'], isNull);
      expect(evidence.requests['document'], isNull);
      debugPrint('P02_INCREMENTAL ${jsonEncode({
            'duration_ms': elapsed.elapsedMilliseconds,
            'response_bytes': evidence.bytes,
            'requests': evidence.requests,
          })}');
      ApiClient.dio.interceptors.remove(evidence);
      repos.tally.clearLedgerHistoryStatus();
    });
  }, timeout: const Timeout(Duration(minutes: 30)));
}
