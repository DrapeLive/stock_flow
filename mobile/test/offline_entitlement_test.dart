import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/sync/offline_entitlement.dart';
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
        key: AppCache.sessionBox.get(key),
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
}
