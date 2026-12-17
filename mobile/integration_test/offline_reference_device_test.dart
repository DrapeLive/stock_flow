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
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';
import 'package:stock_flow_admin/features/orders/local_order_draft.dart';
import 'package:stock_flow_admin/features/orders/order_create_item_screen.dart';
import 'package:stock_flow_admin/features/orders/order_create_screen.dart';
import 'package:stock_flow_admin/features/orders/order_flow_utils.dart';
import 'package:stock_flow_admin/features/profile/item_categories_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_agent_assignment_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_imported_masters_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_ui.dart';
import 'package:stock_flow_admin/models/models.dart';
import 'package:stock_flow_admin/providers.dart';

const _port = 19091;
typedef Row = Map<String, dynamic>;

class _Session extends SessionController {
  _Session(this.session);
  final Session session;
  @override
  Session build() => session;
}

class _Traffic extends Interceptor {
  final requests = <Row>[];
  final rows = <Object?>[];
  int bytes = 0;
  bool interrupt = false;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final query = options.queryParameters;
    if (options.path == '/api/sync/snapshot/' || options.path == '/api/items/sync/') {
      requests.add({...query});
    }
    if (interrupt && query['entity'] == 'transports' && query['snapshot'] != null) {
      handler.reject(DioException(requestOptions: options, type: DioExceptionType.connectionError));
    } else {
      handler.next(options);
    }
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    if (response.requestOptions.path == '/api/sync/snapshot/' ||
        response.requestOptions.path == '/api/items/sync/') {
      bytes += utf8.encode(jsonEncode(response.data)).length;
      rows.addAll(response.data['rows'] as List? ?? response.data['items'] as List? ?? []);
    }
    handler.next(response);
  }

  void reset() {
    requests.clear();
    rows.clear();
    bytes = 0;
  }
}

Future<void> _workspace(String scope) async {
  await SyncStore.instance.setWorkspace(scope);
  ApiClient.setWorkspace(scope);
}

