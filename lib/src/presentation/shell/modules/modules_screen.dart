import 'dart:async';

import 'package:flutter/material.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../menu_tile_grid.dart';

/// **Modüller** — aktif platformun tüm modüllerini kategori bölümleri + renkli
/// ikon ızgarası olarak gösteren gezgin (sidebar'dan açılır).
///
/// Web sidebar'ındaki grup yapısını (Kayıtlar/Self-Servis/…) yansıtır; her
/// modül stabil bir renk + yol/başlıktan türetilen anlamlı ikon alır. Ağaç
/// yalnız mobil ekranı ÇÖZÜLEBİLEN öğelere budanır; **Yönetim (`admin`) grubu**
/// mobilde gizlidir (ikisi de [MenuWalk]).
///
/// Platform değişince menü canlı yeniden yüklenir.
class ModulesScreen extends StatefulWidget {
  /// Alt-nav sekmesi olarak gömülüyse (global üst-bar shell'de) kendi AppBar'ını
  /// çizmez — `showAppBar:false`. Drawer/route'tan tam-ekran açılışta `false`.
  final bool embedded;
  const ModulesScreen({super.key, this.embedded = false});

  @override
  State<ModulesScreen> createState() => _ModulesScreenState();
}

class _ModulesScreenState extends State<ModulesScreen> {
  List<_ModuleGroup> _groups = const [];
  bool _loading = true;

  StreamSubscription<String>? _platformSub;
  StreamSubscription<List<MenuItem>>? _menuSub;

  @override
  void initState() {
    super.initState();
    _platformSub = sl<PlatformContext>().platformStream.listen((_) {
      _loadMenu(forceRefresh: true);
    });
    _menuSub = sl<MobileMenuService>().menuStream.listen(_show);
    _loadMenu();
  }

  @override
  void dispose() {
    _platformSub?.cancel();
    _menuSub?.cancel();
    super.dispose();
  }

  String _t(String key) => sl<LocalizationService>().translate(key);

  Future<void> _refresh() => _loadMenu(forceRefresh: true);

  Future<void> _loadMenu({bool forceRefresh = false}) async {
    if (mounted) setState(() => _loading = true);
    try {
      _show(await sl<MobileMenuService>()
          .loadActive(forceRefresh: forceRefresh));
    } catch (_) {
      _show(const []);
    }
  }

  void _show(List<MenuItem> tree) {
    if (!mounted) return;
    setState(() {
      _groups = _collectGroups(tree);
      _loading = sl<MobileMenuService>().isLoading;
    });
  }

  // ============================================
  // GRUPLAMA
  // ============================================

  /// Menü ağacından bölümler, her derinlikte: üst grup = başlık, altındaki
  /// gruplar = küçük başlık. Dört düzeyli menüde küçük başlık yolu taşır
  /// ("Kişiler › Roller"); üst grubun adı tekrarlanmaz (360 dp'de tek satır).
  List<_ModuleGroup> _collectGroups(List<MenuItem> tree) {
    final general = _ModuleGroup(_t('modules.quick_access'));
    final groups = <String, _ModuleGroup>{};
    for (final page in MenuWalk.pages(tree)) {
      if (page.groups.isEmpty) {
        general.own.add(page.item);
        continue;
      }
      final top = page.groups.first;
      final group =
          groups.putIfAbsent(top.itemKey, () => _ModuleGroup(_t(top.title)));
      final below = page.groups.skip(1);
      if (below.isEmpty) {
        group.own.add(page.item);
      } else {
        group.subgroups
            .putIfAbsent(below.last.itemKey,
                () => _ModuleSubgroup([for (final g in below) _t(g.title)]))
            .items
            .add(page.item);
      }
    }
    return [if (general.own.isNotEmpty) general, ...groups.values];
  }

