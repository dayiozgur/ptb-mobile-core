// Licence gate for pub dependencies (dependency-free Dart script).
//
//   dart run tool/ci/licenses.dart [--allowlist docs/security/license-allowlist.txt]
//                                  [--md licenses.md] [--csv licenses.csv] <pubspec.lock>...
//
// For every hosted package in the given lock files the LICENSE file is read from the pub
// cache (run `flutter pub get` first) and classified by its text. Packages whose licence is
// GPL / AGPL / SSPL fail the gate (exit 1) unless the package name is on the allowlist.
// LGPL and unknown/unreadable licences are reported but do not fail. SDK packages
// (flutter, flutter_test, ...) are skipped.
import 'dart:io';

const _denied = <String, String>{
  'AGPL': r'GNU AFFERO GENERAL PUBLIC LICENSE',
  'SSPL': r'SERVER SIDE PUBLIC LICENSE',
  'GPL': r'GNU GENERAL PUBLIC LICENSE',
};

String classify(String text) {
  final t = text.toUpperCase().replaceAll(RegExp(r'\s+'), ' ');
  // MPL-2.0 text names the (A)GPL in its "Secondary License" definition: check it first.
  if (t.contains('MOZILLA PUBLIC LICENSE')) return 'MPL-2.0';
  if (t.contains(_denied['AGPL']!)) return 'AGPL';
  if (t.contains(_denied['SSPL']!)) return 'SSPL';
  if (t.contains('GNU LESSER GENERAL PUBLIC LICENSE')) return 'LGPL';
  if (t.contains(_denied['GPL']!)) return 'GPL';
  if (t.contains('APACHE LICENSE') && t.contains('VERSION 2.0')) return 'Apache-2.0';
  if (t.contains('MOZILLA PUBLIC LICENSE')) return 'MPL-2.0';
  if (t.contains('PERMISSION IS HEREBY GRANTED, FREE OF CHARGE') ||
      t.contains('MIT LICENSE')) {
    return 'MIT';
  }
  if (t.contains('REDISTRIBUTION AND USE IN SOURCE AND BINARY FORMS')) {
    return t.contains('NEITHER THE NAME') ? 'BSD-3-Clause' : 'BSD-2-Clause';
  }
  if (t.contains('ISC LICENSE') || t.contains('PERMISSION TO USE, COPY, MODIFY, AND/OR DISTRIBUTE')) {
    return 'ISC';
  }
  if (t.contains('UNLICENSE') || t.contains('PUBLIC DOMAIN')) return 'Unlicense/PD';
  if (t.contains('ZLIB')) return 'Zlib';
  return 'UNKNOWN';
}

Directory? _pubCache() {
  final env = Platform.environment;
  final explicit = env['PUB_CACHE'];
  if (explicit != null && explicit.isNotEmpty) return Directory(explicit);
  final home = env['HOME'] ?? env['USERPROFILE'];
  if (home == null) return null;
  final unix = Directory('$home/.pub-cache');
  if (unix.existsSync()) return unix;
  final local = env['LOCALAPPDATA'];
  return local == null ? null : Directory('$local/Pub/Cache');
}

/// name -> version for hosted packages of one pubspec.lock.
Map<String, String> parseLock(String path) {
  final out = <String, String>{};
  String? name;
  String? source;
  String? version;
  void flush() {
    if (name != null && source == 'hosted' && version != null) out[name!] = version!;
    name = source = version = null;
  }

  for (final line in File(path).readAsLinesSync()) {
    final pkg = RegExp(r'^  ([A-Za-z0-9_]+):\s*$').firstMatch(line);
    if (pkg != null) {
      flush();
      name = pkg.group(1);
      continue;
    }
    final src = RegExp(r'^    source: (\S+)').firstMatch(line);
    if (src != null) source = src.group(1);
    final ver = RegExp(r'^    version: "?([^"\s]+)"?').firstMatch(line);
    if (ver != null) version = ver.group(1);
  }
  flush();
  return out;
}

File? _findLicense(Directory dir) {
  if (!dir.existsSync()) return null;
  for (final e in dir.listSync()) {
    if (e is File) {
      final n = e.uri.pathSegments.last.toUpperCase();
      if (n.startsWith('LICENSE') || n.startsWith('LICENCE') || n == 'COPYING') return e;
    }
  }
  return null;
}

