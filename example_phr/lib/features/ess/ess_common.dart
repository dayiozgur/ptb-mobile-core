import 'package:intl/intl.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// PHR ESS ekranları için ortak yardımcılar (i18n + biçimlendirme).
///
/// Dates and numbers follow the UI language (`Intl.defaultLocale`, set by the
/// core LocalizationService; date symbols for every UI language are loaded at
/// start-up) — no fixed Turkish locale.

/// i18n çeviri — anahtar bulunamazsa (translate anahtarı geri döndürür)
/// Türkçe [fallback] gösterilir.
String essT(String key, String fallback) {
  final v = sl<LocalizationService>().translate(key);
  return v == key ? fallback : v;
}

/// Why a leave request could not be decided: too few days left / not the
/// approver / refused for this role, as a translated text; never the raw
/// exception.
String essDecisionError(Object error) =>
    LeaveRefusal.of(error, LeaveRefusalReader.approver)?.text ??
    AccessErrors.actionMessage(error,
        fallback: essT('hr.leave.decide_failed', 'Action failed'));

/// Grouping and decimal separators of the UI language (e.g. 1.234,56 / 1,234.56).
NumberFormat get _moneyFmt => NumberFormat('#,##0.00');

/// Para birimi — `₺1.234,56` (tr) / `₺1,234.56` (en). Payroll is in TRY.
String essMoney(num value) => '₺${_moneyFmt.format(value)}';

/// Kısa tarih — `gg.aa.yyyy`.
String essDate(DateTime? d) {
  if (d == null) return '-';
  // Takvim günü (`work_date`, izin başlangıç/bitiş — `yyyy-MM-dd` → yerel gece
  // yarısı) saat dilimine ÇEVRİLMEZ; aksi halde cihaz/tenant ofset farkında bir
  // gün kayar. Yalnız gerçek zaman damgaları (UTC) tenant'a çevrilir.
  final t = AppClock.isCalendarDate(d) ? d : AppClock.toTenant(d);
  final dd = t.day.toString().padLeft(2, '0');
  final mm = t.month.toString().padLeft(2, '0');
  return '$dd.$mm.${t.year}';
}

/// Tarih aralığı — `gg.aa.yyyy → gg.aa.yyyy` (tek gün ise tek tarih).
String essDateRange(DateTime? start, DateTime? end) {
  if (start == null && end == null) return '-';
  if (start == null) return essDate(end);
  if (end == null || _sameDay(start, end)) return essDate(start);
  return '${essDate(start)} → ${essDate(end)}';
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Ay + yıl — `Ağustos 2026` / `August 2026` (UI language).
String essMonthYear(int? year, int? month) {
  if (year == null || month == null || month < 1 || month > 12) {
    return [month, year].where((e) => e != null).join('/');
  }
  return DateFormat.yMMMM().format(DateTime(year, month));
}

/// Süre — dakikadan, UI dilinde (ör. 90 → `1 sa 30 dk` / `1 h 30 min`).
String essDuration(int minutes) =>
    RelativeTime.duration(Duration(minutes: minutes < 0 ? 0 : minutes));

/// Saat — `HH:mm`.
String essTime(DateTime? d) {
  if (d == null) return '-';
  final t = AppClock.toTenant(d); // UTC → tenant saat dilimi (3s kayması biter)
  final hh = t.hour.toString().padLeft(2, '0');
  final mm = t.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

/// Durum kodunu Türkçe etikete çevir (bulunamazsa kodun kendisi).
String essStatusLabel(String? status) {
  switch (status?.toLowerCase()) {
    case 'pending':
      return essT('common.pending', 'Beklemede');
    case 'approved':
      return essT('common.approved', 'Approved');
    case 'rejected':
      return essT('common.rejected', 'Reddedildi');
    case 'cancelled':
    case 'canceled':
      return essT('common.cancelled', 'Cancelled');
    case 'completed':
    case 'done':
      return essT('common.completed', 'Completed');
    case 'in_progress':
    case 'in-progress':
      return essT('common.in_progress', 'In progress');
    case 'todo':
    case 'open':
    case 'new':
      return essT('common.todo', 'To do');
    default:
      return status ?? '-';
  }
}

/// Durum → rozet varyantı (list/entity ekranıyla tutarlı).
AppBadgeVariant essStatusVariant(String? status) {
  switch (status?.toLowerCase()) {
    case 'approved':
    case 'completed':
    case 'done':
    case 'active':
      return AppBadgeVariant.success;
    case 'pending':
    case 'todo':
    case 'open':
    case 'new':
    case 'in_progress':
    case 'in-progress':
      return AppBadgeVariant.info;
    case 'on_hold':
    case 'waiting':
    case 'review':
      return AppBadgeVariant.warning;
    case 'cancelled':
    case 'canceled':
    case 'rejected':
    case 'failed':
      return AppBadgeVariant.error;
    default:
      return AppBadgeVariant.neutral;
  }
}
