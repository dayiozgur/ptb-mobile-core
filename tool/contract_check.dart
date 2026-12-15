// RPC / Edge Function contract check (MB-10).
//
// Extracts every `.rpc('name'` and `functions.invoke('name'` from `lib/` and
// `example_*/lib` (also names held in `const`/`final String x = '...'`), then
// checks them against the WEB repo:
//   * RPC  -> `CREATE [OR REPLACE] FUNCTION [public.]<name>` in
//             supabase/migrations/**/*.sql (the `_proposed` folder included)
//             or in supabase/schema-baseline.sql (the baseline dump);
//   * EF   -> a directory supabase/functions/<name>/.
// A name that is missing fails the run (exit 1), unless it is listed in the
// allow-list with a reason.
//
// Usage:
//   dart run tool/contract_check.dart --web-repo <path> [--allow <file>]
//   WEB_REPO_PATH=<path> dart run tool/contract_check.dart
//
// Allow-list (default tool/contract_allowlist.txt), one entry per line:
//   rpc:<name>  # reason (required)
//   ef:<name>   # reason (required)
// Blank lines and lines starting with `#` are ignored. An entry that is no
// longer needed (the name now exists, or the app no longer calls it) is
// reported as stale and fails the run, so the list cannot rot.
import 'dart:io';

