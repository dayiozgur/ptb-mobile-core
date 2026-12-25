import 'dart:async';

import 'package:flutter/material.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../menu_tile_grid.dart';

/// "My Space" — kullanıcının KİŞİSEL / self-servis merkezi (sabit alt-nav sekmesi).
///
/// Web karşılığı `my-space` (personal ESS landing). Aktif kullanıcının kendi
/// self-servis öğelerini (izin, bordro, PDKS, onboarding, onaylar, avans/masraf
/// vb.) dostane bir kişisel panoda yüzeye çıkarır.
///
/// Öğeler DB-menüden (`platform_menu_items` + entity sentezi) türetilir:
///   1. Önce itemKey/başlığı 'self'|'kendim'|'ess'|'my-space'|'benim' ile eşleşen
///      bir menü GRUBUNUN altındaki (ekrana çözülebilen) öğeler,
///   2. yoksa yolu (`my-`, `/self`, `leave/my`, `payroll/my`, `pdks`, `izin`,
///      `bordro`, `onboarding`, `approvals`, `/mesai` …) eşleşen yapraklar,
///   3. o da yoksa ekrana çözülebilen TÜM yapraklar (sekme asla boş kalmasın).
///
/// Embedded (`embedded == true`): dış shell zaten AppBar/drawer/bottomNav sağlar;
/// bu durumda kendi AppBar'ımızı GÖSTERMEYİZ (`showAppBar: !embedded`).
class MySpaceScreen extends StatefulWidget {
  const MySpaceScreen({super.key, this.embedded = false});

  /// Dış shell içinde gömülü mü render ediliyor? true → kendi AppBar'ı yok.
  final bool embedded;

  @override
  State<MySpaceScreen> createState() => _MySpaceScreenState();
}

class _MySpaceScreenState extends State<MySpaceScreen> {
  /// itemKey / title bu anahtarlardan birini içeren düğüm = self-servis GRUP.
  static const List<String> _groupKeywords = [
    'self',
    'kendim',
    'ess',
    'my-space',
    'benim',
  ];

  /// Yol (path) bu parçalardan birini içeren yaprak = self-servis öğe (fallback).
  static const List<String> _pathHints = [
    'my-',
    '/self',
    'leave/my',
    'payroll/my',
    'my-payslip',
    'pdks',
    'onboarding',
    'approvals',
    '/mesai',
    'izin',
    'bordro',
  ];

  bool _loading = true;
  UserProfile? _profile;
  String? _avatarUrl;
  List<MenuItem> _items = const [];

  StreamSubscription<String>? _platformSub;
  StreamSubscription<List<MenuItem>>? _menuSub;

  @override
  void initState() {
    super.initState();
    // Platform değişince (platform switch) kişisel öğeleri yeniden yükle.
    _platformSub = sl<PlatformContext>().platformStream.listen((_) {
      _load(forceRefresh: true);
    });
    // Read again elsewhere (other tenant, refresh of the modules page).
    _menuSub = sl<MobileMenuService>().menuStream.listen((tree) {
      if (mounted) setState(() => _items = _selectSelfServiceItems(tree));
    });
    _load();
  }

  @override
  void dispose() {
    _platformSub?.cancel();
    _menuSub?.cancel();
    super.dispose();
  }

  String _t(String key) {
    try {
      return sl<LocalizationService>().translate(key);
    } catch (_) {
      return key;
    }
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (mounted) setState(() => _loading = true);

    // 1) Kişilik başlığı — Profil Hub ile aynı kaynak: bundle + signed avatar.
    UserProfile? profile;
    String? avatar;
    try {
      profile =
          await profileService.getProfileBundle(forceRefresh: forceRefresh);
      avatar = await fileStorageService.getAvatarUrl(profile?.avatarUrl);
    } catch (_) {
      profile = null;
      avatar = null;
    }

    // 2) DB-menü → self-servis öğe seçimi.
    List<MenuItem> tree;
    try {
      tree = await sl<MobileMenuService>()
          .loadActive(forceRefresh: forceRefresh);
    } catch (_) {
      tree = const [];
    }

    final selected = _selectSelfServiceItems(tree);

    if (!mounted) return;
    setState(() {
      _profile = profile;
      _avatarUrl = avatar;
      _items = selected;
      _loading = false;
    });
  }

