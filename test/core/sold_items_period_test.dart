import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/utils/sold_items_period.dart';

void main() {
  // Wednesday 2026-11-25 21:00 UTC is Thursday 2026-11-26 00:00 EAT.
  final thursdayMidnightEat = DateTime.utc(2026, 11, 25, 21);

  test('today starts at 21:00 UTC, the EAT midnight', () {
    final justBefore = thursdayMidnightEat.subtract(const Duration(seconds: 1));
    expect(SoldItemsPeriod.today.from(justBefore), DateTime.utc(2026, 11, 24, 21));
    expect(SoldItemsPeriod.today.to(justBefore), thursdayMidnightEat);

    expect(SoldItemsPeriod.today.from(thursdayMidnightEat), thursdayMidnightEat);
    expect(SoldItemsPeriod.today.to(thursdayMidnightEat), DateTime.utc(2026, 11, 26, 21));
  });

  test('this week runs Monday 00:00 EAT to the next Monday', () {
    final now = DateTime.utc(2026, 11, 26, 9); // Thursday noon EAT
    expect(SoldItemsPeriod.thisWeek.from(now), DateTime.utc(2026, 11, 22, 21)); // Mon 23 Nov 00:00 EAT
    expect(SoldItemsPeriod.thisWeek.to(now), DateTime.utc(2026, 11, 29, 21)); // Mon 30 Nov 00:00 EAT
  });

  test('Sunday 23:59 EAT is still in the week that began on Monday', () {
    final sunday = DateTime.utc(2026, 11, 29, 20, 59); // Sun 23:59 EAT
    expect(SoldItemsPeriod.thisWeek.from(sunday), DateTime.utc(2026, 11, 22, 21));
    final monday = DateTime.utc(2026, 11, 29, 21); // Mon 00:00 EAT
    expect(SoldItemsPeriod.thisWeek.from(monday), DateTime.utc(2026, 11, 29, 21));
  });

  test('this month runs from the 1st 00:00 EAT to the next 1st', () {
    final now = DateTime.utc(2026, 11, 26, 9);
    expect(SoldItemsPeriod.thisMonth.from(now), DateTime.utc(2026, 10, 31, 21));
    expect(SoldItemsPeriod.thisMonth.to(now), DateTime.utc(2026, 11, 30, 21));
    // 22:00 UTC on 30 Nov is already 1 Dec in Nairobi.
    final lateNovember = DateTime.utc(2026, 11, 30, 22);
    expect(SoldItemsPeriod.thisMonth.from(lateNovember), DateTime.utc(2026, 11, 30, 21));
  });

  test('all has no bounds', () {
    final now = DateTime.utc(2026, 11, 26, 9);
    expect(SoldItemsPeriod.all.from(now), isNull);
    expect(SoldItemsPeriod.all.to(now), isNull);
  });
}