void main(List<String> args) {
  String? web = Platform.environment['WEB_REPO_PATH'];
  var allowPath = 'tool/contract_allowlist.txt';
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--web-repo' && i + 1 < args.length) web = args[++i];
    if (args[i] == '--allow' && i + 1 < args.length) allowPath = args[++i];
  }
  if (web == null || web.isEmpty || !Directory('$web/supabase').existsSync()) {
    stderr.writeln('contract_check: web repo not found '
        '(--web-repo <path> or WEB_REPO_PATH; expects <path>/supabase).');
    exit(2);
  }

  final roots = <Directory>[
    Directory('lib'),
    ...Directory('.')
        .listSync()
        .whereType<Directory>()
        .where((d) => RegExp(r'[/\\]example_[^/\\]+$').hasMatch(d.path))
        .map((d) => Directory('${d.path}/lib')),
  ].where((d) => d.existsSync()).toList();

  final files = [
    for (final r in roots)
      ...r
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
  ];

  // ---- constants: name -> value ('fnApprovals' -> 'fn_office_approvals') ----
  final consts = <String, String>{};
  final constRe = RegExp(
      r'''(?:const|final)\s+(?:String\s+)?(\w+)\s*=\s*['"]([A-Za-z0-9_-]+)['"]\s*;''');
  final texts = <String, String>{};
  for (final f in files) {
    final t = f.readAsStringSync();
    texts[f.path] = t;
    for (final m in constRe.allMatches(t)) {
      consts.putIfAbsent(m.group(1)!, () => m.group(2)!);
    }
  }

  // ---- call sites ----
  final rpcs = <String, Set<String>>{};
  final efs = <String, Set<String>>{};
  final dynamicSites = <String>[];
  final rpcRe = RegExp(r'''\.rpc(?:<[^>]*>)?\(\s*(?:(['"])([A-Za-z0-9_]+)\1|([\w.]+)(?=\s*[,)]))''');
  final efRe = RegExp(
      r'''functions\s*\.invoke\(\s*(?:(['"])([A-Za-z0-9_-]+)\1|([\w.]+)(?=\s*[,)]))''');
  // `rpcName: 'fn_x'` (WorkInboxSource): the name is passed to .rpc(source.rpcName).
  final rpcNameRe = RegExp(r'''rpcName:\s*(['"])([A-Za-z0-9_]+)\1''');
  for (final e in texts.entries) {
    // Drop comment lines so documentation that mentions a call does not count.
    // (Blanked, not removed, so line numbers stay true.)
    final text = e.value
        .split('\n')
        .map((l) => l.trimLeft().startsWith('//') ? '' : l)
        .join('\n');
    void collect(RegExp re, Map<String, Set<String>> into, String kind) {
      for (final m in re.allMatches(text)) {
        final line = '\n'.allMatches(text.substring(0, m.start)).length + 1;
        final where = '${e.key}:$line';
        final literal = m.group(2);
        if (literal != null) {
          into.putIfAbsent(literal, () => {}).add(where);
          continue;
        }
        final id = m.group(3)!;
        final value = id.contains('.') ? null : consts[id];
        if (value != null) {
          into.putIfAbsent(value, () => {}).add(where);
        } else {
          dynamicSites.add('$kind via `$id` at $where');
        }
      }
    }

    collect(rpcRe, rpcs, 'rpc');
    collect(rpcNameRe, rpcs, 'rpc');
    collect(efRe, efs, 'ef');
  }

  // ---- web repo: functions defined ----
  final defined = <String>{};
  final fnRe = RegExp(
      r'''create\s+(?:or\s+replace\s+)?function\s+(?:"?public"?\s*\.\s*)?"?([A-Za-z0-9_]+)"?\s*\(''',
      caseSensitive: false);
  final sqlFiles = <File>[
    ...Directory('$web/supabase/migrations')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.sql')),
    File('$web/supabase/schema-baseline.sql'),
  ].where((f) => f.existsSync());
  for (final f in sqlFiles) {
    for (final m in fnRe.allMatches(f.readAsStringSync())) {
      defined.add(m.group(1)!);
    }
  }
  final fnDir = Directory('$web/supabase/functions');
  final efDefined = fnDir.existsSync()
      ? fnDir
          .listSync()
          .whereType<Directory>()
          .map((d) => d.path.split(Platform.pathSeparator).last)
          .toSet()
      : <String>{};

  // ---- allow-list ----
  final allowed = <String, String>{}; // 'rpc:name' -> reason
  final bad = <String>[];
  final af = File(allowPath);
  if (af.existsSync()) {
    for (final raw in af.readAsLinesSync()) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final m = RegExp(r'^(rpc|ef):([A-Za-z0-9_-]+)\s*#\s*(\S.*)$').firstMatch(line);
      if (m == null) {
        bad.add(line);
      } else {
        allowed['${m.group(1)}:${m.group(2)}'] = m.group(3)!;
      }
    }
  }

  // ---- verdict ----
  final missing = <String>[];
  final used = <String>{};
  void check(String kind, Map<String, Set<String>> calls, Set<String> have) {
    for (final name in (calls.keys.toList()..sort())) {
      final key = '$kind:$name';
      if (have.contains(name)) continue;
      if (allowed.containsKey(key)) {
        used.add(key);
        continue;
      }
      final sites = (calls[name]!.toList()..sort()).take(3).join(', ');
      missing.add('$key  (called at $sites)');
    }
  }

  check('rpc', rpcs, defined);
  check('ef', efs, efDefined);
  final stale = [
    for (final k in allowed.keys)
      if (!used.contains(k)) k
  ];

  stdout.writeln('contract_check: web repo = $web');
  stdout.writeln('  RPC names checked : ${rpcs.length} '
      '(${defined.length} functions known in the web repo)');
  stdout.writeln('  EF names checked  : ${efs.length} '
      '(${efDefined.length} functions directories)');
  stdout.writeln('  allow-listed hits : ${used.length}');
  if (dynamicSites.isNotEmpty) {
    stdout.writeln('  not checkable (name is a variable, ${dynamicSites.length}):');
    for (final s in dynamicSites) {
      stdout.writeln('    - $s');
    }
  }
  for (final k in used) {
    stdout.writeln('  allowed: $k  # ${allowed[k]}');
  }
  var failed = false;
  if (bad.isNotEmpty) {
    failed = true;
    stdout.writeln('BAD allow-list lines (need `rpc:|ef:name  # reason`):');
    bad.forEach((l) => stdout.writeln('    $l'));
  }
  if (stale.isNotEmpty) {
    failed = true;
    stdout.writeln('STALE allow-list entries (remove them):');
    stale.forEach((l) => stdout.writeln('    $l'));
  }
  if (missing.isNotEmpty) {
    failed = true;
    stdout.writeln('MISSING in the web repo (${missing.length}):');
    missing.forEach((l) => stdout.writeln('    $l'));
  }
  stdout.writeln(failed ? 'RESULT: FAIL' : 'RESULT: OK');
  exit(failed ? 1 : 0);
}
