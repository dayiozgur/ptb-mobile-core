import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/logger.dart';

/// "May this person start a project?" - the mobile twin of the web
/// `mayCreateProjects$` (`project-create-right.ts`).
///
/// The server refuses creating a record of type `project` without
/// `ppm.project.manage` (form-submit `403 ERR_FORBIDDEN`, direct insert
/// `42501`), so a button that does not ask leads to a refusal. Only the type
/// `project` is asked; every other type answers `true` without a call.
///
/// * One question per signed-in person and tenant: a definite answer (true or
///   false) is kept in memory under that scope and dropped when the person or
///   the tenant changes ([invalidate] is also wired to sign-out / tenant
///   change by the service locator).
/// * Failed or offline question: `false` (fail closed) and NOT remembered, so
///   the next screen asks again. The web hides the button until the answer is
///   known, and `FixflowWorkOrderService.canManage` answers `false` on any
///   failure; this follows both. The server still decides.
/// * `fn_has_permission` already holds for tenant administrators (same call as
///   the fixflow work-order right), so no separate admin question is needed.
class ProjectCreateRightService {
  /// The only record type this right guards.
  static const String projectType = 'project';

  /// Same code as the web `PROJECT_CREATE_PERMISSION` and the database rule.
  static const String permission = 'ppm.project.manage';

  final SupabaseClient _supabase;
  final String? Function() _userId;
  final String? Function() _tenantId;
  final List<StreamSubscription<Object?>> _subs = [];

  String? _scope;
  bool? _answer;
  Future<bool>? _inFlight;
  String? _inFlightScope;

  ProjectCreateRightService({
    required SupabaseClient supabase,
    String? Function()? userId,
    String? Function()? tenantId,
    Iterable<Stream<Object?>> resetOn = const [],
  }) : _supabase = supabase,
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
  static bool guards(String? typeCode) => typeCode == projectType;

  String? get _currentScope {
    final user = _userId();
    if (user == null) return null;
    return '${_tenantId() ?? '-'}_$user';
  }

  /// May the person create a record of [typeCode]? Always `true` for any type
  /// but `project` (no call).
  Future<bool> mayCreate(String? typeCode) {
    if (!guards(typeCode)) return Future.value(true);
    final scope = _currentScope;
    if (scope == null) return Future.value(false); // not signed in: no answer
    if (_scope == scope && _answer != null) return Future.value(_answer);
    if (_inFlight != null && _inFlightScope == scope) return _inFlight!;
    final f = _ask(scope);
    _inFlight = f;
    _inFlightScope = scope;
    return f;
  }

  Future<bool> _ask(String scope) async {
    try {
      final res = await _supabase.rpc<dynamic>(
        'fn_has_permission',
        params: {'p_code': permission},
      );
      final allowed = res == true;
      if (res is bool && _currentScope == scope) {
        _scope = scope;
        _answer = allowed;
      }
      return allowed;
    } catch (e) {
      Logger.warning('Project create right lookup failed; closed ($e)');
      return false;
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
