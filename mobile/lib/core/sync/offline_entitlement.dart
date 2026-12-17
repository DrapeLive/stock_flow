import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

typedef OfflineTime = ({int boot, int elapsed});

/// The native clock survives process death and includes time spent suspended.
/// A reboot ends the offline grant until the server can authorize it again.
class OfflineEntitlement {
  static const _clock = MethodChannel('stockflow/offline-time');
  static const _storage = FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const _key = 'stockflow.offline-installation';
  static const maximum = Duration(hours: 8);
  static const expiredMessage =
      'Offline access has expired. Connect to the internet to securely renew access.';
  static Future<String?>? _installation;

  static Future<OfflineTime?> sample() async {
    try {
      final value = await _clock.invokeMapMethod<String, int>('sample');
      final boot = value?['boot'];
      final elapsed = value?['elapsed'];
      if (boot == null || boot < 0 || elapsed == null || elapsed < 0) {
        return null;
      }
      return (boot: boot, elapsed: elapsed);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<String?> device() => _installation ??= _readDevice();

  static Future<String?> _readDevice() async {
    try {
      final saved = await _storage.read(key: _key);
      if (saved != null) return saved;
      final random = Random.secure();
      final id = List.generate(
              32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join();
      await _storage.write(key: _key, value: id);
      return id;
    } catch (_) {
      _installation = null;
      return null;
    }
  }

  static String? session(Object? access) {
    try {
      final payload = (access as String).split('.')[1];
      final claims = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(payload)))) as Map;
      return (claims['session'] ?? claims['jti']) as String?;
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> verify(Object? envelope) async {
    if (envelope is! Map) return null;
    try {
      final wire = {
        for (final field in ['payload', 'signature', 'key'])
          field: envelope[field] as String,
      };
      if (wire.values.any((value) => value.length > 4096) ||
          await _clock.invokeMethod<bool>('verify', wire) != true) {
        return null;
      }
      final claims = jsonDecode(utf8.decode(base64.decode(wire['payload']!)));
      return claims is Map<String, dynamic>
          ? {...claims, 'proof': wire['signature']}
          : null;
    } on Exception {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// Called only for a completed authenticated delta. SQLCipher authenticates
  /// the persisted response and its local time anchor.
  static String? accept(
    Object? envelope,
    OfflineTime started, {
    required String origin,
    required String scope,
    required String workspace,
    required String projection,
    required String device,
    required String? session,
  }) {
    if (envelope is! Map ||
        envelope['schema'] != 1 ||
        envelope['origin'] != origin ||
        envelope['scope'] != scope ||
        envelope['workspace'] != workspace ||
        envelope['projection'] != projection ||
        envelope['device'] != device ||
        session == null ||
        envelope['session'] != session ||
        envelope['proof'] is! String ||
        (envelope['proof'] as String).isEmpty) {
      return null;
    }
    final issued = envelope['issued_at'];
    final expires = envelope['expires_at'];
    if (issued is! int ||
        expires is! int ||
        expires <= issued ||
        expires - issued > maximum.inMilliseconds) {
      return null;
    }
    return jsonEncode({
      'session': session,
      'device': device,
      'boot': started.boot,
      'anchor': started.elapsed,
      'duration': expires - issued,
      'proof': envelope['proof'],
    });
  }

  static int? remaining(Object? stored, OfflineTime time,
      {required String? device, required String? session}) {
    try {
      final grant = jsonDecode(stored as String) as Map;
      final anchor = grant['anchor'] as int;
      final duration = grant['duration'] as int;
      if (device == null ||
          session == null ||
          grant['device'] != device ||
          grant['session'] != session ||
          grant['boot'] != time.boot ||
          anchor < 0 ||
          time.elapsed < anchor ||
          duration <= 0 ||
          duration > maximum.inMilliseconds) {
        return null;
      }
      final left = duration - (time.elapsed - anchor);
      return left > 0 ? left : null;
    } catch (_) {
      return null;
    }
  }
}
