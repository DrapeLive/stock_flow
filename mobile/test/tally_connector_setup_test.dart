import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/features/tally/tally_connector_setup_screen.dart';

import 'helpers.dart';

void main() {
  const workspace = '42:7';
  const deviceId = 'de650e39-4657-433d-a2da-a91106093a9a';
  const code = 'sfp1.fixture-pairing-code';
  const path = '/api/tally/device-pairing/';

  setUp(() async {
    await resetTestInfra();
    ApiClient.setWorkspace(workspace);
  });

  testWidgets('pastes a device ID and copies the code for the pinned workspace',
      (tester) async {
    useTallSurface(tester);
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': ' $deviceId\n'};
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    RequestOptions? request;
    ApiClient.dio.interceptors.add(
      InterceptorsWrapper(onRequest: (options, handler) {
        request = options;
        handler.next(options);
      }),
    );
    dioAdapter.onPost(
      path,
      (server) => server.reply(201, {
        'code': code,
        'expires_at': DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 5))
            .toIso8601String(),
      }),
      queryParameters: {'company': 42},
      data: const JsonBody({'device': deviceId}),
    );
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyConnectorSetupScreen(), container);

    await tester.enterText(find.byType(TextField), code);
    await tester.pump();
    await tester.tap(find.text('Create pairing code'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the device ID shown in Windows Setup.'),
        findsOneWidget);
    expect(request, isNull);

    await tester.tap(find.byTooltip('Paste device ID'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create pairing code'));
    await tester.pumpAndSettle();
    expect(request?.headers['X-StockFlow-Workspace'], workspace);
    expect(request?.headers['X-StockFlow-Commercial-Protocol'], '2');
    expect(find.text(code), findsOneWidget);

    await tester.tap(find.text('Copy pairing code'));
    await tester.pumpAndSettle();
    expect(copied, code);
    ApiClient.setWorkspace('43:1');
    await tester.pumpAndSettle();
    expect(find.text(code), findsNothing);
    expect(find.text(deviceId), findsNothing);
  });

  testWidgets('discards a response if the workspace changed mid-request',
      (tester) async {
    useTallSurface(tester);
    dioAdapter.onPost(
      path,
      (server) => server.reply(
        201,
        {
          'code': code,
          'expires_at': DateTime.now()
              .toUtc()
              .add(const Duration(minutes: 5))
              .toIso8601String(),
        },
        delay: const Duration(seconds: 1),
      ),
      queryParameters: {'company': 42},
      data: const JsonBody({'device': deviceId}),
    );
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyConnectorSetupScreen(), container);
    await tester.enterText(find.byType(TextField), deviceId);
    await tester.pump();
    await tester.tap(find.text('Create pairing code'));
    await tester.pump();
    expect(find.text('Creating code…'), findsOneWidget);
    ApiClient.setWorkspace('43:1');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text(code), findsNothing);
    expect(find.text('Creating code…'), findsNothing);
  });
}
