import 'package:flutter/foundation.dart';
import 'sync_event.dart';

/// Data-change bus for mounted screens. Bumped on local repository writes and
/// (when realtime is enabled) on incoming sync events, so screens reload only
/// the sections they listen to instead of refetching everything on navigation.
class SyncSignals {
  SyncSignals._();

  static final SyncSignals instance = SyncSignals._();

  final ValueNotifier<int> orders = ValueNotifier<int>(0);
  final ValueNotifier<int> viewedOrders = ValueNotifier<int>(0);
  final ValueNotifier<Set<int>> orderDetails = ValueNotifier<Set<int>>({});
  final ValueNotifier<List<SyncEvent>> catalogue =
      ValueNotifier<List<SyncEvent>>([]);
  final ValueNotifier<int> customers = ValueNotifier<int>(0);
  final ValueNotifier<SyncEvent?> customerAccessRemoved =
      ValueNotifier<SyncEvent?>(null);
  final ValueNotifier<int> agents = ValueNotifier<int>(0);
  final ValueNotifier<int> financial = ValueNotifier<int>(0);
  final ValueNotifier<Set<int>> vouchers = ValueNotifier<Set<int>>({});
  final ValueNotifier<SyncEvent?> invoice = ValueNotifier<SyncEvent?>(null);
  final ValueNotifier<int> tallyStatus = ValueNotifier<int>(0);
  final ValueNotifier<int> transports = ValueNotifier<int>(0);
  final ValueNotifier<int> categories = ValueNotifier<int>(0);
  final ValueNotifier<int> tallyConfiguration = ValueNotifier<int>(0);
}
