import 'package:supabase_flutter/supabase_flutter.dart';

import '../storage/cache_manager.dart';
import '../storage/last_known.dart';
import '../utils/logger.dart';
import 'permission_model.dart';
import '../localization/translate_or.dart';

/// Coarse rol seti — modern RBAC.
///
/// Roller `rbac_user_roles` JOIN `rbac_roles` üzerinde yaşar ve coarse-role
/// RPC'leri ile yüzeye çıkar (`fn_my_coarse_role` / `fn_coarse_role_of`).
///
/// Eşleme (DB tarafı): super_admin/admin → ROLE_ADMIN, manager → ROLE_MANAGER,
/// (staff/technician/dispatcher/inspector/reporter/...) → ROLE_USER,
/// customer → ROLE_CUSTOMER.
class CoarseRoles {
  static const String admin = 'ROLE_ADMIN';
  static const String manager = 'ROLE_MANAGER';
  static const String user = 'ROLE_USER';
  static const String customer = 'ROLE_CUSTOMER';

  static const List<String> all = [admin, manager, user, customer];

  static const Map<String, int> _levels = {
    admin: 80,
    manager: 60,
    user: 40,
    customer: 20,
  };

  /// Rol hiyerarşi seviyesi (yüksek = daha yetkili).
  static int levelOf(String? role) => _levels[role] ?? 0;

  static bool isValid(String? role) => role != null && _levels.containsKey(role);

  /// Coarse rolü [Role] modeline dönüştür (UI/etiket için).
  static Role toRole(String code) {
    final names = {
      admin: tOr('mobile.permission.admin', 'Admin'),
      manager: tOr('mobile.permission.manager', 'Manager'),
      user: tOr('mobile.permission.user', 'User'),
      customer: tOr('mobile.permission.customer', 'Customer'),
    };
    return Role(
      id: 'coarse-$code',
      code: code,
      name: names[code] ?? code,
      level: levelOf(code),
      isSystem: true,
    );
  }

  static List<Role> get roles => all.map(toRole).toList();
}

/// Whose rights: the signed-in person in the active tenant and organisation.
/// Rights read for one of these never answer for another.
typedef RightsScope = ({
  String profileId,
  String? tenantId,
  String? organizationId,
});

/// Coarse role and permission codes of the signed-in person, read together.
/// null = not known (no answer and nothing kept on the device).
typedef PersonRights = ({String? coarseRole, Set<String>? codes});

/// İzin Servisi
///
/// Rol, coarse-role RPC'lerinden (`fn_my_coarse_role` / `fn_coarse_role_of`),
/// izin kodları web `PtbRbacService` ile AYNI tablolardan okunur:
/// `rbac_user_roles` (kiracı geneli + aktif organizasyon) → rolü açık olan
/// atamalar → `rbac_role_permissions` → `rbac_permissions.code`. Kiracının
/// kendi tanımladığı roller böylece telefonda da geçerlidir.
///
/// Kodlar cihazda (profil, kiracı, organizasyon) başına son bilinen değer
/// olarak saklanır; ağ yokken bunlar kullanılır, yaşları yalnız loga yazılır.
/// Bilinmeyen kod = izin YOK (fail closed).
///
/// Örnek:
/// ```dart
/// final role = await permissionService.getCoarseRole();      // self
/// final may = await permissionService.hasPermission(permission: 'monitoring.view');
/// ```
class PermissionService {
  final SupabaseClient _supabase;
  final CacheManager _cacheManager;
  final LastKnown _lastKnown;
  final String? Function() _tenantId;
  final String? Function() _organizationId;

  // Cache
  static const String _coarseRoleCacheKey = 'coarse_role_v2';
  static const String _codesCacheKey = 'permission_codes_v1';
  static const Duration _cacheTtl = Duration(minutes: 15);

  /// As on the web: a right that was taken away is gone within a minute.
  static const Duration _codesFreshFor = Duration(seconds: 60);