  void _openModule(MenuItem item) {
    if (!item.hasPath || !ScreenResolver.hasScreen(item.path)) return;
    final screen = ScreenResolver.resolve(item);
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  // ============================================
  // BUILD
  // ============================================

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: _t('nav.modules'),
      showAppBar: !widget.embedded,
      showBackButton: false,
      actions: widget.embedded
          ? null
          : [AppIconButton(icon: Icons.refresh, onPressed: _refresh)],
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: _groups.isEmpty
                  ? _emptyState()
                  : SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: AppSpacing.screenPadding,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var gi = 0; gi < _groups.length; gi++) ...[
                            Padding(
                              padding: EdgeInsets.only(
                                  top: gi == 0 ? 0 : AppSpacing.lg),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: AppSectionHeader(
                                      title: _groups[gi].title,
                                      padding: EdgeInsets.zero,
                                    ),
                                  ),
                                  Text(
                                    '${_groups[gi].count}',
                                    style: AppTypography.caption1.copyWith(
                                      color: AppColors.tertiaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            if (_groups[gi].own.isNotEmpty)
                              _buildGrid(_groups[gi].own),
                            for (final sub in _groups[gi].subgroups.values)
                              _buildSubgroup(sub),
                          ],
                          const SizedBox(height: AppSpacing.xl),
                        ],
                      ),
                    ),
            ),
    );
  }

  Widget _emptyState() {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: AppEmptyState(
              icon: Icons.grid_view_outlined,
              title: _t('modules.empty'),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGrid(List<MenuItem> items) => MenuTileGrid(
        columns: 3,
        aspectRatio: 0.92,
        tiles: items.map(_buildModuleTile).toList(),
      );

  Widget _buildSubgroup(_ModuleSubgroup sub) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: AppSpacing.md),
          Text(
            sub.titles.join(' › '),
            semanticsLabel: sub.titles.join(', '),
            style: AppTypography.subheadline.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.secondaryLabel(context),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          _buildGrid(sub.items),
        ],
      );

  Widget _buildModuleTile(MenuItem item) {
    final label = _t(item.title);
    final color = _moduleColor(item);
    return AppCard(
      onTap: () => _openModule(item),
      padding: const EdgeInsets.symmetric(
        vertical: AppSpacing.md,
        horizontal: AppSpacing.xs,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Icon(_moduleIcon(item), color: color, size: 25),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            label,
            textAlign: TextAlign.center,
            style: AppTypography.caption1,
          ),
        ],
      ),
    );
  }

  // ============================================
  // GÖRSELLİK (renk + anlamlı ikon) — Ana Sayfa'dan taşındı
  // ============================================

  static const List<Color> _palette = [
    Color(0xFF6366F1),
    Color(0xFF0EA5E9),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEF4444),
    Color(0xFF8B5CF6),
    Color(0xFF14B8A6),
    Color(0xFFEC4899),
    Color(0xFF0891B2),
    Color(0xFF84CC16),
  ];

  Color _moduleColor(MenuItem item) {
    var h = 0;
    for (final c in item.itemKey.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return _palette[h % _palette.length];
  }

  IconData _moduleIcon(MenuItem item) {
    final kw = _keywordIcon('${item.path ?? ''} ${item.title}'.toLowerCase());
    if (kw != null) return kw;
    return BootstrapIconMap.resolve(item.icon);
  }

  IconData? _keywordIcon(String h) {
    bool has(String s) => h.contains(s);
    if (has('masraf') || has('expense')) return Icons.receipt_long;
    if (has('avans') || has('advance')) return Icons.payments;
    if (has('zimmet') || has('asset')) return Icons.inventory_2;
    if (has('eğitim') || has('egitim') || has('training')) return Icons.school;
    if (has('disiplin')) return Icons.gavel;
    if (has('sözleş') || has('sozles') || has('contract')) {
      return Icons.description;
    }
    if (has('ayrıl') || has('ayril') || has('offboard') || has('exit')) {
      return Icons.logout;
    }
    if (has('yetenek') || has('talent')) return Icons.workspace_premium;
    if (has('anket') || has('survey')) return Icons.poll;
    if (has('ziyaret') || has('visitor')) return Icons.badge;
    if (has('puantaj') ||
        has('timesheet') ||
        has('mesai') ||
        has('pdks') ||
        has('attendance')) {
      return Icons.schedule;
    }
    if (has('takvim') || has('calendar')) return Icons.calendar_month;
    if (has('izin') || has('leave')) return Icons.beach_access;
    if (has('bordro') ||
        has('payslip') ||
        has('payroll') ||
        has('maaş') ||
        has('maas')) {
      return Icons.request_quote;
    }
    if (has('kvkk') || has('/my-data') || has('consent') || has('veriler')) {
      return Icons.privacy_tip;
    }
    if (has('belge') || has('document')) return Icons.folder_shared;
    if (has('performans') ||
        has('değerlend') ||
        has('degerlend') ||
        has('review') ||
        has('hedef') ||
        has('goal')) {
      return Icons.trending_up;
    }
    if (has('onboard') || has('oryant')) return Icons.checklist;
    if (has('/hr/profile') || has('profilim') || has('my-hr')) {
      return Icons.badge_outlined;
    }
    if (has('kullanıc') || has('kullanic') || has('user')) return Icons.group;
    if (has('rol') || has('rbac')) return Icons.admin_panel_settings;
    if (has('departman') || has('department') || has('org')) {
      return Icons.account_tree;
    }
    if (has('rapor') || has('report') || has('analiz') || has('analytic')) {
      return Icons.bar_chart;
    }
    if (has('bildirim') || has('notification')) return Icons.notifications;
    if (has('onay') || has('approval')) return Icons.fact_check;
    if (has('ayar') || has('setting')) return Icons.settings;
    if (has('özet') ||
        has('ozet') ||
        has('dashboard') ||
        has('panel') ||
        has('panom')) {
      return Icons.dashboard;
    }
    return null;
  }
}

/// Modül bölümü (üst menü grubu): başlık, kendi sayfaları, alt gruplar.
class _ModuleGroup {
  final String title;
  final List<MenuItem> own = [];
  final Map<String, _ModuleSubgroup> subgroups = {};
  _ModuleGroup(this.title);

  int get count =>
      subgroups.values.fold(own.length, (n, sub) => n + sub.items.length);
}

/// Alt grup: üst grubun altındaki grup adları (dıştan içe) ve sayfaları.
class _ModuleSubgroup {
  final List<String> titles;
  final List<MenuItem> items = [];
  _ModuleSubgroup(this.titles);
}
