import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/utils/report_period.dart';

void main() {
  group('ReportRange.of', () {
    test('day: 00:00 EAT (21:00 UTC the day before) to the next 00:00 EAT', () {
      final r = ReportRange.of(ReportPeriodType.day, DateTime.utc(2026, 12, 8, 9));
      expect(r.from, DateTime.utc(2026, 12, 7, 21));
      expect(r.to, DateTime.utc(2026, 12, 8, 21));
      expect(r.dayKeys, ['2026-12-08']);
      expect(r.displayLabel, 'Tue, 8 Dec 2026');
      expect(r.fileLabel, '2026-12-08');
    });

    test('day: 23:59:59.999 EAT stays in the day, 00:00 EAT starts the next', () {
      final last = DateTime.utc(2026, 12, 8, 20, 59, 59, 999);
      final next = DateTime.utc(2026, 12, 8, 21);
      expect(ReportRange.of(ReportPeriodType.day, last).fileLabel, '2026-12-08');
      expect(ReportRange.of(ReportPeriodType.day, next).fileLabel, '2026-12-09');
    });

    test('week: Monday 00:00 EAT to Sunday 23:59:59.999 EAT', () {
      for (final anchor in [
        DateTime.utc(2026, 12, 6, 21), // Mon 7 Dec 00:00 EAT
        DateTime.utc(2026, 12, 10, 9), // Thu
        DateTime.utc(2026, 12, 13, 20, 59, 59, 999), // Sun 23:59:59.999 EAT
      ]) {
        final r = ReportRange.of(ReportPeriodType.week, anchor);
        expect(r.from, DateTime.utc(2026, 12, 6, 21), reason: '$anchor');
        expect(r.to, DateTime.utc(2026, 12, 13, 21), reason: '$anchor');
      }
      final r = ReportRange.of(ReportPeriodType.week, DateTime.utc(2026, 12, 10, 9));
      expect(r.dayKeys, [for (var d = 7; d <= 13; d++) '2026-12-${d.toString().padLeft(2, '0')}']);
      expect(r.displayLabel, '7 Dec – 13 Dec 2026');
      expect(r.fileLabel, '2026-12-07');
    });

    test('week: Sunday 21:00 UTC (Monday 00:00 EAT) starts a new week', () {
      final r = ReportRange.of(ReportPeriodType.week, DateTime.utc(2026, 12, 13, 21));
      expect(r.from, DateTime.utc(2026, 12, 13, 21));
      expect(r.fileLabel, '2026-12-14');
    });

    test('week across a year end shows both years', () {
      final r = ReportRange.of(ReportPeriodType.week, DateTime.utc(2026, 12, 31, 9)); // Thu
      expect(r.displayLabel, '28 Dec 2026 – 3 Jan 2027');
      expect(r.dayCount, 7);
    });

    test('month: 1st 00:00 EAT to last day 23:59:59.999 EAT', () {
      final r = ReportRange.of(ReportPeriodType.month, DateTime.utc(2026, 12, 15));
      expect(r.from, DateTime.utc(2026, 11, 30, 21));
      expect(r.to, DateTime.utc(2026, 12, 31, 21));
      expect(r.dayCount, 31);
      expect(r.dayKeys.first, '2026-12-01');
      expect(r.dayKeys.last, '2026-12-31');
      expect(r.displayLabel, 'December 2026');
      expect(r.fileLabel, '2026-12');
      expect(ReportRange.of(ReportPeriodType.month, DateTime.utc(2026, 2, 10)).dayCount, 28);
      expect(ReportRange.of(ReportPeriodType.month, DateTime.utc(2028, 2, 10)).dayCount, 29);
    });

    test('month: 30 Nov 21:00 UTC is already December in EAT', () {
      expect(ReportRange.of(ReportPeriodType.month, DateTime.utc(2026, 11, 30, 21)).fileLabel, '2026-12');
      expect(ReportRange.of(ReportPeriodType.month, DateTime.utc(2026, 11, 30, 20, 59)).fileLabel, '2026-11');
    });
  });

  group('stepping', () {
    test('previous and next anchors land in the adjacent period', () {
      for (final type in ReportPeriodType.values) {
        final r = ReportRange.of(type, DateTime.utc(2026, 12, 8, 9));
        final prev = ReportRange.of(type, r.previousAnchor);
        final next = ReportRange.of(type, r.nextAnchor);
        expect(prev.to, r.from, reason: '$type previous');
        expect(next.from, r.to, reason: '$type next');
      }
    });

    test('months step across different lengths and the year end', () {
      var r = ReportRange.of(ReportPeriodType.month, DateTime.utc(2026, 12, 8));
      r = ReportRange.of(r.type, r.nextAnchor);
      expect(r.displayLabel, 'January 2027');
      r = ReportRange.of(r.type, r.previousAnchor);
      r = ReportRange.of(r.type, r.previousAnchor);
      r = ReportRange.of(r.type, r.previousAnchor);
      expect(r.displayLabel, 'October 2026');
    });

    test('isLatest is true only for the period containing now', () {
      final now = DateTime.utc(2026, 12, 8, 9);
      for (final type in ReportPeriodType.values) {
        final current = ReportRange.of(type, now);
        expect(current.isLatest(now), isTrue, reason: '$type current');
        expect(ReportRange.of(type, current.previousAnchor).isLatest(now), isFalse, reason: '$type previous');
      }
      // The last instant of the day is still the current day.
      expect(ReportRange.of(ReportPeriodType.day, now).isLatest(DateTime.utc(2026, 12, 8, 20, 59, 59, 999)), isTrue);
    });
  });
}
