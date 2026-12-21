import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Performance instrumentation.
///
/// Active in debug builds; additionally active in release builds compiled with
/// `--dart-define=PERF_LOG=true` (Phase-1 measurement against production).
/// Timestamps screen loads (TTC) and cache/network events for `adb logcat`.
class Perf {
  Perf._();

  static const bool _releaseEnabled = bool.fromEnvironment('PERF_LOG');

  static bool get enabled => kDebugMode || _releaseEnabled;

  static final Map<String, Stopwatch> _sw = {};

  static bool isRunning(String tag) => _sw.containsKey(tag);

  /// Reports Flutter framework and raster timings in profile builds with
  /// PERF_LOG enabled. Deliberately measures batches of rendered frames.
  static void recordProfileFrames() {
    if (!kProfileMode || !_releaseEnabled) return;
    final build = <int>[];
    final raster = <int>[];
    final total = <int>[];

    String summary(List<int> values) {
      final over60 = values.where((time) => time > 16667).length;
      final over120 = values.where((time) => time > 8333).length;
      values.sort();
      return 'p50=${values[59]}us p95=${values[113]}us '
          'over60=$over60 over120=$over120';
    }

    WidgetsBinding.instance.addTimingsCallback((timings) {
      for (final frame in timings) {
        build.add(frame.buildDuration.inMicroseconds);
        raster.add(frame.rasterDuration.inMicroseconds);
        total.add(frame.totalSpan.inMicroseconds);
        if (build.length == 120) {
          log(
              'profile:frames',
              'n=120 build(${summary(build)}) '
                  'raster(${summary(raster)}) total(${summary(total)})');
          build.clear();
          raster.clear();
          total.clear();
        }
      }
    });
  }

  static void start(String tag, {bool restart = false}) {
    if (!enabled) return;
    if (!restart && _sw.containsKey(tag)) return;
    _sw[tag] = Stopwatch()..start();
  }

  /// Records elapsed ms since [start] and clears the marker.
  static void end(String tag, String label) {
    if (!enabled) return;
    final w = _sw.remove(tag);
    if (w == null) return;
    debugPrint('[perf] $tag :: $label = ${w.elapsedMilliseconds}ms');
  }

  static void log(String tag, String message) {
    if (!enabled) return;
    debugPrint('[perf] $tag :: $message');
  }
}

/// Measures from screen state creation to the first populated Flutter frame.
class FirstContentTiming {
  FirstContentTiming() : _watch = Perf.enabled ? (Stopwatch()..start()) : null;

  Stopwatch? _watch;
  bool _scheduled = false;

  void submit(String tag, BuildContext context, {String? navigationTag}) {
    final watch = _watch;
    if (watch == null || _scheduled) return;
    final route = ModalRoute.of(context);
    if (route?.isCurrent == false) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!context.mounted || route?.isCurrent == false) return;
      _watch = null;
      watch.stop();
      if (navigationTag != null) {
        Perf.end(navigationTag, 'tap callback to populated frame');
      }
      Perf.log('frame:$tag',
          'first populated frame submitted = ${watch.elapsedMilliseconds}ms');
    });
  }
}
