import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/logger.dart';

/// Trusted device registry — mobile client of the `account-devices` Edge
/// Function (platform repo `docs/security/DEVICE-REGISTRY.md` §6,
/// `contract_version: 1`).
///
/// * After a sign-in / cold start ([DeviceRegistryService.start]) and on
///   resume (at most every [DeviceRegistryService.resumeInterval]) the app
///   registers itself with a random install key kept in the Keychain /
///   Keystore. The key is not a fingerprint; the server stores only
///   `sha256(user_id + ':' + key)`. It survives sign-out (contract).
/// * Only the closed field list is sent: platform, app code + version, OS
///   name + version (the server keeps the major), model FAMILY. No IMEI,
///   serial, advertising id, vendor id, IP or User-Agent.
/// * Feature-detected: a 404 (function not deployed) or `{available: false}`
///   (table not there yet) is silent — nothing is shown, nothing retried
///   before the next interval.
/// * `{revoked: true}` (this session's device was signed out remotely) or a
///   session the server no longer knows → clean local sign-out through the
///   injected `signOut` (CoreInitializer.signOut) and [revokedStream].
const int kDeviceRegistryContractVersion = 1;

/// Name of the Edge Function.
const String kAccountDevicesFunction = 'account-devices';

/// The contract's install-key alphabet and length.
final RegExp kDeviceKeyPattern = RegExp(r'^[A-Za-z0-9_-]{16,128}$');

/// A new install key: 32 bytes from the platform CSPRNG, base64url without
/// padding (43 characters of `[A-Za-z0-9_-]`).
String generateDeviceKey([Random? random]) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}

/// `session_id` claim of an access token — used ONLY to decide when to
/// register again (the server reads the verified token itself).
String? sessionIdOfAccessToken(String? token) {
  try {
    final parts = (token ?? '').split('.');
    if (parts.length < 2) return null;
    final payload =
        jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    final v = payload is Map ? payload['session_id'] : null;
    return v is String && v.isNotEmpty ? v : null;
  } catch (_) {
    return null;
  }
}

// ============================================================================
// MODELS
// ============================================================================

/// One row of the caller's own registry (RLS: own rows only).
class AccountDevice {
  final String id;
  final String platform;
  final String? appCode;
  final String? appVersion;
  final String? osName;
  final String? osMajor;
  final String? modelFamily;
  final String? label;
  final String? countryCode;
  final DateTime? firstSeenAt;
  final DateTime? lastSeenAt;
  final DateTime? revokedAt;

  const AccountDevice({
    required this.id,
    required this.platform,
    this.appCode,
    this.appVersion,
    this.osName,
    this.osMajor,
    this.modelFamily,
    this.label,
    this.countryCode,
    this.firstSeenAt,
    this.lastSeenAt,
    this.revokedAt,
  });

  /// Columns read by the list (the contract's own-row view).
  static const String columns =
      'id, platform, app_code, app_version, os_name, os_major, model_family, '
      'label, country_code, first_seen_at, last_seen_at, revoked_at';

  bool get isRevoked => revokedAt != null;

  /// Name to show: the user's label, else the model family, else the OS.
  String? get displayName {
    for (final v in [label, modelFamily, osName]) {
      if (v != null && v.trim().isNotEmpty) return v.trim();
    }
    return null;
  }

  factory AccountDevice.fromJson(Map<String, dynamic> json) {
    String? str(String k) {
      final v = json[k];
      return v == null ? null : '$v';
    }

    DateTime? date(String k) {
      final v = json[k];
      return v is String ? DateTime.tryParse(v) : null;
    }

    return AccountDevice(
      id: '${json['id']}',
      platform: str('platform') ?? '',
      appCode: str('app_code'),
      appVersion: str('app_version'),
      osName: str('os_name'),
      osMajor: str('os_major'),
      modelFamily: str('model_family'),
      label: str('label'),
      countryCode: str('country_code'),
      firstSeenAt: date('first_seen_at'),
      lastSeenAt: date('last_seen_at'),
      revokedAt: date('revoked_at'),
    );
  }
}

/// What the app tells the server about itself (closed list, no ids).
class DeviceDescription {
  /// `ios` | `android`.
  final String platform;
  final String osName;
  final String? osVersion;
  final String? modelFamily;

