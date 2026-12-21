import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../../core/api/api_client.dart';
import '../../core/cache/app_cache.dart';
import '../../core/config/app_config.dart';
import '../../core/sync/offline_entitlement.dart';
import '../../core/sync/sync_store.dart';
import '../../data/catalogue_database.dart';

typedef RetainedLedgerTarget = ({int ledger, String revision, int expiresAt});
typedef RetainedOrderPage = ({List<CatalogueRow> rows, int count, Map<String, int> counts, int savedAt, int expiresAt});

@visibleForTesting
class ProjectionRequestBudget {
  // Limit background snapshot traffic separately from UI requests and the
  // durable change feed. Give each projection a turn between HTTP pages.
  static const _limit = 2;
  final _waiting = Queue<Completer<void>>();
  int _active = 0;

  Future<T> run<T>(Future<T> Function() request) async {
    if (_active < _limit) {
      _active++;
    } else {
      final ready = Completer<void>();
      _waiting.addLast(ready);
      await ready.future;
    }
    try {
      return await request();
    } finally {
      if (_waiting.isEmpty) {
        _active--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }
}

class CatalogueSync {
  CatalogueSync._({this.entity});

  static final instance = CatalogueSync._();
  static final _requestBudget = ProjectionRequestBudget();
  static final directory = CatalogueSync._(entity: 'customers');
  static final orders = CatalogueSync._(entity: 'orders');
  static final orderArchives = CatalogueSync._(entity: 'order-archives');
  static final agents = CatalogueSync._(entity: 'agents');
  static final itemCategories = CatalogueSync._(entity: 'item-categories');
  static final transports = CatalogueSync._(entity: 'transports');
  static final finance = CatalogueSync._(entity: 'customer-finance');
  static final ledgerMasters = CatalogueSync._(entity: 'ledger-masters');
  static final ledgerGroups = CatalogueSync._(entity: 'ledger-groups');
  static final supplierFinance = CatalogueSync._(entity: 'supplier-finance');
  static final voucherSummaries = CatalogueSync._(entity: 'voucher-summaries');
  static final units = CatalogueSync._(entity: 'tally-units');
  static final stockItems = CatalogueSync._(entity: 'tally-stock-items');
  static final stockGroups = CatalogueSync._(entity: 'tally-stock-groups');
  static final voucherTypes = CatalogueSync._(entity: 'tally-voucher-types');
  static final gstRegistrations = CatalogueSync._(entity: 'tally-gst-registrations');
  static final masterReferences = {
    'tally_unit': units,
    'tally_stock_item': stockItems,
    'tally_stock_group': stockGroups,
    'tally_voucher_type': voucherTypes,
    'tally_gst_registration': gstRegistrations,
  };
  static final tallyProjections = [
    finance,
    ledgerMasters,
    ledgerGroups,
    supplierFinance,
    voucherSummaries,
    ...masterReferences.values,
  ];
  static final sharedReferences = [agents, itemCategories, transports];
  static final protectedProjections = [
    directory, orders, ...sharedReferences, ...tallyProjections, orderArchives,
  ];
  static bool get directoryEnabled =>
      AppConfig.localDirectory &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;
  static bool get ordersEnabled => directoryEnabled && AppConfig.localOrders;
  static bool get isAgent =>
      (AppCache.sessionGet('user') as Map?)?['role'] == 'AGENT';
  final String? entity;
  bool get isDirectory => entity != null;
  bool get _customerFinance => entity == 'customer-finance';
  bool get _ledgerMaster =>
      entity == 'ledger-masters' || entity == 'ledger-groups';
  bool get _supplier => entity == 'supplier-finance';
  bool get _vouchers => entity == 'voucher-summaries';
  bool get _sharedReference => sharedReferences.contains(this);
  bool get _masterReference => masterReferences.containsValue(this);
  bool get _ordersProjection => entity == 'orders' || entity == 'order-archives';
  bool get _resumableSnapshot => _customerFinance || _sharedReference || _masterReference || _ordersProjection;
  bool get _billProjection => _customerFinance || _supplier;
  bool get _tallyProjection => _billProjection || _accountingList;
  bool get _accountingList => _ledgerMaster || _vouchers || _masterReference;
  CatalogueDatabase get _store =>
      isDirectory ? CatalogueDatabase.directory : CatalogueDatabase.instance;
  final directoryRevision = ValueNotifier(0);
  Future<void>? _directoryRefresh;
  bool _directoryPending = false;
  int _generation = 0;
  int _detailRevision = 0;
  DateTime? _lastSuccessfulRefresh;
  String? _lastRefreshOwner;
  final _revokingCustomers = <int>{};
  bool _accountingReadBlocked = false;
  void Function()? onAuthorizationChanged;
  void Function()? onInvalidated;
  void Function()? onHistoryReady;
  void Function()? onProjectionAvailable;

  static int sessionExpiry() => OfflineEntitlement.accessDeadline(AppCache.sessionGet('access'));

  static String? owner() => sessionExpiry() <= DateTime.now().millisecondsSinceEpoch
      ? null : retainedOwner();

  // The retained namespace may survive the access credential's expiry. Callers
  // must independently validate the applicable retained projection grant.
  static String? retainedOwner() {
    if (!ApiClient.hasToken) {
      return null;
    }
    try {
      final user = AppCache.sessionGet('user');
      if (user is! Map ||
          user['id'] is! int ||
          user['brand_id'] is! int ||
          user['role'] != 'ADMIN' && user['role'] != 'AGENT') {
        return null;
      }
      final business = user['role'] == 'ADMIN' &&
              const ['kids', 'gents'].contains(user['business'])
          ? user['business']
          : '';
      return jsonEncode([
        ApiClient.dio.options.baseUrl,
        user['brand_id'],
        user['id'],
        user['role'],
        business
      ]);
    } catch (_) {
      return null;
    }
  }

  String? _owner() {
    final base = retainedOwner();
    if (!isDirectory || base == null) return base;
    final identity = jsonDecode(base) as List;
    if ((entity == 'agents' || entity == 'order-archives' || _supplier || _vouchers || _masterReference) &&
        identity[3] != 'ADMIN') return null;
    if (_sharedReference) return jsonEncode([...identity, entity, 'references:${identity[1]}']);
    final stored = SyncStore.instance.workspace;
    if (stored == null ||
        ApiClient.commercialRefreshPending ||
        SyncStore.instance.refreshing ||
        (ApiClient.workspace != null && ApiClient.workspace != stored)) {
      return null;
    }
    final prefix = '${identity[1]}:';
    if (!stored.startsWith(prefix)) return null;
    return jsonEncode([
      ...identity,
      if (entity != 'customers') entity,
      stored.substring(prefix.length),
    ]);
  }

  Future<({List<CatalogueRow> rows, int count, int expiresAt})?> readDirectory(
      {required int limit, required int offset, required String search, int? afterId}) async {
    final identity = _owner();
    if (identity == null) return null;
    final result = await _store.directoryPage(identity,
        limit: limit, offset: offset, search: search, afterId: afterId);
    if (_owner() != identity) return null;
    if (result == null || entity != 'customers' || _revokingCustomers.isEmpty) {
      return result;
    }
    final permitted = result.rows
        .where((row) => !_revokingCustomers.contains(row['id']))
        .toList(growable: false);
    return (rows: permitted, count: result.count - (result.rows.length - permitted.length),
        expiresAt: result.expiresAt);
  }

  Future<CatalogueRow?> retainedOptions() async {
    final identity = _owner();
    if (identity == null) return null;
    return _store.readOptions(identity, () => _owner() == identity);
  }

  Future<List<CatalogueRow>?> allDirectoryRows() async {
    final identity = _owner();
    if (identity == null) return null;
    return _store.readDirectoryRows(identity, () => _owner() == identity);
  }

  Future<({CatalogueRow row, int savedAt, int expiresAt})?> retainedCustomer(int id) async {
    final identity = _owner();
    if (entity != 'customers' ||
        identity == null ||
        ApiClient.commercialRefreshPending ||
        _revokingCustomers.contains(id)) return null;
    final saved = await _store.directoryRecord(identity, id);
    return identity == _owner() && !ApiClient.commercialRefreshPending &&
            !_revokingCustomers.contains(id)
        ? saved
        : null;
  }

  Future<int?> customerLease(int id) async =>
      (await retainedCustomer(id))?.expiresAt;

  Future<int?> retainedDeadline() async {
    if (!directoryEnabled || ApiClient.commercialRefreshPending) return null;
    final identity = _owner();
    if (identity == null) return null;
    final revision = ApiClient.commercialReadRevision.value;
    final deadline = await _store.offlineDeadline(identity);
    return _owner() == identity && revision == ApiClient.commercialReadRevision.value
        ? deadline : null;
  }

  Future<({CatalogueRow row, int savedAt, int expiresAt})?> retainedCustomerDetail(int id) async {
    final owner = _owner();
    final revision = ApiClient.commercialReadRevision.value;
    final detailRevision = _detailRevision;
    final selection = await retainedCustomer(id);
    if (owner == null || selection == null) return null;
    final saved = await _store.readRetainedDetail(
        'customer:$owner', id, selection.expiresAt);
    if (owner != _owner() ||
        revision != ApiClient.commercialReadRevision.value ||
        detailRevision != _detailRevision ||
        ApiClient.commercialRefreshPending) return null;
    final profile = selection.row['profile'] as Map<String, dynamic>?;
    if (saved == null || (profile != null && selection.savedAt >= saved.savedAt)) {
      return (
        row: profile == null ? selection.row : {...selection.row, ...profile},
        savedAt: selection.savedAt,
        expiresAt: selection.expiresAt,
      );
    }
    return (
      row: {...selection.row, ...?profile, ...saved.payload},
      savedAt: saved.savedAt,
      expiresAt: selection.expiresAt,
    );
  }

  Future<void> saveCustomerDetail(
      int id, CatalogueRow detail, int revision, int detailRevision) async {
    final owner = _owner();
    final workspace = ApiClient.workspace;
    bool current() => owner != null &&
        owner == _owner() &&
        workspace != null &&
        workspace == ApiClient.workspace &&
        revision == ApiClient.commercialReadRevision.value &&
        detailRevision == _detailRevision &&
        !ApiClient.commercialRefreshPending;
    if (!current() || detail['id'] != id) return;
    final lease = await customerLease(id);
    if (lease == null || !current()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final expiresAt = min(lease, now + const Duration(minutes: 15).inMilliseconds);
    if (expiresAt <= now) return;
    await _store.writeRetainedDetail('customer:$owner', {
      'id': id,
      for (final field in const ['address', 'contact', 'gst', 'state_code', 'pincode'])
        if (detail[field] is String) field: detail[field],
    }, now, expiresAt, current);
  }

  Future<void> forgetCustomerDetail(int id) async {
    _detailRevision++;
    final owner = _owner();
    if (owner == null) return;
    _generation++;
    _revokingCustomers.add(id);
    try {
      await _store.forgetDirectoryRecord(owner, id);
      await _store.removeRetainedDetail('customer:$owner', id);
    } catch (_) {
      // Keep the record hidden until an authorized delta succeeds.
    }
  }

  int get customerDetailRevision => _detailRevision;

  Future<CatalogueRow?> accountingPage(
      {int? connectionId,
      required int page,
      required int pageSize,
      String? search}) async {
    if (!_accountingList ||
        !AppConfig.localFinancial ||
        _accountingReadBlocked ||
        ApiClient.commercialRefreshPending) return null;
    final owner = _owner();
    if (owner == null) return null;
    final revision = ApiClient.commercialReadRevision.value;
    final ({List<CatalogueRow> rows, int count, int expiresAt})? data;
    try {
      data = await _store.directoryPage(owner,
          limit: pageSize,
          offset: (page - 1) * pageSize,
          search: search ?? '',
          connectionId: connectionId,
          vouchers: _vouchers);
    } catch (_) {
      return null;
    }
    if (data == null ||
        _owner() != owner ||
        _accountingReadBlocked ||
        revision != ApiClient.commercialReadRevision.value) return null;
    return {
      'results': data.rows,
      'count': data.count,
      'previous': page > 1 ? page - 1 : null,
      'next': page * pageSize < data.count ? page + 1 : null,
      '_retained_until': data.expiresAt,
    };
  }

  Future<void> invalidateMasterEntitlement() async {
    if (!_ledgerMaster || !AppConfig.localFinancial) return;
    final owner = _owner();
    if (owner == null) return;
    _generation++;
    _accountingReadBlocked = true;
    _invalidateView();
    try {
      await _store.clear(owner);
    } catch (_) {} // A verified replacement is required before this view can be read again.
  }

  Future<CatalogueRow?> readCustomerFinance(
      int customer, String part, int page) async {
    if (!_customerFinance ||
        !AppConfig.localFinancial ||
        ApiClient.commercialRefreshPending ||
        _revokingCustomers.contains(customer)) return null;
    final owner = _owner();
    if (owner == null) return null;
    final generation = _generation;
    final row =
        await _store.readCustomerFinance(owner, customer, part, page, 15);
    return _owner() == owner &&
            generation == _generation &&
            !ApiClient.commercialRefreshPending
        ? row
        : null;
  }

  Future<RetainedLedgerTarget?> retainedLedger(int customer) =>
      withRetainedLedger(customer, (target, _) async => target)
          .catchError((Object _) => null);

  Future<T?> withRetainedLedger<T>(
      int customer, Future<T?> Function(RetainedLedgerTarget, DatabaseExecutor) read) async {
    if (!_customerFinance ||
        !AppConfig.localFinancial ||
        _revokingCustomers.contains(customer) ||
        ApiClient.commercialRefreshPending) return null;
    final owner = _owner();
    if (owner == null) return null;
    final generation = _generation;
    bool current() => generation == _generation &&
        owner == _owner() &&
        !_revokingCustomers.contains(customer) &&
        !ApiClient.commercialRefreshPending;
    final db = await CatalogueDatabase.openProtectedStore();
    final result = await db.transaction((tx) async {
      final saved = await _store
          .directoryRecord(owner, customer, transaction: tx)
          .catchError((Object _) => null);
      final target = saved?.row['ledger_history'];
      if (!current() ||
          saved == null ||
          target is! Map ||
          target['ledger_id'] is! int ||
          target['revision'] is! String) {
        return null;
      }
      final value = await read((
        ledger: target['ledger_id'] as int,
        revision: target['revision'] as String,
        expiresAt: saved.expiresAt,
      ), tx);
      return (value: value, expiresAt: saved.expiresAt);
    });
    return result != null && current() &&
            result.expiresAt > DateTime.now().millisecondsSinceEpoch
        ? result.value
        : null;
  }

  Future<void> invalidateCustomerFinance(int customer) async {
    if (!_customerFinance || !AppConfig.localFinancial) return;
    final owner = _owner();
    if (owner == null) return;
    _generation++;
    _revokingCustomers.add(customer);
    try {
      await _store.forgetDirectoryRecord(owner, customer);
      _revokingCustomers.remove(customer);
    } catch (_) {
      // Keep the revoked record hidden until an authorized delta succeeds.
    }
  }

  Future<void> refreshIfDue({bool reconnected = false}) async {
    if (_directoryRefresh != null) return;
    final owner = _owner();
    if (owner == null) return;
    final last = _lastSuccessfulRefresh;
    // The access grant controls offline reads. Only a successful delta for
    // this owner establishes freshness, including after a missed event.
    if (last != null && owner == _lastRefreshOwner &&
        DateTime.now().difference(last) < (reconnected && !_tallyProjection
            ? const Duration(seconds: 10) : const Duration(minutes: 4))) return;
    await refreshDirectory();
  }

  Future<void> refreshDirectory() async {
    if (!directoryEnabled ||
        (!_sharedReference && (ApiClient.workspace == null || ApiClient.commercialRefreshPending)) ||
        (_ordersProjection && !ordersEnabled) ||
        (_tallyProjection && !AppConfig.localFinancial)) return;
    final pending = _directoryRefresh;
    if (pending != null) {
      _directoryPending = true;
      await pending;
      return;
    }
    final identity = _owner();
    if (identity == null) return;
    final generation = _generation;
    final work = _refreshAuthorized(identity).then((result) {
      if (generation == _generation && identity == _owner()) {
        _lastSuccessfulRefresh = DateTime.now();
        _lastRefreshOwner = identity;
        if (entity == 'customers') _revokingCustomers.clear();
        if (_customerFinance) {
          _revokingCustomers.clear();
          onHistoryReady?.call();
        }
        if (_accountingReadBlocked) {
          _accountingReadBlocked = false;
          _invalidateView();
        }
        if (!_accountingList && (result.changed || result.leaseChanged)) {
          directoryRevision.value++;
        }
        if (result.changed || result.renewed) onProjectionAvailable?.call();
      }
    }, onError: (Object _) {
      if (generation == _generation && identity == _owner()) {
        _lastSuccessfulRefresh = null;
        directoryRevision.value++;
      }
    }).whenComplete(() {
      _directoryRefresh = null;
      if (_directoryPending) {
        _directoryPending = false;
        unawaited(refreshDirectory());
      }
    });
    _directoryRefresh = work;
    await work;
  }

  Future<({bool changed, bool leaseChanged, bool renewed})> _refreshAuthorized(
      String identity) async {
    final before = await _store.offlineDeadline(identity);
    final changed = await synchronize(identity, (_) {});
    final after = await _store.offlineDeadline(identity);
    final renewBy = DateTime.now().add(const Duration(minutes: 2)).millisecondsSinceEpoch;
    return (
      changed: changed,
      leaseChanged: before == null || after == null
          ? before != after
          : after < before || (after > before && before <= renewBy),
      renewed: before == null && after != null,
    );
  }

  Future<RetainedOrderPage?> readOrders({int page = 1, int pageSize = 50,
      String search = '', List<String> statuses = const [], String? from, String? to,
      int? agent, int? customer, int? dataset, bool dispatchedArchive = false,
      bool Function()? current}) async {
    final identity = _owner();
    if (!ordersEnabled || !_ordersProjection || identity == null ||
        (entity == 'order-archives') != (dataset != null)) return null;
    final revision = ApiClient.commercialReadRevision.value;
    bool authorized() => identity == _owner() &&
        revision == ApiClient.commercialReadRevision.value &&
        current?.call() != false;
    final limit = pageSize.clamp(1, 100);
    final result = await _store.orderPage(identity, limit: limit, offset: (max(1, page) - 1) * limit,
        search: search, statuses: statuses, from: from, to: to, agent: isAgent ? null : agent,
        customer: customer, dataset: dataset, dispatchedArchive: dispatchedArchive,
        current: authorized);
    return authorized() ? result : null;
  }

  Future<({CatalogueRow payload, int savedAt, int expiresAt})?> readOrderDetail(
      int id, {int? archiveDataset}) async {
    final owner = _owner();
    if (!ordersEnabled || !_ordersProjection || owner == null || ApiClient.commercialRefreshPending ||
        (entity == 'order-archives') != (archiveDataset != null)) return null;
    final revision = _detailRevision;
    final scopeRevision = ApiClient.commercialReadRevision.value;
    final authorized = await _store.directoryRecord(owner, id);
    if (authorized == null || archiveDataset != null && authorized.row['order_dataset'] != archiveDataset) return null;
    final saved = authorized.row['items'] is List && authorized.row['order_at'] is int
        ? (payload: authorized.row, savedAt: authorized.savedAt, expiresAt: authorized.expiresAt)
        : archiveDataset != null
        ? null
        : await _store.readRetainedDetail(owner, id, authorized.expiresAt);
    return owner == _owner() &&
            revision == _detailRevision &&
            scopeRevision == ApiClient.commercialReadRevision.value &&
            !ApiClient.commercialRefreshPending
        ? saved
        : null;
  }

  Future<void> saveOrderDetail(
      Map<String, dynamic> envelope, int id, int revision) async {
    final owner = _owner();
    final workspace = ApiClient.workspace;
    if (!ordersEnabled ||
        owner == null ||
        workspace == null ||
        envelope['workspace'] != workspace) return;
    final payload = envelope['order'];
    final server = DateTime.tryParse('${envelope['server_time']}');
    final expiry = DateTime.tryParse('${envelope['authorized_until']}');
    if (payload is! Map<String, dynamic> ||
        payload['id'] != id ||
        server == null ||
        expiry == null) return;
    final duration = expiry.difference(server).inMilliseconds;
    if (duration <= 0 || duration > const Duration(minutes: 30).inMilliseconds)
      return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await _store.writeRetainedDetail(
        owner,
        payload,
        now,
        min(now + duration, sessionExpiry()),
        () =>
            owner == _owner() &&
            revision == _detailRevision &&
            workspace == ApiClient.workspace &&
            !ApiClient.commercialRefreshPending);
  }

  int get orderDetailRevision => _detailRevision;

  Future<void> invalidateOrderDetail([int? id, bool removed = false]) async {
    _detailRevision++;
    final owner = _owner();
    if (ordersEnabled && owner != null) {
      await _store.removeRetainedDetail(owner, id);
      if (removed && id != null) {
        await _store.forgetDirectoryRecord(owner, id);
        _invalidateView();
      }
    }
  }

  static bool _scopeMatches(String owner, String scope) {
    final identity = jsonDecode(owner) as List;
    return scope.startsWith(
        '${identity[1]}:${identity[2]}:${identity[3]}:${identity[4]}:');
  }

  Future<void> clear() async {
    _generation++;
    _directoryPending = false;
    _lastSuccessfulRefresh = null;
    if (isDirectory) directoryRevision.value++;
    await _store.clear();
  }

  static Future<void> clearProtectedSession() async {
    for (final projection in protectedProjections) {
      projection._generation++;
      projection._detailRevision++;
      projection._directoryPending = false;
      projection._lastSuccessfulRefresh = null;
      projection._invalidateView();
    }
    await CatalogueDatabase.directory.clearSession();
  }

  void _invalidateView() {
    onInvalidated?.call();
    if (isDirectory) directoryRevision.value++;
  }

  Future<bool> synchronize(String identity, void Function(int) progress) async {
    final generation = _generation;
    final revision = ApiClient.commercialReadRevision.value;
    bool current() => generation == _generation && _owner() == identity &&
        (!isDirectory || _sharedReference || revision == ApiClient.commercialReadRevision.value);
    try {
      final saved = _accountingReadBlocked ? null : await _store.state(identity);
      if (saved != null && (!_customerFinance || saved['scope'] != '')) {
        final result = await _changes(
            identity,
            saved['slot'] as int,
            saved['scope'] as String,
            saved['cursor'] as String,
            saved['options'] as String,
            current,
            staging: false);
        if (result.applied) {
          if (_customerFinance) await _restoreUnpagedBills(identity, current);
          return result.changed;
        }
        if (!current()) return false;
        if (!_customerFinance || (await _store.state(identity))?['scope'] != '') {
          await _store.clear(identity);
        }
        _invalidateView();
      }
      if (!current()) return false;
      final pending = _resumableSnapshot ? await _store.pendingSnapshot(identity) : null;
      var slot = pending?['slot'] as int? ?? await _store.beginSnapshot(identity);
      var next = pending?['next'] as String?;
      var scope = pending?['scope'] as String?;
      var cursor = pending?['cursor'] as String?;
      var options = pending?['options'] as String? ?? '{}';
      var count = pending?['count'] as int? ?? 0;
      var last = pending?['last'] as int? ?? 0;
      while (scope == null || next != null) {
        final page = await _request(
            identity, current, {if (next != null) 'snapshot': next});
        if (next != null && page['mode'] == 'reset') {
          slot = await _store.beginSnapshot(identity);
          next = scope = cursor = null;
          options = '{}';
          count = last = 0;
          continue;
        }
        if (page['mode'] != 'snapshot' ||
            (scope != null &&
                (scope != page['scope'] || cursor != page['cursor']))) {
          throw StateError('Catalogue snapshot expired.');
        }
        scope = page['scope'] as String;
        cursor = page['cursor'] as String;
        if (_accountingList || _ordersProjection) {
          if (count == 0) {
            options = jsonEncode({
              'connection_id': page['connection_id'],
              'connection_name': page['connection_name'],
              if (_ordersProjection) 'profile': page['profile'],
              ...?page['reference_options'] as CatalogueRow?,
            });
          }
        } else if (page['size_options'] != null) {
          options = jsonEncode(page['size_options']);
        }
        final rows = _rows(page);
        for (final row in rows) {
          final id = row['id'] as int;
          if (id <= last) throw StateError('Catalogue page is out of order.');
          last = id;
        }
        next = page['next_snapshot'] as String?;
        if (next != null && rows.isEmpty) {
          throw StateError('Empty catalogue continuation.');
        }
        count += rows.length;
        if (_customerFinance) await _prepareBills(identity, rows, current);
        await _store.write(identity, slot, rows, const [],
            current: current, customerFinance: _billProjection,
            snapshotProgress: _resumableSnapshot ? {
              'next': next, 'scope': scope, 'cursor': cursor,
              'count': count, 'last': last, 'options': options,
            } : null);
        progress(count);
      }
      final published = await _changes(
          identity, slot, scope, cursor!, options, current,
          staging: true);
      if (!published.applied) {
        if (_resumableSnapshot && current()) await _store.beginSnapshot(identity);
        throw StateError('Catalogue snapshot expired during synchronization.');
      }
      if (_accountingList && current()) _invalidateView();
      return current();
    } on DioException catch (error) {
      if (current() && const [401, 403].contains(error.response?.statusCode)) {
        await _store.clear(identity);
        _invalidateView();
        if (error.response?.statusCode == 403) onAuthorizationChanged?.call();
      }
      rethrow;
    }
  }

  Future<({bool applied, bool changed})> _changes(String identity, int slot,
      String scope, String cursor, String options, bool Function() current,
      {required bool staging}) async {
    var changed = false;
    for (var pageNumber = 0; pageNumber < 100; pageNumber++) {
      final page =
          await _request(identity, current, {'scope': scope, 'since': cursor});
      if (page['mode'] == 'reset') {
        if (_customerFinance && !staging && page['scope'] == scope && current()) {
          // Keep encrypted bill bodies for matching fingerprints during the
          // replacement. A reset requires a new grant before any old row can serve.
          await _store.retainUnservableFinance(identity, cursor);
        }
        if (entity == 'customers') {
          _detailRevision++;
          await _store.removeRetainedDetail('customer:$identity');
        }
        return (applied: false, changed: changed);
      }
      if (page['mode'] != 'delta' || page['scope'] != scope) {
        throw StateError('Catalogue scope changed.');
      }
      final next = page['cursor'] as String;
      final more = page['has_more'] as bool;
      final order = BigInt.parse(next).compareTo(BigInt.parse(cursor));
      if (order < 0 || (more && order == 0)) {
        throw StateError('Invalid catalogue cursor.');
      }
      final rows = _rows(page);
      final removed =
          (page[isDirectory ? 'removed_ids' : 'removed_item_ids'] as List)
              .cast<int>();
      if (_customerFinance) {
        for (final id in removed) {
          await _store.forgetDirectoryRecord(identity, id);
        }
        await _prepareBills(identity, rows, current);
      }
      changed = changed || rows.isNotEmpty || removed.isNotEmpty;
      if ((entity == 'customers' || entity == 'orders') &&
          (rows.isNotEmpty || removed.isNotEmpty)) _detailRevision++;
      await _store.write(identity, slot, rows, removed,
          current: current,
          previous: staging ? null : cursor,
          customerFinance: _billProjection,
          detailOwner: entity == 'customers' ? 'customer:$identity'
              : entity == 'orders' ? identity : null,
          snapshotProgress: _resumableSnapshot && staging && more
              ? {'scope': scope, 'cursor': next, 'options': options}
              : null,
          checkpoint: staging && more ? null : _checkpoint(page, options));
      if (!more) {
        if (!staging && changed && _accountingList && current())
          _invalidateView();
        return (applied: true, changed: changed);
      }
      cursor = next;
    }
    if (staging) throw StateError('Catalogue catch-up is still in progress.');
    if (changed && _accountingList && current()) _invalidateView();
    return (applied: true, changed: changed);
  }

  static const _billObservation = {
    'snapshot_row_id', 'as_of', 'source', 'aging_as_of', 'aging_status',
    'aging_bucket',
  };

  Future<void> _prepareBills(String identity, List<CatalogueRow> rows,
      bool Function() current) async {
    for (final row in rows) {
      if (row['bill_revision'] case final String revision) {
        await _downloadBills(identity, row['id'] as int, revision,
            row['bill_count'] as int, current);
      }
    }
  }

  Future<CatalogueRow> _billRequest(String identity, int id,
      bool Function() current, CatalogueRow query) async {
    try {
      return await _request(identity, current, {'bill_customer': id, ...query});
    } on DioException catch (error) {
      if (current() && error.response?.statusCode == 404) {
        await _store.forgetDirectoryRecord(identity, id);
        _invalidateView();
      }
      rethrow;
    }
  }

  Future<void> _downloadBills(String identity, int id, String revision, int count,
      bool Function() current) async {
    var after = await _store.billProgress(identity, id, revision, count, current);
    while (after < count) {
      final page = await _billRequest(identity, id, current,
          {'bill_revision': revision, 'bill_after': after});
      if (page['mode'] != 'bill-index' || page['revision'] != revision ||
          page['count'] != count || page['after'] != after) {
        throw StateError('Outstanding publication changed during synchronization.');
      }
      final entries = (page['entries'] as List).cast<List>();
      final observations = (page['observations'] as List).cast<CatalogueRow>();
      final keys = [for (final entry in entries) entry.first as String];
      final end = after + keys.length;
      if (keys.isEmpty || keys.length > 50 || keys.toSet().length != keys.length ||
          end > count || page['next_after'] != (end == count ? null : end)) {
        throw const FormatException('Invalid outstanding page.');
      }
      final saved = await _store.reusableBills(identity, id, keys);
      final missing = keys.where((key) => !saved.containsKey(key)).toList();
      var downloaded = <String, dynamic>{};
      if (missing.isNotEmpty) {
        final result = await _billRequest(identity, id, current,
            {'bill_revision': revision, 'bill_key': missing});
        if (result['mode'] != 'bill-details' || result['revision'] != revision) {
          throw StateError('Outstanding publication changed during synchronization.');
        }
        downloaded = result['details'] as CatalogueRow;
        if (downloaded.length != missing.length ||
            !missing.every(downloaded.containsKey)) {
          throw const FormatException('Outstanding page details are incomplete.');
        }
      }
      await _store.stageBillPage(identity, id, revision, count, after, {
        for (final entry in entries)
          entry.first as String: {
            ...? (downloaded[entry.first] as CatalogueRow? ??
                (saved[entry.first]?..removeWhere((key, _) => _billObservation.contains(key)))),
            ...observations[entry.last as int],
          }
      }, current);
      after = end;
    }
  }

  Future<void> _restoreUnpagedBills(String identity, bool Function() current) async {
    var after = 0;
    while (current()) {
      final rows = await _store.unpagedBills(identity, after, 25);
      if (rows.isEmpty) return;
      for (final row in rows) {
        final id = row['id'] as int;
        final plan = await _billRequest(identity, id, current, {});
        if (plan['mode'] != 'bill-plan') {
          throw const FormatException('Outstanding plan is unavailable.');
        }
        final count = plan['count'] as int;
        final revision = plan['revision'] as String;
        if (count > 0) await _downloadBills(identity, id, revision, count, current);
        await _store.publishUnpagedBills(identity, id, revision, count,
            plan['summary'] as CatalogueRow, current);
        after = id;
      }
    }
  }

  Future<CatalogueRow> _request(
      String identity, bool Function() current, CatalogueRow params) async {
    // Acquire the budget before sampling time and reading the session used to
    // issue an entitlement. A queued page cannot use an obsolete workspace.
    final (response, started, device, nonce) = await _requestBudget.run(() async {
      if (!current()) throw StateError('Catalogue session changed.');
      final workspace = ApiClient.workspace;
      final started = (!isDirectory || workspace != null || _sharedReference) &&
              !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? await OfflineEntitlement.sample()
          : null;
      final device = started == null ? null : await OfflineEntitlement.device();
      final nonce = device == null ? null : OfflineEntitlement.nonce();
      if (!current() ||
          (isDirectory && !_sharedReference && workspace != ApiClient.workspace)) {
        throw StateError('Catalogue session changed.');
      }
      final response = await ApiClient.dio.get<CatalogueRow>(
          isDirectory ? '/api/sync/snapshot/' : '/api/items/sync/',
          queryParameters: {
            'protocol': 2,
            if (isDirectory) 'entity': entity,
            if (entity == 'customers') 'profile': 'native-v1',
            if (entity == 'orders') 'profile': 'native-history-v1',
            if (entity == 'agents') 'reference_scope': 'shared',
            if (_customerFinance) 'bill_pages': '1',
            ...params
          },
          options: ApiClient.pinWorkspace(isDirectory && !_sharedReference ? workspace : null)
              .copyWith(headers: {
            if (device != null) 'X-StockFlow-Offline-Device': device,
            if (nonce != null) 'X-StockFlow-Offline-Nonce': nonce,
          }));
      return (response, started, device, nonce);
    });
    final data = response.data;
    if (!current() ||
        data == null ||
        data['schema'] != 2 ||
        data['scope'] is! String ||
        !_scopeMatches(identity, data['scope'] as String) ||
        (_ordersProjection && data['profile'] != 'native-history-v1') ||
        (isDirectory &&
            data['workspace'] != (jsonDecode(identity) as List).last)) {
      if (current()) {
        await _store.clear(identity);
        _invalidateView();
        if (data?['schema'] == 2) onAuthorizationChanged?.call();
      }
      throw StateError('Catalogue response is incompatible with the session.');
    }
    final expectedOrigin = Uri.parse(ApiClient.dio.options.baseUrl).origin;
    final authority = OfflineEntitlement.authority(AppCache.sessionGet('access'));
    final sentAuthority = OfflineEntitlement.authority(
        (response.requestOptions.headers['Authorization'] as String?)
            ?.replaceFirst('Bearer ', ''));
    final verified = nonce == null || authority == null || sentAuthority != authority ||
            response.realUri.origin != expectedOrigin ||
            response.requestOptions.uri.origin != expectedOrigin
        ? null
        : await OfflineEntitlement.verify(data['offline_entitlement'], origin: expectedOrigin, nonce: nonce);
    final grant = started == null || device == null || verified == null
        ? null
        : OfflineEntitlement.accept(verified, started,
            origin: expectedOrigin,
            scope: data['scope'] as String,
            workspace: isDirectory ? data['workspace'] as String : 'catalogue:${(jsonDecode(identity) as List)[1]}',
            projection: entity ?? 'catalogue',
            device: device,
            session: authority?.family,
            generation: authority?.generation,
            nonce: nonce,
            cursor: data['cursor'] as String?,
            source: data['source_generation'] as String?);
    final stored = !isDirectory && grant != null
        ? await OfflineEntitlement.sealCatalogue(grant) : grant;
    if (!current() || authority != OfflineEntitlement.authority(AppCache.sessionGet('access'))) {
      throw StateError('Catalogue session changed.');
    }
    return {
      ...data,
      '_offline_grant': stored,
    };
  }

  List<CatalogueRow> _rows(CatalogueRow page) =>
      (page[isDirectory ? 'rows' : 'items'] as List).cast<CatalogueRow>();

  Map<String, Object?> _checkpoint(CatalogueRow page, String options) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final server =
        DateTime.parse(page['server_time'] as String).millisecondsSinceEpoch;
    final deadline = DateTime.parse(page['authorized_until'] as String)
        .millisecondsSinceEpoch;
    final granted =
        (deadline - server).clamp(0, const Duration(hours: 2).inMilliseconds);
    return {
      'scope': page['scope'],
      'cursor': page['cursor'],
      'saved_at': now,
      'expires_at': (now + granted).clamp(0, sessionExpiry()),
      'offline_grant': page['_offline_grant'],
      'server_offset': server - now,
      'archive_days': page['archive_after_days'] ?? 0,
      'options': options
    };
  }
}
