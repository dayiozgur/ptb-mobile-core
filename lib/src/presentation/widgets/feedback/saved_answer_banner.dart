import 'package:flutter/material.dart';

import '../../../core/localization/translate_or.dart';
import '../../../core/time/app_clock.dart';

/// Says that what stands below is not the answer of the server now but one
/// kept on this phone, and how old it is. Shown above the content, so an old
/// list is never taken for a new one.
class SavedAnswerBanner extends StatelessWidget {
  const SavedAnswerBanner({super.key, required this.savedAt, required this.now});

  final DateTime savedAt;
  final DateTime now;

  /// "5 hours ago"; a clock that was set back gives "just now".
  static String age(DateTime at, DateTime now) {
    final d = now.difference(at);
    if (d.inMinutes < 1) return tOr('time.just_now', 'just now');
    final (key, fallback, count) = d.inHours < 1
        ? ('time.minutes_ago', '{count} minutes ago', d.inMinutes)
        : d.inDays < 1
            ? ('time.hours_ago', '{count} hours ago', d.inHours)
            : ('time.days_ago', '{count} days ago', d.inDays);
    return tOr(key, fallback, params: {'count': count});
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        width: double.infinity,
        color: colors.secondaryContainer,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.cloud_off_outlined,
                size: 18, color: colors.onSecondaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tOr(
                  'offline.saved_answer',
                  'No connection. Saved on this phone {age} ({time}); it may have changed since.',
                  params: {
                    'age': age(savedAt, now),
                    'time': AppClock.dateTime(savedAt),
                  },
                ),
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: colors.onSecondaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
