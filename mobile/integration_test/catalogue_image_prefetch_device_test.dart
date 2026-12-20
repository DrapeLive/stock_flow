import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';
import 'package:stock_flow_admin/data/catalogue_database.dart';
import 'package:stock_flow_admin/features/items/catalogue_image_cache.dart';
import 'package:stock_flow_admin/features/items/catalogue_sync.dart';
import 'package:stock_flow_admin/features/items/item_sync_service.dart';
import 'package:stock_flow_admin/models/models.dart';
import 'package:stock_flow_admin/providers.dart';
import 'package:stock_flow_admin/shared/widgets.dart';

const _port = 19089;
final _cache = CatalogueImageCache.instance;
final _store = CatalogueDatabase.instance;
final _sync = ItemSyncService.instance;

class _Traffic extends Interceptor {
  final requests = <String>[];
  var bytes = 0;
  String? failOnce;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final url = options.uri.toString();
    requests.add(url);
    if (failOnce == url) {
      failOnce = null;
      handler.reject(DioException(
          requestOptions: options, type: DioExceptionType.receiveTimeout));
      return;
    }
    handler.next(options);
  }

  void reset() {
    bytes = 0;
    requests.clear();
  }
}

class _FixtureSession extends SessionController {
  _FixtureSession(this.session);
  final Session session;
  @override
  Session build() => session;
}

Future<CatalogueRow> _read(File file) async =>
    jsonDecode(await file.readAsString()) as CatalogueRow;

Future<CatalogueRow> _control(Directory root, String phase) async {
  debugPrint('P04_CONTROL_$phase');
  final ack = File('${root.path}/p04-$phase.json');
  await _until(ack.exists);
  final result = await _read(ack);
  await ack.delete();
  return result;
}

Future<void> _until(Future<bool> Function() ready) async {
  final deadline = DateTime.now().add(const Duration(minutes: 2));
  while (DateTime.now().isBefore(deadline)) {
    if (await ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 75));
  }
  fail('The fixture did not reach the expected state.');
}

Map<String, dynamic> _bodies(CatalogueRow oracle) =>
    (oracle['bodies'] as Map).cast<String, dynamic>();

File _file(Directory root, String owner, String url) => File(
    '${root.path}/catalogue-images/${CatalogueImageCache.fileKey(owner, url)}');

Future<Set<String>> _retained(
    Directory root, String owner, CatalogueRow oracle) async {
  final saved = <String>{};
  for (final url in _bodies(oracle).keys) {
    if (await _file(root, owner, url).exists()) saved.add(url);
  }
  return saved;
}

Future<void> _verify(Directory root, String owner, CatalogueRow oracle) async {
  final expected = _bodies(oracle);
  final state = (await _store.state(owner))!;
  final urls = await _store.imageUrls(owner, state['slot'] as int, '', 1000);
  expect(urls.toSet(),
      {...expected.keys, ...(oracle['missing'] as List).cast<String>()});
  final products = await _store.read(owner, limit: 200);
  expect(products!.rows.map((row) => row['id']).toSet(),
      (oracle['products'] as List).map((row) => row['id']).toSet());
  for (final entry in expected.entries) {
    final file = _file(root, owner, entry.key);
    final version = (await _store.imageVersion(owner, entry.key))!;
    expect(version['hash'], entry.value['hash']);
    expect(await file.length(), entry.value['bytes']);
    expect((await sha256.bind(file.openRead()).first).toString(),
        entry.value['hash']);
  }
  for (final url in (oracle['missing'] as List).cast<String>()) {
    expect(await _file(root, owner, url).exists(), isFalse);
    expect((await _store.imageVersion(owner, url))?['hash'], isNull);
  }
}

Future<void> _syncImages() async {
  await _sync.trigger(force: true);
  expect(_sync.lastError.value, isNull);
  await _cache.waitForIdle();
}