void main(List<String> args) {
  String? allowPath;
  String? mdPath;
  String? csvPath;
  final locks = <String>[];
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--allowlist':
        allowPath = args[++i];
      case '--md':
        mdPath = args[++i];
      case '--csv':
        csvPath = args[++i];
      default:
        locks.add(args[i]);
    }
  }
  if (locks.isEmpty) {
    stderr.writeln('usage: dart run tool/ci/licenses.dart [--allowlist f] [--md f] [--csv f] <pubspec.lock>...');
    exit(64);
  }

  final allow = <String>{};
  if (allowPath != null && File(allowPath).existsSync()) {
    for (final l in File(allowPath).readAsLinesSync()) {
      final s = l.split('#').first.trim();
      if (s.isNotEmpty) allow.add(s);
    }
  }

  final cache = _pubCache();
  final hostedRoot = cache == null ? null : Directory('${cache.path}/hosted');
  final hostDirs = (hostedRoot != null && hostedRoot.existsSync())
      ? hostedRoot.listSync().whereType<Directory>().toList()
      : <Directory>[];

  // package@version -> {licence, apps}
  final pkgs = <String, Map<String, Object>>{};
  for (final lock in locks) {
    final app = File(lock).parent.path.split(RegExp(r'[\\/]')).last;
    for (final e in parseLock(lock).entries) {
      final key = '${e.key}@${e.value}';
      final rec = pkgs.putIfAbsent(key, () {
        String lic = 'UNKNOWN';
        for (final h in hostDirs) {
          final f = _findLicense(Directory('${h.path}/${e.key}-${e.value}'));
          if (f != null) {
            lic = classify(f.readAsStringSync());
            break;
          }
        }
        return {'license': lic, 'apps': <String>{}};
      });
      (rec['apps'] as Set<String>).add(app.isEmpty || app == '.' ? 'core' : app);
    }
  }

  final counts = <String, int>{};
  final failures = <String>[];
  final unknown = <String>[];
  final lgpl = <String>[];
  final csv = StringBuffer('package,version,license,apps\n');
  final keys = pkgs.keys.toList()..sort();
  for (final k in keys) {
    final lic = pkgs[k]!['license'] as String;
    final apps = (pkgs[k]!['apps'] as Set<String>).toList()..sort();
    counts[lic] = (counts[lic] ?? 0) + 1;
    final name = k.split('@').first;
    csv.writeln('${k.replaceFirst('@', ',')},$lic,${apps.join('|')}');
    if (const {'GPL', 'AGPL', 'SSPL'}.contains(lic) && !allow.contains(name)) {
      failures.add('$k ($lic) used by ${apps.join(', ')}');
    } else if (lic == 'LGPL') {
      lgpl.add(k);
    } else if (lic == 'UNKNOWN') {
      unknown.add(k);
    }
  }

  final md = StringBuffer()
    ..writeln('### Dependency licences (${keys.length} hosted packages, ${locks.length} lock files)')
    ..writeln()
    ..writeln('| Licence | Packages |')
    ..writeln('|---|---|');
  final sorted = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  for (final c in sorted) {
    md.writeln('| ${c.key} | ${c.value} |');
  }
  if (cache == null || hostDirs.isEmpty) {
    md.writeln('\n> Pub cache not found - run `flutter pub get` first; every licence reads as UNKNOWN.');
  }
  if (failures.isNotEmpty) {
    md.writeln('\n**Denied (GPL/AGPL/SSPL, not allowlisted):**');
    for (final f in failures) {
      md.writeln('- $f');
    }
  }
  if (lgpl.isNotEmpty) md.writeln('\nLGPL (review, not blocking): ${lgpl.join(', ')}');
  if (unknown.isNotEmpty) {
    md.writeln('\nUnclassified licence text (manual review): ${unknown.length} package(s)'
        '${unknown.length <= 25 ? ': ${unknown.join(', ')}' : ''}');
  }

  stdout.write(md);
  if (mdPath != null) File(mdPath).writeAsStringSync(md.toString());
  if (csvPath != null) File(csvPath).writeAsStringSync(csv.toString());
  if (failures.isNotEmpty) {
    stderr.writeln('::error::${failures.length} dependency licence(s) denied (GPL/AGPL/SSPL)');
    exit(1);
  }
}
