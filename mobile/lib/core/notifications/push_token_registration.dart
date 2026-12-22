import 'dart:async';

typedef RegisterDeviceToken = Future<void> Function(String token, int userId);
typedef UnregisterDeviceToken = Future<void> Function(
  String token,
  String accessToken,
);
typedef GetMessagingToken = Future<String?> Function();
typedef DeleteMessagingToken = Future<void> Function();
typedef IsRetryablePushError = bool Function(Object error);
typedef PushRetryDelay = Duration Function(int attempt);

class PushTokenCleanupException implements Exception {
  const PushTokenCleanupException(this.unregisterError, this.deleteError);

  final Object unregisterError;
  final Object deleteError;

  @override
  String toString() => 'Could not safely clear the device notification token.';
}

class PushTokenRegistration {
  PushTokenRegistration({
    required GetMessagingToken getMessagingToken,
    required RegisterDeviceToken register,
    required UnregisterDeviceToken unregister,
    required DeleteMessagingToken deleteMessagingToken,
    required IsRetryablePushError isRetryable,
    required PushRetryDelay retryDelay,
    required void Function(Object error, StackTrace stackTrace) onError,
  })  : _getMessagingToken = getMessagingToken,
        _register = register,
        _unregister = unregister,
        _deleteMessagingToken = deleteMessagingToken,
        _isRetryable = isRetryable,
        _retryDelay = retryDelay,
        _onError = onError;

  final GetMessagingToken _getMessagingToken;
  final RegisterDeviceToken _register;
  final UnregisterDeviceToken _unregister;
  final DeleteMessagingToken _deleteMessagingToken;
  final IsRetryablePushError _isRetryable;
  final PushRetryDelay _retryDelay;
  final void Function(Object error, StackTrace stackTrace) _onError;

  final Set<String> _registeredTokens = {};
  final Set<String> _retiredTokens = {};
  Future<void> _queue = Future<void>.value();
  Timer? _retryTimer;
  int _retryAttempt = 0;
  int? _userId;
  String? _accessToken;
  String? _token;
  bool _stopping = false;

  bool get _active => _userId != null;

  Future<void> activate({
    required int userId,
    required String accessToken,
  }) async {
    if (userId <= 0) throw ArgumentError.value(userId, 'userId');
    if (_userId != null && _userId != userId) {
      throw StateError(
          'Unregister the previous user before activating another.');
    }

    _userId = userId;
    _accessToken = accessToken;
    _stopping = false;
    await _attemptRegistration();
  }

  Future<void> updateAccess({
    required int userId,
    required String accessToken,
  }) {
    if (_userId != userId || _stopping) return Future<void>.value();
    _accessToken = accessToken;
    return _attemptRegistration();
  }

  Future<void> tokenRefreshed(String token) {
    if (token.isEmpty) return Future<void>.value();
    _setToken(token);
    if (!_active || _stopping) return Future<void>.value();
    _cancelRetry();
    _retryAttempt = 0;
    return _attemptRegistration();
  }

  Future<void> deactivate({required String accessToken}) async {
    _stopping = true;
    _cancelRetry();
    try {
      await _serialize(() async {
        final tokens = <String>{
          ..._registeredTokens,
          ..._retiredTokens,
          if (_token != null && _token!.isNotEmpty) _token!,
        };
        try {
          for (final token in tokens) {
            await _unregister(token, accessToken);
            _registeredTokens.remove(token);
            _retiredTokens.remove(token);
          }
        } catch (unregisterError, unregisterStack) {
          try {
            await _deleteMessagingToken();
          } catch (deleteError, deleteStack) {
            Error.throwWithStackTrace(
              PushTokenCleanupException(unregisterError, deleteError),
              deleteStack,
            );
          }
          _clearSession();
          _onError(unregisterError, unregisterStack);
          return;
        }

        _clearSession();
        try {
          await _deleteMessagingToken();
        } catch (error, stackTrace) {
          _onError(error, stackTrace);
        }
      });
    } catch (_) {
      if (_active) {
        _stopping = false;
      }
      rethrow;
    }
  }

  Future<void> _attemptRegistration() => _serialize(() async {
        if (!_active || _stopping) return;
        final accessToken = _accessToken;
        final userId = _userId;
        if (accessToken == null || userId == null) return;

        try {
          if (_token == null || _token!.isEmpty) {
            final token = await _getMessagingToken();
            if (token == null || token.isEmpty) {
              _scheduleRetry();
              return;
            }
            _setToken(token);
          }

          for (final token in _retiredTokens.toList()) {
            await _unregister(token, accessToken);
            _retiredTokens.remove(token);
            _registeredTokens.remove(token);
          }

          final token = _token;
          if (token == null || token.isEmpty) return;
          for (final staleToken in _registeredTokens
              .where((registered) => registered != token)
              .toList()) {
            await _unregister(staleToken, accessToken);
            _registeredTokens.remove(staleToken);
          }

          if (!_registeredTokens.contains(token)) {
            await _register(token, userId);
            _registeredTokens.add(token);
          }
          _retryAttempt = 0;
          _cancelRetry();
        } catch (error, stackTrace) {
          if (_isRetryable(error)) {
            _scheduleRetry();
          } else {
            _onError(error, stackTrace);
          }
          Error.throwWithStackTrace(error, stackTrace);
        }
      });

  Future<void> _serialize(Future<void> Function() action) {
    final result = Completer<void>();
    _queue = _queue.then((_) async {
      try {
        await action();
        result.complete();
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    });
    return result.future;
  }

  void _scheduleRetry() {
    if (!_active || _stopping || _retryTimer != null) return;
    _retryAttempt++;
    _retryTimer = Timer(_retryDelay(_retryAttempt), () {
      _retryTimer = null;
      _attemptRegistration().catchError((Object error, StackTrace stackTrace) {
        _onError(error, stackTrace);
      });
    });
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _setToken(String token) {
    final previous = _token;
    if (previous != null && previous != token && _active) {
      _retiredTokens.add(previous);
    }
    _token = token;
  }

  void _clearSession() {
    _registeredTokens.clear();
    _retiredTokens.clear();
    _token = null;
    _userId = null;
    _accessToken = null;
    _retryAttempt = 0;
    _stopping = false;
    _cancelRetry();
  }
}
