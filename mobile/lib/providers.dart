import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/api/api_client.dart';
import 'core/cache/app_cache.dart';
import 'core/config/app_config.dart';
import 'core/notifications/push_service.dart';
import 'core/sync/ledger_mirror.dart';
import 'core/sync/sync_client.dart';
import 'core/utils/perf.dart';
import 'data/repositories.dart';
import 'features/items/item_sync_service.dart';
import 'features/items/catalogue_image_cache.dart';
import 'features/items/catalogue_sync.dart';
import 'features/orders/order_flow_utils.dart';
import 'models/models.dart';

/// Auth session held in platform secure storage and cleared on logout or 401.
class SessionController extends Notifier<Session?> {
  @override
  Session? build() {
    if (AppConfig.rotatingSessions) {
      ApiClient.renewSession = _renewIfExpiring;
    }
    Perf.start('startup:session');
    _restore();
    Perf.end('startup:session', 'session state restored');
    return _current;
  }

  Session? _current;
  Future<void>? _renewal;
  Future<void>? _signOut;
  int _authIntent = 0;

  Future<void> _renewIfExpiring() async {
    final pending = _renewal;
    if (pending != null) return pending;
    final current = _current;
    if (current == null || current.refresh.isEmpty) return;
    try {
      final payload = base64Url.normalize(current.access.split('.')[1]);
      final claims = jsonDecode(utf8.decode(base64Url.decode(payload))) as Map;
      if (claims['session_expires'] == null ||
          (claims['exp'] as int) * 1000 >
              DateTime.now().millisecondsSinceEpoch + 30000) {
        return;
      }
    } catch (_) {
      return;
    }
    await (_renewal = _rotate(current).whenComplete(() => _renewal = null));
  }

  Future<void> _rotate(Session current) async {
    final intent = _authIntent;
    try {
      final pair = await repos.auth.renew(current.refresh);
      if (intent != _authIntent || !identical(_current, current)) return;
      final updated = Session(
          access: pair.access, refresh: pair.refresh, user: current.user);
      _current = updated;
      try {
        await _persist(updated);
      } catch (_) {
        if (identical(_current, updated)) _current = current;
        return;
      }
      if (intent == _authIntent &&
          identical(_current, updated) &&
          ApiClient.replaceAccess(current.access, updated.access)) {
        state = updated;
        unawaited(PushService.instance.updateAccess(
          userId: updated.user.id,
          access: updated.access,
        ));
      }
    } on ApiException catch (error) {
      if (error.statusCode == 401 &&
          intent == _authIntent &&
          identical(_current, current)) {
        ApiClient.onUnauthorized?.call();
      }
      // Retry through the existing reconnect path. Sending the old access
      // after a temporarily unavailable renewal can create a false sign-out.
      rethrow;
    }
  }

  void _restore() {
    try {
      final access = AppCache.sessionGet('access')?.toString();
      final refresh = AppCache.sessionGet('refresh')?.toString();
      final userJson = AppCache.sessionGet('user');
      if (access != null && access.isNotEmpty && userJson != null) {
        _current = Session(
          access: access,
          refresh: refresh ?? '',
          user: AuthUser.fromJson((userJson as Map).cast<String, dynamic>()),
        );
        ApiClient.setToken(access);
        // The login response omits username/email/display_name, so fetch the
        // full profile in the background and keep the persisted session fresh.
        // The Profile page then renders complete details without a visible
        // gap instead of a few seconds after opening it.
        Future.microtask(refreshProfile);
        unawaited(PushService.instance.registerForUser(
          userId: _current!.user.id,
          access: access,
        ));
        unawaited(SyncClient.instance.start());
        _startCatalogue();
      }
    } catch (_) {
      _current = null;
    }
  }

  Future<void> login(String login, String password) async {
    await _signOut;
    final intent = ++_authIntent;
    final session = await repos.auth.login(login, password);
    if (intent != _authIntent) return;
    final previousSession = _current ?? state;
    final previousUser = previousSession?.user;
    final identityChanged = previousUser != null &&
        (previousUser.id != session.user.id ||
            previousUser.brandId != session.user.brandId ||
            previousUser.business != session.user.business ||
            previousUser.role != session.user.role);
    if (identityChanged) {
      await PushService.instance.unregisterForUser(
        access: previousSession!.access,
      );
      _current = null;
      state = null;
      ApiClient.setToken(null);
      final stop = SyncClient.instance.stop();
      await AppCache.clearSession();
      await stop;
      await _clearCatalogue();
      await _clearLedgerMirror();
      await AppCache.clearSync();
      await AppCache.clearCompatibilityData();
      await AppCache.clearItemSync();
      await AppCache.clearImageFiles();
    }
    if (intent != _authIntent) return;
    await _persist(session);
    if (intent != _authIntent) return;
    _current = session;
    ApiClient.setToken(session.access);
    if (identityChanged) AppCache.clearDecodedImages();
    state = session;
    final previous = previousSession?.access;
    if (previous != null && previous != session.access) {
      unawaited(ApiClient.revokeSession(previous));
    }
    unawaited(PushService.instance.registerForUser(
      userId: session.user.id,
      access: session.access,
    ));
    unawaited(refreshProfile());
    unawaited(SyncClient.instance.start());
    _startCatalogue();
  }

