import 'package:flutter/material.dart';

import '../../core/connectivity/connectivity_service.dart';
import '../../core/connectivity/offline_sync_service.dart';
import '../../core/di/service_locator.dart';
import '../../core/entity/entity_status_labels.dart';
import '../../core/fixflow/fixflow_models.dart';
import '../../core/localization/localization_service.dart';
import '../../core/priority/priority_model.dart';
import '../../core/time/app_clock.dart';
import '../widgets/feedback/app_badge.dart';

/// FixFlow keyword çevirisi: DB `keywords` (LocalizationService) → yoksa
/// [fallback]. `{name}` parametreleri desteklenir.
String ffT(String key, String fallback, {Map<String, Object?>? params}) {
  var text = fallback;
  if (sl.isRegistered<LocalizationService>()) {
    final v = sl<LocalizationService>().translate(key);
    if (v.isNotEmpty && v != key) text = v;
  }
  params?.forEach((k, v) => text = text.replaceAll('{$k}', '${v ?? ''}'));
  return text;
}

/// Ham çeviri (anahtar yoksa anahtarın kendisi) — öncelik etiketi gibi
/// "çeviri yoksa DB adına düş" kararını çağıran verir.
String ffRaw(String key) => sl.isRegistered<LocalizationService>()
    ? sl<LocalizationService>().translate(key)
    : key;

/// `alarm.priority.<code>` (web `priorityLabelKey`) → yoksa DB adı → kod.
String fixflowPriorityLabel(String? code, String? name) {
  if ((code == null || code.isEmpty) && (name == null || name.isEmpty)) {
    return '';
  }
  final key = priorityLabelKey(code);
  final t = ffRaw(key);
  if (t.isNotEmpty && t != key) return t;
  return name ?? code ?? '';
}

/// Kind of a maintenance in words; the column is free text, so a code nobody
/// has named is only made readable (web `maintenanceTypeLabel`).
String fixflowMaintenanceType(String? type) {
  final code = (type ?? '').trim();
  return code.isEmpty
      ? ''
      : ffT('fixflow.maintenance_type.${code.toLowerCase()}',
          EntityStatusLabels.humanize(code));
}

/// `dd.MM.yyyy` in the zone of the workspace (a calendar day as it is).
String fixflowDate(DateTime? d) => d == null ? '' : AppClock.date(d);

/// `dd.MM.yyyy HH:mm` in the zone of the workspace.
String fixflowDateTime(DateTime? d) => d == null ? '' : AppClock.dateTime(d);

/// Dakika → `1 sa 30 dk` benzeri kısa metin.
String fixflowMinutes(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  final hs = ffT('fixflow.mobile.unit_hour_short', 'h');
  final ms = ffT('fixflow.mobile.unit_minute_short', 'min');
  if (h == 0) return '$m $ms';
  if (m == 0) return '$h $hs';
  return '$h $hs $m $ms';
}

/// `status_definitions` adı + rengiyle durum rozeti (ham kod gösterilmez).
class FixflowStatusChip extends StatelessWidget {
  final String status;
  final FixflowStatusCatalog catalog;

  const FixflowStatusChip({
    super.key,
    required this.status,
    required this.catalog,
  });

  @override
  Widget build(BuildContext context) {
    // AppBadge içindeki Center gevşek sınırda tüm genişliği kaplar (ListTile
    // trailing / Wrap) → içerik genişliğine sabitle.
    return IntrinsicWidth(
      child: AppBadge(
        label: catalog.nameOf(status),
        variant: AppBadgeVariant.neutral,
        color: catalog.colorOf(status),
        size: AppBadgeSize.small,
      ),
    );
  }
}

/// `priorities.color` + çevrilmiş etiketle öncelik rozeti.
class FixflowPriorityChip extends StatelessWidget {
  final String? code;
  final String? name;
  final String? colorHex;

  const FixflowPriorityChip({super.key, this.code, this.name, this.colorHex});

  @override
  Widget build(BuildContext context) {
    final label = fixflowPriorityLabel(code, name);
    if (label.isEmpty) return const SizedBox.shrink();
    final p = Priority(id: '', code: code, color: colorHex);
    return IntrinsicWidth(
      child: AppBadge(
        label: label,
        variant: AppBadgeVariant.neutral,
        color: colorHex == null ? null : p.displayColor,
        size: AppBadgeSize.small,
      ),
    );
  }
}

