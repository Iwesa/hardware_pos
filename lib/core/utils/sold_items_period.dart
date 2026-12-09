import 'eat_clock.dart';
import 'report_period.dart';

/// Date filter of the Items Sold history. Bounds are EAT midnights, so the
/// edge between two days is 21:00 UTC.
enum SoldItemsPeriod {
  today,
  thisWeek,
  thisMonth,
  all;

  /// Inclusive start, or null for [all].
  DateTime? from(DateTime now) => switch (this) {
    today => EatTime.startOfDay(now),
    thisWeek => ReportRange.of(ReportPeriodType.week, now).from,
    thisMonth => ReportRange.of(ReportPeriodType.month, now).from,
    all => null,
  };

  /// Exclusive end, or null for [all].
  DateTime? to(DateTime now) => switch (this) {
    today => EatTime.endOfDayExclusive(now),
    thisWeek => ReportRange.of(ReportPeriodType.week, now).to,
    thisMonth => ReportRange.of(ReportPeriodType.month, now).to,
    all => null,
  };
}
