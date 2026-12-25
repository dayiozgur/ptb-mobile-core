import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../entity/models/entity_type_config.dart';
import '../localization/localization_service.dart';
import '../../presentation/shell/screen_resolver.dart';
import '../platform/builder_platform_filter.dart';
import '../storage/cache_manager.dart';
import '../utils/logger.dart';
import 'menu_capability.dart';
import 'menu_item.dart';
import 'menu_route_guard.dart';

/// Mobil menü servisi — DB-tabanlı platform menüsü (Windows-OS modeli).
///
/// Menü kaynağı YALNIZCA `platform_menu_items` tablosudur (menu_source='db').
/// Web `ptb-db-menu.loader.ts` filtre semantiğini birebir yansıtır:
///   1. platform_id + app_code='' ile TÜM satırları yükle (sort_order sıralı);
///      kendisi ya da bir atası `active=false` olan satırları düşür (web
///      `visibleMenuRows`; bkz. [visibleRows]),
///   2. coarse rol dışında kalan (roles gate) öğeleri düşür,
///   3. item_key / parent_item_key ile ağaç kur,
///   4. `requires_capability` yeteneği verilmeyen öğeleri düşür (web
///      `filterByCapabilitiesRecursive`; bkz. [MenuCapabilities]),
///   5. ROUTE GUARD: uygulamanın yönlendiremediği (ekranı olmayan) yollar
///      gizlenir — menü web ile paylaşımlıdır, web'e eklenen satırlar mobilde
///      ölü girdi olmasın (bkz. [MenuRouteGuard]; fail-safe).
///
/// Platform: çağıran AKTİF platformu ([PlatformContext.activePlatformId])
/// vermek ZORUNDADIR — servis artık sabit bir PMS varsayılanı taşımaz.
///
/// Not: disabled öğeler AĞAÇTA KALIR (görünür ama tıklanamaz) — web davranışı.
/// permission[] gating TODO (öğelerin ~tamamında null).
class MobileMenuService {
  final SupabaseClient _supabase;
  final CacheManager _cacheManager;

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
  })  : _supabase = supabase,
        _cacheManager = cacheManager,
        _capabilityResolver = capabilityResolver,
        _canRoute = canRoute ?? ScreenResolver.hasScreen;

  /// Menü ağacı stream'i (top-level öğeler, çocuklar `children` altında).
  Stream<List<MenuItem>> get menuStream => _menuController.stream;

  // v3: pasif satırlar da ham cache'te (eski v1/v2 cache yok sayılır).
  String _cacheKey(String platformId) => 'menu_flat_v3_$platformId';
  // v2: platform_ids-scoped rows included (stale v1 caches ignored).
  String _entityCacheKey(String platformId) => 'menu_entity_v2_$platformId';

  /// Platform menüsünü yükle, role göre filtrele, ağaç kur.
  ///
  /// [platformId] = aktif platform (`PlatformContext.activePlatformId`).
  /// [coarseRole] ROLE_ADMIN|MANAGER|USER|CUSTOMER.
  /// Dönüş: top-level [MenuItem] listesi (sort_order sıralı, `children` dolu).
  Future<List<MenuItem>> loadMenu({
    required String platformId,
    required String? coarseRole,
    bool forceRefresh = false,
  }) async {
    final rows = await _loadRows(platformId, forceRefresh: forceRefresh);
    final shown = visibleRows(rows);
    final flat = shown.map(MenuItem.fromJson).toList();
    // Kapatılan satırlar (kendisi ya da atası pasif).
    final hiddenKeys = {for (final r in rows) r['item_key'] as String}
      ..removeAll(flat.map((m) => m.itemKey));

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
      final code = _entityCodeFromPath(row['path'] as String?);
      if (code != null) existingEntityCodes.add(code.toLowerCase());
    }
    final entityRows =
        await _loadEntityConfigRows(platformId, forceRefresh: forceRefresh);
    final entityItems = _buildEntityMenuItems(
      entityRows,
      existingKeys: existingKeys,
      existingEntityCodes: existingEntityCodes,
      hiddenKeys: hiddenKeys,
    );

    // Merge ET — rol filtrelemesi + ağaç kurulumu entity öğelerine de uygulanır.
    final merged = <MenuItem>[...flat, ...entityItems];

    // 1) role göre filtrele
    final visible =
        merged.where((m) => m.isVisibleForRole(coarseRole)).toList();

    // 2) ağaç kur
    final built = _buildTree(visible);

    // 3) yetenek filtresi (ağaç üzerinde — web ile aynı sıra: önce ağaç, sonra
    //    filtre; böylece yolsuz grup başlığı çocuksuz kalınca düşer).
    final required = MenuCapabilities.collect(built);
    final tree = required.isEmpty
        ? built
        : MenuCapabilities.filter(built, await _grantedCapabilities(required));

    // 4) route guard — ekranı olmayan yollar (web'e özgü yeni satırlar) gizli.
    final guarded = MenuRouteGuard.prune(tree, _canRoute);
    if (guarded.hiddenPaths.isNotEmpty) {
      Logger.debug(
          'Menu route guard hid ${guarded.hiddenPaths.length} path(s) '
          '($platformId): ${guarded.hiddenPaths.join(', ')}');
    }

    _menuController.add(guarded.tree);
    return guarded.tree;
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
    String platformId, {
    bool forceRefresh = false,
  }) async {
    final key = _entityCacheKey(platformId);

    if (!forceRefresh) {
      try {
        final cached = await _cacheManager.get<List<dynamic>>(key);
        if (cached != null) {
          return cached
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        }
      } catch (e) {
        Logger.warning('Entity menu cache parse failed: $e');
        await _cacheManager.delete(key);
      }
    }

    try {
      final response = await _supabase
          .from(_entityTable)
          .select()
          .or(BuilderPlatformFilter.scopedOnlyOrFilter(platformId))
          .eq('active', true)
          .eq('show_in_menu', true)
          .order('menu_order', ascending: true);

      final rows = (response as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      await _cacheManager.set(key, rows, ttl: _cacheTtl);
      return rows;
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

  /// Bir menü yolundan entity tipini çıkar — screen_resolver `_parseEntityType`
  /// ile birebir (dedup için). `.../entities/<type>` veya `?type=<type>`.
  static String? _entityCodeFromPath(String? path) {
    if (path == null || path.isEmpty) return null;
    final uri = Uri.tryParse(path);
    final queryType = uri?.queryParameters['type'];
    if (queryType != null && queryType.isNotEmpty) return queryType;

    final noQuery = path.split('?').first;
    const marker = '/entities/';
    final idx = noQuery.toLowerCase().indexOf(marker);
    if (idx >= 0) {
      final rest = noQuery.substring(idx + marker.length);
      final seg = rest.split('/').firstWhere(
            (s) => s.isNotEmpty,
            orElse: () => '',
          );
      if (seg.isNotEmpty) return seg;
    }
    return null;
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

  /// Ham (pasifler dahil, filtrelenmemiş) menü satırları — cache-first.
  Future<List<Map<String, dynamic>>> _loadRows(
    String platformId, {
    bool forceRefresh = false,
  }) async {
    final key = _cacheKey(platformId);

    if (!forceRefresh) {
      try {
        final cached = await _cacheManager.get<List<dynamic>>(key);
        if (cached != null) {
          return cached
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        }
      } catch (e) {
        Logger.warning('Menu cache parse failed: $e');
        await _cacheManager.delete(key);
      }
    }

    try {
      final response = await _supabase
          .from(_table)
          .select()
          .eq('platform_id', platformId)
          // Web ile aynı kapsam; `active` süzülmez (bkz. [visibleRows]).
          .eq('app_code', '')
          .order('sort_order', ascending: true);

      final rows = (response as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      // Cache ham satırlar (rol-bağımsız) — role filtreleme her yüklemede.
      await _cacheManager.set(key, rows, ttl: _cacheTtl);

      return rows;
    } catch (e) {
      Logger.error('Failed to load platform menu ($platformId): $e');
      // Sessizce boş dönmüyoruz; çağıran boş menüyü ele alır ama hatayı loglar.
      rethrow;
    }
  }

  /// item_key / parent_item_key eşleşmesiyle nested ağaç kur.
  ///
  /// - Girdi sort_order sıralı varsayılır; her seviye sort_order'a göre re-sort.
  /// - Yetim (parent'ı görünmeyen) öğeler top-level'a yükseltilir (kaybolmasın).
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
      result.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      return result;
    }

    return attach(roots);
  }

  /// Bir platformun menü cache'ini geçersiz kıl (rol değişimi / re-login sonrası).
  Future<void> invalidateCache(String platformId) async {
    await _cacheManager.delete(_cacheKey(platformId));
    await _cacheManager.delete(_entityCacheKey(platformId));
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