/// Cihaz çevrimdışı mı? (yalnız açıkça "offline" ise true — bilinmiyor/kayıtsız
/// → false, böylece yazma denenir ve gerçek ağ hatası gösterilir.)
bool fixflowIsOffline() =>
    sl.isRegistered<ConnectivityService>() &&
    sl<ConnectivityService>().isOffline;

/// Nothing can be kept on this phone (there is no queue): what is entered
/// needs a connection.
String fixflowOfflineWriteMessage() => ffT(
  'fixflow.mobile.offline_write',
  'You are offline. Changes cannot be saved without a connection — try again when you are back online.',
);

/// A status-change request of this record waits in the offline queue (or
/// gave up after its retries: [failed]).
class FixflowPendingBanner extends StatelessWidget {
  final String statusName;
  final bool failed;

  const FixflowPendingBanner({
    super.key,
    required this.statusName,
    this.failed = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = failed
        ? theme.colorScheme.onErrorContainer
        : theme.colorScheme.onTertiaryContainer;
    return Container(
      key: const Key('fixflow_pending_banner'),
      width: double.infinity,
      color: failed
          ? theme.colorScheme.errorContainer
          : theme.colorScheme.tertiaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(
            failed ? Icons.sync_problem : Icons.schedule_send_outlined,
            size: 18,
            color: fg,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              failed
                  ? ffT(
                      'fixflow.mobile.status_pending_failed',
                      'The change to "{status}" could not be sent yet. Open the pending list to try again.',
                      params: {'status': statusName},
                    )
                  : ffT(
                      'fixflow.mobile.status_pending',
                      'Waiting to be sent: status change to "{status}".',
                      params: {'status': statusName},
                    ),
              style: theme.textTheme.bodySmall?.copyWith(color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

/// What is shown was kept on this phone, and how old it is.
class FixflowOfflineBanner extends StatelessWidget {
  final DateTime? savedAt;

  /// Entries can be made: they are kept and sent later.
  final bool canWrite;

  const FixflowOfflineBanner({super.key, this.savedAt, this.canWrite = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final when = savedAt == null ? '' : fixflowDateTime(savedAt);
    return Container(
      key: const Key('fixflow_offline_banner'),
      width: double.infinity,
      color: theme.colorScheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_outlined,
            size: 18,
            color: theme.colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              canWrite
                  ? ffT(
                      'fixflow.mobile.offline_cached_writable',
                      'No connection. Saved on this phone {time}; it may have changed since. What you enter is kept and sent later.',
                      params: {'time': when},
                    )
                  : ffT(
                      'fixflow.mobile.offline_cached',
                      'Showing saved data ({time}). Read-only until you are back online.',
                      params: {'time': when},
                    ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Title of a part of a page, with its button; the button goes below the title
/// where there is no room beside it (small phone, large text).
class FixflowSectionHeader extends StatelessWidget {
  const FixflowSectionHeader(this.title, {super.key, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: Theme.of(context).textTheme.titleMedium),
            ),
            if (action case final a?) a,
          ],
        ),
      );
}

/// "Label  value" of a record; nothing when there is no value.
class FixflowFact extends StatelessWidget {
  const FixflowFact(this.label, this.value, {super.key});

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final text = value;
    if (text == null || text.trim().isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(label,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          Text(text, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

/// Small grey text.
class FixflowNote extends StatelessWidget {
  const FixflowNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(text,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    );
  }
}

/// An entry of this phone that is not on the server yet.
class FixflowWaitingRow extends StatelessWidget {
  const FixflowWaitingRow(this.op, {super.key});

  final PendingOperation op;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      key: ValueKey('fixflow_waiting_${op.id}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.schedule_send_outlined, color: colors.tertiary),
      title: Text(op.typed ?? '${op.data['fileName'] ?? ''}'),
      subtitle: Text(ffT('fixflow.mobile.entry_waiting',
          'Kept on this phone ({time}); it is sent when there is a connection.',
          params: {'time': fixflowDateTime(op.createdAt)})),
    );
  }
}
