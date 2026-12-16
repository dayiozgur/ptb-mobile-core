import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/logger.dart';

/// "May this person start a project?" - the mobile twin of the web
/// `mayCreateProjects$` (`project-create-right.ts`).
///
/// The server refuses creating a record of type `project` without
/// `ppm.project.manage` (form-submit `403 ERR_FORBIDDEN`, direct insert
/// `42501`), so a button that does not ask leads to a refusal. Only the type
/// `project` and `arge_proje` are asked (the two types the database rule
/// guards); every other type answers `true` without a call.
///
/// * One question per signed-in person and tenant: a definite answer (true or
///   false) is kept in memory under that scope and dropped when the person or
///   the tenant changes ([invalidate] is also wired to sign-out / tenant
///   change by the service locator).
/// * Failed or offline question: `null` ("unknown", not a refusal) and NOT
///   remembered, so the next ask goes to the server again. Buttons stay hidden
///   on `null` (the web hides until known; `FixflowWorkOrderService.canManage`
///   is false on failure); a create screen shows an error with a retry, never
///   "no permission". The server still decides.
/// * `fn_has_permission` has no administrator exception: the system roles
///   admin and super_admin simply hold the code, and the database rule asks
///   exactly this question, so no separate admin question is right.
class ProjectCreateRightService {
  /// The record types this right guards (same as the database rule).
  static const Set<String> guardedTypes = {'project', 'arge_proje'};

  /// Same code as the web `PROJECT_CREATE_PERMISSION` and the database rule.
  static const String permission = 'ppm.project.manage';

  final SupabaseClient _supabase;
  final String? Function() _userId;
  final String? Function() _tenantId;
  final List<StreamSubscription<Object?>> _subs = [];

  String? _scope;
  bool? _answer;
  Future<bool?>? _inFlight;
  String? _inFlightScope;

  ProjectCreateRightService({
    required SupabaseClient supabase,
    String? Function()? userId,
    String? Function()? tenantId,
    Iterable<Stream<Object?>> resetOn = const [],
  })  : _supabase = supabase,
        _userId = userId ?? (() => _authUserId(supabase)),
        _tenantId = tenantId ?? (() => null) {
    for (final s in resetOn) {
      _subs.add(s.listen((_) => invalidate(), onError: (Object _) {}));
    }
  }

  static String? _authUserId(SupabaseClient supabase) {
    try {
      return supabase.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  /// Does the right apply to [typeCode] at all?
  static bool guards(String? typeCode) => guardedTypes.contains(typeCode);

  String? get _currentScope {
    final user = _userId();
    if (user == null) return null;
    return '${_tenantId() ?? '-'}_$user';
  }

  /// May the person create a record of [typeCode]? `true` / `false` are the
  /// server's answer; `null` = could not be asked (offline, error, not signed
  /// in). Always `true` for a type that is not guarded (no call).
  Future<bool?> mayCreate(String? typeCode) {
    if (!guards(typeCode)) return Future.value(true);
    final scope = _currentScope;
    if (scope == null) return Future.value(null); // not signed in: no answer
    if (_scope == scope && _answer != null) return Future.value(_answer);
    if (_inFlight != null && _inFlightScope == scope) return _inFlight!;
    final f = _ask(scope);
    _inFlight = f;
    _inFlightScope = scope;
    return f;
  }

  Future<bool?> _ask(String scope) async {
    try {
      final res = await _supabase.rpc<dynamic>(
        'fn_has_permission',
        params: {'p_code': permission},
      );
      if (res is! bool) return null; // unreadable answer: unknown
      if (_currentScope == scope) {
        _scope = scope;
        _answer = res;
      }
      return res;
    } catch (e) {
      Logger.warning('Project create right lookup failed; unknown ($e)');
      return null;
    } finally {
      if (_inFlightScope == scope) {
        _inFlight = null;
        _inFlightScope = null;
      }
    }
  }

  /// Forget the answer (sign-out, tenant change).
  void invalidate() {
    _scope = null;
    _answer = null;
    _inFlight = null;
    _inFlightScope = null;
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }
}