  /// Fetches `/api/auth/profile/` and merges it into the session. The login
  /// response carries no username/email/display_name, so this is the only
  /// source of those fields. Failure (e.g. offline) keeps the session as-is.
  Future<AuthUser?> refreshProfile() async {
    final current = _current ?? state;
    if (current == null) return null;
    final intent = _authIntent;
    bool currentIntent() =>
        intent == _authIntent && identical(_current ?? state, current);
    try {
      final profile = await repos.auth.profile();
      if (!currentIntent()) return null;
      if (profile.id != current.user.id) return null;
      final updated = Session(
        access: current.access,
        refresh: current.refresh,
        user: profile,
      );
      final authorityChanged = current.user.brandId != profile.brandId ||
          current.user.role != profile.role ||
          current.user.business != profile.business;
      if (authorityChanged) {
        ApiClient.commercialRefreshPending = true;
        await SyncClient.instance.stop();
        await _clearCatalogue();
        await _clearLedgerMirror();
        await AppCache.clearSync();
        await AppCache.clearCompatibilityData();
        await AppCache.clearItemSync();
      }
      if (!currentIntent()) return null;
      await _persist(updated);
      if (!currentIntent()) return null;
      _current = updated;
      state = updated;
      if (authorityChanged) {
        ApiClient.commercialRefreshPending = false;
        unawaited(SyncClient.instance.start());
        _startCatalogue();
      }
      return profile;
    } catch (_) {
      return null;
    }
  }

  Future<void> _persist(Session session) => AppCache.saveSession({
        'access': session.access,
        'refresh': session.refresh,
        'user': session.user.toJson(),
      });

  Future<void> logout() =>
      _signOut ??= _logout().whenComplete(() => _signOut = null);

  Future<void> _logout() async {
    final access = (_current ?? state)?.access;
    if (access != null) {
      await PushService.instance.unregisterForUser(access: access);
    }
    _authIntent++;
    _current = null;
    ApiClient.setToken(null);
    AppCache.clearDecodedImages();
    state = null;
    final stop = SyncClient.instance.stop();
    await AppCache.clearSession();
    await _clearCatalogue();
    await _clearLedgerMirror();
    await AppCache.clearAll();
    await AppCache.clearSync();
    await AppCache.clearImageFiles();
    await AppCache.clearItemSync();
    ItemSyncService.instance.revision.value++;
    await stop;
    if (access != null) unawaited(ApiClient.revokeSession(access));
  }

  void _startCatalogue() {
    if (!AppConfig.localCatalogue) return;
    CatalogueSync.instance.onAuthorizationChanged = () {
      if (CatalogueImageCache.enabled) {
        CatalogueImageCache.instance.suspendAuthorization();
        unawaited(
            CatalogueImageCache.instance.purge().catchError((Object _) {}));
      }
      unawaited(refreshProfile());
    };
    CatalogueSync.instance.onInvalidated =
        () => ItemSyncService.instance.revision.value++;
    ItemSyncService.instance.attach();
    unawaited(ItemSyncService.instance.trigger(force: true));
    if (CatalogueSync.directoryEnabled) {
      for (final projection in CatalogueSync.sharedReferences) {
        unawaited(projection.refreshDirectory());
      }
    } else {
      unawaited(
          repos.item.categories().then<void>((_) {}, onError: (Object _) {}));
    }
  }

  Future<void> _clearCatalogue() async {
    OrderDraftSession.clear();
    ItemSyncService.instance.detach();
    CatalogueSync.instance.onAuthorizationChanged = null;
    CatalogueSync.instance.onInvalidated = null;
    try {
      await Future.wait([
        if (CatalogueImageCache.enabled)
          CatalogueImageCache.instance.purge()
        else if (AppConfig.localCatalogue)
          ItemSyncService.instance.stopImagePrefetch(),
        if (AppConfig.localCatalogue) CatalogueSync.instance.clear(),
        CatalogueSync.clearProtectedSession(),
      ]);
    } catch (_) {
      // An unavailable database cannot keep a signed-out session visible.
    } finally {
      ItemSyncService.instance.revision.value++;
    }
  }

  Future<void> _clearLedgerMirror() async {
    try {
      await LedgerMirror.instance.clear();
    } catch (_) {
      // An unavailable database cannot keep the prior session visible.
    }
  }

  Future<void> persistSession() async {
    final s = _current ?? state;
    if (s != null) await _persist(s);
  }
}

final sessionProvider = NotifierProvider<SessionController, Session?>(
  SessionController.new,
);

/// Online/offline state driving the offline banner.
final connectivityProvider = StreamProvider<bool>((ref) async* {
  final conn = Connectivity();
  bool isOnline(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);
  yield isOnline(await conn.checkConnectivity());
  yield* conn.onConnectivityChanged.map(isOnline);
});