  PermissionService({
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    String? Function()? tenantId,
    String? Function()? organizationId,
    DateTime Function()? now,
  })  : _supabase = supabase,
        _cacheManager = cacheManager,
        _lastKnown = LastKnown(cacheManager, now: now),
        _tenantId = tenantId ?? (() => null),
        _organizationId = organizationId ?? (() => null);

  /// The person, tenant and organisation the rights are asked for now; null
  /// when nobody is signed in.
  RightsScope? get scope {
    final id = _supabase.auth.currentUser?.id;
    if (id == null) return null;
    return (
      profileId: id,
      tenantId: _tenantId(),
      organizationId: _organizationId(),
    );
  }

  // ============================================
  // COARSE ROLE RESOLUTION (RBAC)
  // ============================================

  /// Coarse rolü çöz.
  ///
  /// [profileId] null ya da mevcut kullanıcı ise `fn_my_coarse_role`,
  /// aksi halde `fn_coarse_role_of(p_profile)` çağrılır.
  /// Dönüş: ROLE_ADMIN | ROLE_MANAGER | ROLE_USER | ROLE_CUSTOMER | null.
  Future<String?> getCoarseRole({
    String? profileId,
    bool forceRefresh = false,
  }) async {
    final currentUserId = _supabase.auth.currentUser?.id;
    final targetId = profileId ?? currentUserId;
    if (targetId == null) return null;

    if (targetId == currentUserId) return _myCoarseRole(targetId, forceRefresh);

    final cacheKey = '${_coarseRoleCacheKey}_$targetId';
    if (!forceRefresh) {
      final cached = await _cacheManager.get(cacheKey);
      if (cached != null && cached is Map && cached['role'] != null) {
        return cached['role'] as String;
      }
    }

    try {
      final role = _roleFrom(await _supabase
          .rpc('fn_coarse_role_of', params: {'p_profile': targetId}));
      if (role == null) return null;
      await _cacheManager.set(cacheKey, {'role': role}, ttl: _cacheTtl);
      return role;
    } catch (e) {
      Logger.error('Failed to resolve coarse role', e);
      return null;
    }
  }

  /// Kendi rolü: 15 dk taze; ağ yokken aynı kiracıda son bilinen rol.
  Future<String?> _myCoarseRole(String profileId, bool forceRefresh) async {
    final key = _myRoleKey(profileId);
    final known = await _lastKnown.read(key);
    final knownRole = known?.value as String?;
    if (!forceRefresh &&
        known != null &&
        LastKnown.isFresh(known.age, _cacheTtl)) {
      return knownRole;
    }
    try {
      final role = _roleFrom(await _supabase.rpc('fn_my_coarse_role'));
      if (role != null) await _lastKnown.write(key, role);
      return role;
    } catch (e) {
      Logger.error(
          'Failed to resolve coarse role'
          '${known == null ? '' : '; last known one is ${known.age.inMinutes} min old'}',
          e);
      return knownRole;
    }
  }

  String _myRoleKey(String profileId) =>
      '${_coarseRoleCacheKey}_${profileId}_${_tenantId() ?? '_'}';

  static String? _roleFrom(dynamic response) {
    final role = response?.toString();
    return role == null || role.isEmpty ? null : role;
  }

  /// Mevcut kullanıcının coarse rolünü çöz.
  Future<String?> getCurrentUserRole({bool forceRefresh = false}) =>
      getCoarseRole(forceRefresh: forceRefresh);

  /// Rol önbelleğini temizle (rol değişimi / re-login sonrası).
  Future<void> invalidateRoleCache([String? profileId]) async {
    final id = profileId ?? _supabase.auth.currentUser?.id;
    if (id != null) {
      await _cacheManager.delete('${_coarseRoleCacheKey}_$id');
      await _lastKnown.forget(_myRoleKey(id));
    }
  }

  // ============================================
  // ROLE CHECKS
  // ============================================

  /// Mevcut kullanıcı yönetici mi? (server-truth `fn_is_admin`)
  Future<bool> isCurrentUserAdmin() async {
    try {
      final dynamic res = await _supabase.rpc('fn_is_admin');
      if (res is bool) return res;
    } catch (e) {
      Logger.warning('fn_is_admin failed, falling back to coarse role: $e');
    }
    final role = await getCoarseRole();
    return role == CoarseRoles.admin;
  }

