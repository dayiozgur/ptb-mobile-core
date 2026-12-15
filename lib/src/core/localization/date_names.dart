import 'translate_or.dart';

/// Localized month / weekday names resolved through the DB keywords
/// (`mobile.date.month_long.<1-12>`, `mobile.date.month_short.<1-12>`,
/// `mobile.date.weekday_long.<1-7>`, `mobile.date.weekday_short.<1-7>`,
/// weekday 1 = Monday like [DateTime.weekday]). English fallbacks.
class DateNames {
  const DateNames._();

  static const List<String> _monthLong = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  static const List<String> _monthShort = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  static const List<String> _weekdayLong = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday',
    'Sunday',
  ];
  static const List<String> _weekdayShort = [
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun',
  ];

  /// [month] is 1-12.
  static String monthLong(int month) =>
      tOr('mobile.date.month_long.$month', _monthLong[month - 1]);

  /// [month] is 1-12.
  static String monthShort(int month) =>
      tOr('mobile.date.month_short.$month', _monthShort[month - 1]);

  /// [weekday] is 1 (Monday) - 7 (Sunday).
  static String weekdayLong(int weekday) =>
      tOr('mobile.date.weekday_long.$weekday', _weekdayLong[weekday - 1]);

  /// [weekday] is 1 (Monday) - 7 (Sunday).
  static String weekdayShort(int weekday) =>
      tOr('mobile.date.weekday_short.$weekday', _weekdayShort[weekday - 1]);
}
