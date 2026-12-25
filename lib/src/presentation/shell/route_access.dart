import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// Boot/login sonrası çözülen coarse rolü tutar; router redirect'i bunu
/// senkron okur ve değişince (refreshListenable) yeniden çalışır.
///
/// Shell menüyü yükledikten sonra rolü buraya yazar. Rol null iken
/// (erken boot) rol-bazlı gating ATLANIR — yalnızca auth/tenant/org
/// yönlendirmeleri çalışır.
final SessionRole sessionCoarseRole = SessionRole._();

/// The coarse role of the session. The routers listen to it.
class SessionRole extends ValueNotifier<String?> {
  SessionRole._() : super(null);

  /// Reads the role on the pages before the shell (choice of workspace and
  /// organisation); otherwise only the shell reads it. A portal customer has
  /// neither to choose and would stay there.
  Future<void> ask() async {
    if (!sl.isRegistered<PermissionService>()) return;
    final role = await sl<PermissionService>().getCoarseRole();
    if (role != null) value = role;
  }

  /// The menu of this person is there now: the routers ask again, also when
  /// the role itself is the same.
  void _menuLoaded(String? role) {
    if (role != null && role != value) {
      value = role;
    } else {
      notifyListeners();
    }
  }
}

/// Bir adres bu kişiye açık mı? Yanıt menününkidir ([MenuAccess]): menüde
/// görünmeyen satırın adresi bağlantı, push ve aramadan da açılmaz.
///
/// Menüde satırı olmayan adreslerde yönetim önekleri ([adminOnlyPrefixes])
/// yalnız ROLE_ADMIN'e açıktır; gerisi açıktır (veriyi sunucu korur).
class RouteAccess {
  RouteAccess._();

  /// CUSTOMER'ın erişebildiği tek alan.
  static const String portalPath = '/portal';

  /// Where the router sends a portal customer: every address, also one below
  /// [portalPath] (a link of the web portal), is the one page
  /// (`PortalLandingScreen`). Null = there already.
  static String? customerRedirect(String location) =>
      location == portalPath ? null : portalPath;

  /// Menüde satırı yoksa yalnız ROLE_ADMIN'e açık olan yol önekleri.
  static const List<String> adminOnlyPrefixes = [
    '/management',
    '/mail-system',
    '/admin',
    '/system',
  ];

  /// Addresses that stay open below a row with a code, on purpose (web
  /// `ROUTE_PERMISSION_RULES`, code null): one's own reports, and the page a
  /// tenant with an unpaid invoice is sent to.
  static const List<String> openToEverybody = [
    '/report/my',
    '/account/subscription/payment-pending',
  ];

  /// Kimlik doğrulama gerektirmeyen (setup) rotalar.
  static const List<String> setupPaths = [
    '/login',
    '/tenant-select',
    '/organizations',
  ];

  /// Bir yol admin-only mu? (`/administration` değil: parça sınırında)
  static bool isAdminOnly(String location) {
    return _under(location, adminOnlyPrefixes);
  }

  static bool _under(String location, List<String> prefixes) {
    final path = MenuRights.plainPath(location).toLowerCase();
    return prefixes.any((p) => path == p || path.startsWith('$p/'));
  }

  /// The answer for [location] of the signed-in person: true = open, false =
  /// refused, null = not known (menu, role or codes not loaded).
  ///
  /// The pages of the shell itself (home = `/main` and `/dashboard`, settings,
  /// choice of tenant and organisation) are always open. Without a menu
  /// service (an app or a test that has no menu) there is nothing to refuse
  /// with.
  static bool? allows(String location) {
    if (_isShellPage(location) || !sl.isRegistered<MobileMenuService>()) {
      return true;
    }
    final access = sl<MobileMenuService>().access;
    if (access == null) return null;
    final role = access.rights.coarseRole;
    if (role == CoarseRoles.customer) return location.startsWith(portalPath);
    if (_under(location, openToEverybody)) return true;
    final allowed = access.allows(location) ??
        (role == CoarseRoles.admin || !isAdminOnly(location));
    return allowed || access.rights.isComplete ? allowed : null;
  }

  static bool _isShellPage(String location) {
    final path = MenuRights.plainPath(location);
    return path.isEmpty ||
        InAppRoute.kDefaultShellRoutes.contains(path) ||
        setupPaths.contains(path);
  }

  /// Verilen rol bu konuma erişebilir mi? (router redirect'i için, senkron)
  ///
  /// - rol null (henüz çözülmedi): true (gating'i ertele).
  /// - CUSTOMER: yalnız `/portal*` (aksi halde false → portala yönlendir).
  /// - menü yüklü: menünün yanıtı; "bilinmiyor" da kapalıdır.
  /// - menü yüklü değil: admin-only yollar yalnız ROLE_ADMIN; menü okunur ve
  ///   router yeniden sorar ([sessionCoarseRole]).
  static bool canAccess(String? coarseRole, String location) {
    if (coarseRole == CoarseRoles.customer) {
      return location.startsWith(portalPath);
    }
    final bool open;
    if (sl.isRegistered<MobileMenuService>() &&
        sl<MobileMenuService>().access != null) {
      open = coarseRole == null || (allows(location) ?? false);
    } else {
      if (allows(location) == null) unawaited(_askMenu());
      open = coarseRole == null ||
          coarseRole == CoarseRoles.admin ||
          !isAdminOnly(location);
    }
    if (!open) _refused = location;
    return open;
  }

  static bool _asking = false;

  /// An address opened before the menu was read (cold start from a link: the
  /// shell, which reads it, is not there).
  static Future<void> _askMenu() async {
    if (_asking) return;
    _asking = true;
    try {
      final menu = sl<MobileMenuService>();
      await menu.loadActive();
      final access = menu.access;
      if (access != null) {
        sessionCoarseRole._menuLoaded(access.rights.coarseRole);
      }
    } catch (e) {
      Logger.warning('Menu not loaded for the first address: $e');
    } finally {
      _asking = false;
    }
  }

  static String? _refused;

  /// The address the router just turned away; the shell shows "no access" for
  /// it ([takeRefused]) instead of the home page without a word.
  static final ValueNotifier<String?> refusedLocation = ValueNotifier(null);

  /// The refused address, once.
  static String? takeRefused() {
    final location = refusedLocation.value;
    refusedLocation.value = null;
    return location;
  }

  /// Erişim reddedildiğinde hedef rota.
  static String deniedRedirect(String? coarseRole) {
    if (coarseRole == CoarseRoles.customer) return portalPath;
    if (_refused != null) refusedLocation.value = _refused;
    _refused = null;
    return '/main';
  }
}
