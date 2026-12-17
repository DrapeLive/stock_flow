import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/cache/app_cache.dart';

class _ImageLoad extends ImageStreamCompleter {
  void finish(ui.Image image) => setImage(ImageInfo(image: image));
}

ui.Image _pixel() {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder);
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(1, 1);
  } finally {
    picture.dispose();
  }
}

void main() {
  testWidgets('an identity change evicts decoded and live images',
      (tester) async {
    final loaded = _ImageLoad();
    final listener = ImageStreamListener((info, _) => info.dispose());
    loaded.addListener(listener);
    addTearDown(() => loaded.removeListener(listener));
    imageCache.putIfAbsent('old-thumbnail', () => loaded);
    loaded.finish(_pixel());
    expect(imageCache.statusForKey('old-thumbnail').keepAlive, isTrue);
    expect(imageCache.statusForKey('old-thumbnail').live, isTrue);

    AppCache.clearDecodedImages();

    expect(imageCache.statusForKey('old-thumbnail').untracked, isTrue);
    final next = imageCache.putIfAbsent('old-thumbnail', _ImageLoad.new);
    expect(next, isNot(same(loaded)));
    AppCache.clearDecodedImages();
  });

  testWidgets('a late decode cannot fill the next identity memory cache',
      (tester) async {
    final pending = _ImageLoad();
    final listener = ImageStreamListener((info, _) => info.dispose());
    pending.addListener(listener);
    addTearDown(() => pending.removeListener(listener));
    imageCache.putIfAbsent('old-preview', () => pending);
    expect(imageCache.statusForKey('old-preview').pending, isTrue);

    AppCache.clearDecodedImages();
    pending.finish(_pixel());

    expect(imageCache.statusForKey('old-preview').untracked, isTrue);
  });
}
