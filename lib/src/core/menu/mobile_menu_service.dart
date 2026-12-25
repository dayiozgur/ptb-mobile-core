import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../entity/models/entity_type_config.dart';
import '../localization/localization_service.dart';
import '../../presentation/shell/screen_resolver.dart';
import '../permission/permission_service.dart';
import '../platform/builder_platform_filter.dart';
import '../platform/platform_context.dart';
import '../storage/cache_manager.dart';
import '../storage/last_known.dart';
import '../utils/logger.dart';
import 'menu_access.dart';
import 'menu_capability.dart';
import 'menu_extras.dart';
import 'menu_item.dart';
import 'menu_rights.dart';
import 'menu_route_guard.dart';

/// Whose menu, of which platform.
typedef _Asked = ({RightsScope? person, String platformId});

/// Mobil menü servisi — DB-tabanlı platform menüsü (Windows-OS modeli).
///
/// Menü kaynağı YALNIZCA `platform_menu_items` tablosudur (menu_source='db').
/// Web `ptb-db-menu.loader.ts` filtre semantiğini birebir yansıtır:
///   1. platform_id + app_code='' ile TÜM satırları yükle (sort_order sıralı);
///      kendisi ya da bir atası `active=false` olan satırları düşür (web
///      `visibleMenuRows`; bkz. [visibleRows]),
///   2. item_key / parent_item_key ile ağaç kur,
///   3. rolün ve izin kodlarının vermediği öğeleri düşür ([MenuRights]),
///   4. `requires_capability` yeteneği verilmeyen öğeleri düşür (web
///      `filterByCapabilitiesRecursive`; bkz. [MenuCapabilities]),
///   5. modüllerin kaydettiği ek öğeleri ekle ([MenuExtras] — ör. yalnız
///      sunucu "bu kiracıda Ofis var" derse görünen Ofis onayları),
///   6. ROUTE GUARD: uygulamanın yönlendiremediği (ekranı olmayan) yollar
///      gizlenir — menü web ile paylaşımlıdır, web'e eklenen satırlar mobilde
///      ölü girdi olmasın (bkz. [MenuRouteGuard]; fail-safe).
///
/// Uygulama [loadActive] kullanır: aktif platform + oturumdaki kişinin rolü ve
/// kodları. Aynı yanıt bağlantı, push ve arama için de geçerlidir ([access]).
///
/// Not: disabled öğeler AĞAÇTA KALIR (görünür ama tıklanamaz) — web davranışı.
class MobileMenuService {
  final SupabaseClient _supabase;
  final LastKnown _lastKnown;

  static const String _table = 'platform_menu_items';

  /// Low-code entity tipleri — web menü sızdırmasının mobil kaynağı.
  static const String _entityTable = 'entity_type_configs';

  static const Duration _cacheTtl = Duration(minutes: 30);

  /// Yetenek çözücü: istenen yetenek kodlarından VERİLENLERİ döndürür.
  /// null → varsayılan (kullanıcının `integration_connections` satırları).
  final Future<Set<String>> Function(Set<String> capabilities)?
      _capabilityResolver;

  /// Route guard: uygulama bu yolu açabiliyor mu? null → varsayılan
  /// [ScreenResolver.hasScreen] (kayıtlı ürün çözümleyicileri + nötr çekirdek).
  final bool Function(String? path) _canRoute;

  /// Son yüklenen menüyü yayınlar (platform switch / rol değişiminde rebuild).
  final _menuController = StreamController<List<MenuItem>>.broadcast();

  MobileMenuService({
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    Future<Set<String>> Function(Set<String> capabilities)? capabilityResolver,
    bool Function(String? path)? canRoute,
    DateTime Function()? now,
  })  : _supabase = supabase,
        _lastKnown = LastKnown(cacheManager, now: now),
        _capabilityResolver = capabilityResolver,
        _canRoute = canRoute ?? ScreenResolver.hasScreen;

