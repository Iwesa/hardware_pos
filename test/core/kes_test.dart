import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/lock_timeouts.dart';
import 'package:hardware_pos/core/utils/kes.dart';

void main() {
  test('formatKes uses #,##0 with a KES prefix', () {
    expect(formatKes(0), 'KES 0');
    expect(formatKes(750), 'KES 750');
    expect(formatKes(1250), 'KES 1,250');
    expect(formatKes(1234567), 'KES 1,234,567');
  });

  test('parseKes accepts digits and commas only', () {
    expect(parseKes('1250'), 1250);
    expect(parseKes('1,250'), 1250);
    expect(parseKes(' 12 '), 12);
    for (final bad in ['', '-5', '1.5', '1,25', 'KES 5', '1,2345', '12345678901']) {
      expect(parseKes(bad), isNull, reason: 'input "$bad"');
    }
  });

  test('PIN lockout duration doubles from 30 s and caps at 15 min', () {
    expect(PinLockout.durationForLevel(0), Duration.zero);
    expect(PinLockout.durationForLevel(1), const Duration(seconds: 30));
    expect(PinLockout.durationForLevel(2), const Duration(seconds: 60));
    expect(PinLockout.durationForLevel(3), const Duration(seconds: 120));
    expect(PinLockout.durationForLevel(6), const Duration(minutes: 15));
    expect(PinLockout.durationForLevel(100), const Duration(minutes: 15));
  });

  test('LockTimeout.fromSeconds falls back to the default', () {
    expect(LockTimeout.fromSeconds(300), LockTimeout.minutes5);
    expect(LockTimeout.fromSeconds(7), LockTimeout.defaultValue);
  });
}
