import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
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
import 'package:stock_flow_admin/features/dashboard/dashboard_screen.dart';
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';
import 'package:stock_flow_admin/features/orders/local_order_draft.dart';
import 'package:stock_flow_admin/features/orders/order_status_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_financial_archive.dart';
import 'package:stock_flow_admin/models/models.dart';
import 'package:stock_flow_admin/providers.dart';

typedef Row = Map<String, dynamic>;
const _port = 19093;
final _orders = CatalogueSync.orders;
final _archives = CatalogueSync.orderArchives;

class _Session extends SessionController {
  _Session(this.value);
  final Session value;
  @override
  Session build() => value;
}

class _Traffic extends Interceptor {
  final queries = <Row>[];
  final rows = <int>[];
  final removed = <int>[];
  int bytes = 0;
  bool interrupt = false;
  String? savedPage;

  bool tracks(RequestOptions options) =>
      options.path == '/api/sync/snapshot/' &&
      ['orders', 'order-archives'].contains(options.queryParameters['entity']);

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (tracks(options)) {
      queries.add({...options.queryParameters});
      if (interrupt && options.queryParameters['snapshot'] != null) {
        handler.reject(DioException(
            requestOptions: options, type: DioExceptionType.connectionError));
        return;
      }
    }
    handler.next(options);
  }

  @override
  void onResponse(
      Response<dynamic> response, ResponseInterceptorHandler handler) {
    if (tracks(response.requestOptions)) {
      final data = response.data as Map;
      savedPage = data['next_snapshot'] as String?;
      rows.addAll(
          (data['rows'] as List? ?? const []).map((row) => row['id'] as int));
      removed.addAll((data['removed_ids'] as List? ?? const []).cast<int>());
      bytes += utf8.encode(jsonEncode(data)).length;
    }
    handler.next(response);
  }

  void reset() {
    queries.clear();
    rows.clear();
    removed.clear();
    bytes = 0;
  }

  void report(String stage, Stopwatch time, [Row extra = const {}]) {
    debugPrint('P06_$stage ${jsonEncode({
          'ms': time.elapsedMilliseconds,
          'requests': queries.length,
          'bytes': bytes,
          'rows': rows.length,
          'removed': removed.length,
          ...extra
        })}');
  }
}

Future<Row> _control(Directory root, String step) async {
  debugPrint('P06_CONTROL_$step');
  final response = File('${root.path}/p06-$step.json');
  for (var i = 0; i < 900; i++) {
    if (await response.exists()) {
      final data = jsonDecode(await response.readAsString()) as Row;
      await response.delete();
      return data;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Fixture timed out awaiting $step.');
}

Future<void> _offline(Directory root) async {
  await _control(root, 'OFFLINE');
  ApiClient.dio.httpClientAdapter.close(force: true);
  ApiClient.dio.httpClientAdapter = IOHttpClientAdapter();
  await expectLater(
      Socket.connect('127.0.0.1', _port), throwsA(isA<SocketException>()));
}

int _cents(Object? value) => (double.parse('$value') * 100).round();

Future<void> _reconcile(CatalogueSync projection, Row oracle,
    {int? dataset}) async {
  final actual = await projection.allDirectoryRows();
  expect(actual, isNotNull);
  expect(actual!.map((row) => '${row['id']}').toSet(), oracle.keys.toSet());
  var lineCount = 0;
  var total = 0;
  final groups = <String, int>{};
  for (final row in actual) {
    final expected = oracle['${row['id']}'] as List;
    expect([row['status'], row['name'], row['order_day']],
        expected.take(3).toList());
    expect(_cents(row['line_value']), _cents(expected[3]));
    final lines = (row['items'] as List).cast<Row>();
    final actualLines = {
      for (final line in lines)
        '${line['id']}': [
          line['item_name'],
          line['quantity'],
          line['item_price'],
          line['piece_count'],
          line['packed_quantity'],
          line['size_group'],
        ]
    };
    expect(actualLines, expected[4]);
    lineCount += lines.length;
    total += _cents(row['line_value']);
    groups.update('${row['status']}', (value) => value + 1, ifAbsent: () => 1);
  }
  if (dataset == null) expect((await projection.readOrders())!.counts, groups);
  debugPrint('P06_RECONCILED ${jsonEncode({
        'entity': projection.entity,
        'orders': actual.length,
        'lines': lineCount,
        'total_minor': total,
        'statuses': groups
      })}');
}

