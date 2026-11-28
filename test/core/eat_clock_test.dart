import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';

void main() {
  group('EatTime day boundaries', () {
    test('23:59 EAT belongs to the same EAT day', () {
      // 2026-11-28 23:59 EAT = 20:59 UTC
      final t = DateTime.utc(2026, 11, 28, 20, 59);
      expect(EatTime.startOfDay(t), DateTime.utc(2026, 11, 27, 21));
      expect(EatTime.dateKey(t), '20261128');
    });

    test('00:00 EAT starts a new day', () {
      // 2026-11-29 00:00 EAT = 2026-11-28 21:00 UTC
      final t = DateTime.utc(2026, 11, 28, 21);
      expect(EatTime.startOfDay(t), t);
      expect(EatTime.dateKey(t), '20261129');
    });

    test('one second before midnight EAT is still the previous day', () {
      final t = DateTime.utc(2026, 11, 28, 20, 59, 59);
      expect(EatTime.dateKey(t), '20261128');
      expect(EatTime.endOfDayExclusive(t), DateTime.utc(2026, 11, 28, 21));
    });

    test('a payment at 21:00 UTC falls on the next EAT day', () {
      expect(EatTime.dateKey(DateTime.utc(2026, 11, 28, 21)), '20261129');
    });

    test('day range is exactly 24 hours', () {
      final t = DateTime.utc(2026, 5, 10, 8);
      final start = EatTime.startOfDay(t);
      expect(EatTime.endOfDayExclusive(t).difference(start).inHours, 24);
      expect(start.isUtc, isTrue);
    });

    test('is independent of the instant being local or UTC', () {
      final utc = DateTime.utc(2026, 11, 28, 9);
      final local = utc.toLocal();
      expect(EatTime.startOfDay(local), EatTime.startOfDay(utc));
    });
  });

  group('EatTime month boundaries', () {
    test('month starts at 00:00 EAT on the 1st', () {
      final t = DateTime.utc(2026, 11, 15, 12);
      expect(EatTime.startOfMonth(t), DateTime.utc(2026, 10, 31, 21));
      expect(EatTime.startOfNextMonth(t), DateTime.utc(2026, 11, 30, 21));
    });

    test('December rolls into January of the next year', () {
      final t = DateTime.utc(2026, 12, 20, 12);
      expect(EatTime.startOfNextMonth(t), DateTime.utc(2026, 12, 31, 21));
    });

    test('last evening of a month (EAT) is still that month', () {
      // 2026-11-30 22:00 UTC = 2026-12-01 01:00 EAT -> December
      final t = DateTime.utc(2026, 11, 30, 22);
      expect(EatTime.startOfMonth(t), DateTime.utc(2026, 11, 30, 21));
    });
  });

  group('formatting', () {
    test('formats in EAT regardless of device time zone', () {
      final t = DateTime.utc(2026, 11, 28, 9, 5);
      expect(EatTime.formatDateTime(t), '28 Nov 2026, 12:05');
      expect(EatTime.formatDate(t), '28 Nov 2026');
      expect(EatTime.fileStamp(t), '20261128_120500');
    });
  });

  group('clocks', () {
    test('FixedClock returns and advances a fixed time', () {
      final clock = FixedClock(DateTime.utc(2026, 1, 1));
      expect(clock.now(), DateTime.utc(2026, 1, 1));
      clock.advance(const Duration(hours: 5));
      expect(clock.now(), DateTime.utc(2026, 1, 1, 5));
      clock.current = DateTime.utc(2027);
      expect(clock.now(), DateTime.utc(2027));
    });

    test('SystemClock returns UTC', () {
      expect(const SystemClock().now().isUtc, isTrue);
    });
  });
}
