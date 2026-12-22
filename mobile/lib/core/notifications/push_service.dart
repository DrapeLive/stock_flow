import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../api/api_client.dart';
import '../router/agent_route_policy.dart';
import '../../features/tally/tally_diagnostic_navigation.dart';
import 'push_token_registration.dart';

/// Best-effort Firebase Cloud Messaging wiring.
///
/// Everything degrades gracefully: until `google-services.json` is dropped
/// into `android/app` (and the firebase options are available) no-ops are used
/// so local dev builds keep running. See `android/app/build.gradle.kts`.
class PushService {
  PushService._();

  static final PushService instance = PushService._();

  /// Invoked with the notification payload when the user taps a push (cold
  /// start, background, or foreground). `main.dart` wires this to the router.
  void Function(Map<String, dynamic> data)? onOpen;

  bool _available = false;
  Future<void>? _initialization;
  StreamSubscription<String>? _tokenRefreshSubscription;

  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  late final PushTokenRegistration _registration = PushTokenRegistration(
    getMessagingToken: FirebaseMessaging.instance.getToken,
    register: _registerToken,
    unregister: _unregisterToken,
    deleteMessagingToken: FirebaseMessaging.instance.deleteToken,
    isRetryable: _isRetryable,
    retryDelay: _retryDelay,
    onError: (error, _) =>
        debugPrint('[push] token lifecycle failed: ${error.runtimeType}'),
  );

  Future<void> init() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    try {
      await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;

      await _requestPermissions();
      await _local.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );

      FirebaseMessaging.onBackgroundMessage(_onBackgroundMessage);
      FirebaseMessaging.onMessage.listen(_onForegroundMessage);
      _tokenRefreshSubscription ??= messaging.onTokenRefresh.listen(
        (token) {
          unawaited(_registration.tokenRefreshed(token).catchError(
            (Object error, StackTrace stackTrace) {
              debugPrint(
                  '[push] token refresh registration failed: ${error.runtimeType}');
            },
          ));
        },
        onError: (Object error, StackTrace stackTrace) {
          debugPrint(
              '[push] token refresh stream failed: ${error.runtimeType}');
        },
      );
      // Taps in background/quiescent states; cold-start taps are handled via
      // getInitialMessage below.
      FirebaseMessaging.onMessageOpenedApp.listen(_onOpenMessage);
      final initial = await messaging.getInitialMessage();
      if (initial != null) _onOpenMessage(initial);

      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      _available = true;
      try {
        final token = await messaging.getToken();
        if (token != null && token.isNotEmpty) {
          await _registration.tokenRefreshed(token);
        }
      } catch (error) {
        debugPrint('[push] initial token fetch failed: ${error.runtimeType}');
      }
      debugPrint('[push] Firebase messaging ready.');
    } catch (e) {
      _available = false;
      debugPrint('[push] Firebase not configured ($e); push disabled.');
    }
  }

  /// Called when a user logs in / a session is restored. No-op until Firebase
  /// is available; a firebase unavailability here must never break auth.
  Future<void> registerForUser({
    required int userId,
    required String access,
  }) async {
    await init();
    if (!_available) return;
    try {
      await _registration.activate(
        userId: userId,
        accessToken: access,
      );
    } catch (e) {
      debugPrint('[push] register-token failed: ${e.runtimeType}');
    }
  }

  Future<void> updateAccess({
    required int userId,
    required String access,
  }) async {
    final initialization = _initialization;
    if (initialization == null) return;
    await initialization;
    if (!_available) return;
    try {
      await _registration.updateAccess(userId: userId, accessToken: access);
    } catch (e) {
      debugPrint(
          '[push] refreshed access registration failed: ${e.runtimeType}');
    }
  }

  /// Unregister before clearing the session, so account changes cannot leave
  /// the old account associated with this device.
  Future<void> unregisterForUser({required String? access}) async {
    final initialization = _initialization;
    if (initialization == null) return;
    await initialization;
    if (!_available) return;
    if (access == null) return;
    await _registration.deactivate(accessToken: access);
  }

  Future<void> _registerToken(String token, int userId) async {
    if (userId <= 0) {
      throw StateError('Push tokens require an authenticated user.');
    }
    await ApiClient.dio.post(
      '/api/notification/register-token/',
      data: {'token': token, 'platform': 'android'},
      options: Options(
        sendTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _unregisterToken(String token, String access) async {
    await ApiClient.dio.post(
      '/api/notification/unregister-token/',
      data: {'token': token},
      options: Options(
        headers: {'Authorization': 'Bearer $access'},
        sendTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 4),
      ),
    );
  }

  bool _isRetryable(Object error) {
    if (error is DioException) {
      final statusCode = error.response?.statusCode;
      if (statusCode != null) {
        return statusCode == 408 ||
            statusCode == 425 ||
            statusCode == 429 ||
            statusCode >= 500;
      }
      return error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.unknown;
    }
    if (error is FirebaseException) {
      return const {
        'network-request-failed',
        'server-unavailable',
        'unavailable',
        'too-many-requests',
      }.contains(error.code);
    }
    return false;
  }

  Duration _retryDelay(int attempt) {
    final exponent = attempt < 2
        ? 0
        : attempt > 9
            ? 8
            : attempt - 1;
    return Duration(seconds: 1 << exponent);
  }

  Future<void> _requestPermissions() async {
    try {
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
    } catch (_) {}
    if (!kIsWeb) {
      try {
        await _local
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      } catch (_) {}
    }
  }
}

/// Maps a push payload to a deep-link route. Accepts either an explicit
/// `route` field or structured `screen`/`order_id`/`item_id` fields. Falls
/// back to the dashboard, which `main.dart` treats as a root reset.
String routeForPush(Map<String, dynamic> data, {String? role}) {
  var route = '/admin';
  if (data['screen'] == 'tally_incident') {
    final incident = data['incident_id'];
    if (isTallyIncidentId(incident)) route = '$tallyIncidentsPath/$incident';
  } else if (data['route'] is String &&
      (data['route'] as String).startsWith('/')) {
    route = data['route'] as String;
  } else {
    final screen = data['screen'] ?? data['type'] ?? data['target'];
    final orderId =
        int.tryParse('${data['order_id'] ?? data['orderId'] ?? ''}');
    final itemId = int.tryParse('${data['item_id'] ?? data['itemId'] ?? ''}');

    if ((screen == 'order' || screen == 'order_status') && orderId != null) {
      route = '/admin/order/status/$orderId';
    } else if (screen == 'item_assignment') {
      route = '/admin/items';
    } else if (screen == 'item' && itemId != null) {
      route = role == 'AGENT' ? '/admin/items' : '/admin/items/edit/$itemId';
    }
  }
  if (role == 'AGENT' && !isAgentLocationAllowed(route)) return '/admin';
  return route;
}

/// Runs in a background isolate; cannot capture [PushService] instance state.
@pragma('vm:entry-point')
Future<void> _onBackgroundMessage(RemoteMessage message) async {
  await _showLocalNotification(message);
}

Future<void> _onForegroundMessage(RemoteMessage message) async {
  await _showLocalNotification(message);
}

void _onOpenMessage(RemoteMessage message) {
  PushService.instance.onOpen?.call(message.data);
}

Future<void> _showLocalNotification(RemoteMessage message) async {
  final notification = message.notification;
  if (notification == null) return;
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    await plugin.show(
      0,
      notification.title,
      notification.body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'stock_flow',
          'Stock Flow',
          channelDescription: 'Order and stock updates',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  } catch (_) {
    // Local presentation is best-effort; never crash on notification issues.
  }
}
