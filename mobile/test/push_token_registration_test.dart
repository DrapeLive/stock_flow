import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/notifications/push_token_registration.dart';

void main() {
  group('PushTokenRegistration', () {
    test('a token received before session restore registers for that user',
        () async {
      final registered = <(String, int)>[];
      final registration = PushTokenRegistration(
        getMessagingToken: () async => 'token-a',
        register: (token, userId) async => registered.add((token, userId)),
        unregister: (_, __) async {},
        deleteMessagingToken: () async {},
        isRetryable: (_) => false,
        retryDelay: (_) => Duration.zero,
        onError: (_, __) {},
      );

      await registration.tokenRefreshed('token-a');
      await registration.activate(userId: 17, accessToken: 'access-a');

      expect(registered, [('token-a', 17)]);
      await registration.deactivate(accessToken: 'access-a');
    });

    test('retries transient registration failures', () async {
      var attempts = 0;
      final registered = Completer<void>();
      final registration = PushTokenRegistration(
        getMessagingToken: () async => 'token-a',
        register: (token, userId) async {
          attempts++;
          if (attempts == 1) throw StateError('offline');
          expect(token, 'token-a');
          expect(userId, 17);
          registered.complete();
        },
        unregister: (_, __) async {},
        deleteMessagingToken: () async {},
        isRetryable: (_) => true,
        retryDelay: (_) => const Duration(milliseconds: 1),
        onError: (_, __) {},
      );

      await expectLater(
        registration.activate(
          userId: 17,
          accessToken: 'access-a',
        ),
        throwsStateError,
      );
      await registered.future.timeout(const Duration(seconds: 1));
      expect(attempts, 2);
      await registration.deactivate(accessToken: 'access-a');
    });

    test('retries token retrieval after a transient failure', () async {
      var tokenReads = 0;
      var registrations = 0;
      final registered = Completer<void>();
      final registration = PushTokenRegistration(
        getMessagingToken: () async {
          tokenReads++;
          if (tokenReads == 1) throw StateError('offline');
          return 'token-a';
        },
        register: (_, __) async {
          registrations++;
          registered.complete();
        },
        unregister: (_, __) async {},
        deleteMessagingToken: () async {},
        isRetryable: (_) => true,
        retryDelay: (_) => const Duration(milliseconds: 1),
        onError: (_, __) {},
      );

      await expectLater(
        registration.activate(userId: 17, accessToken: 'access-a'),
        throwsStateError,
      );
      await registered.future.timeout(const Duration(seconds: 1));

      expect(tokenReads, 2);
      expect(registrations, 1);
      await registration.deactivate(accessToken: 'access-a');
    });

    test('does not duplicate registration for the same user and token',
        () async {
      var registrations = 0;
      final registration = PushTokenRegistration(
        getMessagingToken: () async => 'token-a',
        register: (_, __) async {
          registrations++;
        },
        unregister: (_, __) async {},
        deleteMessagingToken: () async {},
        isRetryable: (_) => false,
        retryDelay: (_) => const Duration(milliseconds: 1),
        onError: (_, __) {},
      );

      await registration.activate(
        userId: 17,
        accessToken: 'access-a',
      );
      await registration.activate(
        userId: 17,
        accessToken: 'access-a',
      );

      expect(registrations, 1);
      await registration.deactivate(accessToken: 'access-a');
    });

    test('unregisters a refreshed token before registering its replacement',
        () async {
      final events = <String>[];
      final registration = PushTokenRegistration(
        getMessagingToken: () async => 'token-a',
        register: (token, userId) async =>
            events.add('register:$userId:$token'),
        unregister: (token, access) async =>
            events.add('unregister:$access:$token'),
        deleteMessagingToken: () async {},
        isRetryable: (_) => false,
        retryDelay: (_) => const Duration(milliseconds: 1),
        onError: (_, __) {},
      );

      await registration.activate(
        userId: 17,
        accessToken: 'access-a',
      );
      await registration.tokenRefreshed('token-b');

      expect(events, [
        'register:17:token-a',
        'unregister:access-a:token-a',
        'register:17:token-b',
      ]);
      await registration.deactivate(accessToken: 'access-a');
    });

    test('removes the old association before activating another account',
        () async {
      final events = <String>[];
      var messagingToken = 'token-a';
      final registration = PushTokenRegistration(
        getMessagingToken: () async => messagingToken,
        register: (token, userId) async =>
            events.add('register:$userId:$token'),
        unregister: (token, access) async =>
            events.add('unregister:$access:$token'),
        deleteMessagingToken: () async => events.add('delete-local-token'),
        isRetryable: (_) => false,
        retryDelay: (_) => const Duration(milliseconds: 1),
        onError: (_, __) {},
      );

      await registration.activate(
        userId: 17,
        accessToken: 'access-a',
      );
      await registration.deactivate(accessToken: 'access-a');
      messagingToken = 'token-b';
      await registration.activate(
        userId: 29,
        accessToken: 'access-b',
      );

      expect(events, [
        'register:17:token-a',
        'unregister:access-a:token-a',
        'delete-local-token',
        'register:29:token-b',
      ]);
      await registration.deactivate(accessToken: 'access-b');
    });

    test('refuses account change if server unregister and token deletion fail',
        () async {
      final registration = PushTokenRegistration(
        getMessagingToken: () async => 'token-a',
        register: (_, __) async {},
        unregister: (_, __) async => throw StateError('offline'),
        deleteMessagingToken: () async => throw StateError('offline'),
        isRetryable: (_) => false,
        retryDelay: (_) => const Duration(milliseconds: 1),
        onError: (_, __) {},
      );
      await registration.activate(
        userId: 17,
        accessToken: 'access-a',
      );

      await expectLater(
        registration.deactivate(accessToken: 'access-a'),
        throwsA(isA<PushTokenCleanupException>()),
      );
      await expectLater(
        registration.activate(
          userId: 29,
          accessToken: 'access-b',
        ),
        throwsStateError,
      );
    });
  });
}
