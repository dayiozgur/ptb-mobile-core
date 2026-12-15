import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Who is signed in right now, as far as the offline write queue cares:
/// the user and the active tenant.
class QueueOwner {
  final String userId;
  final String? tenantId;

  const QueueOwner(this.userId, [this.tenantId]);

  @override
  bool operator ==(Object other) =>
      other is QueueOwner &&
      other.userId == userId &&
      other.tenantId == tenantId;

  @override
  int get hashCode => Object.hash(userId, tenantId);

  @override
  String toString() => 'QueueOwner($userId, ${tenantId ?? '-'})';
}

/// Returns the signed-in owner, or `null` when nobody is signed in.
typedef QueueOwnerResolver = QueueOwner? Function();

/// What the queue remembers on the device across sign-ins:
///  * the last user who signed in, and
///  * whether writes queued by an older build (no owner) were already
///    adopted or put on hold — that decision is taken ONCE, at the first
///    sign-in after the upgrade.
abstract class QueueOwnerMemory {
  Future<String?> lastUserId();
  Future<void> setLastUserId(String userId);
  Future<bool> legacyResolved();
  Future<void> markLegacyResolved();
}

/// Device-local memory in the Keychain / Keystore (same store as the
/// session). Read failures count as "nothing remembered", which can only
/// make the queue hold more, never send another user's writes.
class SecureQueueOwnerMemory implements QueueOwnerMemory {
  SecureQueueOwnerMemory({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
              ),
            );

  final FlutterSecureStorage _storage;

  static const String lastUserKey = 'ptb.offline_queue.last_user_id';
  static const String legacyKey = 'ptb.offline_queue.legacy_resolved';

  @override
  Future<String?> lastUserId() async {
    try {
      final v = await _storage.read(key: lastUserKey);
      return v == null || v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> setLastUserId(String userId) async {
    try {
      await _storage.write(key: lastUserKey, value: userId);
    } catch (_) {}
  }

  @override
  Future<bool> legacyResolved() async {
    try {
      return await _storage.read(key: legacyKey) == 'true';
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> markLegacyResolved() async {
    try {
      await _storage.write(key: legacyKey, value: 'true');
    } catch (_) {}
  }
}

/// In-memory [QueueOwnerMemory] (tests, or a host without secure storage).
class InMemoryQueueOwnerMemory implements QueueOwnerMemory {
  InMemoryQueueOwnerMemory({String? lastUserId, bool legacyResolved = false})
      : _last = lastUserId,
        _legacy = legacyResolved;

  String? _last;
  bool _legacy;

  @override
  Future<String?> lastUserId() async => _last;

  @override
  Future<void> setLastUserId(String userId) async => _last = userId;

  @override
  Future<bool> legacyResolved() async => _legacy;

  @override
  Future<void> markLegacyResolved() async => _legacy = true;
}
