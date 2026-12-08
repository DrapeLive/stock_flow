import 'package:flutter/foundation.dart';

/// Data-change bus for mounted screens. Bumped on local repository writes and
/// (when realtime is enabled) on incoming sync events, so screens reload only
/// the sections they listen to instead of refetching everything on navigation.
class SyncSignals {
  SyncSignals._();

  static final SyncSignals instance = SyncSignals._();

  final ValueNotifier<int> orders = ValueNotifier<int>(0);
  final ValueNotifier<int> customers = ValueNotifier<int>(0);
  final ValueNotifier<int> agents = ValueNotifier<int>(0);
  final ValueNotifier<int> financial = ValueNotifier<int>(0);
}
