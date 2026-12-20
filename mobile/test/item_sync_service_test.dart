import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/features/items/catalogue_image_cache.dart';
import 'package:stock_flow_admin/features/items/item_sync_service.dart';
import 'package:stock_flow_admin/data/item_store.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
  });

  test('image prefetch uses the authorized media origin and immutable URLs', () {
    final origin = Uri.parse(ApiClient.dio.options.baseUrl).origin;
    final path = '$origin/media/variant/2f8a62b4.jpg';
    expect(ItemSyncService.productPrefetchUrl(path), path);
    expect(ItemSyncService.productPrefetchUrl('$origin/media/variant/4e480c61.jpg'),
        isNot(path));
    expect(ItemSyncService.productPrefetchUrl('$origin/api/auth/profile/'), isNull);
    expect(ItemSyncService.productPrefetchUrl('https://unexpected.invalid/media/a.jpg'),
        isNull);
    expect(ItemSyncService.productPrefetchUrl('https://user:secret@unexpected.invalid/media/a.jpg'),
        isNull);
  });

  test('resuming retries paused photo lookups without waiting for sync', () {
    final service = ItemSyncService.instance;
    final cache = CatalogueImageCache.instance;
    service.didChangeAppLifecycleState(AppLifecycleState.paused);
    final pausedRevision = cache.accessRevision.value;
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(cache.accessRevision.value, pausedRevision + 1);
  }, skip: !AppConfig.localCatalogue);

  test('service completes a bootstrap+verify round in real async', () async {
    seedAdminSession();
    seedItemStore([stockEntryJson()]);
    mockItemSync(items: [stockEntryJson()]);

    await ItemSyncService.instance.trigger().timeout(const Duration(seconds: 10));

    expect(ItemSyncService.instance.lastError.value, isNull);
    expect(ItemSyncService.instance.syncing.value, isFalse);
    expect(ItemStore.instance.hasBootstrapped, isTrue);
    expect(ItemStore.instance.entries(), hasLength(1));
    expect(ItemStore.instance.entries().first.name, 'ITEM-A');
    // boxes are a side effect of seeding; assert via store instead
    expect(AppCache.itemSyncBox.isNotEmpty, isTrue);
  });
}
