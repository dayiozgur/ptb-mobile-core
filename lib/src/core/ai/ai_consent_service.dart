import '../storage/secure_storage.dart';

/// Per user + tenant consent to send assistant messages to third-party AI
/// model providers (Apple 5.1.2(i)). Stored in the encrypted [SecureStorage]
/// (Keychain / Keystore); nothing is written to the server.
class AiConsentService {
  final SecureStorage _storage;
  final String? Function() _userId;
  final String? Function() _tenantId;

  AiConsentService({
    required SecureStorage storage,
    required String? Function() userId,
    required String? Function() tenantId,
  })  : _storage = storage,
        _userId = userId,
        _tenantId = tenantId;

  /// Null when there is no signed-in user (consent cannot be tied to anyone).
  String? get _key {
    final u = _userId();
    if (u == null || u.isEmpty) return null;
    return 'ai_consent.v1.$u.${_tenantId() ?? '-'}';
  }

  Future<bool> hasConsent() async {
    final k = _key;
    if (k == null) return false;
    try {
      return (await _storage.read(k)) != null;
    } catch (_) {
      return false; // unreadable = not consented (fail closed)
    }
  }

  Future<void> accept() async {
    final k = _key;
    if (k == null) return;
    await _storage.write(
        key: k, value: DateTime.now().toUtc().toIso8601String());
  }

  Future<void> revoke() async {
    final k = _key;
    if (k == null) return;
    await _storage.delete(k);
  }
}