  /// Menü ağacı stream'i (top-level öğeler, çocuklar `children` altında).
  ///
  /// [loadActive] sırasında kişi / kiracı / organizasyon / platform değiştiyse
  /// önce boş liste gelir (eskisinin satırları ekranda kalmasın; [isLoading]
  /// true), ardından yeni menü.
  Stream<List<MenuItem>> get menuStream => _menuController.stream;

  /// Is a [loadActive] on its way?
  bool get isLoading => _running != null;

  /// What the menu says about any address, for the signed-in person in the
  /// active tenant, organisation and platform; null = not loaded for these.
  MenuAccess? get access {
    final loaded = _loaded;
    return loaded != null && loaded.asked == _asked() ? loaded.access : null;
  }

  ({_Asked asked, MenuAccess access})? _loaded;
  ({_Asked asked, bool forced, Future<List<MenuItem>> answer})? _running;

  static _Asked _asked() => (
        person: sl<PermissionService>().scope,
        platformId: sl<PlatformContext>().activePlatformId,
      );

  /// The menu of the active platform as the signed-in person may see it. Role,
  /// permission codes and rows are read together; [forceRefresh] asks the
  /// server for each of them.
  ///
  /// Several screens ask at the same time: they share one load.
  Future<List<MenuItem>> loadActive({bool forceRefresh = false}) {
    final asked = _asked();
    final running = _running;
    if (running != null &&
        running.asked == asked &&
        (running.forced || !forceRefresh)) {
      return running.answer;
    }
    final before = _loaded;
    final answer = _loadActive(asked, forceRefresh);
    _running = (asked: asked, forced: forceRefresh, answer: answer);
    if (before != null && before.asked != asked) _menuController.add(const []);
    return answer;
  }

  Future<List<MenuItem>> _loadActive(_Asked asked, bool forceRefresh) async {
    // The caller registers this load before anything here runs.
    await null;
    ({List<MenuItem> tree, MenuAccess access})? built;
    Object? failure;
    StackTrace? trace;
    try {
      final rights =
          sl<PermissionService>().getRights(forceRefresh: forceRefresh);
      final rows = await _loadRows(asked.platformId, forceRefresh: forceRefresh);
      final person = await rights;
      built = await _build(
        asked.platformId,
        rows,
        MenuRights(coarseRole: person.coarseRole, codes: person.codes),
        tenantId: asked.person?.tenantId,
        forceRefresh: forceRefresh,
      );
    } catch (e, st) {
      failure = e;
      trace = st;
    }
    // The person moved on meanwhile (tenant, organisation, platform, sign-in):
    // this answer is for somebody else.
    if (_asked() != asked) return loadActive(forceRefresh: forceRefresh);
    // A later, forced load of the same menu publishes; this one only answers.
    final running = _running;
    final overtaken = running != null &&
        running.asked == asked &&
        running.forced &&
        !forceRefresh;
    if (!overtaken) _running = null;
    if (built == null) {
      if (!overtaken) _menuController.add(const []);
      Error.throwWithStackTrace(failure!, trace!);
    }
    if (!overtaken) {
      _loaded = (asked: asked, access: built.access);
      _menuController.add(built.tree);
    }
    return built.tree;
  }

  // v4: read with the time of reading (older caches are not used).
  String _cacheKey(String platformId) => 'menu_flat_v4_$platformId';
  // v3: per tenant — a tenant has its own entity types.
  String _entityCacheKey(String platformId, String? tenantId) =>
      'menu_entity_v3_${platformId}_${tenantId ?? '_'}';

