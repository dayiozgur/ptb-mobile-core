/// Menü öğesi modeli — `platform_menu_items` satırının mobil karşılığı.
///
/// Web `platform_menu_items` şeması ile birebir hizalıdır (2026-08). Menü
/// tamamen DB-tabanlıdır: `.menu.ts` dosyaları ETKİSİZDİR — menü kaynağı
/// yalnızca `platform_menu_items` (menu_source='db').
///
/// Nesting: `itemKey` ↔ `parentItemKey`. Ağaç, child.parentItemKey ==
/// parent.itemKey eşleşmesiyle kurulur (null parentItemKey = üst seviye).
class MenuItem {
  /// Benzersiz anahtar (platform içinde UNIQUE) — `item_key`.
  final String itemKey;

  /// Üst öğe anahtarı — `parent_item_key` (null = üst seviye).
  final String? parentItemKey;

  /// Başlık — i18n ANAHTARI (`title`), örn. `nav.dashboard` / `header.my_space`.
  /// LocalizationService.translate() ile çözülür; eşleşme yoksa anahtar gösterilir.
  final String title;

  /// İkon — bootstrap-icons sınıfı (`icon`), örn. `bi-speedometer`.
  /// BootstrapIconMap ile Flutter IconData'ya çevrilir.
  final String? icon;

  /// Web rotası (`path`), örn. `/dashboard`, `/alarm`. Mobil ekrana
  /// route eşlemesi için kullanılır (bkz. example_pms router).
  final String? path;

  /// Görünürlük rolleri (`roles` text[]). null/boş = herkese açık; aksi halde
  /// rol kademelerinden biri (`MenuRights.roleSetOf`) bu listede olmalı.
  final List<String> roles;

  /// İzin kodları (`permission` text[]): doluysa kullanıcının bunlardan BİRİNE
  /// sahip olması gerekir. Rol + kod kuralının tamamı: `MenuRights`.
  final List<String> permission;

  /// Modül grubu (`module`).
  final String? module;

  /// Devre dışı mı? (`disabled`) — görünür ama tıklanamaz.
  final bool disabled;

  /// Sıralama (`sort_order`).
  final int sortOrder;

  /// Bağlı-uygulama yeteneği (`requires_capability`), örn. `files`,
  /// `mail.read`, `calendar`. Doluysa öğe yalnız yetenek verildiğinde görünür
  /// (web `PtbMenuService` + `PTB_MENU_CAPABILITY_RESOLVER` ile aynı; bkz.
  /// `menu_capability.dart`). null = her zaman görünür.
  final String? requiresCapability;

  /// Alt öğeler (ağaç kurulumundan sonra doldurulur).
  final List<MenuItem> children;

  const MenuItem({
    required this.itemKey,
    this.parentItemKey,
    required this.title,
    this.icon,
    this.path,
    this.roles = const [],
    this.permission = const [],
    this.module,
    this.disabled = false,
    this.sortOrder = 0,
    this.requiresCapability,
    this.children = const [],
  });

  /// Üst seviye mi? (parentItemKey null/boş)
  bool get isTopLevel => parentItemKey == null || parentItemKey!.isEmpty;

  /// Alt öğesi var mı?
  bool get hasChildren => children.isNotEmpty;

  /// Bir hedef (route) var mı?
  bool get hasPath => path != null && path!.isNotEmpty;

  factory MenuItem.fromJson(Map<String, dynamic> json) {
    List<String> asStringList(dynamic v) {
      if (v == null) return const [];
      return v is List ? [for (final e in v) '$e'] : const [];
    }

    int asInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? 0;
    }

    return MenuItem(
      itemKey: json['item_key'] as String,
      parentItemKey: json['parent_item_key'] as String?,
      title: (json['title'] as String?) ?? (json['item_key'] as String),
      icon: json['icon'] as String?,
      path: json['path'] as String?,
      roles: asStringList(json['roles']),
      // A blank code asks for nothing; a blank role is a role nobody has (web).
      permission: [
        for (final code in asStringList(json['permission']))
          if (code.isNotEmpty) code,
      ],
      module: json['module'] as String?,
      disabled: json['disabled'] as bool? ?? false,
      sortOrder: asInt(json['sort_order']),
      requiresCapability: (json['requires_capability'] as String?)?.trim().isEmpty ?? true
          ? null
          : (json['requires_capability'] as String).trim(),
      children: const [],
    );
  }

  MenuItem copyWith({List<MenuItem>? children}) {
    return MenuItem(
      itemKey: itemKey,
      parentItemKey: parentItemKey,
      title: title,
      icon: icon,
      path: path,
      roles: roles,
      permission: permission,
      module: module,
      disabled: disabled,
      sortOrder: sortOrder,
      requiresCapability: requiresCapability,
      children: children ?? this.children,
    );
  }

  /// The name of a group only: opens nothing itself.
  MenuItem asHeading(List<MenuItem> children) => MenuItem(
        itemKey: itemKey,
        parentItemKey: parentItemKey,
        title: title,
        icon: icon,
        roles: roles,
        permission: permission,
        module: module,
        disabled: disabled,
        sortOrder: sortOrder,
        requiresCapability: requiresCapability,
        children: children,
      );

  @override
  String toString() =>
      'MenuItem($itemKey, title=$title, path=$path, children=${children.length})';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MenuItem && itemKey == other.itemKey;

  @override
  int get hashCode => itemKey.hashCode;
}
