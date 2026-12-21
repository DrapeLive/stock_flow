import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';

const _session = {
  'access': 'fixture-legacy-access',
  'refresh': 'fixture-legacy-refresh',
  'user': {'id': 77, 'role': 'ADMIN', 'brand_id': 18},
};
const _replacement = {
  'access': 'fixture-new-access',
  'refresh': 'fixture-new-refresh',
  'user': {'id': 78, 'role': 'AGENT', 'brand_id': 19},
};
const _secureSessionKey = 'stockflow.active-session';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory fixture;
  late Map<String, String> keychain;
  late Set<String> failures;
  Completer<void>? started;
  Completer<void>? pendingWrite;

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('stockflow-s06-');
    keychain = {};
    failures = {};
    started = null;
    pendingWrite = null;
    messenger.setMockMethodCallHandler(paths, (_) async => fixture.path);
    messenger.setMockMethodCallHandler(secure, (call) async {
      final key = call.arguments['key'] as String;
      if (failures.contains(call.method)) {
        throw PlatformException(code: 'secure-storage-unavailable');
      }
      switch (call.method) {
        case 'read':
          return keychain[key];
        case 'write':
          if (pendingWrite case final pending?) {
            started!.complete();
            await pending.future;
          }
          keychain[key] = call.arguments['value'] as String;
        case 'delete':
          keychain.remove(key);
        default:
          throw StateError('Unexpected secure storage method.');
      }
      return null;
    });
  });
  tearDown(() async {
    await Hive.close();
    messenger.setMockMethodCallHandler(paths, null);
    messenger.setMockMethodCallHandler(secure, null);
    await fixture.delete(recursive: true);
  });

  Future<void> seedLegacy() async {
    Hive.init(fixture.path);
    final session = await Hive.openBox(AppCache.sessionBoxName);
    await session.putAll(_session);
    final cache = await Hive.openBox(AppCache.cacheBoxName);
    await cache.put('logs::41', {'data': 'legacy order activity'});
    final sync = await Hive.openBox(AppCache.syncBoxName);
    await sync.put('meta', {'cursor': 911, 'workspace': '18:dataset:7@2'});
    await sync.put('customer:41', {'address': 'legacy customer address'});
    await Hive.close();
  }

  Future<void> restart() async {
    await Hive.close();
    await AppCache.init();
  }

  test('moves legacy credentials to secure storage and retains cursor only',
      () async {
    await seedLegacy();
    await AppCache.init();
    expect(AppCache.sessionGet('access'), _session['access']);
    expect(jsonDecode(keychain[_secureSessionKey]!)['refresh'],
        _session['refresh']);
    expect(AppCache.sessionBox.containsKey('refresh'), isFalse);
    expect(await AppCache.read('logs', '41'), isNull);
    expect(AppCache.syncBox.containsKey('customer:41'), isFalse);
    expect(SyncStore.instance.cursor, 911);
    expect(SyncStore.instance.workspace, '18:dataset:7@2');

    await AppCache.write('logs', '41', 'process-only order activity');
    await SyncStore.instance
        .save('customer', 41, {'address': 'process-only address'});
    await restart();
    expect(AppCache.sessionGet('access'), _session['access']);
    expect(AppCache.syncRowsBox.isEmpty, isTrue);
    expect(await AppCache.read('logs', '41'), isNull);
    expect(SyncStore.instance.cursor, 911);
    expect(File(fixture.path + '/cache.hive').existsSync(), isFalse);
    final sessionFile = File(fixture.path + '/session.hive');
    final mirrorFile = File(fixture.path + '/sync.hive');
    expect(latin1.decode(await sessionFile.readAsBytes()),
        isNot(contains(_session['refresh'])));
    expect(latin1.decode(await mirrorFile.readAsBytes()),
        isNot(contains('legacy customer address')));
  });

  test(
      'a restart after the secure write does not resurrect an older plaintext session',
      () async {
    await seedLegacy();
    keychain[_secureSessionKey] = jsonEncode(_replacement);
    await AppCache.init();
    expect(AppCache.sessionGet('access'), _replacement['access']);
    expect(AppCache.sessionBox.containsKey('access'), isFalse);
    expect(await AppCache.read('logs', '41'), isNull);
  });

  test('a keychain failure never falls back to plaintext or clears the cursor',
      () async {
    await seedLegacy();
    failures.add('write');
    await AppCache.init();
    expect(AppCache.sessionGet('access'), isNull);
    expect(AppCache.sessionBox.containsKey('access'), isFalse);
    expect(SyncStore.instance.cursor, 911);
    failures.clear();
    await restart();
    expect(AppCache.sessionGet('access'), isNull);

    await AppCache.saveSession(_replacement);
    failures.add('read');
    await restart();
    expect(AppCache.sessionGet('access'), isNull);
    expect(SyncStore.instance.cursor, 911);
    failures.clear();
    await restart();
    expect(AppCache.sessionGet('access'), _replacement['access']);
  });

  test('saved credentials cannot restore in a different backend configuration',
      () async {
    await seedLegacy();
    keychain[_secureSessionKey] = jsonEncode({
      ..._replacement,
      'origin': 'https://other-fixture.invalid',
    });
    await AppCache.init();
    expect(AppCache.sessionGet('access'), isNull);
    expect(AppCache.sessionBox.containsKey('access'), isFalse);
    expect(SyncStore.instance.cursor, 911);
  });

  test('logout fences an in-flight secure write and survives a failed deletion',
      () async {
    await AppCache.init();
    await AppCache.saveSession(_session);
    failures.add('delete');
    started = Completer<void>();
    pendingWrite = Completer<void>();
    final write = AppCache.saveSession(_replacement);
    await started!.future;
    final logout = AppCache.clearSession();
    expect(AppCache.sessionGet('access'), isNull);
    pendingWrite!.complete();
    pendingWrite = null;
    await write;
    await logout;
    var warmups = 0;
    await Hive.close();
    await AppCache.init(warmRetainedStore: () => warmups++);
    expect(AppCache.sessionGet('access'), isNull);
    expect(warmups, 0);
    failures.clear();
    await AppCache.saveSession(_replacement);
    await Hive.close();
    await AppCache.init(warmRetainedStore: () => warmups++);
    expect(AppCache.sessionGet('access'), _replacement['access']);
    expect(warmups, 1);
    expect(AppCache.sessionBox.containsKey('refresh'), isFalse);
  });

  test('compatibility results cannot publish after clearing authorization',
      () async {
    await AppCache.init();
    final reply = Completer<List<String>>();
    final request =
        AppCache.networkFirst('orders', 'scoped', () => reply.future);
    final rejected = expectLater(request, throwsStateError);
    await AppCache.clearCompatibilityData();
    reply.complete(['retired account result']);
    await rejected;
    expect(await AppCache.read('orders', 'scoped'), isNull);
    await expectLater(
      AppCache.networkFirst('orders', 'scoped', () async {
        throw DioException(
            requestOptions: RequestOptions(),
            type: DioExceptionType.connectionError);
      }),
      throwsA(isA<DioException>()),
    );
  });
}