  const DeviceDescription({
    required this.platform,
    required this.osName,
    this.osVersion,
    this.modelFamily,
  });
}

enum DeviceRegistrationOutcome {
  /// Registered / heartbeat accepted.
  registered,

  /// Not due yet (throttled) or nobody signed in / unsupported platform.
  skipped,

  /// Server side not deployed yet (404 / `available: false`) — silent.
  notAvailable,

  /// This device was signed out remotely; the app signed out locally.
  revoked,

  /// Network / server error; the next start or resume retries.
  failed,
}

enum DeviceListStatus { available, notAvailable, failed }

class DeviceListResult {
  final DeviceListStatus status;
  final List<AccountDevice> devices;

  const DeviceListResult(this.status, [this.devices = const []]);
}

enum DeviceRevokeResult { ok, already, notAvailable, forbidden, notFound, failed }

// ============================================================================
// DEVICE DESCRIPTION (native)
// ============================================================================

/// Source of [DeviceDescription]; `null` = platform without a registry
/// (web / desktop: nothing is registered from here).
abstract class DeviceInfoSource {
  Future<DeviceDescription?> describe();
}

/// Reads the model and OS version from the core plugin's `deviceSummary`
/// (no hardware ids are read natively either). Falls back to the platform
/// name alone when the native half is missing.
class NativeDeviceInfoSource implements DeviceInfoSource {
  static const MethodChannel _channel =
      MethodChannel('protoolbag_core/security');

  @override
  Future<DeviceDescription?> describe() async {
    if (kIsWeb) return null;
    final bool ios;
    if (Platform.isIOS) {
      ios = true;
    } else if (Platform.isAndroid) {
      ios = false;
    } else {
      return null;
    }
    Map<String, dynamic>? native;
    try {
      native = await _channel.invokeMapMethod<String, dynamic>('deviceSummary');
    } catch (_) {
      native = null; // older native half / plugin missing
    }
    if (ios) {
      return DeviceDescription(
        platform: 'ios',
        osName: (native?['kind'] as String?)?.startsWith('iPad') == true
            ? 'iPadOS'
            : 'iOS',
        osVersion: native?['osVersion'] as String? ??
            osVersionFromPlatformString(Platform.operatingSystemVersion),
        modelFamily: iosModelFamily(
            native?['model'] as String?, native?['kind'] as String?),
      );
    }
    return DeviceDescription(
      platform: 'android',
      osName: 'Android',
      osVersion: native?['osVersion'] as String?,
      modelFamily: androidModelFamily(
          native?['manufacturer'] as String?, native?['model'] as String?),
    );
  }
}

/// "Version 18.1 (Build 22B83)" → "18.1"; nothing usable → null.
String? osVersionFromPlatformString(String? s) {
  final m = RegExp(r'(\d{1,4}(?:\.\d{1,4}){0,2})').firstMatch(s ?? '');
  return m?.group(1);
}

/// Marketing FAMILY of an iPhone / iPad model identifier: "iPhone15,4" →
/// "iPhone 15" (Pro / Plus / Max fold into the generation — coarser is the
/// point). Unknown identifiers fall back to the device kind ("iPhone").
String iosModelFamily(String? identifier, String? kind) {
  final id = (identifier ?? '').trim();
  final fallback = (kind != null && kind.trim().isNotEmpty)
      ? kind.trim()
      : (id.startsWith('iPad') ? 'iPad' : 'iPhone');
  final m = RegExp(r'^iPhone(\d+),(\d+)$').firstMatch(id);
  if (m == null) return id.startsWith('iPad') ? 'iPad' : fallback;
  final major = int.parse(m.group(1)!);
  final minor = int.parse(m.group(2)!);
  switch (major) {
    case 12:
      return minor == 8 ? 'iPhone SE' : 'iPhone 11';
    case 13:
      return 'iPhone 12';
    case 14:
      if (minor == 6) return 'iPhone SE';
      return (minor == 7 || minor == 8) ? 'iPhone 14' : 'iPhone 13';
    case 15:
      return (minor == 4 || minor == 5) ? 'iPhone 15' : 'iPhone 14';
    case 16:
      return 'iPhone 15';
    case 17:
      return 'iPhone 16';
    case 18:
      return 'iPhone 17';
    default:
      return 'iPhone';
  }
}

