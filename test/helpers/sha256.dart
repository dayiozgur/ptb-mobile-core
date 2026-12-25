import 'dart:math' as math;
import 'dart:typed_data';

/// SHA-256 of [bytes] as hex (FIPS 180-4). `package:crypto` is not a
/// dependency of this package, and the checksum of a fixture is no reason to
/// make it one.
String sha256Hex(List<int> bytes) {
  const mask = 0xffffffff;
  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & mask;

  final primes = <int>[];
  for (var n = 2; primes.length < 64; n++) {
    if (primes.every((p) => n % p != 0)) primes.add(n);
  }

  /// First 32 bits of the fraction of the [degree]-th root of [n], without
  /// rounding: the largest r with r^degree <= n * 2^(32 * degree).
  int fraction(int n, int degree) {
    final target = BigInt.from(n) << (32 * degree);
    var low = BigInt.zero, high = BigInt.one << 40;
    while (high - low > BigInt.one) {
      final mid = (low + high) >> 1;
      mid.pow(degree) <= target ? low = mid : high = mid;
    }
    return (low & BigInt.from(mask)).toInt();
  }

  final k = [for (final p in primes) fraction(p, 3)];
  final h = [for (final p in primes.take(8)) fraction(p, 2)];

  final length = ((bytes.length + 8) ~/ 64 + 1) * 64;
  final data = Uint8List(length)
    ..setAll(0, bytes)
    ..[bytes.length] = 0x80;
  final view = ByteData.sublistView(data)
    ..setUint32(length - 8, bytes.length ~/ math.pow(2, 29))
    ..setUint32(length - 4, (bytes.length * 8) & mask);

  for (var at = 0; at < length; at += 64) {
    final w = [for (var i = 0; i < 16; i++) view.getUint32(at + i * 4)];
    for (var i = 16; i < 64; i++) {
      final a = w[i - 15], b = w[i - 2];
      final s0 = rotr(a, 7) ^ rotr(a, 18) ^ (a >> 3);
      final s1 = rotr(b, 17) ^ rotr(b, 19) ^ (b >> 10);
      w.add((w[i - 16] + s0 + w[i - 7] + s1) & mask);
    }
    final v = [...h];
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(v[4], 6) ^ rotr(v[4], 11) ^ rotr(v[4], 25);
      final choice = (v[4] & v[5]) ^ (~v[4] & mask & v[6]);
      final t1 = (v[7] + s1 + choice + k[i] + w[i]) & mask;
      final s0 = rotr(v[0], 2) ^ rotr(v[0], 13) ^ rotr(v[0], 22);
      final majority = (v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]);
      v
        ..removeLast()
        ..insert(0, (t1 + s0 + majority) & mask);
      v[4] = (v[4] + t1) & mask;
    }
    for (var i = 0; i < 8; i++) {
      h[i] = (h[i] + v[i]) & mask;
    }
  }
  return [for (final x in h) x.toRadixString(16).padLeft(8, '0')].join();
}