  /// Platform menüsünü VERİLEN haklarla yükle: ağaç kur, role ve kodlara göre
  /// filtrele. [codes] verilmezse kod isteyen satırlar gizli kalır.
  ///
  /// Dönüş: top-level [MenuItem] listesi (sort_order sıralı, `children` dolu).
  Future<List<MenuItem>> loadMenu({
    required String platformId,
    required String? coarseRole,
    Set<String>? codes,
    bool forceRefresh = false,
  }) async {
    final built = await _build(
      platformId,
      await _loadRows(platformId, forceRefresh: forceRefresh),
      MenuRights(coarseRole: coarseRole, codes: codes),
      forceRefresh: forceRefresh,
    );
    _menuController.add(built.tree);
    return built.tree;
  }

  Future<({List<MenuItem> tree, MenuAccess access})> _build(
    String platformId,
    List<Map<String, dynamic>> rows,
    MenuRights rights, {
    String? tenantId,
    required bool forceRefresh,
  }) async {
    final shown = visibleRows(rows);
    final flat = shown.map(MenuItem.fromJson).toList();
    // Kapatılan satırlar (kendisi ya da atası pasif).
    final hiddenKeys = {for (final r in rows) r['item_key'] as String}
      ..removeAll(flat.map((m) => m.itemKey));

    // Entries of other products (e.g. the office approvals inbox) are asked
    // for alongside the entity rows, so they never add a round trip.
    final extrasF = MenuExtras.collect(
      platformId: platformId,
      forceRefresh: forceRefresh,
    );

    // 0) entity_type_configs (show_in_menu) → sentez menü öğeleri.
    //    Web menü sızdırmasını (`entity_type_configs`) mobilde yansıtır:
    //    admin yeni bir entity tipi eklediğinde, menü-seed / app güncellemesi
    //    OLMADAN mobilde belirir. Elle seed edilmiş (platform_menu_items'ta
    //    `/entities/<code>` yolu olan) tipler tekrar sentezlenmez (dedup).
    final existingKeys = flat.map((m) => m.itemKey).toSet();
    final existingEntityCodes = <String>{};
    // Kapalı satırların kodları da sayılır: kapatılan entity menüsü
    // sentezle geri gelmesin.
    for (final row in rows) {
      final code = MenuAccess.entityCodeOf(row['path'] as String?);
      if (code != null) existingEntityCodes.add(code.toLowerCase());
    }
    final entityRows = await _loadEntityConfigRows(platformId, tenantId,
        forceRefresh: forceRefresh);
    final entityItems = _buildEntityMenuItems(
      entityRows,
      existingKeys: existingKeys,
      existingEntityCodes: existingEntityCodes,
      hiddenKeys: hiddenKeys,
    );

    // 1) ağaç kur (rol + kod kuralı entity öğelerine de uygulanır)
    final all = _buildTree([...flat, ...entityItems]);

    // 2) rol ve izin kodları
    final allowed = rights.filter(all);

    // 3) yetenek filtresi (ağaç üzerinde: yolsuz grup başlığı çocuksuz kalınca
    //    düşer).
    final required = MenuCapabilities.collect(allowed);
    final granted = required.isEmpty
        ? allowed
        : MenuCapabilities.filter(
            allowed, await _grantedCapabilities(required));

    // 4) entries registered by modules ([MenuExtras]) — by the same rights,
    //    never a duplicate of a DB item; a failed provider adds nothing.
    final extras = await extrasF;
    final allowedExtras = MenuExtras.allowed(extras, rights);
    final tree = MenuExtras.merge(granted, allowedExtras);

    // 5) route guard — ekranı olmayan yollar (web'e özgü yeni satırlar) gizli.
    final guarded = MenuRouteGuard.prune(tree, _canRoute);
    if (guarded.hiddenPaths.isNotEmpty) {
      Logger.debug(
          'Menu route guard hid ${guarded.hiddenPaths.length} path(s) '
          '($platformId): ${guarded.hiddenPaths.join(', ')}');
    }

    // [access] answers for the rights only: a missing connected app or a page
    // without a screen on the phone has its own message on its own page.
    return (
      tree: guarded.tree,
      access: MenuAccess(
        rights: rights,
        all: [...all, ...extras],
        shown: [...allowed, ...allowedExtras],
      ),
    );
  }

