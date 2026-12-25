import 'dart:typed_data';

import 'package:hive/hive.dart';

import 'hive_encryption.dart';

/// The files of writes that wait to be sent (a photo taken without a
/// connection). The queue itself keeps only the write; its bytes stand here,
/// encrypted, under the id of the write.
class HeldFiles {
  HeldFiles._();

  static const String boxName = 'ptb_held_files';

  /// The most that is kept on the phone at one time.
  static const int maxBytes = 150 * 1024 * 1024;

  static Future<LazyBox<Uint8List>> get _box async => Hive.isBoxOpen(boxName)
      ? Hive.lazyBox<Uint8List>(boxName)
      : await HiveEncryption.openEncryptedLazyBox<Uint8List>(boxName);

  static Future<void> put(String id, Uint8List bytes) async =>
      (await _box).put(id, bytes);

  static Future<Uint8List?> read(String id) async => (await _box).get(id);

  static Future<void> delete(String id) async => (await _box).delete(id);

  /// Drops what no write asks for any more (it was discarded).
  static Future<void> keepOnly(Set<String> ids) async {
    final box = await _box;
    await box.deleteAll(
        [for (final k in box.keys) if (!ids.contains(k)) k]);
  }
}
