import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/api/api_client.dart';
import '../../core/cache/app_cache.dart';
import '../../core/config/app_config.dart';
import '../../data/catalogue_database.dart';
import 'catalogue_sync.dart';

typedef ImageCoverage = ({
  int authorized,
  int retained,
  int unavailable,
  int failed,
  bool lowStorage,
  int bytes,
});

enum _State { ready, unavailable, failed, lowStorage }

typedef _Result = ({_State state, File? file, int bytes});

class _ImageJob {
  _ImageJob(this.owner, this.url, this.epoch);
  final String owner;
  final String url;
  final int epoch;
  final done = Completer<_Result>();
}

/// Retains the display versions from the committed catalogue in app-private
/// storage. The temporary browsing cache can still evict its own entries.
class CatalogueImageCache {
  CatalogueImageCache._();
  static final instance = CatalogueImageCache._();
  static bool get enabled =>
      AppConfig.localCatalogue &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;
  static const _channel = MethodChannel('stockflow/image-storage');
  static const _failed = (state: _State.failed, file: null, bytes: 0);
  static const _low = (state: _State.lowStorage, file: null, bytes: 0);
  static const _missing = (state: _State.unavailable, file: null, bytes: 0);
  static const _extensions = {
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/gif'
  };
  final _store = CatalogueDatabase.instance;
  final _media = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 6),
    receiveTimeout: const Duration(seconds: 12),
    followRedirects: false,
  ));
  final coverage = ValueNotifier<ImageCoverage?>(null);
  final accessRevision = ValueNotifier<int>(0);
  final _savedPhotos = StreamController<(String, String)>.broadcast();
  Stream<(String, String)> get savedPhotos => _savedPhotos.stream;
  final _visible = Queue<_ImageJob>();
  final _background = Queue<_ImageJob>();
  final _jobs = <(String, String), _ImageJob>{};
  var _active = 0;
  var _visibleBurst = 0;
  var _epoch = 0;
  var _cancel = CancelToken();
  Future<void>? _scan;
  String? _pendingOwner;
  String? _blockedOwner;
  (String, int)? _authorizedImages;
  (String, int)? _scannedImages;
  DateTime? _retryImagesAt;
  Timer? _expiry;
  int? _deadline;

  @visibleForTesting
  Future<int> Function()? storageProbe;

  @visibleForTesting
  Dio get mediaClient => _media;

  @visibleForTesting
  void Function(int bytes)? onTransferredBytes;

  @visibleForTesting
  Future<void> waitForIdle() async {
    while (_scan != null) {
      await _scan;
    }
  }

  Future<Directory> _directory() async => Directory(
      '${(await getApplicationSupportDirectory()).path}/catalogue-images');

  static String fileKey(String owner, String url) =>
      sha256.convert(utf8.encode(jsonEncode([owner, url]))).toString();

  bool _current(String owner, int epoch) =>
      epoch == _epoch &&
      _blockedOwner != owner &&
      CatalogueSync.retainedOwner() == owner;

  void suspendAuthorization() {
    _blockedOwner = CatalogueSync.retainedOwner();
    unawaited(stop());
  }

  void _lease(int deadline) {
    if (_deadline == deadline) return;
    final wasExpired = _deadline == null ||
        _deadline! <= DateTime.now().millisecondsSinceEpoch;
    _deadline = deadline;
    _expiry?.cancel();
    _expiry = Timer(
        DateTime.fromMillisecondsSinceEpoch(deadline)
            .difference(DateTime.now()), () {
      coverage.value = null;
      accessRevision.value++;
    });
    if (wasExpired) accessRevision.value++;
  }

  void schedule(String owner) {
    if (!enabled) return;
    if (_blockedOwner == owner) {
      _blockedOwner = null;
      accessRevision.value++;
    }
    _pendingOwner = owner;
    _scan ??= _drainScans().whenComplete(() {
      _scan = null;
      final pending = _pendingOwner;
      if (pending != null) schedule(pending);
    });
  }

  Future<void> _drainScans() async {
    while (_pendingOwner != null) {
      final owner = _pendingOwner!;
      _pendingOwner = null;
      try {
        await _prefetch(owner, _epoch);
      } catch (_) {
        // The next authorized catalogue pass will retry any unfinished files.
      }
    }
  }

  Future<void> _prefetch(String owner, int epoch) async {
    final state = await _store.state(owner);
    final deadline = await _store.offlineDeadline(owner);
    if (!_current(owner, epoch) || state == null || deadline == null) return;
    final slot = state['slot'] as int;
    final previousCoverage = coverage.value;
    final authorization = (owner, state['image_revision'] as int);
    _lease(deadline);
    if (_authorizedImages != authorization) {
      _authorizedImages = authorization;
      coverage.value = null;
      accessRevision.value++;
    }
    // Stock-only deltas advance the catalogue cursor without changing any
    // image references. Reuse the last census for the same image revision.
    final retryAt = _retryImagesAt;
    if (_scannedImages == authorization && coverage.value != null &&
        (retryAt == null || DateTime.now().isBefore(retryAt))) {
      return;
    }
    bool sameImages(Map<String, Object?>? latest) =>
        latest?['slot'] == slot && latest?['image_revision'] == authorization.$2;
    await _prune(owner, slot, epoch);
    var after = '';
    var retained = 0;
    var unavailable = 0;
    var failed = 0;
    var bytes = 0;
    var low = false;
    while (_current(owner, epoch)) {
      final latest = await _store.state(owner);
      if (!sameImages(latest)) return;
      final urls = await _store.imageUrls(owner, slot, after, 64);
      if (urls.isEmpty) break;
      for (final url in urls) {
        final result = await _obtain(owner, url, epoch, foreground: false);
        switch (result.state) {
          case _State.ready:
            retained++;
            bytes += result.bytes;
          case _State.unavailable:
            unavailable++;
          case _State.lowStorage:
            low = true;
            failed++;
          case _State.failed:
            failed++;
        }
        if (!_current(owner, epoch)) return;
      }
      after = urls.last;
    }
    final latest = await _store.state(owner);
    if (!_current(owner, epoch) ||
        !sameImages(latest) ||
        await _store.offlineDeadline(owner) == null || !_current(owner, epoch)) {
      return;
    }
    coverage.value = (
      authorized: retained + unavailable + failed,
      retained: retained,
      unavailable: unavailable,
      failed: failed,
      lowStorage: low,
      bytes: bytes
    );
    if (previousCoverage != null && previousCoverage.failed > failed) {
      accessRevision.value++;
    }
    _scannedImages = authorization;
    _retryImagesAt = failed > 0
        ? DateTime.now().add(const Duration(minutes: 1))
        : unavailable > 0 ? DateTime.now().add(const Duration(minutes: 30)) : null;
  }

  Future<void> _prune(String owner, int slot, int epoch) async {
    final root = await _directory();
    while (_current(owner, epoch)) {
      if ((await _store.state(owner))?['slot'] != slot) return;
      final urls = await _store.obsoleteImages(owner, slot, 64);
      if (urls.isEmpty) return;
      for (final url in urls) {
        if (!_current(owner, epoch) ||
            await _store.imageDeadline(owner, url) != null) return;
        final file = File('${root.path}/${fileKey(owner, url)}');
        if (await file.exists()) await file.delete();
        await _store.forgetImageVersions(owner, url);
      }
    }
  }

  Future<({File file, int deadline})?> visible(String url) async {
    if (!enabled ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return null;
    }
    final owner = CatalogueSync.retainedOwner();
    if (owner == null) return null;
    final epoch = _epoch;
    final before = await _store.imageDeadline(owner, url);
    if (before == null || !_current(owner, epoch)) return null;
    _lease(before);
    final directory = await _directory();
    final cached = File('${directory.path}/${fileKey(owner, url)}');
    final version = await _store.imageVersion(owner, url);
    // A stored thumbnail can render immediately while both download slots
    // are busy. It still has to belong to the current authorized projection.
    if (version?['hash'] is String &&
        await cached.exists() && await cached.length() == version?['bytes']) {
      final deadline = await _store.imageDeadline(owner, url);
      return deadline != null && _current(owner, epoch)
          ? (file: cached, deadline: deadline)
          : null;
    }
    final result = await _obtain(owner, url, epoch, foreground: true);
    final deadline = await _store.imageDeadline(owner, url);
    final file = result.file;
    return file != null && deadline != null && _current(owner, epoch)
        ? (file: file, deadline: deadline)
        : null;
  }

  Future<_Result> _obtain(String owner, String url, int epoch,
      {required bool foreground}) {
    if (!_current(owner, epoch)) return Future.value(_failed);
    final key = (owner, url);
    final existing = _jobs[key];
    if (existing != null && existing.epoch == epoch) {
      if (foreground && _background.remove(existing))
        _visible.addFirst(existing);
      return existing.done.future;
    }
    final job = _jobs[key] = _ImageJob(owner, url, epoch);
    (foreground ? _visible : _background).addLast(job);
    _dispatch();
    return job.done.future;
  }

  void _dispatch() {
    while (_active < 2 && (_visible.isNotEmpty || _background.isNotEmpty)) {
      final foreground =
          _visible.isNotEmpty && (_background.isEmpty || _visibleBurst < 3);
      final job = (foreground ? _visible : _background).removeFirst();
      _visibleBurst = foreground ? _visibleBurst + 1 : 0;
      _active++;
      unawaited(
          _download(job, _cancel).then(job.done.complete).whenComplete(() {
        final key = (job.owner, job.url);
        if (identical(_jobs[key], job)) _jobs.remove(key);
        _active--;
        _dispatch();
      }));
    }
  }

  Future<_Result> _download(_ImageJob job, CancelToken cancel) async {
    final (owner, url) = (job.owner, job.url);
    Future<bool> allowed() async =>
        _current(owner, job.epoch) &&
        await _store.imageDeadline(owner, url) != null &&
        _current(owner, job.epoch);
    int validBytes(File file) => file.existsSync() ? file.lengthSync() : 0;
    File? temp;
    try {
      if (!await allowed() ||
          AppConfig.catalogueImageUrl(url, ApiClient.dio.options.baseUrl) ==
              null) {
        return _failed;
      }
      final directory = await _directory();
      final file = File('${directory.path}/${fileKey(owner, url)}');
      final version = await _store.imageVersion(owner, url);
      final size = validBytes(file);
      if (size > 0 && (version == null || version['bytes'] == size)) {
        if (version == null) {
          final digest = await sha256.bind(file.openRead()).first;
          if (!await allowed()) return _failed;
          await _store.saveImageVersion(owner, url, digest.toString(), size);
        }
        return (state: _State.ready, file: file, bytes: size);
      }
      if (version?['hash'] == null &&
          version != null &&
          DateTime.now().millisecondsSinceEpoch -
                  (version['checked_at'] as int) <
              const Duration(minutes: 30).inMilliseconds) return _missing;

      final free = await (storageProbe?.call() ??
          _channel
              .invokeMethod<int>('availableBytes')
              .then((value) => value ?? 0));
      if (free <= 0) return _low;
      Stream<List<int>> source;
      int? contentLength;
      final legacy = await AppCache.imageCacheManager.getFileFromCache(url);
      var downloaded = false;
      if (legacy != null && validBytes(legacy.file) > 0) {
        contentLength = validBytes(legacy.file);
        source = legacy.file.openRead();
      } else {
        downloaded = true;
        final headers = await ApiClient.catalogueImageHeaders(url);
        if (!await allowed()) return _failed;
        final response = await _media.get<ResponseBody>(url,
            cancelToken: cancel,
            options: Options(
                headers: headers,
                responseType: ResponseType.stream,
                validateStatus: (status) =>
                    status == 200 || status == 404 || status == 410));
        if (response.statusCode == 404 || response.statusCode == 410) {
          await response.data?.stream.listen(null).cancel();
          if (await allowed())
            await _store.saveImageVersion(owner, url, null, 0);
          return _missing;
        }
        final mime =
            response.headers.value(Headers.contentTypeHeader)?.split(';').first;
        if (!_extensions.contains(mime) || response.data == null) {
          await response.data?.stream.listen(null).cancel();
          return _failed;
        }
        if (response.headers.value('content-encoding') == null) {
          contentLength =
              int.tryParse(response.headers.value('content-length') ?? '');
        }
        source = response.data!.stream;
      }
      if (contentLength != null && contentLength > free) {
        await source.listen(null).cancel();
        return _low;
      }
      await directory.create(recursive: true);
      temp = File('${file.path}.part-${job.epoch}');
      var received = 0;
      final sink = temp.openWrite();
      try {
        await sink.addStream(source.map((chunk) {
          if (!_current(owner, job.epoch))
            throw StateError('Catalogue changed.');
          received += chunk.length;
          if (downloaded) onTransferredBytes?.call(chunk.length);
          if (received > free)
            throw const FileSystemException('Insufficient storage');
          return chunk;
        }));
      } finally {
        await sink.close();
      }
      if (received == 0 ||
          (contentLength != null && received != contentLength) ||
          !await allowed() ||
          !await _hasImageHeader(temp)) return _failed;
      final digest = await sha256.bind(temp.openRead()).first;
      if (!await allowed()) return _failed;
      await temp.rename(file.path);
      await _store.saveImageVersion(owner, url, digest.toString(), received);
      if (_current(owner, job.epoch)) _savedPhotos.add((owner, url));
      return (state: _State.ready, file: file, bytes: received);
    } on FileSystemException catch (error) {
      return error.osError?.errorCode == 28 ||
              error.message == 'Insufficient storage'
          ? _low
          : _failed;
    } catch (_) {
      return _failed;
    } finally {
      try {
        if (temp != null && await temp.exists()) await temp.delete();
      } on FileSystemException {
        // The next attempt replaces an unfinished file.
      }
    }
  }

  Future<bool> _hasImageHeader(File file) async {
    final input = await file.open();
    try {
      final header = await input.read(12);
      if (header.length < 12) return false;
      return (header[0] == 0xff && header[1] == 0xd8) ||
          listEquals(header.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]) ||
          String.fromCharCodes(header.take(6)).startsWith('GIF8') ||
          (String.fromCharCodes(header.take(4)) == 'RIFF' &&
              String.fromCharCodes(header.skip(8)) == 'WEBP');
    } finally {
      await input.close();
    }
  }

  Future<void> stop() async {
    _epoch++;
    _pendingOwner = null;
    _cancel.cancel();
    _cancel = CancelToken();
    _scannedImages = null;
    _retryImagesAt = null;
    _authorizedImages = null;
    _expiry?.cancel();
    _deadline = null;
    coverage.value = null;
    accessRevision.value++;
    final pending = [for (final job in _jobs.values) job.done.future];
    for (final queue in [_visible, _background]) {
      while (queue.isNotEmpty) {
        final job = queue.removeFirst();
        final key = (job.owner, job.url);
        if (identical(_jobs[key], job)) _jobs.remove(key);
        job.done.complete(_failed);
      }
    }
    await Future.wait(pending);
    await _scan;
  }

  Future<void> purge() async {
    await stop();
    final directory = await _directory();
    if (await directory.exists()) await directory.delete(recursive: true);
    await _store.forgetImageVersions();
  }
}
