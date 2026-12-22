import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../utils/perf.dart';

/// Thrown for non-2xx responses; [message] is derived from the backend error
/// payload so screens can surface it directly.
class ApiException implements Exception {
  ApiException(this.message,
      {this.statusCode, this.isNetwork = false, this.data});
  final String message;
  final int? statusCode;
  final bool isNetwork;

  /// Raw decoded response body, when available. Screens use this to read
  /// structured error payloads (e.g. `out_of_stock_items`).
  final dynamic data;

  @override
  String toString() => message;
}

/// Thin Dio wrapper mirroring `frontend/lib/api/axios.ts`.
///
/// - base URL from [AppConfig.baseUrl]
/// - Bearer token injected from [setToken]
/// - 401 responses routed through [onUnauthorized] (logout)
class ApiClient {
  ApiClient._();

  static String? _token;
  static String? _workspace;
  static bool _commercialRefreshPending = false;
  static final commercialReadRevision = ValueNotifier<int>(0);
  static bool get commercialRefreshPending => _commercialRefreshPending;
  static set commercialRefreshPending(bool pending) {
    if (_commercialRefreshPending == pending) return;
    _commercialRefreshPending = pending;
    commercialReadRevision.value++;
  }

  static void Function()? onUnauthorized;
  static Future<void> Function()? renewSession;
  static int _authenticationGeneration = 0;