/// Android model name: "Pixel 8", "Samsung SM-S918B" (manufacturer prefixed
/// when the model does not already name it). Never an id.
String androidModelFamily(String? manufacturer, String? model) {
  final mo = (model ?? '').trim();
  final ma = (manufacturer ?? '').trim();
  if (mo.isEmpty) return ma.isEmpty ? 'Android' : _capitalise(ma);
  if (ma.isEmpty || mo.toLowerCase().startsWith(ma.toLowerCase())) {
    return _clip(mo);
  }
  return _clip('${_capitalise(ma)} $mo');
}

String _capitalise(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

String _clip(String s) => s.length <= 64 ? s : s.substring(0, 64);

// ============================================================================
// LOCAL STATE (install key + per-user registration state)
// ============================================================================

/// Install key and the per-user "last registered" state.
abstract class DeviceKeyStore {
  Future<String?> readKey();
  Future<void> writeKey(String key);
  Future<String?> readState(String userId);
  Future<void> writeState(String userId, String value);
  Future<void> deleteState(String userId);
}

/// Keychain / Keystore storage (`ptb.device.key`, same name as the web
/// client's localStorage key).
class SecureDeviceKeyStore implements DeviceKeyStore {
  SecureDeviceKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
              ),
            );

  final FlutterSecureStorage _storage;

  static const String keyName = 'ptb.device.key';
  static const String statePrefix = 'ptb.device.reg.';

  @override
  Future<String?> readKey() => _storage.read(key: keyName);

  @override
  Future<void> writeKey(String key) => _storage.write(key: keyName, value: key);

  @override
  Future<String?> readState(String userId) =>
      _storage.read(key: '$statePrefix$userId');

  @override
  Future<void> writeState(String userId, String value) =>
      _storage.write(key: '$statePrefix$userId', value: value);

  @override
  Future<void> deleteState(String userId) =>
      _storage.delete(key: '$statePrefix$userId');
}

/// In-memory store (tests).
class InMemoryDeviceKeyStore implements DeviceKeyStore {
  String? key;
  final Map<String, String> states = {};

  @override
  Future<String?> readKey() async => key;

  @override
  Future<void> writeKey(String k) async => key = k;

  @override
  Future<String?> readState(String userId) async => states[userId];

  @override
  Future<void> writeState(String userId, String value) async =>
      states[userId] = value;

  @override
  Future<void> deleteState(String userId) async => states.remove(userId);
}

class _RegState {
  final DateTime at;
  final String? session;
  final String? deviceId;
  final bool unavailable;

  const _RegState(this.at, this.session, this.deviceId, this.unavailable);

  String encode() => jsonEncode({
        'at': at.toUtc().toIso8601String(),
        'session': session,
        'device_id': deviceId,
        'unavailable': unavailable,
      });

  static _RegState? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final at = DateTime.tryParse('${m['at']}');
      if (at == null) return null;
      return _RegState(at, m['session'] as String?, m['device_id'] as String?,
          m['unavailable'] == true);
    } catch (_) {
      return null;
    }
  }
}

// ============================================================================
// TRANSPORT
// ============================================================================

class DeviceApiResponse {
  final int status;
  final Map<String, dynamic>? body;

  const DeviceApiResponse(this.status, [this.body]);
}

/// Thrown by [DeviceRegistryApi.listMine] / [DeviceRegistryApi.setLabel]
/// when the server side does not exist yet (proposal not applied).
class DeviceRegistryNotAvailable implements Exception {
  const DeviceRegistryNotAvailable();
}

/// Server calls of the registry (injectable for tests).
abstract class DeviceRegistryApi {
  /// POST to `account-devices`. HTTP errors come back as a status; only a
  /// transport failure throws.
  Future<DeviceApiResponse> post(Map<String, dynamic> body);

  /// Own rows, newest first.
  Future<List<Map<String, dynamic>>> listMine();

  /// `fn_account_device_set_label`; true = the row was the caller's.
  Future<bool> setLabel(String deviceId, String? label);

  /// Refresh the auth session: `true` refreshed, `false` the server no
  /// longer knows the session (signed out remotely / expired). A network
  /// failure throws.
  Future<bool> refreshSession();
}

