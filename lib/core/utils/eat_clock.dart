import 'package:intl/intl.dart';

/// Source of "now". Repositories take one so tests control time.
abstract class Clock {
  const Clock();

  DateTime now();
}

class SystemClock extends Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now().toUtc();
}

/// A clock that returns a settable time. Intended for tests.
class FixedClock extends Clock {
  FixedClock(DateTime initial) : _now = initial.toUtc();

  DateTime _now;

  @override
  DateTime now() => _now;

  set current(DateTime value) => _now = value.toUtc();

  void advance(Duration duration) => _now = _now.add(duration);
}

/// East Africa Time helpers. EAT is UTC+3 with no daylight saving, so a fixed
/// offset is exact. All "day" and "month" boundaries in the app use these.
abstract final class EatTime {
  static const Duration offset = Duration(hours: 3);

  /// Seconds to add to a unix timestamp to get EAT wall-clock seconds.
  /// Used by SQL day bucketing: `date(col + 10800, 'unixepoch')`.
  static const int offsetSeconds = 10800;

  /// The EAT wall-clock reading of [instant], as a UTC-flagged [DateTime].
  /// Use for display only.
  static DateTime toEat(DateTime instant) => instant.toUtc().add(offset);

  /// The instant (UTC) at which the EAT day containing [instant] begins.
  static DateTime startOfDay(DateTime instant) {
    final eat = toEat(instant);
    return DateTime.utc(eat.year, eat.month, eat.day).subtract(offset);
  }

  /// The instant at which the next EAT day begins (exclusive upper bound).
  static DateTime endOfDayExclusive(DateTime instant) =>
      startOfDay(instant).add(const Duration(days: 1));

  /// The instant at which the EAT week (Monday to Sunday) containing
  /// [instant] begins.
  static DateTime startOfWeek(DateTime instant) {
    final dayStart = startOfDay(instant);
    final weekday = toEat(instant).weekday; // Monday = 1
    return dayStart.subtract(Duration(days: weekday - 1));
  }

  /// Noon EAT on the EAT calendar day [year]-[month]-[day]. Used for
  /// backdated entries, so the instant is clearly inside that day.
  static DateTime noonOf(int year, int month, int day) =>
      DateTime.utc(year, month, day, 12).subtract(offset);

  static DateTime startOfMonth(DateTime instant) {
    final eat = toEat(instant);
    return DateTime.utc(eat.year, eat.month).subtract(offset);
  }

  static DateTime startOfNextMonth(DateTime instant) {
    final eat = toEat(instant);
    return DateTime.utc(eat.year, eat.month + 1).subtract(offset);
  }

  /// `YYYYMMDD` for the EAT day of [instant].
  static String dateKey(DateTime instant) {
    final eat = toEat(instant);
    final month = eat.month.toString().padLeft(2, '0');
    final day = eat.day.toString().padLeft(2, '0');
    return '${eat.year}$month$day';
  }

  static String formatDateTime(DateTime instant) =>
      DateFormat('dd MMM yyyy, HH:mm', 'en_US').format(toEat(instant));

  static String formatDate(DateTime instant) =>
      DateFormat('dd MMM yyyy', 'en_US').format(toEat(instant));

  /// `yyyyMMdd_HHmmss` in EAT, for backup file names.
  static String fileStamp(DateTime instant) =>
      DateFormat('yyyyMMdd_HHmmss', 'en_US').format(toEat(instant));
}
