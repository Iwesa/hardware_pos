import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import 'eat_clock.dart';

/// Report granularity.
enum ReportPeriodType { day, week, month }

/// The half-open EAT range `[from, to)` of one report period, as UTC instants
/// of EAT midnights. A day is one EAT calendar day, a week runs Monday 00:00 EAT to the
/// next Monday 00:00 EAT (so Sunday 23:59:59.999 is the last included
/// instant), and a month runs from the 1st 00:00 EAT to the next 1st.
@immutable
final class ReportRange {
  const ReportRange._(this.type, this.from, this.to);

  /// The period of [type] containing [anchor].
  factory ReportRange.of(ReportPeriodType type, DateTime anchor) => switch (type) {
    ReportPeriodType.day => ReportRange._(
      type,
      EatTime.startOfDay(anchor),
      EatTime.endOfDayExclusive(anchor),
    ),
    ReportPeriodType.week => () {
      final from = EatTime.startOfWeek(anchor);
      return ReportRange._(type, from, from.add(const Duration(days: 7)));
    }(),
    ReportPeriodType.month => ReportRange._(
      type,
      EatTime.startOfMonth(anchor),
      EatTime.startOfNextMonth(anchor),
    ),
  };

  final ReportPeriodType type;

  /// Inclusive start.
  final DateTime from;

  /// Exclusive end (the first instant of the next period).
  final DateTime to;

  /// An instant safely inside the previous period (noon EAT on its last day).
  DateTime get previousAnchor => from.subtract(const Duration(hours: 12));

  /// An instant safely inside the next period (noon EAT on its first day).
  DateTime get nextAnchor => to.add(const Duration(hours: 12));

  /// True when the next period starts after [now], so stepping forward would
  /// show a future period.
  bool isLatest(DateTime now) => to.isAfter(now);

  /// Number of EAT calendar days in the range.
  int get dayCount => to.difference(from).inDays;

  /// `YYYY-MM-DD` keys (EAT) of every day in the range, oldest first.
  List<String> get dayKeys => [
    for (var i = 0; i < dayCount; i++) dayKey(from.add(Duration(days: i))),
  ];

  /// `YYYY-MM-DD` for the EAT day of [instant].
  static String dayKey(DateTime instant) {
    final k = EatTime.dateKey(instant);
    return '${k.substring(0, 4)}-${k.substring(4, 6)}-${k.substring(6)}';
  }

  /// `Tue, 8 Dec 2026`, `7 Dec – 13 Dec 2026` or `December 2026`.
  String get displayLabel {
    final first = EatTime.toEat(from);
    switch (type) {
      case ReportPeriodType.day:
        return DateFormat('EEE, d MMM yyyy', 'en_US').format(first);
      case ReportPeriodType.week:
        final last = EatTime.toEat(to.subtract(const Duration(days: 1)));
        final end = DateFormat('d MMM yyyy', 'en_US').format(last);
        final start = first.year == last.year
            ? DateFormat('d MMM', 'en_US').format(first)
            : DateFormat('d MMM yyyy', 'en_US').format(first);
        return '$start – $end';
      case ReportPeriodType.month:
        return DateFormat('MMMM yyyy', 'en_US').format(first);
    }
  }

  /// `2026-11-28`, `2026-11-23` (the Monday) or `2026-11`; used in file names.
  String get fileLabel {
    final key = dayKey(from);
    return type == ReportPeriodType.month ? key.substring(0, 7) : key;
  }

  @override
  bool operator ==(Object other) => other is ReportRange && other.type == type && other.from == from;

  @override
  int get hashCode => Object.hash(type, from);
}
