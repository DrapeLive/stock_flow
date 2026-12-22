import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

import 'package:stock_flow_admin/core/api/api_client.dart';

import 'helpers.dart';

void main() {
  setUp(resetTestInfra);
  tearDown(() {
    ApiClient.onUnauthorized = null;
    ApiClient.setToken(null);
  });

  test('token registration uses the active authenticated session', () async {
    final authorization = Completer<String?>();
    ApiClient.setToken('access-a');
    ApiClient.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          authorization.complete(options.headers['Authorization'] as String?);
          handler.next(options);
        },
      ),
    );
    dioAdapter.onPost(
      '/api/notification/register-token/',
      (server) => server.reply(200, const {'registered': true}),
      data: Matchers.any,
    );

    await ApiClient.dio.post<void>(
      '/api/notification/register-token/',
      data: const {'token': 'device-token', 'platform': 'android'},
    );

    expect(await authorization.future, 'Bearer access-a');
  });

  test('unregister 401 does not race the session cleanup flow', () async {
    var unauthorizedCalls = 0;
    ApiClient.setToken('access-a');
    ApiClient.onUnauthorized = () => unauthorizedCalls++;
    dioAdapter.onPost(
      '/api/notification/unregister-token/',
      (server) => server.reply(401, const <String, dynamic>{}),
      data: Matchers.any,
    );

    await expectLater(
      ApiClient.dio.post<void>(
        '/api/notification/unregister-token/',
        data: const {'token': 'device-token'},
        options: Options(
          headers: const {'Authorization': 'Bearer access-a'},
        ),
      ),
      throwsA(isA<DioException>()),
    );

    expect(unauthorizedCalls, 0);
  });
}