Future<Row> _control(Directory root, String step) async {
  debugPrint('P05_CONTROL_$step');
  final response = File('${root.path}/p05-$step.json');
  for (var waits = 0; waits < 600; waits++) {
    if (await response.exists()) {
      final value = jsonDecode(await response.readAsString()) as Row;
      await response.delete();
      return value;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Timed out waiting for the isolated $step fixture.');
}

Future<void> _disconnect(Directory root) async {
  await _control(root, 'OFFLINE');
  ApiClient.dio.httpClientAdapter.close(force: true);
  ApiClient.dio.httpClientAdapter = IOHttpClientAdapter();
  await expectLater(Socket.connect('127.0.0.1', _port), throwsA(isA<SocketException>()));
}

Future<void> _check(CatalogueSync projection, Row expected) async {
  final retained = (await projection.allDirectoryRows())!;
  final actual = {for (final row in retained) '${row['id']}': row['name']};
  expect(actual, expected[projection.entity]);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Samsung retains and scopes unopened reference selectors', (tester) async {
    final traffic = _Traffic();
    final categories = CatalogueSync.itemCategories;
    final transports = CatalogueSync.transports;
    late Directory root;
    late Row config;
    late Row oracle;
    late Row agentSession;
    late Session session;
    late LocalOrderDraft draft;
    late String workspace;
    late Row updated;
    final references = [CatalogueSync.agents, CatalogueSync.ledgerGroups, ...CatalogueSync.masterReferences.values];
    await tester.runAsync(() async {
      expect(AppConfig.baseUrl, 'http://127.0.0.1:$_port');
      expect(CatalogueSync.ordersEnabled, isTrue);
      root = await getApplicationSupportDirectory();
      final seed = File('${root.path}/p05-seed.json');
      config = jsonDecode(await seed.readAsString()) as Row;
      await seed.delete();
      oracle = config['oracle'] as Row;
      workspace = oracle['workspace'] as String;
      await AppCache.init();
      if (config['phase'] == 'START') await AppCache.saveSession(config['agent'] as Row);
      ApiClient.init();
      agentSession = {
        'access': AppCache.sessionGet('access'), 'refresh': AppCache.sessionGet('refresh'),
        'user': Map<String, dynamic>.from(AppCache.sessionGet('user') as Map),
      };
      session = Session.fromJson(agentSession);
      ApiClient.setToken(session.access);
      await _workspace(workspace);
      ApiClient.dio.interceptors.add(traffic);
      final watch = Stopwatch()..start();
      if (config['phase'] == 'START') {
        await CatalogueSync.clearProtectedSession();
        await CatalogueSync.instance.clear();
        await categories.refreshDirectory();
        await _check(categories, oracle);
        traffic.interrupt = true;
        await transports.refreshDirectory();
        expect(await transports.allDirectoryRows(), isNull);
        expect(traffic.requests.where((r) => r['entity'] == transports.entity), hasLength(2));
        debugPrint('P05_INTERRUPTED ${jsonEncode({'ms': watch.elapsedMilliseconds, 'bytes': traffic.bytes})}');
        return;
      }

      await expectLater(Socket.connect('127.0.0.1', _port), throwsA(isA<SocketException>()));
      await _check(categories, oracle);
      expect(await transports.allDirectoryRows(), isNull);
      await _control(root, 'ONLINE');
      watch.reset();
      await transports.refreshDirectory();
      expect(traffic.requests.first['snapshot'], isNotNull);
      await _check(transports, oracle);
      await CatalogueSync.directory.refreshDirectory();
      await CatalogueSync.instance.synchronize(CatalogueSync.owner()!, (_) {});
      expect(await CatalogueSync.units.allDirectoryRows(), isNull);
      expect(await CatalogueSync.agents.allDirectoryRows(), isNull);
      final storage = File('${await cipher.getDatabasesPath()}/stockflow-directory.db');
      debugPrint('P05_INITIAL ${jsonEncode({'ms': watch.elapsedMilliseconds, 'bytes': traffic.bytes,
        'requests': traffic.requests.length, 'encrypted_database_bytes': await storage.length()})}');
      await _disconnect(root);
      final customer = (await CatalogueSync.directory.retainedCustomer(oracle['customer'] as int))!.row;
      draft = (await LocalOrderDraft.open(CustomerRepo.fromSelection(customer)))!;
      final product = (await draft.products(qr: oracle['qr'] as String)).single;
      final variant = product.variants.single;
      expect(variant.sizes.any((size) => size.stock > 0), isTrue);
      final options = await repos.item.sizeRanges();
      expect(options['order_creation_sizes_by_type'], isNotEmpty);
      await draft.saveItem(ItemQR(id: product.id, name: product.name, type: product.type,
          price: product.price, variants: product.variants), variant, oracle['size'] as String, 1);
      await draft.saveFields({'preferred_transport': oracle['test_transport']});
      OrderDraftSession.startLocal(draft);
      expect((await draft.items()).single.quantity, 1);
    });
    if (config['phase'] == 'START') return;

    Future<void> show(Widget widget) async {
      await tester.pumpWidget(ProviderScope(overrides: [
        sessionProvider.overrideWith(() => _Session(session)),
        connectivityProvider.overrideWith((_) => Stream.value(false)),
      ], child: MaterialApp(home: widget)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await tester.pumpAndSettle();
    }

    final offline = Stopwatch()..start();
    await show(const ItemCategoriesScreen());
    expect(find.text('P05 Category 001'), findsOneWidget);
    debugPrint('P05_CATEGORY_VISIBLE ms=${offline.elapsedMilliseconds}');
    await show(OrderCreateItemScreen(customerId: draft.customer.id, qr: oracle['qr'] as String));
    expect(find.text(oracle['size'] as String), findsWidgets);
    offline.reset();
    await show(OrderCreateScreen(customerId: draft.customer.id));
    expect(find.text('P05 Transport 001'), findsOneWidget);
    debugPrint('P05_DRAFT_VISIBLE ms=${offline.elapsedMilliseconds}');
    await tester.pumpWidget(const SizedBox());

    await tester.runAsync(() async {
      final options = Stopwatch()..start();
      expect((await repos.transport.active()).length, (oracle['transports'] as Map).length);
      debugPrint('P05_SELECTOR_READ ms=${options.elapsedMilliseconds}');
      await _control(root, 'ONLINE');
      updated = await _control(root, 'CHANGE');
      traffic.reset();
      final elapsed = Stopwatch()..start();
      await categories.refreshDirectory();
      await transports.refreshDirectory();
      await _check(categories, updated);
      await _check(transports, updated);
      expect(traffic.requests.every((r) => r['since'] != null), isTrue);
      expect(traffic.rows, hasLength(4));
      debugPrint('P05_DELTA ${jsonEncode({'ms': elapsed.elapsedMilliseconds,
        'requests': traffic.requests.length, 'bytes': traffic.bytes, 'rows': traffic.rows.length})}');
      traffic.reset();
      elapsed.reset();
      await categories.refreshDirectory();
      await transports.refreshDirectory();
      expect(traffic.requests, hasLength(2));
      expect(traffic.requests.every((r) => r['since'] != null), isTrue);
      expect(traffic.rows, isEmpty);
      debugPrint('P05_UNCHANGED ${jsonEncode({'ms': elapsed.elapsedMilliseconds, 'bytes': traffic.bytes})}');

      final admin = config['admin'] as Row;
      await AppCache.saveSession(admin);
      ApiClient.setToken(admin['access'] as String);
      session = Session.fromJson(admin);
      await _workspace(workspace);
      traffic.reset();
      elapsed.reset();
      for (final projection in references) {
        await projection.refreshDirectory();
        await _check(projection, updated);
      }
      expect(await categories.allDirectoryRows(), isNull);
      await categories.refreshDirectory();
      await transports.refreshDirectory();
      await _check(transports, updated);
      debugPrint('P05_ADMIN ${jsonEncode({'ms': elapsed.elapsedMilliseconds, 'bytes': traffic.bytes,
        'requests': traffic.requests.length, 'rows': traffic.rows.length})}');
      await CatalogueSync.directory.refreshDirectory();
      await _disconnect(root);
      expect((await repos.tally.units(preferRetained: true))['count'], (updated['tally-units'] as Map).length);
      expect((await repos.tally.indianStates()).length, greaterThan(30));
      expect((await repos.tally.connections(allowRetained: true)).single['id'], 8);
    });

    await show(const TallyImportedMastersScreen());
    expect(find.text('Imported Masters'), findsOneWidget);
    expect(find.byType(TallyErrorBox), findsNothing);
    expect(find.text('228'), findsOneWidget);
    await show(const TallyAgentAssignmentScreen());
    expect(find.text('Agent Assignment'), findsOneWidget);
    expect(find.byType(TallyErrorBox), findsNothing);
    debugPrint('P05_ADMIN_SCREENS_OFFLINE');
    await tester.pumpWidget(const SizedBox());

    await tester.runAsync(() async {
      final alternate = '${workspace.split(':').first}:dataset:16@16';
      await _workspace(alternate);
      await _check(categories, updated);
      await _check(transports, updated);
      await _check(CatalogueSync.agents, updated);
      for (final projection in references.skip(1)) {
        expect(await projection.allDirectoryRows(), isNull);
      }
      await _workspace(workspace);
      await _check(CatalogueSync.units, updated);
      await AppCache.saveSession(agentSession);
      ApiClient.setToken(agentSession['access'] as String);
      await _workspace(workspace);
      expect(await CatalogueSync.units.allDirectoryRows(), isNull);
      expect(await CatalogueSync.agents.allDirectoryRows(), isNull);
      expect((await LocalOrderDraft.open(draft.customer))!.fields['preferred_transport'], oracle['test_transport']);
      debugPrint('P05_ROLE_AND_WORKSPACE_PASS');
    });
  });
}