  static final Dio dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.baseUrl,
      headers: const {'Content-Type': 'application/json'},
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 45),
    ),
  );

  static void init() {
    dio.interceptors.clear();
    if (Perf.enabled) {
      dio.interceptors.add(_PerfInterceptor());
    }
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final explicit = options.headers.containsKey('Authorization');
          final sessionRequest = const {
            '/api/auth/login/',
            '/api/auth/refresh/',
            '/api/auth/logout/',
          }.contains(options.path);
          if (AppConfig.rotatingSessions && !explicit && !sessionRequest) {
            final generation = _authenticationGeneration;
            try {
              await renewSession?.call();
            } on ApiException catch (error) {
              handler.reject(DioException(
                requestOptions: options,
                type: error.isNetwork
                    ? DioExceptionType.connectionError
                    : DioExceptionType.unknown,
                error: error,
              ));
              return;
            }
            if (generation != _authenticationGeneration) {
              handler.reject(DioException(
                requestOptions: options,
                type: DioExceptionType.cancel,
                error: 'Authentication changed before this request was sent.',
              ));
              return;
            }
          }
          if (_token != null &&
              _token!.isNotEmpty &&
              !explicit &&
              options.path != '/api/auth/refresh/') {
            options.headers['Authorization'] = 'Bearer $_token';
          }
          final workspace = options.extra.containsKey('commercialWorkspace')
              ? options.extra['commercialWorkspace'] as String?
              : _workspace;
          if (workspace != null) {
            options.headers['X-StockFlow-Workspace'] = workspace;
            options.headers['X-StockFlow-Commercial-Protocol'] = '2';
          }
          if (commercialRefreshPending &&
              !const {'GET', 'HEAD', 'OPTIONS'}.contains(options.method) &&
              const ['/api/orders/', '/api/customers/', '/api/tally/']
                  .any(options.path.startsWith)) {
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response(
                requestOptions: options,
                statusCode: 409,
                data: {
                  'detail': 'Refresh the commercial workspace before retrying.'
                },
              ),
            ));
            return;
          }
          handler.next(options);
        },
        onError: (e, handler) {
          final revision = e.requestOptions.extra['commercialReadRevision'];
          if (e.response?.statusCode == 401 &&
              e.requestOptions.path != '/api/auth/logout/' &&
              e.requestOptions.path != '/api/auth/refresh/' &&
              e.requestOptions.path != '/api/notification/unregister-token/' &&
              _token != null &&
              e.requestOptions.headers['Authorization'] == 'Bearer $_token' &&
              (revision == null || revision == commercialReadRevision.value)) {
            onUnauthorized?.call();
          }
          handler.next(e);
        },
      ),
    );
  }

  static void setToken(String? token) {
    final changed = _token != token;
    _token = token;
    if (token == null) {
      _workspace = null;
      commercialRefreshPending = false;
    }
    if (changed) {
      _authenticationGeneration++;
      commercialReadRevision.value++;
    }
  }

  static bool replaceAccess(String previous, String renewed) {
    if (_token != previous) return false;
    _token = renewed;
    return true;
  }

  static void setWorkspace(String key) {
    if (_workspace == key) return;
    _workspace = key;
    commercialReadRevision.value++;
  }

  static String? get workspace => _workspace;

  static Options pinWorkspace(String? workspace) =>
      Options(extra: {'commercialWorkspace': workspace});

  static Future<Response<T>> getCommercial<T>(String path,
      {String? workspace, Map<String, dynamic>? queryParameters}) async {
    final revision = commercialReadRevision.value;
    final expected = workspace ?? _workspace;
    void requireCurrent() {
      if (commercialRefreshPending ||
          expected != _workspace ||
          revision != commercialReadRevision.value) {
        throw ApiException('Refresh the commercial workspace before retrying.',
            statusCode: 409);
      }
    }

    requireCurrent();
    try {
      final result = await dio.get<T>(path,
          queryParameters: queryParameters,
          options: Options(extra: {
            'commercialWorkspace': expected,
            'commercialReadRevision': revision,
          }));
      requireCurrent();
      return result;
    } on DioException {
      requireCurrent();
      rethrow;
    }
  }

  static bool get hasToken => _token != null && _token!.isNotEmpty;

  static Future<Map<String, String>> catalogueImageHeaders(String url) async {
    final uri = Uri.parse(url);
    final backend = Uri.parse(AppConfig.baseUrl);
    if (!const {'https', 'http'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.origin != backend.origin ||
        !uri.path.startsWith('/media/items/') ||
        !hasToken) {
      return const {};
    }
    final generation = _authenticationGeneration;
    if (AppConfig.rotatingSessions) await renewSession?.call();
    final token = _token;
    if (generation != _authenticationGeneration || token == null) {
      return const {};
    }
    return {'Authorization': 'Bearer $token'};
  }

  static Future<void> revokeSession(String access) async {
    try {
      await dio.post<void>('/api/auth/logout/',
          options: Options(
            headers: {'Authorization': 'Bearer $access'},
            sendTimeout: const Duration(seconds: 4),
            receiveTimeout: const Duration(seconds: 4),
          ));
    } on DioException {
      // Local logout also works when offline.
    }
  }

  static void _perfBytes(RequestOptions o, int? status, dynamic data,
      {DioException? error}) {
    final start = o.extra[kPerfStartKey];
    final ms = start is DateTime
        ? DateTime.now().difference(start).inMilliseconds
        : -1;
    int? bytes;
    if (data is String) {
      bytes = utf8.encode(data).length;
    } else if (data is Map || data is List) {
      try {
        bytes = utf8.encode(jsonEncode(data)).length;
      } catch (_) {}
    }
    debugPrint('[perf] NET ${o.method} ${o.path} -> ${status ?? 'ERR'}'
        '${bytes != null ? ' $bytes' : ''}B ${ms}ms${error != null ? ' ${error.type}' : ''}');
  }

  @visibleForTesting
  static const String kPerfStartKey = 'perf_start';

  /// Converts a DioError into an [ApiException] with a human-readable message.
  static ApiException mapError(Object? error) {
    if (error is ApiException) return error;
    if (error is DioException) {
      final networkTypes = {
        DioExceptionType.connectionTimeout,
        DioExceptionType.connectionError,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.unknown,
      };
      if (error.response == null && networkTypes.contains(error.type)) {
        return ApiException(
          'Network error. Check your connection and try again.',
          isNetwork: true,
        );
      }
      final data = error.response?.data;
      if (data is Map<String, dynamic>) {
        final msg = _extractMessage(data, error.response?.statusCode);
        return ApiException(msg,
            statusCode: error.response?.statusCode, data: data);
      }
      if (data != null) {
        return ApiException(
          _extractMessage(const {}, error.response?.statusCode),
          statusCode: error.response?.statusCode,
          data: data,
        );
      }
      return ApiException(
        'Something went wrong (${error.response?.statusCode ?? 'unknown'}).',
        statusCode: error.response?.statusCode,
      );
    }
    return ApiException('Something went wrong. Please try again.');
  }

  static String _extractMessage(Map<String, dynamic> data, int? statusCode) {
    final keys = ['error_message', 'message', 'detail', 'error'];
    for (final key in keys) {
      final v = data[key];
      if (v is String && v.isNotEmpty) return v;
    }
    // Field-level validation errors: pick the first one.
    for (final entry in data.entries) {
      final v = entry.value;
      if (v is List && v.isNotEmpty) {
        return '${entry.key}: ${v.first}';
      }
      if (v is String && entry.key == 'pin') return 'Incorrect PIN';
    }
    if (statusCode == 400) return 'Please check the form and try again.';
    if (statusCode == 403) return 'You do not have permission to do that.';
    if (statusCode == 404) return 'Not found.';
    return 'Something went wrong. Please try again.';
  }
}

/// Request logger — installed when [Perf.enabled] (debug, or release built
/// with `--dart-define=PERF_LOG=true`).
class _PerfInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra[ApiClient.kPerfStartKey] = DateTime.now();
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    ApiClient._perfBytes(
        response.requestOptions, response.statusCode, response.data);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    ApiClient._perfBytes(
        err.requestOptions, err.response?.statusCode, err.response?.data,
        error: err);
    handler.next(err);
  }
}
