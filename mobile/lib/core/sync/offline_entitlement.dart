import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../utils/perf.dart';

typedef OfflineTime = ({int boot, int elapsed});
typedef OfflineSession = ({String family, int generation});

/// The native clock survives process death and includes time spent suspended.
/// A reboot ends the offline grant until the server can authorize it again.
class OfflineEntitlement {
  static const _clock = MethodChannel('stockflow/offline-time');
  static const _androidMaterial = MethodChannel('stockflow/offline-material');
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _key = 'stockflow.offline-installation';
  static const _catalogueKey = 'stockflow.offline-catalogue-anchor';
  static const maximum = Duration(hours: 8);
  static const expiredMessage =
      'Offline access has expired. Connect to the internet to securely renew access.';
  static Future<String?>? _installation;
  static Future<({String? device, String? anchor})>? _materialRead;

  // Read both entitlement values together and share only an in-flight read.
  // A subsequent check goes back to secure storage, even after a read failure.
  static Future<({String? device, String? anchor})> _material() =>
      _materialRead ??=
          _readMaterial().whenComplete(() => _materialRead = null);

  static Future<({String? device, String? anchor})> _readMaterial() async {
    try {
      final values =
          await _androidMaterial.invokeMapMethod<String, String?>('read');
      return (device: values?['device'], anchor: values?['anchor']);
    } on MissingPluginException {
      // Use the existing secure store on hosts without the Android bridge.
    }
    final values = await _storage.readAll();
    return (device: values[_key], anchor: values[_catalogueKey]);
  }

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

  static Future<String?> device() =>
      _installation ??= _readDevice().whenComplete(() => _installation = null);

  static Future<String?> _readDevice() async {
    try {
      final saved = await _storage.read(key: _key);
      if (saved != null) return saved;
      final id = nonce();
      await _storage.write(key: _key, value: id);
      return id;
    } catch (_) {
      return null;
    }
  }

  static String nonce() {
    final random = Random.secure();
    return List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static Map? _claims(Object? access) {
    try {
      final payload = (access as String).split('.')[1];
      return jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(payload))),
      ) as Map;
    } catch (_) {
      return null;
    }
  }

  static OfflineSession? authority(Object? access) {
    final claims = _claims(access);
    final family = claims?['session'] ?? claims?['jti'];
    final generation = claims?['credential_generation'] ?? 0;
    if (family is! String || family.isEmpty || generation is! int) return null;
    return (family: family, generation: generation);
  }

  static int accessDeadline(Object? access) {
    final exp = _claims(access)?['exp'];
    return exp is int ? exp * 1000 : 0;
  }

  static String? session(Object? access) => authority(access)?.family;

  static Future<Map<String, dynamic>?> verify(
    Object? envelope, {
    required String origin,
    required String nonce,
  }) async {
    if (envelope is! Map) return null;
    try {
      final wire = {
        for (final field in ['payload', 'signature', 'key'])
          field: envelope[field] as String,
      };
      if (wire.values.any((value) => value.length > 4096)) return null;
      final claims = jsonDecode(utf8.decode(base64.decode(wire['payload']!)));
      if (claims is! Map<String, dynamic> ||
          claims['origin'] != origin ||
          (claims['schema'] != 1 &&
              (claims['schema'] != 2 || claims['nonce'] != nonce))) return null;
      final keyName =
          'stockflow.offline-issuer.${sha256.convert(utf8.encode(origin))}';
      final key = await _storage.read(key: keyName);
      if (key != null && key != wire['key']) {
        Perf.log('offline:grant', 'The response issuer differs from the trusted issuer.');
        return null;
      }
      if (await _clock.invokeMethod<bool>('verify', wire) != true) return null;
      // This method only receives a live authenticated API response. Pin its
      // verified issuer to the API origin, never to a restored grant envelope.
      if (key == null) {
        final established = await _storage.read(key: keyName);
        if (established != null && established != wire['key']) return null;
        if (established == null)
          await _storage.write(key: keyName, value: wire['key']);
      }
      return {...claims, 'proof': wire['signature']};
    } catch (_) {
      return null;
    }
  }

  static Future<String?> sealCatalogue(String grant) async {
    try {
      var key = await _storage.read(key: _catalogueKey);
      if (key == null) {
        key = nonce();
        await _storage.write(key: _catalogueKey, value: key);
      }
      return jsonEncode({'grant': grant, 'mac': _catalogueMac(key, grant)});
    } catch (_) {
      return null;
    }
  }

  static Future<String?> openCatalogue(Object? stored) async {
    if (stored is! String) return null;
    try {
      return _openCatalogue(stored, (await _material()).anchor);
    } catch (_) {
      return null;
    }
  }

  static Future<({String grant, String device})?> readStoredGrant(
      Object? stored, {required bool sealed}) async {
    if (stored is! String) return null;
    try {
      final material = await _material();
      final device = material.device;
      if (device == null) return null;
      final grant = sealed ? _openCatalogue(stored, material.anchor) : stored;
      return grant == null ? null : (grant: grant, device: device);
    } catch (_) {
      return null;
    }
  }

  static String? _openCatalogue(String stored, String? key) {
    if (key == null) return null;
    try {
      final data = jsonDecode(stored) as Map;
      final grant = data['grant'] as String;
      final mac = data['mac'];
      return mac is String && _catalogueMac(key, grant) == mac
          ? grant
          : null;
    } catch (_) {
      return null;
    }
  }

  static String _catalogueMac(String key, String grant) =>
      Hmac(sha256, utf8.encode(key)).convert(utf8.encode(grant)).toString();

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
    int? generation,
    String? nonce,
    String? cursor,
    String? source,
  }) {
    if (envelope is! Map ||
        !const {1, 2}.contains(envelope['schema']) ||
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
    final version = envelope['schema'];
    if (version == 2) {
      final owner = scope.split(':');
      if (owner.length < 5 ||
          nonce == null ||
          cursor == null ||
          generation == null ||
          envelope['nonce'] != nonce ||
          envelope['cursor'] != cursor ||
          envelope['source'] != source ||
          envelope['tenant'] != int.tryParse(owner[0]) ||
          envelope['user'] != int.tryParse(owner[1]) ||
          envelope['role'] != owner[2] ||
          envelope['credential_generation'] != generation ||
          envelope['projection_schema'] != 2) return null;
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
      if (version == 2) ...{
        'schema': 2,
        'origin': origin,
        'scope': scope,
        'workspace': workspace,
        'projection': projection,
        'generation': generation,
        'cursor': cursor,
      },
    });
  }

  static int? remaining(
    Object? stored,
    OfflineTime time, {
    required String? device,
    required String? session,
    int? generation,
    String? origin,
    String? scope,
    String? cursor,
    String? projection,
    String? workspace,
    int? legacyAccessRemaining,
  }) {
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
      if (grant['schema'] == 2 &&
          (generation == null ||
              grant['generation'] != generation ||
              origin == null ||
              grant['origin'] != origin ||
              scope == null ||
              grant['scope'] != scope ||
              cursor == null ||
              grant['cursor'] != cursor ||
              projection == null ||
              grant['projection'] != projection ||
              workspace == null ||
              grant['workspace'] != workspace)) return null;
      final left = duration - (time.elapsed - anchor);
      final allowed = grant['schema'] != 2 && legacyAccessRemaining != null
          ? min(left, legacyAccessRemaining)
          : left;
      return allowed > 0 ? allowed : null;
    } catch (_) {
      return null;
    }
  }
}
