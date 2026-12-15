import 'package:flutter/material.dart';

import '../../core/di/service_locator.dart';
import '../../core/localization/localization_service.dart';
import '../../core/office/office_models.dart';

/// Office text: DB `keywords` (LocalizationService) → else [fallback].
/// Placeholders in the web form `{{name}}` and the single-brace form `{name}`.
String officeT(String key, String fallback, {Map<String, Object?>? params}) {
  var text = fallback;
  if (sl.isRegistered<LocalizationService>()) {
    final v = sl<LocalizationService>().translate(key);
    if (v.isNotEmpty && v != key) text = v;
  }
  params?.forEach((k, v) {
    final s = '${v ?? ''}';
    text = text.replaceAll('{{$k}}', s).replaceAll('{$k}', s);
  });
  return text;
}

/// Date + time in the app language's format (local time). Without a
/// registered [LocalizationService] (tests) → `dd.MM.yyyy HH:mm`.
String officeDateTime(DateTime? d) {
  if (d == null) return '';
  final l = d.toLocal();
  if (sl.isRegistered<LocalizationService>()) {
    final loc = sl<LocalizationService>();
    return '${loc.formatDate(l)} ${loc.formatTime(l)}';
  }
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}.${two(l.month)}.${l.year} ${two(l.hour)}:${two(l.minute)}';
}

/// The text a person reads for a failed office call. Error classes use the
/// web's own keys (`office.error.*`, `office.work.err_*`).
String officeErrorText(Object error) {
  if (error is! OfficeException) {
    return officeT('office.error.unknown', 'Something went wrong.');
  }
  switch (error.kind) {
    case OfficeErrorKind.offline:
      return officeOfflineWriteMessage();
    case OfficeErrorKind.network:
      return officeT(
        'office.mobile.network_error',
        'The server could not be reached. Check your connection and try again.',
      );
    case OfficeErrorKind.notReady:
      return officeT(
        'office.error.not_ready',
        'Protoolbag Ofis is not set up in this environment yet. This page will work once the setup is complete.',
      );
    case OfficeErrorKind.forbidden:
      return officeT('office.error.forbidden', 'You do not have permission for this.');
    case OfficeErrorKind.notFound:
      return officeT('office.error.not_found', 'Not found, or not visible to you.');
    case OfficeErrorKind.productOff:
      return officeT(
        'office.error.product_off',
        'Protoolbag Ofis is switched off right now. You can make changes here once the platform operator switches it on.',
      );
    case OfficeErrorKind.agentsOff:
      return officeT(
        'office.error.agents_off',
        'Agents are switched off right now, so no task can be given. A tenant admin can switch them on in Settings; the platform switch must be on as well.',
      );
    case OfficeErrorKind.proposalGone:
      return officeT(
        'office.error.proposal_gone',
        'This proposal is no longer waiting: it expired or someone else decided it. Refresh the list.',
      );
    case OfficeErrorKind.reviewNote:
      return officeT('office.work.err_review_note', 'Write a note to send it back.');
    case OfficeErrorKind.reviewRounds:
      return officeT(
        'office.work.err_review_rounds',
        'This task was sent back the maximum number of times: accept it or cancel it.',
      );
    case OfficeErrorKind.notInReview:
      return officeT('office.work.err_not_in_review', 'This task no longer waits for a review.');
    case OfficeErrorKind.handoverGone:
      return officeT('office.work.err_handover_gone', 'This hand-over proposal was already decided.');
    case OfficeErrorKind.taskBusy:
      return officeT(
        'office.work.err_task_busy',
        'The task is running or waits for an approval; wait until it ends, or cancel it first.',
      );
    case OfficeErrorKind.license:
      return officeT(
        'office.mobile.license_ended',
        'The licence for this product has ended. Decisions are possible again once it is renewed.',
      );
    case OfficeErrorKind.other:
      final d = error.detail?.trim();
      return (d != null && d.isNotEmpty)
          ? d
          : officeT('office.error.unknown', 'Something went wrong.');
  }
}

/// There is no offline write queue: a decision needs a connection.
String officeOfflineWriteMessage() => officeT(
      'office.mobile.offline_write',
      'You are offline. A decision cannot be sent without a connection — try again when you are back online.',
    );

/// Notice above data shown from the saved copy (read-only).
class OfficeOfflineBanner extends StatelessWidget {
  final DateTime? savedAt;

  const OfficeOfflineBanner({super.key, this.savedAt});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const Key('office_offline_banner'),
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
              officeT(
                'office.mobile.offline_cached',
                'Showing the saved list ({{time}}). Decisions are possible again when you are back online.',
                params: {'time': officeDateTime(savedAt)},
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
