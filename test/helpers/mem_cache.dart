import 'dart:convert';

import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// [CacheManager] in memory; values go through JSON, as in the real one.
class MemCache extends Fake implements CacheManager {
  final Map<String, String> entries = {};

  @override
  Future<void> set<T>(String key, T value,
      {Duration ttl = const Duration(hours: 1)}) async {
    entries[key] = jsonEncode(value);
  }

  @override
  Future<T?> get<T>(String key) async {
    final v = entries[key];
    return v == null ? null : jsonDecode(v) as T;
  }

  @override
  Future<void> delete(String key) async => entries.remove(key);
}