Future<void> _setSession(Row session, String workspace) async {
  await AppCache.saveSession(session);
  ApiClient.setToken(session['access'] as String);
  await SyncStore.instance.setWorkspace(workspace);
  ApiClient.setWorkspace(workspace);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Samsung resumes and opens authorized historical orders offline',
      (tester) async {
    late Directory root;
    late Row config, initial, original;
    late Session uiSession;
    late String workspace;
    late int target;
    final traffic = _Traffic();
    await tester.runAsync(() async {
      expect(AppConfig.baseUrl, 'http://127.0.0.1:$_port');
      expect(CatalogueSync.ordersEnabled, isTrue);
      root = await getApplicationSupportDirectory();
      final seed = File('${root.path}/p06-seed.json');
      config = jsonDecode(await seed.readAsString()) as Row;
      await seed.delete();
      initial = config['oracle'] as Row;
      workspace = initial['workspace'] as String;
      target = initial['target'] as int;
      await AppCache.init();
      ApiClient.init();
      ApiClient.dio.interceptors.add(traffic);
      if (config['phase'] == 'START') {
        await CatalogueSync.clearProtectedSession();
        await _setSession(config['admin'] as Row, workspace);
        final timer = Stopwatch()..start();
        traffic.interrupt = true;
        await _orders.refreshDirectory();
        expect(traffic.rows, hasLength(25));
        expect(await _orders.readOrders(), isNull);
        expect(traffic.savedPage, isNotNull);
        await File('${root.path}/p06-checkpoint')
            .writeAsString(traffic.savedPage!, flush: true);
        traffic.report('INTERRUPTED', timer);
        return;
      }
      expect(SyncStore.instance.workspace, workspace);
      original = {
        'access': AppCache.sessionGet('access'),
        'refresh': AppCache.sessionGet('refresh'),
        'user': Map<String, dynamic>.from(AppCache.sessionGet('user') as Map)
      };
      uiSession = Session.fromJson(original);
      ApiClient.setToken(uiSession.access);
      await expectLater(
          Socket.connect('127.0.0.1', _port), throwsA(isA<SocketException>()));
      if (config['phase'] == 'COLD') {
        target = (initial['admin'] as Row)
            .keys
            .map(int.parse)
            .reduce((a, b) => a > b ? a : b);
        expect(await _orders.readOrders(page: 4), isNotNull);
        expect((await _orders.readOrderDetail(target))!.payload['notes'],
            'P06 notes 500');
        expect(
            await _archives.readOrderDetail(initial['archive_target'] as int,
                archiveDataset: 16),
            isNotNull);
        return;
      }
      expect(await _orders.readOrders(), isNull);
      await _control(root, 'ONLINE');
      ApiClient.setWorkspace(workspace);
      final timer = Stopwatch()..start();
      await _orders.refreshDirectory();
      await _archives.refreshDirectory();
      expect(traffic.queries.first['snapshot'],
          await File('${root.path}/p06-checkpoint').readAsString());
      final db =
          File('${await cipher.getDatabasesPath()}/stockflow-directory.db');
      traffic.report('INITIAL', timer, {'directory_bytes': await db.length()});
      await _reconcile(_orders, initial['admin'] as Row);
      await _reconcile(_archives, initial['archives'] as Row, dataset: 16);
      expect(await _orders.readOrderDetail(initial['archive_target'] as int),
          isNull);
      expect(
          await _archives.readOrderDetail(target, archiveDataset: 16), isNull);
      await _offline(root);
      final lookup = Stopwatch()..start();
      expect((await _orders.readOrders(page: 4))!.rows, hasLength(50));
      final pageMs = lookup.elapsedMilliseconds;
      lookup.reset();
      expect(
          (await _orders.readOrders(search: '$target'))!
              .rows
              .map((row) => row['id']),
          contains(target));
      final searchMs = lookup.elapsedMilliseconds;
      lookup.reset();
      expect((await _orders.readOrderDetail(target))!.payload['items'],
          hasLength(3));
      debugPrint('P06_LOCAL_LATENCY ${jsonEncode({
            'page_ms': pageMs,
            'search_ms': searchMs,
            'detail_ms': lookup.elapsedMilliseconds
          })}');
    });
    if (config['phase'] == 'START') return;

    Future<void> paint(Widget child) async {
      await tester.pumpWidget(ProviderScope(overrides: [
        sessionProvider.overrideWith(() => _Session(uiSession)),
        connectivityProvider.overrideWith((_) => Stream.value(false)),
      ], child: MaterialApp(home: child)));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 750)));
      await tester.pumpAndSettle();
    }

    if (config['phase'] == 'COLD') {
      await paint(OrderStatusScreen(orderId: target));
      expect(find.text('P06 notes 500'), findsOneWidget);
      expect(traffic.queries, isEmpty);
      debugPrint('P06_COMPLETED_COLD_RESTART');
      return;
    }

    await paint(OrderStatusScreen(orderId: target));
    expect(find.text('P06 notes 000'), findsOneWidget);
    expect(find.text('P06 historical rate 1'), findsWidgets);
    await paint(Scaffold(
      body: SingleChildScrollView(
        child: TallyFinancialArchive(workspace: workspace, ordersOnly: true),
      ),
    ));
    final generation =
        (await tester.runAsync(() => _archives.retainedOptions()))!;
    final archiveName = generation['generations'][0]['name'] as String;
    await tester.tap(find.text(archiveName));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pumpAndSettle();
    expect(find.textContaining('P06 archived customer'), findsOneWidget);
    await tester.tap(find.textContaining('P06 archived customer'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pumpAndSettle();
    expect(find.text('P06 notes 400'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    final exactDate = initial['admin']['$target'][2] as String;
    await tester.runAsync(() async {
      await AppCache.prefs
          .put('admin_filters', 'from=$exactDate&to=$exactDate');
      await AppCache.prefs.put('admin_search', '$target');
    });
    await paint(const DashboardScreen());
    await tester.tap(find.text('All').first);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 350)));
    await tester.pumpAndSettle();
    expect(find.text('ID #$target'), findsOneWidget);
    await tester.tap(find.text('Packed').first);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 350)));
    await tester.pumpAndSettle();
    expect(find.text('ID #$target'), findsNothing);
    await tester.tap(find.text('Dispatched').first);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 550)));
    await tester.pumpAndSettle();
    expect(find.text('ID #$target'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    debugPrint('P06_OFFLINE_SCREENS');

    await tester.runAsync(() async {
      await _control(root, 'ONLINE');
      final changed = await _control(root, 'CHANGE');
      final timer = Stopwatch()..start();
      traffic.reset();
      await _orders.refreshDirectory();
      expect(traffic.queries.every((query) => query['since'] != null), isTrue);
      expect(traffic.rows, hasLength(2));
      expect(traffic.removed, hasLength(1));
      traffic.report('INCREMENTAL', timer);
      await _reconcile(_orders, changed['admin'] as Row);
      traffic.reset();
      timer.reset();
      await _orders.refreshDirectory();
      expect(traffic.queries.single['since'], isNotNull);
      expect(traffic.rows, isEmpty);
      traffic.report('UNCHANGED', timer);

      final otherWorkspace = initial['other_workspace'] as String;
      await SyncStore.instance.setWorkspace(otherWorkspace);
      ApiClient.setWorkspace(otherWorkspace);
      expect(await _orders.readOrderDetail(target), isNull);
      expect(
          await _archives.readOrderDetail(initial['archive_target'] as int,
              archiveDataset: 16),
          isNull);
      await _setSession(config['agent'] as Row, workspace);
      expect(await _orders.readOrders(), isNull);
      expect(await _archives.retainedOptions(), isNull);
      await _orders.refreshDirectory();
      await _reconcile(_orders, changed['agent'] as Row);
      expect(
          await _orders.readOrderDetail(initial['reassignment_order'] as int),
          isNotNull);
      await CatalogueSync.directory.refreshDirectory();
      final customer = (await CatalogueSync.directory
              .retainedCustomer(initial['agent_customer'] as int))!
          .row;
      final draft =
          (await LocalOrderDraft.open(CustomerRepo.fromSelection(customer)))!;
      await CatalogueSync.instance.synchronize(CatalogueSync.owner()!, (_) {});
      final product = (await draft.products()).first;
      final variant = product.variants.first;
      await _offline(root);
      await draft.saveFields({'notes': 'P06 local draft only'});
      expect((await LocalOrderDraft.open(draft.customer))!.fields['notes'],
          'P06 local draft only');
      await draft.saveItem(
          ItemQR(
              id: product.id,
              name: product.name,
              type: product.type,
              price: product.price,
              variants: product.variants),
          variant,
          'M,L,XL',
          1);
      final attempts = <Object?>[];
      final lost = InterceptorsWrapper(onRequest: (request, handler) {
        if (request.path != '/api/orders/submit-local-draft/') {
          handler.next(request);
          return;
        }
        attempts.add(request.data['operation']);
        handler.reject(DioException(
            requestOptions: request, type: DioExceptionType.connectionError));
      });
      ApiClient.dio.interceptors.add(lost);
      final unconfirmed = throwsA(predicate(
          (error) => error.toString().contains('Submission is unconfirmed')));
      await expectLater(draft.submit(), unconfirmed);
      final reopened = (await LocalOrderDraft.open(draft.customer))!;
      expect(reopened.pending, isTrue);
      await expectLater(reopened.submit(), unconfirmed);
      expect(attempts, hasLength(2));
      expect(attempts.first, isNotNull);
      expect(attempts.last, attempts.first);
      ApiClient.dio.interceptors.remove(lost);
      debugPrint('P06_UNCONFIRMED_SUBMISSION_PROTECTED');
      await _control(root, 'ONLINE');
      await _setSession(config['other'] as Row, workspace);
      await _orders.refreshDirectory();
      await _reconcile(_orders, changed['other'] as Row);
      expect(
          await _orders.readOrderDetail(initial['reassignment_order'] as int),
          isNull);
      expect(await LocalOrderDraft.open(draft.customer), isNull);
      await _setSession(original, workspace);
      expect(await _orders.readOrderDetail(target), isNotNull);
      debugPrint('P06_ROLE_AND_WORKSPACE_PASS');
    });
  });
}
