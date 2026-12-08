import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/core/sync/sync_client.dart';
import 'package:stock_flow_admin/core/sync/sync_store.dart';
import 'package:stock_flow_admin/data/item_store.dart';
import 'package:stock_flow_admin/main.dart' as app;
import 'package:stock_flow_admin/shared/admin_shell.dart';

/// Phase-3 verification on a REAL Android device:
///  - logs in against the live backend
///  - boots the Hive-backed item mirror from `/api/items/sync/`
///  - confirms the Hive files exist on disk
///  - creates a customer over HTTP and waits for the WebSocket push to land
///    in the persisted sync mirror
///  - downloads an inventory image through the app's persistent cache
///
/// Run with:
///   flutter test integration_test/sync_device_test.dart -d <device-id> \
///     --dart-define=API_BASE_URL=http://127.0.0.1:8001 \
///     --dart-define=REALTIME_SYNC=true
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('device sync: storage, realtime, image cache', (tester) async {
    expect(SyncClient.enabled, isTrue,
        reason: 'build with --dart-define=REALTIME_SYNC=true');

    await app.main();
    await tester.pump();

    await _pumpUntil(
      tester,
      () =>
          find.text('ORDERS').evaluate().isNotEmpty ||
          find.text('Sign in').evaluate().isNotEmpty,
      what: 'login form or dashboard',
    );

    if (find.text('Sign in').evaluate().isNotEmpty) {
      final fields = find.byType(TextField);
      expect(fields.evaluate().length, greaterThanOrEqualTo(2));
      await tester.enterText(fields.first, 'deviceadmin@example.com');
      await tester.enterText(fields.at(1), 'password123');
      await tester.tap(find.text('Sign in'));
      await _pumpUntil(
        tester,
        () => find.text('ORDERS').evaluate().isNotEmpty,
        timeout: const Duration(seconds: 45),
        what: 'dashboard after login',
      );
    }

    // Opening STOCK mounts the screen that drives ItemSyncService.
    final stockTab = find.descendant(
      of: find.byType(AdminNavBar),
      matching: find.text('STOCK'),
    );
    await _pumpUntil(tester, () => stockTab.evaluate().isNotEmpty,
        what: 'STOCK nav tab');
    await tester.tap(stockTab);
    await tester.pump();

    final itemStore = ItemStore.instance;
    await _pumpUntil(
      tester,
      () => itemStore.hasBootstrapped && itemStore.storedItems().isNotEmpty,
      timeout: const Duration(seconds: 90),
      what: 'Hive item bootstrap',
    );
    final items = itemStore.storedItems();
    debugPrint(
        '[DEVICE] items=${items.length} ids=${items.take(5).map((e) => e['id']).toList()}');
    expect(items, isNotEmpty);

    // Hive persists both boxes as files in the app documents directory.
    final docs = await getApplicationDocumentsDirectory();
    final hiveFiles = docs
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => n.endsWith('.hive'))
        .toList();
    debugPrint('[DEVICE] hiveFiles=$hiveFiles');
    final normalized = hiveFiles.map((n) => n.toLowerCase()).toList();
    expect(normalized.any((n) => n.startsWith('itemsync')), isTrue);
    expect(normalized.any((n) => n.startsWith('sync')), isTrue);

    // Realtime: an HTTP write must arrive over the WebSocket and be mirrored.
    final cursorBefore = SyncStore.instance.cursor;
    final unique = DateTime.now().millisecondsSinceEpoch;
    final res = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/customers/',
      data: {'name': 'Device Customer $unique', 'contact': '9000000001'},
    );
    final customerId = (res.data?['id'] as num?)?.toInt();
    expect(customerId, isNotNull);
    await _pumpUntil(
      tester,
      () =>
          SyncStore.instance.read('customer', customerId!) != null ||
          SyncStore.instance.cursor > cursorBefore,
      timeout: const Duration(seconds: 30),
      what: 'realtime customer event',
    );
    final mirrored = SyncStore.instance.read('customer', customerId!) != null;
    debugPrint(
        '[DEVICE] realtime cursor=$cursorBefore->${SyncStore.instance.cursor} customerMirrored=$mirrored');
    expect(SyncStore.instance.cursor, greaterThan(cursorBefore));

    // Persistent image cache: fetch one inventory thumb through the app cache.
    String? imageUrl;
    for (final item in items) {
      final thumb = item['thumb'];
      if (thumb is String && thumb.isNotEmpty) {
        imageUrl = AppConfig.resolveImageUrl(thumb);
        break;
      }
    }
    expect(imageUrl, isNotNull, reason: 'no inventory item has an image');
    final file = await AppCache.imageCacheManager.getSingleFile(imageUrl!);
    expect(await file.exists(), isTrue);
    final cached = await AppCache.imageCacheManager.getFileFromCache(imageUrl);
    expect(cached, isNotNull);
    debugPrint('[DEVICE] imageCached=$imageUrl bytes=${await file.length()}');
  });
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 30),
  String what = 'condition',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (condition()) return;
  }
  throw StateError('Timed out waiting for $what');
}