/// True when PostgREST says the table / function is not there yet.
bool isDeviceRegistryMissing(Object error) {
  if (error is PostgrestException) {
    const codes = {'42P01', '42883', 'PGRST202', 'PGRST205'};
    if (codes.contains(error.code)) return true;
    return RegExp(r'Could not find the (table|function)|does not exist',
            caseSensitive: false)
        .hasMatch(error.message);
  }
  return false;
}

class SupabaseDeviceRegistryApi implements DeviceRegistryApi {
  SupabaseDeviceRegistryApi(this._supabase);
  final SupabaseClient _supabase;

  static Map<String, dynamic>? _map(Object? v) {
    if (v is Map) return v.cast<String, dynamic>();
    if (v is String && v.isNotEmpty) {
      try {
        final d = jsonDecode(v);
        if (d is Map) return d.cast<String, dynamic>();
      } catch (_) {}
    }
    return null;
  }

  @override
  Future<DeviceApiResponse> post(Map<String, dynamic> body) async {
    try {
      final res =
          await _supabase.functions.invoke(kAccountDevicesFunction, body: body);
      return DeviceApiResponse(res.status, _map(res.data));
    } on FunctionException catch (e) {
      return DeviceApiResponse(e.status, _map(e.details));
    }
  }

  @override
  Future<List<Map<String, dynamic>>> listMine() async {
    try {
      final rows = await _supabase
          .from('account_devices')
          .select(AccountDevice.columns)
          .order('last_seen_at', ascending: false);
      return List<Map<String, dynamic>>.from(
          (rows as List).map((r) => (r as Map).cast<String, dynamic>()));
    } catch (e) {
      if (isDeviceRegistryMissing(e)) throw const DeviceRegistryNotAvailable();
      rethrow;
    }
  }

  @override
  Future<bool> setLabel(String deviceId, String? label) async {
    try {
      final res = await _supabase.rpc('fn_account_device_set_label',
          params: {'p_device_id': deviceId, 'p_label': label ?? ''});
      return res == true;
    } catch (e) {
      if (isDeviceRegistryMissing(e)) throw const DeviceRegistryNotAvailable();
      rethrow;
    }
  }

  @override
  Future<bool> refreshSession() async {
    try {
      final res = await _supabase.auth.refreshSession();
      return res.session != null;
    } on AuthRetryableFetchException {
      rethrow; // network / server trouble: not a remote sign-out
    } on AuthSessionMissingException {
      return false;
    } on AuthException catch (e) {
      final code = e.statusCode ?? '';
      if (code == '400' || code == '401' || code == '403') return false;
      rethrow;
    }
  }
}

// ============================================================================
// SERVICE
// ============================================================================

class DeviceRegistryService with WidgetsBindingObserver {
  DeviceRegistryService({
    required DeviceRegistryApi api,
    required DeviceKeyStore keyStore,
    required DeviceInfoSource info,
    required String? Function() userId,
    required String? Function() accessToken,
    required String? Function() appCode,
    Future<String?> Function()? appVersion,
    String? Function()? pushToken,
    Stream<String>? pushTokenChanges,
    Future<void> Function()? signOut,
    DateTime Function()? clock,
    this.heartbeatInterval = const Duration(hours: 6),
    this.resumeInterval = const Duration(minutes: 30),
  })  : _api = api,
        _keys = keyStore,
        _info = info,
        _userId = userId,
        _accessToken = accessToken,
        _appCode = appCode,
        _appVersion = appVersion,
        _pushToken = pushToken,
        _pushTokenChanges = pushTokenChanges,
        _signOut = signOut,
        _clock = clock ?? DateTime.now;

  final DeviceRegistryApi _api;
  final DeviceKeyStore _keys;
  final DeviceInfoSource _info;
  final String? Function() _userId;
  final String? Function() _accessToken;
  final String? Function() _appCode;
  final Future<String?> Function()? _appVersion;
  final String? Function()? _pushToken;
  final Stream<String>? _pushTokenChanges;
  StreamSubscription<String>? _pushTokenSub;

  /// The push token the last registration carried (null: none sent yet).
  String? _lastSentPushToken;
  final Future<void> Function()? _signOut;
  final DateTime Function() _clock;

  /// Longest gap between registrations; also how long a "not available"
  /// answer is trusted before asking again.
  final Duration heartbeatInterval;

  /// Shortest gap between a resume and the previous registration.
  final Duration resumeInterval;