  /// Belirli kullanıcı yönetici mi? (coarse rol ROLE_ADMIN)
  ///
  /// [tenantId] geriye-uyumluluk için korunuyor; RBAC profil-kapsamlıdır.
  Future<bool> isAdmin(String userId, [String? tenantId]) async {
    final role = await getCoarseRole(profileId: userId);
    return role == CoarseRoles.admin;
  }

  /// Mevcut kullanıcı belirtilen organizasyonun üyesi mi? (`fn_user_in_org`)
  Future<bool> isInOrganization(String organizationId) async {
    try {
      final dynamic res = await _supabase
          .rpc('fn_user_in_org', params: {'p_org_id': organizationId});
      return res is bool ? res : false;
    } catch (e) {
      Logger.error('Failed fn_user_in_org', e);
      return false;
    }
  }

  /// Kullanıcının başka bir kullanıcıyı yönetip yönetemeyeceğini kontrol et.
  ///
  /// Coarse rol hiyerarşisine göre: yönetici hedeften daha yüksek seviyede
  /// olmalı.
  Future<bool> canManageUser({
    required String managerId,
    required String targetUserId,
    String? tenantId,
  }) async {
    if (managerId == targetUserId) return false;

    final managerRole = await getCoarseRole(profileId: managerId);
    final targetRole = await getCoarseRole(profileId: targetUserId);
    if (managerRole == null || targetRole == null) return false;

    return CoarseRoles.levelOf(managerRole) > CoarseRoles.levelOf(targetRole);
  }

  // ============================================
  // PERMISSION CODES (rbac_* tables, as the web)
  // ============================================

  /// Role and codes of the signed-in person for [scope].
  ///
  /// Codes that were kept under another role are not used: the role changed
  /// since, so they are asked again, and without an answer they are unknown.
  Future<PersonRights> getRights({bool forceRefresh = false}) async {
    final scope = this.scope;
    if (scope == null) return (coarseRole: null, codes: null);
    final key = '${_codesCacheKey}_${scope.profileId}'
        '_${scope.tenantId ?? '_'}_${scope.organizationId ?? '_'}';

    final roleAnswer = getCoarseRole(forceRefresh: forceRefresh);
    final known = await _knownCodes(key);
    final fresh = known != null && LastKnown.isFresh(known.age, _codesFreshFor);
    var read = forceRefresh || !fresh ? await _tryReadCodes(scope) : null;
    final role = await roleAnswer;
    final sameRole = known != null && known.role == role;
    if (read == null && fresh && !forceRefresh && !sameRole) {
      read = await _tryReadCodes(scope);
    }

    if (read != null) {
      await _lastKnown.write(key, {'role': role, 'codes': read.toList()});
      return (coarseRole: role, codes: read);
    }
    if (!sameRole) return (coarseRole: role, codes: null);
    if (!fresh || forceRefresh) {
      Logger.warning('Permission codes not renewed; the last known ones are '
          '${known.age.inMinutes} min old');
    }
    return (coarseRole: role, codes: known.codes);
  }

  Future<({Set<String> codes, String? role, Duration age})?> _knownCodes(
      String key) async {
    final entry = await _lastKnown.read(key);
    final value = entry?.value;
    if (entry == null || value is! Map || value['codes'] is! List) return null;
    return (
      codes: {for (final code in value['codes'] as List) '$code'},
      role: value['role'] as String?,
      age: entry.age,
    );
  }

  Future<Set<String>?> _tryReadCodes(RightsScope scope) async {
    try {
      return await _readCodes(scope.profileId, scope.organizationId);
    } catch (e) {
      Logger.warning('Permission codes could not be read: $e');
      return null;
    }
  }