  /// Menü ağacından kişisel/self-servis öğeleri seç (bkz. sınıf dokümanı).
  List<MenuItem> _selectSelfServiceItems(List<MenuItem> tree) {
    final pages = MenuWalk.pages(tree).where((p) => !p.item.disabled).toList();
    final all = [for (final p in pages) p.item];

    // (a) self-servis GRUBU altındaki (ya da kendisi eşleşen) sayfalar.
    final byGroup = [
      for (final p in pages)
        if ([...p.groups, p.item].any(_matchesGroupKeyword)) p.item,
    ];
    if (byGroup.isNotEmpty) return byGroup;

    // (b) fallback: yolu ipuçlarından birini içeren sayfalar.
    final byPath = all.where((it) {
      final p = (it.path ?? '').toLowerCase();
      return _pathHints.any((h) => p.contains(h));
    }).toList();
    if (byPath.isNotEmpty) return byPath;

    // (c) son çare: ekrana çözülebilen TÜM öğeler (sekme boş kalmasın).
    return all;
  }

  /// [item] itemKey ya da başlığı self-servis anahtarlarından birini içeriyor mu?
  bool _matchesGroupKeyword(MenuItem item) {
    final key = item.itemKey.toLowerCase();
    final title = item.title.toLowerCase();
    // Menü başlığı çoğunlukla i18n anahtarı; çözülmüş metnini de dene.
    final translated = _t(item.title).toLowerCase();
    return _groupKeywords.any(
      (k) => key.contains(k) || title.contains(k) || translated.contains(k),
    );
  }

  void _open(MenuItem item) {
    final screen = ScreenResolver.resolve(item);
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      showAppBar: !widget.embedded,
      title: _t('nav.my_space'),
      showBackButton: false,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => _load(forceRefresh: true),
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: AppSpacing.screenPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildGreeting(context),
                    const SizedBox(height: AppSpacing.lg),
                    if (_items.isEmpty)
                      _buildEmptyState(context)
                    else
                      _buildItemsGrid(context),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                ),
              ),
            ),
    );
  }

  /// Kişilik başlığı: signed avatar + "Merhaba, {displayName}".
  Widget _buildGreeting(BuildContext context) {
    final name = _profile?.displayName ??
        authService.currentUser?.email ??
        _t('settings.user_fallback');
    return AppCard(
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Row(
          children: [
            AppAvatar(
              imageUrl: _avatarUrl,
              name: name,
              size: AppAvatarSize.large,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _t('myspace.greeting'),
                    style: AppTypography.subheadline.copyWith(
                      color: AppColors.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    name,
                    style: AppTypography.headline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Self-servis öğe grid'i.
  Widget _buildItemsGrid(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSectionHeader(title: _t('myspace.personal')),
        const SizedBox(height: AppSpacing.sm),
        MenuTileGrid(
          columns: 2,
          aspectRatio: 1.05,
          tiles: _items.map((it) => _buildItemCard(context, it)).toList(),
        ),
      ],
    );
  }

  Widget _buildItemCard(BuildContext context, MenuItem item) {
    return AppCard(
      onTap: () => _open(item),
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                BootstrapIconMap.resolve(item.icon),
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              _t(item.title),
              style: AppTypography.subheadline,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return AppCard(
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Row(
          children: [
            Icon(Icons.inbox_outlined,
                color: AppColors.secondaryLabel(context)),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                _t('myspace.no_items'),
                style: AppTypography.subheadline.copyWith(
                  color: AppColors.secondaryLabel(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