  /// İstenen yeteneklerden verilenler. Hata → boş küme (öğeler gizli kalır;
  /// web resolver da durum bilinmezken `false` döner — menü asla düşmez).
  Future<Set<String>> _grantedCapabilities(Set<String> required) async {
    try {
      final resolver = _capabilityResolver;
      if (resolver != null) return await resolver(required);
      final response = await _supabase
          .from('integration_connections')
          .select(MenuCapabilities.connectionColumns)
          .order('updated_at', ascending: false);
      final rows = (response as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      return MenuCapabilities.granted(required, rows);
    } catch (e) {
      Logger.warning('Menu capability lookup failed: $e');
      return const <String>{};
    }
  }

  /// `entity_type_configs` ham satırlarını getir — cache-first (30dk, menü ile
  /// aynı TTL). Yalnız platforma KAPSAMLI satırlar: `platform_id = X` ya da
  /// `platform_ids ∋ X` (tüm-platform paylaşımlılar HARİÇ) — web entity menüsü
  /// `platformScopedOnly` ile aynı. Böylece show_in_menu tipi olmayan
  /// platformlar (PMS) etkilenmez; PHR kendi `hr_*` tiplerini ve
  /// `platform_ids` ile paylaşılan Ar-Ge tiplerini (PHR+PMP) alır.
  Future<List<Map<String, dynamic>>> _loadEntityConfigRows(
    String platformId,
    String? tenantId, {
    bool forceRefresh = false,
  }) async {
    try {
      return await _rows(
        _entityCacheKey(platformId, tenantId),
        () => _supabase
            .from(_entityTable)
            .select()
            .or(BuilderPlatformFilter.scopedOnlyOrFilter(platformId))
            .eq('active', true)
            .eq('show_in_menu', true)
            .order('menu_order', ascending: true),
        forceRefresh: forceRefresh,
      );
    } catch (e) {
      // Entity menü hatası ANA menüyü düşürmez — sessizce boş dön.
      Logger.warning('Failed to load entity menu items ($platformId): $e');
      return const [];
    }
  }

  /// Ham `entity_type_configs` satırlarından sentez [MenuItem] listesi kur.
  ///
  /// - Aynı `code` için tenant satırı sistem satırını override eder (web dedup).
  /// - [existingEntityCodes]'de olan (elle seed edilmiş) kodlar atlanır.
  /// - `menu_parent` yüklü bir item_key ise altına nest'lenir; değilse üst
  ///   seviye. `sort_order = 900 + menu_order` (elle yazılan öğelerin altına).
  List<MenuItem> _buildEntityMenuItems(
    List<Map<String, dynamic>> rows, {
    required Set<String> existingKeys,
    required Set<String> existingEntityCodes,
    required Set<String> hiddenKeys,
  }) {
    // code bazında dedup — tenant satırı sistem satırını geçersiz kılar.
    final byCode = <String, EntityTypeConfig>{};
    for (final row in rows) {
      final cfg = EntityTypeConfig.fromJson(row);
      if (cfg.code.isEmpty) continue;
      final existing = byCode[cfg.code];
      if (existing == null ||
          (existing.tenantId == null && cfg.tenantId != null)) {
        byCode[cfg.code] = cfg;
      }
    }

    final langCodes = _localeLookupKeys();

    final items = <MenuItem>[];
    for (final cfg in byCode.values) {
      // DEDUP: platform_menu_items'ta zaten `/entities/<code>` yolu varsa atla.
      if (existingEntityCodes.contains(cfg.code.toLowerCase())) continue;

      final parent = cfg.menuParent;
      // Kapalı bir grubun altındaki entity öğesi de gizli (köke çıkmaz).
      if (parent != null && hiddenKeys.contains(parent)) continue;
      final parentKey =
          (parent != null && parent.isNotEmpty && existingKeys.contains(parent))
              ? parent
              : null;

      items.add(MenuItem(
        itemKey: 'entity/${cfg.code}',
        parentItemKey: parentKey,
        // Literal ad (i18n anahtarı değil); renderer'ın translate()'i olduğu
        // gibi döndürür — bu doğru davranış.
        title: _localizedEntityTitle(cfg, langCodes),
        icon: (cfg.icon != null && cfg.icon!.isNotEmpty)
            ? cfg.icon
            : 'bi-collection',
        path: '/entities/${cfg.code}',
        roles: const ['ROLE_USER', 'ROLE_ADMIN'],
        module: 'entity',
        sortOrder: 900 + cfg.menuOrder,
      ));
    }
    return items;
  }

  /// Mevcut dile göre `name_i18n` arama anahtarları (öncelik sıralı).
  /// DB anahtarları çoğunlukla `<lang>` (örn `tr`); bazı satırlar
  /// `<lang>-<CC>` (örn `tr-TR`) kullanabilir — ikisini de dener.
  List<String> _localeLookupKeys() {
    try {
      final loc = sl<LocalizationService>().currentLocale;
      return <String>['${loc.languageCode}-${loc.countryCode}', loc.languageCode];
    } catch (_) {
      return const ['tr-TR', 'tr'];
    }
  }

  /// Yerelleştirilmiş entity başlığı: sıralı [langCodes] içinden ilk dolu
  /// `name_i18n` değeri; yoksa `name`.
  String _localizedEntityTitle(EntityTypeConfig cfg, List<String> langCodes) {
    for (final code in langCodes) {
      final v = cfg.nameI18n[code];
      if (v != null && v.isNotEmpty) return v;
    }
    return cfg.name;
  }

  /// Kendisi ya da `parent_item_key` zincirindeki herhangi bir atası
  /// `active = false` olan satırları atar (web `PtbDbMenuLoader.visibleMenuRows`
  /// ile aynı). Üst satırı hiç olmayan (yetim) satır kalır.
  static List<Map<String, dynamic>> visibleRows(
    List<Map<String, dynamic>> rows,
  ) {
    final byKey = {for (final r in rows) r['item_key'] as String: r};
    bool visible(Map<String, dynamic> row) {
      final seen = <String>{};
      Map<String, dynamic>? r = row;
      while (r != null && seen.add(r['item_key'] as String)) {
        if (r['active'] == false) return false;
        r = byKey[r['parent_item_key']];
      }
      return true;
    }

    return rows.where(visible).toList();
  }

  /// Ham (pasifler dahil, filtrelenmemiş) menü satırları — rol ve kiracıdan
  /// bağımsız; filtre her yüklemede uygulanır.
  Future<List<Map<String, dynamic>>> _loadRows(
    String platformId, {
    bool forceRefresh = false,
  }) async {
    try {
      return await _rows(
        _cacheKey(platformId),
        () => _supabase
            .from(_table)
            .select()
            .eq('platform_id', platformId)
            // Web ile aynı kapsam; `active` süzülmez (bkz. [visibleRows]).
            .eq('app_code', '')
            .order('sort_order', ascending: true),
        forceRefresh: forceRefresh,
      );
    } catch (e) {
      Logger.error('Failed to load platform menu ($platformId): $e');
      // Sessizce boş dönmüyoruz; çağıran boş menüyü ele alır ama hatayı loglar.
      rethrow;
    }
  }

  /// Rows kept on the device while they are fresh (30 min), else from the
  /// server; the last known ones when the server cannot be asked.
  Future<List<Map<String, dynamic>>> _rows(
    String key,
    Future<dynamic> Function() ask, {
    required bool forceRefresh,
  }) async {
    List<Map<String, dynamic>> asRows(Object? value) => [
          for (final row in value as List)
            Map<String, dynamic>.from(row as Map),
        ];
    final known = await _lastKnown.read(key);
    if (!forceRefresh &&
        known != null &&
        LastKnown.isFresh(known.age, _cacheTtl)) {
      return asRows(known.value);
    }
    try {
      final rows = asRows(await ask());
      await _lastKnown.write(key, rows);
      return rows;
    } catch (e) {
      if (known == null) rethrow;
      Logger.warning('$key not renewed ($e); the last known rows are '
          '${known.age.inMinutes} min old');
      return asRows(known.value);
    }
  }

  /// item_key / parent_item_key eşleşmesiyle nested ağaç kur.
  ///
  /// - Her seviye sort_order, eşitlikte item_key sırasında (web ile aynı).
  /// - Yetim (parent satırı olmayan) öğeler top-level'a yükseltilir (kaybolmasın).
  List<MenuItem> _buildTree(List<MenuItem> flat) {
    final byKey = <String, MenuItem>{};
    final childrenOf = <String, List<MenuItem>>{};

    for (final item in flat) {
      byKey[item.itemKey] = item;
    }

    final roots = <MenuItem>[];
    for (final item in flat) {
      final parentKey = item.parentItemKey;
      if (parentKey == null ||
          parentKey.isEmpty ||
          !byKey.containsKey(parentKey)) {
        // top-level ya da yetim → root
        roots.add(item);
      } else {
        childrenOf.putIfAbsent(parentKey, () => <MenuItem>[]).add(item);
      }
    }

    // `remove`: a key gets its children once — a double row that is its own
    // parent must not attach for ever.
    List<MenuItem> attach(List<MenuItem> items) {
      final result = items.map((item) {
        final kids = childrenOf.remove(item.itemKey);
        if (kids == null || kids.isEmpty) return item;
        return item.copyWith(children: attach(kids));
      }).toList();
      result.sort((a, b) {
        final byOrder = a.sortOrder.compareTo(b.sortOrder);
        return byOrder != 0 ? byOrder : a.itemKey.compareTo(b.itemKey);
      });
      return result;
    }

    return attach(roots);
  }

  /// Bir platformun menü cache'ini geçersiz kıl (rol değişimi / re-login sonrası).
  Future<void> invalidateCache(String platformId) async {
    await _lastKnown.forget(_cacheKey(platformId));
    await _lastKnown.forget(_entityCacheKey(
        platformId, sl<PermissionService>().scope?.tenantId));
  }

  // ── Admin: Menü Düzenleyici (reorder) ──────────────────────────────────────
  //
  // Web `menu-builder.component.ts` + `PtbMenuAdminService` reorder yolunun
  // mobil karşılığı. Web reorder DOĞRUDAN `platform_menu_items` UPDATE'idir
  // (RPC/EF YOK): her (id → sort_order) için `.update({sort_order}).eq('id')`.
  // RLS `pmi_update` = `fn_is_admin()` (GLOBAL admin) hem qual hem with_check;
  // admin olmayan çağrıda RLS 0 satır döndürür → NOT_FOUND_OR_FORBIDDEN.

  /// Reorder editörü için DÜZ (ağaç kurulmamış, rol-filtresiz, cache-BYPASS)
  /// admin menü satırları — DB uuid `id` dahil. `sort_order` artan sıralı.
  ///
  /// Web `PtbMenuAdminService.list()` okuma-yolunu aynalar (aktif+pasif tüm
  /// satırlar; admin editör hepsini görür). Reorder ekranı üst-seviye öğeleri
  /// [AdminMenuRow.isTopLevel] ile süzer.
  Future<List<AdminMenuRow>> listMenuItemsForAdmin(String platformId) async {
    try {
      final response = await _supabase
          .from(_table)
          .select(
            'id, item_key, parent_item_key, title, icon, path, '
            'module, sort_order, active',
          )
          .eq('platform_id', platformId)
          .order('sort_order', ascending: true);

      return (response as List)
          .map((e) => AdminMenuRow.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e, st) {
      Logger.error('listMenuItemsForAdmin($platformId) hata', e, st);
      rethrow;
    }
  }

  /// Tek bir satırın `sort_order`'ını güncelle — web ile AYNI yazma yolu:
  /// doğrudan `platform_menu_items` UPDATE (`.eq('id')` + `.select('id')`).
  /// RLS admin değilse 0 satır → `NOT_FOUND_OR_FORBIDDEN` fırlatır.
  Future<void> updateMenuItemOrder({
    required String id,
    required int sortOrder,
  }) async {
    final data = await _supabase
        .from(_table)
        .update({'sort_order': sortOrder})
        .eq('id', id)
        .select('id');
    if ((data as List).isEmpty) {
      // RLS blokladı (admin değil) ya da satır yok — web'in guard'ıyla aynı.
      throw Exception('NOT_FOUND_OR_FORBIDDEN');
    }
  }

  /// Toplu yeniden sıralama — her (id, sortOrder) için ardışık UPDATE
  /// (web `reorder()` döngüsüyle birebir). Herhangi biri başarısız olursa
  /// (RLS/ağ) fırlatır; çağıran optimistik değişikliği geri alır.
  Future<void> reorderMenuItems(List<AdminMenuOrderUpdate> updates) async {
    try {
      for (final u in updates) {
        await updateMenuItemOrder(id: u.id, sortOrder: u.sortOrder);
      }
    } catch (e, st) {
      Logger.error('reorderMenuItems hata', e, st);
      rethrow;
    }
  }

  void dispose() {
    _menuController.close();
  }
}

/// Menü Düzenleyici (reorder) admin satırı — DB uuid `id` taşıyan hafif
/// görüntü-modeli. [MenuItem]'dan farkı: `id` (satır kimliği) dahildir; ağaç
/// kurulmaz. `parentItemKey` null/boş = üst seviye.
class AdminMenuRow {
  /// DB uuid (`id`) — reorder UPDATE hedefi (web ile aynı satır kimliği).
  final String id;
  final String itemKey;
  final String? parentItemKey;

  /// Başlık — i18n ANAHTARI (`title`); LocalizationService.translate() ile çözülür.
  final String title;
  final String? icon;
  final String? path;
  final String? module;
  final int sortOrder;
  final bool active;

  const AdminMenuRow({
    required this.id,
    required this.itemKey,
    this.parentItemKey,
    required this.title,
    this.icon,
    this.path,
    this.module,
    this.sortOrder = 0,
    this.active = true,
  });

  /// Üst seviye mi? (parentItemKey null/boş)
  bool get isTopLevel => parentItemKey == null || parentItemKey!.isEmpty;

  factory AdminMenuRow.fromJson(Map<String, dynamic> json) {
    int asInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? 0;
    }

    final itemKey = json['item_key'] as String;
    return AdminMenuRow(
      id: json['id'] as String,
      itemKey: itemKey,
      parentItemKey: json['parent_item_key'] as String?,
      title: (json['title'] as String?) ?? itemKey,
      icon: json['icon'] as String?,
      path: json['path'] as String?,
      module: json['module'] as String?,
      sortOrder: asInt(json['sort_order']),
      active: json['active'] as bool? ?? true,
    );
  }

  AdminMenuRow copyWith({int? sortOrder}) => AdminMenuRow(
        id: id,
        itemKey: itemKey,
        parentItemKey: parentItemKey,
        title: title,
        icon: icon,
        path: path,
        module: module,
        sortOrder: sortOrder ?? this.sortOrder,
        active: active,
      );
}

/// Tek bir (id → yeni sort_order) yeniden-sıralama talimatı.
class AdminMenuOrderUpdate {
  final String id;
  final int sortOrder;

  const AdminMenuOrderUpdate({required this.id, required this.sortOrder});
}
