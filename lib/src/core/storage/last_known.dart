import '../connectivity/connection_error.dart';
import '../utils/logger.dart';
import 'cache_manager.dart';

/// Answers of the server kept on the device with the time they were read: new
/// enough for a while, and the last known answer when the server cannot be
/// asked. (An entry of [CacheManager] alone is gone when its time is over.)
class LastKnown {
  LastKnown(this._cache, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final CacheManager _cache;
  final DateTime Function() _now;

  /// How long an answer is kept for a device without network.
  static const Duration keep = Duration(days: 30);

  /// The value under [key] and its age; null when there is none.
  Future<({Object value, Duration age})?> read(String key) async {
    try {
      final entry = await _cache.get<dynamic>(key);
      if (entry is! Map) return null;
      final value = entry['value'];
      final at = DateTime.tryParse('${entry['at']}');
      if (value is! Object || at == null) return null;
      return (value: value, age: _now().difference(at));
    } catch (e) {
      Logger.warning('Last known value unreadable ($key): $e');
      return null;
    }
  }

  Future<void> write(String key, Object value) async {
    try {
      await _cache.set(
          key, {'at': _now().toUtc().toIso8601String(), 'value': value},
          ttl: keep);
    } catch (e) {
      // The answer is still used now; only the next start has to ask again.
      Logger.warning('Last known value not kept ($key): $e');
    }
  }

  /// What the server answers now, kept under [key]; without a connection the
  /// answer from before, with the time it was read. Throws when there is
  /// neither, and when the server refuses. [read] gives what JSON can hold.
  Future<({Object value, DateTime? savedAt})> ask(
      String key, Future<Object> Function() read) async {
    try {
      final value = await read();
      await write(key, value);
      return (value: value, savedAt: null);
    } catch (e) {
      if (!isConnectionError(e)) rethrow;
      final hit = await this.read(key);
      if (hit == null) rethrow;
      return (value: hit.value, savedAt: _now().subtract(hit.age));
    }
  }

  Future<void> forget(String key) => _cache.delete(key);

  /// Younger than [limit]? A clock that was set back makes an entry old.
  static bool isFresh(Duration age, Duration limit) =>
      !age.isNegative && age < limit;
}
