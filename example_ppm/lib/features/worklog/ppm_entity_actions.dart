import 'package:flutter/material.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../ppm_common.dart';

/// **PPM entity-detay domain aksiyonları** — generic entity_detail'e çekirdek
/// [EntityDetailExtensions] registry'si üzerinden PPM'e özel write-aksiyonu
/// (efor/worklog kaydı) ekler. `registerPpmScreens()`'ten bir kez çağrılır.
void registerPpmEntityActions() {
  // İş öğeleri (epic/story/task/sub_task) → story-point hızlı-düzenle + efor kaydet.
  for (final t in const ['epic', 'story', 'task', 'sub_task']) {
    EntityDetailExtensions.registerActions(
      t,
      (ctx, e, reload) => [
        AppIconButton(
          icon: Icons.numbers,
          onPressed: () => _editStoryPoints(ctx, e.id, e.storyPoints, reload),
        ),
        AppIconButton(
          icon: Icons.timer_outlined,
          onPressed: () => _logWork(ctx, e.id, reload),
        ),
      ],
    );
  }

  // Proje detayı → Microsoft Planner bağlama/senkron kartı (web parite).
  EntityDetailExtensions.registerSections(
    'project',
    (ctx, e, reload) => [PlannerLinkCard(projectEntityId: e.id)],
  );
}

SupabaseClient get _sb => sl<SupabaseClient>();

/// Story-point hızlı-düzenleme (web `patchField`/`patchStandaloneEntity` deseni:
/// hedefli tek-alan update, diğer alanlar dokunulmaz). Sayı dialog'u (mevcut
/// değerle ön-dolu; boş = puanı temizle) → `EntityDataService.updateStoryPoints`
/// → başarıda detayı tazele.
Future<void> _editStoryPoints(BuildContext ctx, String entityId, num? current,
    Future<void> Function() reload) async {
  final controller = TextEditingController(
      text: current != null ? current.toStringAsFixed(0) : '');
  final result = await showDialog<String?>(
    context: ctx,
    builder: (dctx) => AlertDialog(
      title: Text(ppmT('ppm.story_points.edit', 'Story point')),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          hintText: ppmT('ppm.story_points.hint', 'Points (empty = clear)'),
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(dctx).pop(null),
            child: Text(ppmT('ppm.common.cancel', 'Cancel'))),
        TextButton(
            onPressed: () => Navigator.of(dctx).pop(controller.text.trim()),
            child: Text(ppmT('ppm.common.save', 'Save'))),
      ],
    ),
  );
  if (result == null) return; // iptal (boş string = temizle, farklı)
  final points = result.isEmpty ? null : int.tryParse(result);
  if (result.isNotEmpty && (points == null || points < 0)) {
    if (!ctx.mounted) return;
    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
        content: Text(ppmT('ppm.story_points.invalid', 'Invalid points'))));
    return;
  }
  final outcome = await sl<EntityDataService>()
      .updateStoryPoints(entityId: entityId, points: points);
  if (!ctx.mounted) return;
  ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
      content: Text(switch (outcome) {
    WriteOutcome.ok => ppmT('ppm.story_points.saved', 'Story points updated ✓'),
    WriteOutcome.denied => ppmT('ppm.permission.issue_edit_denied',
        'You are not allowed to edit work items in this project.'),
    WriteOutcome.failed => ppmT('ppm.common.action_failed', 'Action failed'),
  })));
  if (outcome.isOk) await reload();
}

Future<void> _logWork(BuildContext ctx, String submissionId,
    Future<void> Function() reload) async {
  final ok = await showModalBottomSheet<bool>(
    context: ctx,
    isScrollControlled: true,
    builder: (_) => _LogWorkSheet(submissionId: submissionId),
  );
  if (ok == true) await reload();
}

/// Efor kaydı alt-sayfası (fn_ppm_log_work): harcanan saat + kalan tahmin + not.
class _LogWorkSheet extends StatefulWidget {
  final String submissionId;
  const _LogWorkSheet({required this.submissionId});

  @override
  State<_LogWorkSheet> createState() => _LogWorkSheetState();
}

class _LogWorkSheetState extends State<_LogWorkSheet> {
  final _hours = TextEditingController();
  final _remaining = TextEditingController();
  final _note = TextEditingController();
  bool _saving = false;

  late final WorklogService _worklog = WorklogService(supabase: _sb);
  late Future<List<WorklogEntry>> _history;

  @override
  void initState() {
    super.initState();
    _history = _worklog.listWorklogs(widget.submissionId);
  }

  @override
  void dispose() {
    _hours.dispose();
    _remaining.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final hours = num.tryParse(_hours.text.trim().replaceAll(',', '.'));
    if (hours == null || hours <= 0 || _saving) return;
    setState(() => _saving = true);
    final remaining = num.tryParse(_remaining.text.trim().replaceAll(',', '.'));
    final res = await _worklog.logWorkResult(
      submissionId: widget.submissionId,
      hours: hours,
      remainingEstimate: remaining,
      note: _note.text,
    );
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(res.isLocked
              ? PpmTimesheetErrors.lockedText()
              : ppmT('ppm.worklog.save_failed', 'Efor kaydedilemedi'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md,
          MediaQuery.of(context).viewInsets.bottom + AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(ppmT('ppm.worklog.title', 'Log effort'),
              style: AppTypography.headline),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _hours,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
                labelText: ppmT('ppm.worklog.hours', 'Hours spent *'),
                isDense: true,
                border: const OutlineInputBorder()),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _remaining,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
                labelText: ppmT('ppm.worklog.remaining', 'Remaining estimate (hours)'),
                isDense: true,
                border: const OutlineInputBorder()),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _note,
            maxLines: 2,
            decoration: InputDecoration(
                labelText: ppmT('ppm.common.note', 'Note'),
                isDense: true,
                border: const OutlineInputBorder()),
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Text(ppmT('ppm.common.save', 'Save')),
          ),
          const SizedBox(height: AppSpacing.md),
          _WorklogHistory(future: _history),
        ],
      ),
    );
  }
}

/// Bu iş öğesinin efor geçmişi (son kayıtlar). Boş → gizlenir; a failed read
/// says so in one line (it is not "no history").
class _WorklogHistory extends StatelessWidget {
  final Future<List<WorklogEntry>> future;
  const _WorklogHistory({required this.future});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<WorklogEntry>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        if (snap.hasError) {
          return AppLoadFailedView(
            error: snap.error,
            compact: true,
            message: ppmT('ppm.worklog.history_load_failed',
                'The work log history could not be loaded.'),
          );
        }
        final logs = snap.data ?? const <WorklogEntry>[];
        if (logs.isEmpty) return const SizedBox.shrink();
        final shown = logs.take(5).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(ppmT('ppm.worklog.history', 'Work log history'),
                style: AppTypography.caption1),
            const SizedBox(height: AppSpacing.xs),
            for (final w in shown)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Text('${(w.hoursSpent ?? 0).toStringAsFixed(1)} sa',
                        style: AppTypography.withWeight(
                            AppTypography.body, FontWeight.w600)),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        [w.createdAt?.formatted, w.note]
                            .whereType<String>()
                            .where((s) => s.isNotEmpty)
                            .join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption1,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