  final StreamController<void> _revoked = StreamController<void>.broadcast();
  Future<DeviceRegistrationOutcome>? _inFlight;
  bool _started = false;
  bool _signingOut = false;

  /// Fires after this device was signed out remotely and the local sign-out
  /// finished (the shell then goes to the sign-in screen).
  Stream<void> get revokedStream => _revoked.stream;

  /// Register now (sign-in / cold start) and again on every resume.
  Future<DeviceRegistrationOutcome> start() {
    if (!_started) {
      _started = true;
      try {
        WidgetsBinding.instance.addObserver(this);
      } catch (_) {/* no binding (pure Dart test) */}
      _pushTokenSub = _pushTokenChanges?.listen(_onPushToken);
    }
    return registerNow(force: true);
  }

  /// Stop listening for resumes (sign-out / shell closed).
  void stop() {
    if (!_started) return;
    _started = false;
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    unawaited(_pushTokenSub?.cancel());
    _pushTokenSub = null;
  }

  /// A push token arrived after the first registration: register once more,
  /// outside the resume throttle, for this token only. A token the last
  /// registration already carried (or the same token again) does nothing.
  Future<void> _onPushToken(String token) async {
    if (!_started || token.isEmpty || token == _lastSentPushToken) return;
    final pending = _inFlight;
    if (pending != null) {
      // That request may have gone out without the token; wait, then decide.
      try {
        await pending;
      } catch (_) {}
      if (!_started || token == _lastSentPushToken) return;
    }
    await registerNow(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(registerNow());
  }

  /// Register / heartbeat when due ([force]: sign-in / cold start). Never
  /// throws; concurrent calls share one request.
  Future<DeviceRegistrationOutcome> registerNow({bool force = false}) {
    final pending = _inFlight;
    if (pending != null) return pending;
    final f = _register(force).whenComplete(() => _inFlight = null);
    _inFlight = f;
    return f;
  }

  Future<DeviceRegistrationOutcome> _register(bool force) async {
    final uid = _userId();
    if (uid == null || uid.isEmpty || _signingOut) {
      return DeviceRegistrationOutcome.skipped;
    }
    try {
      final description = await _info.describe();
      if (description == null) return DeviceRegistrationOutcome.skipped;

      final session = sessionIdOfAccessToken(_accessToken());
      final state = _RegState.decode(await _keys.readState(uid));
      final now = _clock();
      if (state != null && state.session == session) {
        final age = now.difference(state.at);
        if (state.unavailable && age < heartbeatInterval) {
          return DeviceRegistrationOutcome.notAvailable;
        }
        if (!force && age < resumeInterval) {
          return DeviceRegistrationOutcome.skipped;
        }
      }

      final body = <String, dynamic>{
        'action': 'register',
        'device_key': await _deviceKey(),
        'platform': description.platform,
        'os_name': description.osName,
        if (description.osVersion != null) 'os_version': description.osVersion,
        if (description.modelFamily != null)
          'model_family': description.modelFamily,
      };
      final appCode = _appCode();
      if (appCode != null && appCode.isNotEmpty) body['app_code'] = appCode;
      final version = await _safeAppVersion();
      if (version != null && version.isNotEmpty) body['app_version'] = version;
      final push = _pushToken?.call();
      if (push != null && push.isNotEmpty) body['push_token'] = push;
      // Remember it only once the server has taken the request (see below).
      final sentPush = (push != null && push.isNotEmpty) ? push : null;

      var res = await _api.post(body);
      if (res.status == 401) {
        final bool refreshed;
        try {
          refreshed = await _api.refreshSession();
        } catch (_) {
          return DeviceRegistrationOutcome.failed; // offline: try later
        }
        if (!refreshed) return await _onRevoked(uid);
        res = await _api.post(body);
      }
      final outcome = await _handle(uid, session, res, now);
      if (outcome == DeviceRegistrationOutcome.registered) {
        _lastSentPushToken = sentPush;
      }
      return outcome;
    } catch (e) {
      Logger.debug('Device registry: registration failed: $e');
      return DeviceRegistrationOutcome.failed;
    }
  }

  Future<DeviceRegistrationOutcome> _handle(
      String uid, String? session, DeviceApiResponse res, DateTime now) async {
    final b = res.body ?? const <String, dynamic>{};
    if (res.status == 404) {
      await _keys.writeState(uid, _RegState(now, session, null, true).encode());
      return DeviceRegistrationOutcome.notAvailable;
    }
    if (res.status != 200) return DeviceRegistrationOutcome.failed;
    if (b['revoked'] == true) return _onRevoked(uid);
    if (b['available'] == false) {
      await _keys.writeState(uid, _RegState(now, session, null, true).encode());
      return DeviceRegistrationOutcome.notAvailable;
    }
    final id = b['device_id'];
    if (b['ok'] == true && id is String && id.isNotEmpty) {
      await _keys.writeState(uid, _RegState(now, session, id, false).encode());
      return DeviceRegistrationOutcome.registered;
    }
    return DeviceRegistrationOutcome.failed; // e.g. no_tenant
  }

  Future<DeviceRegistrationOutcome> _onRevoked(String uid) async {
    if (_signingOut) return DeviceRegistrationOutcome.revoked;
    _signingOut = true;
    Logger.info('Device registry: this device was signed out remotely');
    try {
      await _keys.deleteState(uid);
    } catch (_) {}
    try {
      await _signOut?.call();
    } catch (e) {
      Logger.warning('Device registry: local sign-out failed: $e');
    } finally {
      _signingOut = false;
    }
    if (!_revoked.isClosed) _revoked.add(null);
    return DeviceRegistrationOutcome.revoked;
  }

  Future<String?> _safeAppVersion() async {
    try {
      return await _appVersion?.call();
    } catch (_) {
      return null;
    }
  }

  /// The install key: created once with the CSPRNG, kept across sign-outs.
  Future<String> _deviceKey() async {
    final existing = await _keys.readKey();
    if (existing != null && kDeviceKeyPattern.hasMatch(existing)) {
      return existing;
    }
    final fresh = generateDeviceKey();
    await _keys.writeKey(fresh);
    return fresh;
  }

  /// Registry id of THIS device for the signed-in user (marks "This
  /// device" in the list), or null.
  Future<String?> currentDeviceId() async {
    final uid = _userId();
    if (uid == null) return null;
    try {
      return _RegState.decode(await _keys.readState(uid))?.deviceId;
    } catch (_) {
      return null;
    }
  }

  /// The signed-in user's devices (newest first).
  Future<DeviceListResult> listMine() async {
    try {
      final rows = await _api.listMine();
      return DeviceListResult(DeviceListStatus.available,
          rows.map(AccountDevice.fromJson).toList());
    } on DeviceRegistryNotAvailable {
      return const DeviceListResult(DeviceListStatus.notAvailable);
    } catch (e) {
      Logger.debug('Device registry: list failed: $e');
      return const DeviceListResult(DeviceListStatus.failed);
    }
  }

  /// Give a device a name (empty = back to the model name). Max 60 chars.
  Future<bool> rename(String deviceId, String label) async {
    final clean = label.trim();
    try {
      return await _api.setLabel(
          deviceId, clean.isEmpty ? null : _cut(clean, 60));
    } catch (e) {
      Logger.debug('Device registry: rename failed: $e');
      return false;
    }
  }

  static String _cut(String s, int max) =>
      s.length <= max ? s : s.substring(0, max);

  /// Sign another of the user's devices out (own device: no reason needed).
  Future<DeviceRevokeResult> revoke(String deviceId) async {
    try {
      final res =
          await _api.post({'action': 'revoke', 'device_id': deviceId});
      final b = res.body ?? const <String, dynamic>{};
      if (res.status == 200) {
        if (b['available'] == false) return DeviceRevokeResult.notAvailable;
        if (b['ok'] == true) {
          return b['already'] == true
              ? DeviceRevokeResult.already
              : DeviceRevokeResult.ok;
        }
        return DeviceRevokeResult.failed;
      }
      if (res.status == 403) return DeviceRevokeResult.forbidden;
      if (res.status == 404) {
        return b['error'] == 'not_found'
            ? DeviceRevokeResult.notFound
            : DeviceRevokeResult.notAvailable;
      }
      return DeviceRevokeResult.failed;
    } catch (e) {
      Logger.debug('Device registry: revoke failed: $e');
      return DeviceRevokeResult.failed;
    }
  }

  void dispose() {
    stop();
    _revoked.close();
  }
}
