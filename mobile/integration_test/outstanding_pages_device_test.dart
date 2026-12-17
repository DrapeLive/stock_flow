import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/data/repositories.dart';
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';
import 'package:stock_flow_admin/features/tally/tally_financial_panel.dart';
import 'package:stock_flow_admin/models/models.dart';
import 'package:stock_flow_admin/providers.dart';

const _customer = 27583;
const _workspace = '11:dataset:15@15';
const _port = 19087;
typedef _Row = Map<String, dynamic>;

class _FixtureSession extends SessionController {
  _FixtureSession(this.session);
  final Session session;

  @override
  Session build() => session;
}

class _Traffic extends Interceptor {
  bool interrupt = true;
  var interruptions = 0;
  final offsets = <int>[];
  final fingerprints = <String>{};
  var bodyBytes = 0;
  var requests = 0;
  var targetBytes = 0;
  var targetRequests = 0;

  bool _target(RequestOptions request) =>
      request.queryParameters['bill_customer'] == _customer;

  @override
  void onRequest(RequestOptions request, RequestInterceptorHandler handler) {
    if (_target(request) &&
        request.queryParameters['bill_after'] == 100 &&
        interrupt) {
      interrupt = false;
      interruptions++;
      handler.reject(DioException(
          requestOptions: request, type: DioExceptionType.connectionError));
      return;
    }
    handler.next(request);
  }

  @override
  void onResponse(
      Response<dynamic> response, ResponseInterceptorHandler handler) {
    final bytes =
        int.tryParse(response.headers.value('content-length') ?? '') ??
            utf8.encode(jsonEncode(response.data)).length;
    bodyBytes += bytes;
    requests++;
    if (_target(response.requestOptions)) {
      final result = response.data as Map;
      if (result['mode'] == 'bill-index') offsets.add(result['after'] as int);
      if (result['mode'] == 'bill-details') {
        for (final key in (result['details'] as Map).keys.cast<String>()) {
          expect(fingerprints.add(key), isTrue,
              reason: 'Duplicate bill download');
        }
      }
      targetBytes += bytes;
      targetRequests++;
    }
    handler.next(response);
  }

  void reset() {
    offsets.clear();
    fingerprints.clear();
    bodyBytes = requests = targetBytes = targetRequests = 0;
  }

  _Row measurements(int ms) => {
        'duration_ms': ms,
        'response_bytes': bodyBytes,
        'requests': requests,
        'bill_response_bytes': targetBytes,
        'bill_requests': targetRequests,
        'offsets': offsets,
        'downloaded_bills': fingerprints.length,
      };
}