  /// The codes of a person: tenant-wide grants plus those of the active
  /// organisation (web `activeGrantsOf` + `grantedCodesOfRoles`). A grant of a
  /// role that was switched off gives no right. Throws when not readable.
  Future<Set<String>> _readCodes(
      String profileId, String? organizationId) async {
    final query = _supabase
        .from('rbac_user_roles')
        .select('role_id, role:rbac_roles(active)')
        .eq('profile_id', profileId)
        .eq('active', true);
    final List<dynamic> grants = await (organizationId == null
        ? query.isFilter('organization_id', null)
        : query.or(
            'organization_id.is.null,organization_id.eq.$organizationId'));
    final roleIds = {
      for (final grant in grants)
        if (grant['role'] is Map && grant['role']['active'] == true)
          grant['role_id'] as String,
    };
    if (roleIds.isEmpty) return {};

    final List<dynamic> granted = await _supabase
        .from('rbac_role_permissions')
        .select('permission:rbac_permissions(code)')
        .inFilter('role_id', roleIds.toList())
        .eq('active', true)
        .eq('granted', true);
    return {
      for (final row in granted)
        if (row['permission'] is Map && row['permission']['code'] is String)
          row['permission']['code'] as String,
    };
  }

  /// The codes of [userId] (default: the signed-in person); null = not known.
  ///
  /// Another person's codes are read each time and only as far as the row
  /// policies let the caller see them.
  Future<Set<String>?> getPermissionCodes({
    String? userId,
    bool forceRefresh = false,
  }) async {
    if (userId == null || userId == _supabase.auth.currentUser?.id) {
      return (await getRights(forceRefresh: forceRefresh)).codes;
    }
    return _tryReadCodes((
      profileId: userId,
      tenantId: _tenantId(),
      organizationId: _organizationId(),
    ));
  }

  /// Kullanıcı verilen izin koduna sahip mi? Kodlar bilinmiyorsa `false`.
  ///
  /// [tenantId] geriye-uyumluluk için korunuyor; kodları sunucu oturumun
  /// kiracısı için verir.
  Future<bool> hasPermission({
    String? userId,
    String? tenantId,
    required String permission,
  }) =>
      hasAnyPermission(
          userId: userId, tenantId: tenantId, permissions: [permission]);

  /// İzinlerden herhangi birine sahip mi?
  Future<bool> hasAnyPermission({
    String? userId,
    String? tenantId,
    required List<String> permissions,
  }) async {
    final codes = await getPermissionCodes(userId: userId);
    return codes != null && permissions.any(codes.contains);
  }

  /// İzinlerin tümüne sahip mi?
  Future<bool> hasAllPermissions({
    String? userId,
    String? tenantId,
    required List<String> permissions,
  }) async {
    final codes = await getPermissionCodes(userId: userId);
    return codes != null && permissions.every(codes.contains);
  }

  // ============================================
  // ROLE CATALOG (coarse — no DB)
  // ============================================

  /// Coarse rolü [Role] modeline çöz (etiket/UI için). DB sorgusu yok.
  Role? getRole(String roleCode) {
    if (!CoarseRoles.isValid(roleCode)) return null;
    return CoarseRoles.toRole(roleCode);
  }

  /// Kullanılabilir coarse roller. DB sorgusu yok.
  List<Role> getAvailableRoles() => CoarseRoles.roles;

  // ============================================
  // DEPRECATED WRITE OPS
  // ============================================
  // Rol atama/oluşturma/güncelleme/silme artık server-side (rbac_user_roles /
  // rbac_roles + admin EF/RPC) ile yönetiliyor. Ölü `roles`/`role_permissions`/
  // `tenant_users.role` yazımları KALDIRILDI (400/no-op üretiyorlardı).
  // TODO(M1): gerekirse admin EF üzerinden rol atama akışı.

  @Deprecated('RBAC roller server-side yönetiliyor; client rol atamaz.')
  Future<bool> assignRole({
    required String userId,
    String? tenantId,
    required String roleCode,
    String? assignedBy,
  }) async {
    Logger.warning('assignRole no-op: RBAC server-side (rbac_user_roles).');
    return false;
  }
}

/// İzin işlemi hatası
class PermissionException implements Exception {
  final String message;
  PermissionException(this.message);

  @override
  String toString() => message;
}
