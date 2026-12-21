import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/sync/offline_entitlement.dart';
import 'package:stock_flow_admin/core/sync/sync_client.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/providers.dart';

import 'helpers.dart';

void main() {
  const start = (boot: 7, elapsed: 1000000);
  final duration = const Duration(hours: 8).inMilliseconds;
  final envelope = {
    'schema': 1,
    'origin': 'https://fixture.invalid',
    'scope': '1:2:ADMIN::0:dataset:9@3',
    'workspace': 'dataset:9@3',
    'projection': 'customer-finance',
    'device': 'fixture-install',
    'session': 'fixture-session',
    'issued_at': 2000000000,
    'expires_at': 2000000000 + duration,
    'proof': 'authenticated-response-fixture',
  };
  String? accept(Map<String, Object> data) => OfflineEntitlement.accept(
        data,
        start,
        origin: 'https://fixture.invalid',
        scope: '1:2:ADMIN::0:dataset:9@3',
        workspace: 'dataset:9@3',
        projection: 'customer-finance',
        device: 'fixture-install',
        session: 'fixture-session',
      );

  test('server deadline expires exactly on the Android elapsed clock', () {
    final saved = accept(envelope);
    int? remaining(int elapsed,
            {int boot = 7,
            String device = 'fixture-install',
            String session = 'fixture-session'}) =>
        OfflineEntitlement.remaining(saved, (boot: boot, elapsed: elapsed),
            device: device, session: session);
    expect(
        remaining(start.elapsed + const Duration(minutes: 16).inMilliseconds),
        duration - const Duration(minutes: 16).inMilliseconds);
    expect(remaining(start.elapsed + duration - 1), 1);
    expect(remaining(start.elapsed + duration), isNull);
    expect(remaining(start.elapsed - 1), isNull);
    expect(remaining(start.elapsed, boot: 8), isNull);
    expect(remaining(start.elapsed, device: 'other'), isNull);
    expect(remaining(start.elapsed, session: 'other'), isNull);
  });

  test('projection grants are checked against exact local authority', () {
    for (final key in [
      'scope',
      'workspace',
      'projection',
      'device',
      'session',
      'origin'
    ]) {
      expect(accept({...envelope, key: 'different'}), isNull, reason: key);
    }
    expect(accept({...envelope, 'schema': 2}), isNull);
    expect(accept({...envelope, 'proof': ''}), isNull);
    expect(
        accept({...envelope, 'expires_at': 2000000000 + duration + 1}), isNull);
    expect(accept({...envelope, 'expires_at': 2000000000}), isNull);
    expect(accept({...envelope, 'expires_at': 2000000001}), isNotNull);
  });

  test('version 2 survives access expiry only in its authorized publication',
      () {
    const nonce = 'request-nonce';
    const cursor = '923';
    final claims = {
      ...envelope,
      'schema': 2,
      'nonce': nonce,
      'projection_schema': 2,
      'source': 'financial-generation',
      'cursor': cursor,
      'tenant': 1,
      'user': 2,
      'role': 'ADMIN',
      'credential_generation': 3,
    };
    String? acceptV2(Map<String, Object> grant) => OfflineEntitlement.accept(
          grant,
          start,
          origin: 'https://fixture.invalid',
          scope: '1:2:ADMIN::0:dataset:9@3',
          workspace: 'dataset:9@3',
          projection: 'customer-finance',
          device: 'fixture-install',
          session: 'fixture-session',
          generation: 3,
          nonce: nonce,
          cursor: cursor,
          source: 'financial-generation',
        );
    final saved = acceptV2(claims);
    expect(saved, isNotNull);
    for (final key in [
      'nonce',
      'cursor',
      'source',
      'tenant',
      'user',
      'role',
      'credential_generation',
      'projection_schema'
    ]) {
      expect(acceptV2({...claims, key: 'wrong'}), isNull, reason: key);
    }

    int? remaining(int elapsed,
            {int generation = 3,
            String workspace = 'dataset:9@3',
            String appliedCursor = cursor,
            int boot = 7}) =>
        OfflineEntitlement.remaining(
          saved,
          (boot: boot, elapsed: elapsed),
          device: 'fixture-install',
          session: 'fixture-session',
          generation: generation,
          origin: 'https://fixture.invalid',
          scope: '1:2:ADMIN::0:dataset:9@3',
          cursor: appliedCursor,
          projection: 'customer-finance',
          workspace: workspace,
          legacyAccessRemaining: -3600000,
        );
    final during = start.elapsed + const Duration(hours: 2).inMilliseconds;
    expect(remaining(during), const Duration(hours: 6).inMilliseconds);
    expect(remaining(during, boot: 8), isNull);
    expect(remaining(during, workspace: 'dataset:9@4'), isNull);
    expect(remaining(during, generation: 4), isNull);
    expect(remaining(during, appliedCursor: '922'), isNull);
    expect(remaining(start.elapsed + duration), isNull);
    expect(remaining(start.elapsed - 1), isNull);
  });

  test(
      'pinned issuer refuses substitution and catalogue anchor rejects tampering',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const platform = MethodChannel('stockflow/offline-time');
    var verifications = 0;
    messenger.setMockMethodCallHandler(platform, (_) async {
      verifications++;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
    Map<String, String> wire(String key, String nonce) => {
          'payload': base64.encode(utf8.encode(jsonEncode({
            'schema': 2,
            'origin': 'https://fixture.invalid',
            'nonce': nonce
          }))),
          'key': key,
          'signature': 'signature',
        };
    Future<Map<String, dynamic>?> verify(Map<String, String> grant) =>
        OfflineEntitlement.verify(
          grant,
          origin: 'https://fixture.invalid',
          nonce: 'expected',
        );
    expect(await verify(wire('untrusted', 'wrong-nonce')), isNull);
    expect(await verify(wire('first-key', 'expected')), isNotNull);
    expect(await verify(wire('different-key', 'expected')), isNull);
    expect(await verify(wire('first-key', 'expected')), isNotNull);
    expect(verifications, 2);

    final sealed = await OfflineEntitlement.sealCatalogue('fixture-anchor');
    expect(await OfflineEntitlement.openCatalogue(sealed), 'fixture-anchor');
    expect(
        await OfflineEntitlement.openCatalogue(
            sealed!.replaceFirst('fixture-anchor', 'forged')),
        isNull);
    FlutterSecureStorage.setMockInitialValues({});
    expect(await OfflineEntitlement.openCatalogue(sealed), isNull);
  });

  test('shared retained reads preserve device and anchor invalidation', () async {
    const storage = FlutterSecureStorage();
    const deviceKey = 'stockflow.offline-installation';
    const anchorKey = 'stockflow.offline-catalogue-anchor';
    FlutterSecureStorage.setMockInitialValues({deviceKey: 'fixture-install'});
    final sealed = (await OfflineEntitlement.sealCatalogue('fixture-grant'))!;

    final reads = await Future.wait([
      OfflineEntitlement.readStoredGrant(sealed, sealed: true),
      OfflineEntitlement.readStoredGrant('protected-grant', sealed: false),
      OfflineEntitlement.readStoredGrant(
        sealed.replaceFirst('fixture-grant', 'forged-grant'),
        sealed: true,
      ),
    ]);
    expect(reads, [
      (grant: 'fixture-grant', device: 'fixture-install'),
      (grant: 'protected-grant', device: 'fixture-install'),
      null,
    ]);

    await storage.delete(key: anchorKey);
    expect(await OfflineEntitlement.readStoredGrant(sealed, sealed: true),
        isNull);
    expect(
      await OfflineEntitlement.readStoredGrant('protected-grant', sealed: false),
      (grant: 'protected-grant', device: 'fixture-install'),
    );
    await storage.delete(key: deviceKey);
    expect(
      await OfflineEntitlement.readStoredGrant('protected-grant', sealed: false),
      isNull,
    );
    expect(await storage.read(key: deviceKey), isNull);
  });

  test('Android grant read rejects an unavailable key without fallback',
      () async {
    FlutterSecureStorage.setMockInitialValues({
      'stockflow.offline-installation': 'fallback-install',
    });
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('stockflow/offline-material');
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'read');
      reads++;
      return {'device': 'native-install'};
    });
    final pair = await Future.wait([
      OfflineEntitlement.readStoredGrant('first', sealed: false),
      OfflineEntitlement.readStoredGrant('second', sealed: false),
    ]);
    expect(pair, [
      (grant: 'first', device: 'native-install'),
      (grant: 'second', device: 'native-install'),
    ]);
    expect(reads, 1);
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'OFFLINE_MATERIAL_UNAVAILABLE');
    });
    expect(await OfflineEntitlement.readStoredGrant('first', sealed: false),
        isNull);
  });

  testSessionWidgets('definitive sign-out hides access before cleanup finishes',
      (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const connectivity =
        MethodChannel('dev.fluttercommunity.plus/connectivity_status');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final cache =
        Directory.systemTemp.createTempSync('stockflow-signout-fixture-');
    messenger.setMockMethodCallHandler(connectivity, (_) async => null);
    messenger.setMockMethodCallHandler(paths, (_) async => cache.path);
    addTearDown(() {
      messenger.setMockMethodCallHandler(connectivity, null);
      messenger.setMockMethodCallHandler(paths, null);
    });
    await resetTestInfra();
    FlutterSecureStorage.setMockInitialValues({});
    seedAdminSession();
    await tester.runAsync(() => AppCache.saveSession({
          for (final key in ['access', 'refresh', 'user'])
            key: AppCache.sessionGet(key),
        }));
    mockPost('/api/auth/logout/');
    mockPost('/api/sync/ws-ticket/');
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      expect(container.read(sessionProvider), isNotNull);
      expect(ApiClient.hasToken, isTrue);
      final controller = container.read(sessionProvider.notifier);
      final first = controller.logout();
      expect(identical(controller.logout(), first), isTrue);
      expect(ApiClient.hasToken, isFalse);
      expect(container.read(sessionProvider), isNull);
      await first;
    });
    await tester.pump();
  });

  test('a retired profile cannot return after account replacement', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final cache = Directory.systemTemp.createTempSync('stockflow-s06-account-');
    messenger.setMockMethodCallHandler(paths, (_) async => cache.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    await resetTestInfra();
    seedAdminSession();
    final started = Completer<void>();
    final oldProfile = Completer<void>();
    final retiredRequest =
        InterceptorsWrapper(onRequest: (request, handler) async {
      if (request.path == '/api/auth/profile/' &&
          request.headers['Authorization'] == 'Bearer test-access') {
        started.complete();
        await oldProfile.future;
        handler.resolve(Response(
          requestOptions: request,
          data: {'id': 1, 'role': 'ADMIN', 'brand_id': 1},
          statusCode: 200,
        ));
        return;
      }
      handler.next(request);
    });
    ApiClient.dio.interceptors.add(retiredRequest);
    mockPost('/api/auth/logout/');
    mockGet('/api/auth/profile/',
        body: {'id': 2, 'role': 'ADMIN', 'brand_id': 2});
    mockPost('/api/auth/login/', body: {
      ...loginResponseJson(),
      'user_id': 2,
      'brand_id': 2,
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    try {
      expect(container.read(sessionProvider)?.user.id, 1);
      final controller = container.read(sessionProvider.notifier);
      await started.future.timeout(const Duration(seconds: 5));
      await SyncStore.instance.setWorkspace('1:dataset:2@1');
      await SyncStore.instance.save('customer', 77, {'id': 77});
      await controller
          .login('admin2@fixture.invalid', 'fixture-password')
          .timeout(const Duration(seconds: 5));
      oldProfile.complete();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(sessionProvider)?.user.id, 2);
      expect(AppCache.sessionGet('user')['id'], 2);
      expect(AppCache.sessionBox.containsKey('access'), isFalse);
      expect(SyncStore.instance.readList('customer'), isEmpty);
    } finally {
      if (!oldProfile.isCompleted) oldProfile.complete();
      await SyncClient.instance.stop();
    }
  });
}