Future<_Row> _control(Directory directory, String stage) async {
  debugPrint('P03_CONTROL_$stage');
  final file = File('${directory.path}/p03-$stage.json');
  final deadline = DateTime.now().add(const Duration(minutes: 2));
  while (!await file.exists() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  expect(await file.exists(), isTrue, reason: 'No fixture response for $stage');
  final data = jsonDecode(await file.readAsString()) as _Row;
  await file.delete();
  return data;
}

int _cents(String value) => int.parse(value.replaceAll('.', ''));

Future<Map<String, _Row>> _verify(_Row oracle) async {
  final results = <String, _Row>{};
  final aging = <String, int>{};
  final expected = {
    for (final row in (oracle['rows'] as List).cast<_Row>())
      row['bill_guid']: row,
  };
  int? page = 1;
  while (page != null) {
    final views = await repos.tally
        .retainedFinancialReport(
            workspace: _workspace,
            online: false,
            customerId: _customer,
            part: 'bills',
            page: page)
        .toList();
    final saved = views.single;
    expect(saved['count'], expected.length);
    expect(saved['_retained_at'], isA<int>());
    expect(saved['ledger_outstandings'], oracle['ledger_outstandings']);
    for (final bill in (saved['results'] as List).cast<_Row>()) {
      final key = bill['bill_guid'] as String;
      expect(results.containsKey(key), isFalse);
      expect(bill, expected[key]);
      results[key] = bill;
      if (bill['status'] == 'PENDING') {
        aging.update(bill['aging_bucket'] as String,
            (before) => before + _cents(bill['pending_amount'] as String),
            ifAbsent: () => _cents(bill['pending_amount'] as String));
      }
    }
    page = saved['next'] as int?;
  }
  expect(results.keys.toSet(), expected.keys.toSet());
  expect(
      aging,
      (oracle['aging'] as Map)
          .map((key, amount) => MapEntry(key, _cents(amount as String))));
  return results;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'verified outstanding pages survive interruption and update atomically',
      (tester) async {
    late Directory root;
    late Session session;
    late _Row initial;
    late _Traffic traffic;
    late Map<String, _Row> original;
    await tester.runAsync(() async {
      expect(AppConfig.baseUrl, 'http://127.0.0.1:$_port');
      expect(AppConfig.localFinancial, isTrue);
      root = await getApplicationSupportDirectory();
      final data = File('${root.path}/p03-seed.json');
      initial = jsonDecode(await data.readAsString()) as _Row;
      await data.delete();
      final auth = (initial.remove('session') as Map).cast<String, dynamic>();
      session = Session.fromJson(auth);
      await AppCache.init();
      await AppCache.saveSession(auth);
      ApiClient.init();
      ApiClient.setToken(session.access);
      await SyncStore.instance.setWorkspace(_workspace);
      ApiClient.setWorkspace(_workspace);
      traffic = _Traffic();
      ApiClient.dio.interceptors.add(traffic);
      final watch = Stopwatch()..start();
      await CatalogueSync.finance.refreshDirectory();
      expect(traffic.interruptions, 1);
      expect(traffic.offsets, [0, 50]);
      expect(traffic.fingerprints.length, 100);
      expect(
          await CatalogueSync.finance
              .readCustomerFinance(_customer, 'bills', 1),
          isNull);
      await CatalogueSync.finance.refreshDirectory();
      expect(traffic.offsets, [0, 50, 100, 150, 200]);
      expect(traffic.fingerprints.length, 237);
      final db =
          File('${await cipher.getDatabasesPath()}/stockflow-directory.db');
      debugPrint('P03_INITIAL ${jsonEncode({
            ...traffic.measurements(watch.elapsedMilliseconds),
            'snapshot': initial['snapshot'],
            'database_bytes': await db.length()
          })}');
      await _control(root, 'OFFLINE');
      await expectLater(
          Socket.connect('127.0.0.1', _port,
              timeout: const Duration(seconds: 3)),
          throwsA(isA<SocketException>()));
      original = await _verify(initial);
      ApiClient.setWorkspace('11:dataset:12@16');
      expect(
          await CatalogueSync.finance
              .readCustomerFinance(_customer, 'bills', 1),
          isNull);
      ApiClient.setWorkspace(_workspace);
      expect(
          await CatalogueSync.finance
              .readCustomerFinance(_customer, 'bills', 16),
          isNotNull);
    });

    await tester.pumpWidget(ProviderScope(
      overrides: [
        sessionProvider.overrideWith(() => _FixtureSession(session)),
        connectivityProvider.overrideWith((ref) => Stream.value(false)),
      ],
      child: const MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
                  child: TallyFinancialPanel(customerId: _customer)))),
    ));
    await tester.tap(find.text('Customer finances'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bills'));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await tester.pumpAndSettle();
    expect(find.textContaining('P03-'), findsWidgets);
    expect(find.textContaining('as of 2026-12-16'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());

    await tester.runAsync(() async {
      final changed = await _control(root, 'CHANGES');
      // Stop the second page during refresh and prove readers still see the
      // entire previous publication, including the last retained page.
      traffic.reset();
      traffic.interrupt = true;
      final watch = Stopwatch()..start();
      await CatalogueSync.finance.refreshDirectory();
      expect(traffic.interruptions, 2);
      await _verify(initial);
      await CatalogueSync.finance.refreshDirectory();
      expect(traffic.offsets, [0, 50, 100, 150, 200]);
      expect(traffic.fingerprints.length, 4);
      final updated = await _verify(changed);
      expect(
          original.entries.any((entry) =>
              updated[entry.key] is _Row &&
              entry.value['pending_amount'] ==
                  updated[entry.key]!['pending_amount'] &&
              entry.value['aging_bucket'] !=
                  updated[entry.key]!['aging_bucket']),
          isTrue);
      debugPrint('P03_INCREMENTAL ${jsonEncode({
            ...traffic.measurements(watch.elapsedMilliseconds),
            'snapshot': changed['snapshot'],
            'reused_bills': 233
          })}');
      traffic.reset();
      watch.reset();
      await CatalogueSync.finance.refreshDirectory();
      expect(traffic.fingerprints, isEmpty);
      expect(traffic.offsets, isEmpty);
      debugPrint(
          'P03_UNCHANGED ${jsonEncode(traffic.measurements(watch.elapsedMilliseconds))}');
      await _control(root, 'REASSIGN');
      await CatalogueSync.finance.refreshDirectory();
      expect(
          await CatalogueSync.finance
              .readCustomerFinance(_customer, 'bills', 1),
          isNull);
      ApiClient.dio.interceptors.remove(traffic);
    });
  }, timeout: const Timeout(Duration(minutes: 15)));
}
