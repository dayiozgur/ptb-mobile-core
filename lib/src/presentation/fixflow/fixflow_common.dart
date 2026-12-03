import 'package:flutter/material.dart';

import '../../core/connectivity/connectivity_service.dart';
import '../../core/di/service_locator.dart';
import '../../core/fixflow/fixflow_models.dart';
import '../../core/localization/localization_service.dart';
import '../../core/priority/priority_model.dart';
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

/// `dd.MM.yyyy` (yerel saat).
String fixflowDate(DateTime? d) {
  if (d == null) return '';
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}.${two(l.month)}.${l.year}';
}

/// `dd.MM.yyyy HH:mm` (yerel saat).
String fixflowDateTime(DateTime? d) {
  if (d == null) return '';
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${fixflowDate(d)} ${two(l.hour)}:${two(l.minute)}';
}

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

/// Work logs and photos need a connection (direct writes are not queued; a
/// status-change request is — see `FixflowStatusService.requestTransition`).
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

/// Önbellekten gösterilen salt-okunur veri uyarısı.
class FixflowOfflineBanner extends StatelessWidget {
  final DateTime? savedAt;

  const FixflowOfflineBanner({super.key, this.savedAt});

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
              ffT(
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
