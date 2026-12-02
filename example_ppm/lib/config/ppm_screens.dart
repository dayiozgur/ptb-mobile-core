import 'package:flutter/material.dart' hide FormField;
import 'package:protoolbag_core/protoolbag_core.dart';

import '../features/board/ppm_board_screen.dart';
import '../features/dashboard/ppm_dashboard_screen.dart';
import '../features/sprints/ppm_sprints_manage_screen.dart';
import '../features/worklog/ppm_entity_actions.dart';
import '../ppm_common.dart';

/// PPM "İşlerim" kaynağı — `fn_ppm_my_work` satırlarını generic [WorkInboxItem]'a
/// eşler (bana atanan epic/story/task/sub_task, tüm projeler).
final WorkInboxSource ppmMyWorkSource = WorkInboxSource(
  title: ppmT('ppm.work.title', 'İşlerim'),
  rpcName: 'fn_ppm_my_work',
  mapper: (r) => WorkInboxItem(
    id: r['id']?.toString() ?? '',
    title: r['subject']?.toString() ?? '—',
    subtitle: [r['project_name'], r['sprint_name']]
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .join(' · '),
    status: r['status']?.toString(),
    entityType: r['entity_type']?.toString(), // epic | story | task | sub_task
    dueDate: r['due_date'] != null
        ? DateTime.tryParse(r['due_date'].toString())
        : null,
    trailing: r['story_points'] != null
        ? '${(r['story_points'] as num).toStringAsFixed(0)} sp'
        : null,
  ),
);

/// PPM domain ekran çözümleyicisi.
///
/// PPM entity tipleri (project/epic/story/task/sub_task) menüde değil
/// (`show_in_menu=0`) — giriş `İşlerim` (fn_ppm_my_work) + proje-listesi/board/
/// backlog. Entity detay/form çekirdek entity-engine ile gelir; yorum/durum
/// paylaşılan çekirdek primitiflerinden.
Widget? ppmResolve(MenuItem item) {
  final path = item.path;
  if (path == null || path.isEmpty) return null;
  final p = path.toLowerCase();

  if (p == '/projects/my-work' || p == '/my-work' || p == '/ppm/my-work') {
    return WorkInboxScreen(source: ppmMyWorkSource);
  }
  if (p == '/projects' || p == '/projects/list' || p == '/ppm/projects') {
    return const EntityListScreen(typeCode: 'project');
  }
  if (p == '/projects/board' || p == '/ppm/board') {
    // Proje-scope board: önce proje seç → o projenin alt-ağacına kapsamlı kanban.
    return const PpmBoardScreen();
  }
  if (p == '/projects/backlog' || p == '/ppm/backlog') {
    // Proje-scope backlog: proje seç → o projenin story backlog'u.
    return const PpmBoardScreen(target: PpmScopeTarget.backlog);
  }
  if (p == '/projects/dashboard' ||
      p == '/dashboard' ||
      p == '/projects/reports' ||
      p == '/projects/portfolio' ||
      p == '/ppm/dashboard') {
    return const PpmDashboardScreen();
  }
  if (p == '/projects/summary' || p == '/ppm/summary') {
    // Proje seç → per-proje MS-Project tarzı özet (fn_ppm_project_overview).
    return const PpmBoardScreen(target: PpmScopeTarget.summary);
  }
  if (p == '/projects/sprints' ||
      p == '/ppm/sprints' ||
      p == '/projects/sprint-manage' ||
      p == '/ppm/sprint-manage') {
    // Sprint yaşam-döngüsü yönetimi (başlat/tamamla) — web `/projects/sprints`
    // (PtbSprintAdmin) ile aynı route hedefi. Aktif-sprint burndown/kapasite
    // (`PpmSprintScreen`) buradan bir aksiyonla açılır.
    return const PpmSprintsManageScreen();
  }
  return null;
}

bool _done = false;

/// PPM domain ekranlarını çekirdek [ScreenResolver]'a kaydet (bir kez).
void registerPpmScreens() {
  if (_done) return;
  ScreenResolver.addResolver(ppmResolve);
  registerOfficeScreens(); // Ofis onayları: /office/approvals + menü girdisi (yalnız kiracıda Ofis varsa)
  registerPpmEntityActions(); // entity_detail'e PPM efor-kaydı aksiyonu
  registerMicrosoftFilesSection(); // OneDrive/SharePoint dosya kartı (tüm tipler)
  _done = true;
}