Future<int> _paint(WidgetTester tester, List<String> urls) async {
  final stopwatch = Stopwatch()..start();
  await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Center(
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
    for (final url in urls)
      SizedBox(width: 95, height: 95, child: AppImage(url)),
  ])))));
  for (var i = 0; i < 60; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump();
    final painted = find
        .byType(RawImage)
        .evaluate()
        .where((element) => (element.widget as RawImage).image != null)
        .length;
    if (painted == urls.length) {
      await tester.pumpWidget(const SizedBox.shrink());
      return stopwatch.elapsedMilliseconds;
    }
  }
  fail('The retained image did not render.');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
      'native product image prefetch retains and isolates exact versions',
      (tester) async {
    late Directory root;
    late CatalogueRow fixture;
    late CatalogueRow oracle;
    late String owner;
    late String phase;
    final traffic = _Traffic();
    var watch = Stopwatch();
    final protectedUrls = <String>{};
    await tester.runAsync(() async {
      expect(AppConfig.baseUrl, 'http://127.0.0.1:$_port');
      expect(CatalogueImageCache.enabled, isTrue);
      root = await getApplicationSupportDirectory();
      final input = File('${root.path}/p04-seed.json');
      fixture = await _read(input);
      await input.delete();
      phase = fixture['phase'] as String;
      oracle = fixture['oracle'] as CatalogueRow;
      await AppCache.init();
      if (phase == 'START')
        await AppCache.saveSession(fixture['original'] as CatalogueRow);
      ApiClient.init();
      ApiClient.setToken(AppCache.sessionGet('access') as String);
      owner = CatalogueSync.owner()!;
      _cache.mediaClient.interceptors.add(traffic);
      _cache.onTransferredBytes = (bytes) => traffic.bytes += bytes;
      _sync.attach();
      watch = Stopwatch()..start();
      if (phase == 'START') {
        await _sync.trigger(force: true);
        await _until(
            () async => (await _retained(root, owner, oracle)).length >= 24);
        final warm = Stopwatch()..start();
        final saved = (await _store.read(owner, limit: 80))!;
        final warmMs = warm.elapsedMilliseconds;
        final row = saved.rows.first;
        final variant = (row['variants'] as List).first;
        warm.reset();
        expect(
            (await _store.read(owner, qr: variant['qr_code'] as String))!
                .rows
                .single['id'],
            row['id']);
        final qrMs = warm.elapsedMilliseconds;
        await _control(root, 'INTERRUPT');
        await _sync.stopImagePrefetch();
        final partial = await _retained(root, owner, oracle);
        expect(
            partial.length, inInclusiveRange(24, _bodies(oracle).length - 1));
        final resumeFile = File('${root.path}/p04-resume.json');
        await resumeFile.writeAsString(jsonEncode(partial.toList()),
            flush: true);
        debugPrint('P04_INTERRUPTED ${jsonEncode({
              'retained': partial.length,
              'duration_ms': watch.elapsedMilliseconds,
              'requests': traffic.requests.length,
              'body_bytes': traffic.bytes,
              'catalogue_browse_ms': warmMs,
              'qr_lookup_ms': qrMs,
            })}');
      } else {
        await expectLater(
            Socket.connect('127.0.0.1', _port,
                timeout: const Duration(seconds: 2)),
            throwsA(isA<SocketException>()));
        final saved = File('${root.path}/p04-resume.json');
        protectedUrls.addAll(
            (jsonDecode(await saved.readAsString()) as List).cast<String>());
        expect(await _retained(root, owner, oracle), protectedUrls);
      }
    });

    if (phase == 'START') {
      _sync.detach();
      return;
    }

    final coldMs = await _paint(tester, protectedUrls.take(2).toList());
    late List<String> unopened;
    await tester.runAsync(() async {
      expect(traffic.requests, isEmpty);
      await _control(root, 'ONLINE');
      final resume = Stopwatch()..start();
      await _syncImages();
      expect(_cache.coverage.value?.retained, _bodies(oracle).length);
      expect(_cache.coverage.value?.unavailable,
          (oracle['missing'] as List).length);
      expect(_cache.coverage.value?.failed, 0);
      expect(protectedUrls.intersection(traffic.requests.toSet()), isEmpty);
      await _verify(root, owner, oracle);
      final directory = Directory('${root.path}/catalogue-images');
      var disk = 0;
      await for (final entry in directory.list()) {
        if (entry is File) disk += await entry.length();
      }
      debugPrint('P04_INITIAL_COMPLETE ${jsonEncode({
            'products': (oracle['products'] as List).length,
            'coverage': _cache.coverage.value.toString(),
            'resume_ms': resume.elapsedMilliseconds,
            'resume_requests': traffic.requests.length,
            'resume_bytes': traffic.bytes,
            'disk_bytes': disk,
            'cold_offline_render_ms': coldMs,
          })}');
      final product = (oracle['products'] as List).firstWhere((row) {
        final variants = row['variants'] as List;
        return variants.length >= 2 &&
            variants.take(2).every((v) =>
                _bodies(oracle).containsKey(v['image']) &&
                !protectedUrls.contains(v['image']));
      });
      unopened = [
        for (final v in (product['variants'] as List).take(2))
          v['image'] as String
      ];
      await _control(root, 'OFFLINE');
      traffic.reset();
    });
    final offlineMs = await _paint(tester, unopened);
    await tester.runAsync(() async {
      expect(traffic.requests, isEmpty);
      for (final url in unopened) {
        expect(_cache.retainedPhoto(owner, [url]), isNotNull);
      }
      debugPrint('P04_PREVIOUSLY_UNOPENED ${jsonEncode({
            'render_ms': offlineMs,
            'images': unopened.length
          })}');
      final changed = await _control(root, 'REPLACE');
      final replaced = _bodies(changed)
          .keys
          .toSet()
          .difference(_bodies(oracle).keys.toSet())
          .single;
      final obsolete = _bodies(oracle)
          .keys
          .toSet()
          .difference(_bodies(changed).keys.toSet())
          .single;
      watch = Stopwatch()..start();
      await _syncImages();
      expect(traffic.requests, [replaced]);
      expect(traffic.bytes, _bodies(changed)[replaced]['bytes']);
      expect(await _file(root, owner, obsolete).exists(), isFalse);
      expect(_cache.retainedPhoto(owner, [obsolete]), isNull);
      expect(await _cache.visible(obsolete), isNull);
      await _verify(root, owner, changed);
      debugPrint('P04_REPLACED ${jsonEncode({
            'ms': watch.elapsedMilliseconds,
            'requests': traffic.requests.length,
            'bytes': traffic.bytes
          })}');
      final modified = await _control(root, 'ADD_REMOVE');
      final added = _bodies(modified)
          .keys
          .toSet()
          .difference(_bodies(changed).keys.toSet())
          .single;
      final removed = _bodies(changed)
          .keys
          .toSet()
          .difference(_bodies(modified).keys.toSet())
          .single;
      traffic.reset();
      _cache.storageProbe = () async => 0;
      await _syncImages();
      expect(_cache.coverage.value?.lowStorage, isTrue);
      expect(_cache.coverage.value?.failed, 1);
      expect(traffic.requests, isEmpty);
      expect(await _file(root, owner, removed).exists(), isFalse);
      _cache.storageProbe = null;
      traffic.failOnce = added;
      await _syncImages();
      expect(_cache.coverage.value?.failed, 1);
      expect(_cache.coverage.value?.lowStorage, isFalse);
      expect(traffic.bytes, 0);
      traffic.reset();
      watch = Stopwatch()..start();
      await _syncImages();
      expect(traffic.requests, [added]);
      expect(await _file(root, owner, removed).exists(), isFalse);
      await _verify(root, owner, modified);
      debugPrint('P04_ADD_REMOVE ${jsonEncode({
            'ms': watch.elapsedMilliseconds,
            'requests': traffic.requests.length,
            'bytes': traffic.bytes
          })}');
      traffic.reset();
      final checkpoint = (await _store.state(owner))!;
      await _store.write(owner, checkpoint['slot'] as int, [], [],
          current: () => true,
          previous: checkpoint['cursor'] as String,
          checkpoint: {...checkpoint, 'expires_at': 0});
      expect(await _cache.visible(added), isNull);
      expect(await _file(root, owner, added).exists(), isTrue);
      watch = Stopwatch()..start();
      await _syncImages();
      expect((await _store.state(owner))!['cursor'], checkpoint['cursor']);
      expect(traffic.requests, isEmpty);
      debugPrint('P04_UNCHANGED ${jsonEncode({
            'ms': watch.elapsedMilliseconds,
            'requests': traffic.requests.length
          })}');
      final revoked = await _control(root, 'REVOKE');
      _cache.suspendAuthorization();
      await _syncImages();
      final denied = _bodies(modified)
          .keys
          .toSet()
          .difference(_bodies(revoked).keys.toSet());
      expect(denied.length, 3);
      for (final url in denied) {
        expect(await _cache.visible(url), isNull);
        expect(await _file(root, owner, url).exists(), isFalse);
      }
      await _verify(root, owner, revoked);
      await _cache.stop();
      final previous = AppCache.sessionGet('access');
      final other = fixture['other'] as CatalogueRow;
      await AppCache.saveSession(other);
      ApiClient.setToken(other['access'] as String);
      expect(await _cache.visible(added), isNull);
      await _syncImages();
      final otherOwner = CatalogueSync.owner()!;
      expect(otherOwner, isNot(owner));
      expect(await _cache.visible(added), isNull);
      await _verify(
          root, otherOwner, fixture['other_projection'] as CatalogueRow);
      expect(AppCache.sessionGet('access'), isNot(previous));
      final provider = ProviderContainer(overrides: [
        sessionProvider
            .overrideWith(() => _FixtureSession(Session.fromJson(other))),
      ]);
      await provider.read(sessionProvider.notifier).logout();
      provider.dispose();
      expect(
          await Directory('${root.path}/catalogue-images').exists(), isFalse);
      expect(await _cache.visible(added), isNull);
      debugPrint(
          'P04_AUTHORIZATION reassignment, other account, and logout passed');
    });
  }, timeout: const Timeout(Duration(minutes: 15)));
}
