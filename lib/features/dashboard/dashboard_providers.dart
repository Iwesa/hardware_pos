import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/eat_clock.dart';
import '../../data/database/daos/dashboard_dao.dart';
import '../../data/providers.dart';

/// `[from, to)` for the current EAT day.
@immutable
class DayRange {
  const DayRange(this.from, this.to);

  factory DayRange.containing(DateTime instant) =>
      DayRange(EatTime.startOfDay(instant), EatTime.endOfDayExclusive(instant));

  final DateTime from;
  final DateTime to;

  @override
  bool operator ==(Object other) => other is DayRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// "Today" in EAT. Moves to the next day at EAT midnight without a restart
/// (R16.3), and re-checks on app resume via [refresh].
class TodayRangeNotifier extends Notifier<DayRange> {
  Timer? _timer;

  @override
  DayRange build() {
    ref.onDispose(() => _timer?.cancel());
    final range = DayRange.containing(ref.watch(clockProvider).now());
    _schedule(range);
    return range;
  }

  void _schedule(DayRange range) {
    _timer?.cancel();
    final wait = range.to.difference(ref.read(clockProvider).now());
    _timer = Timer(wait.isNegative ? Duration.zero : wait + const Duration(seconds: 1), refresh);
  }

  /// Recomputes today; only notifies listeners when the day changed.
  void refresh() {
    final next = DayRange.containing(ref.read(clockProvider).now());
    if (next != state) state = next;
    _schedule(next);
  }
}

final todayRangeProvider = NotifierProvider<TodayRangeNotifier, DayRange>(TodayRangeNotifier.new);

final todayTakingsProvider = StreamProvider<Takings>((ref) {
  final today = ref.watch(todayRangeProvider);
  return ref.watch(reportRepositoryProvider).watchTakings(today.from, today.to);
});

final todaySalesValueProvider = StreamProvider<int>((ref) {
  final today = ref.watch(todayRangeProvider);
  return ref.watch(reportRepositoryProvider).watchSalesValue(today.from, today.to);
});

final todayMarginProvider = StreamProvider<int>((ref) {
  final today = ref.watch(todayRangeProvider);
  return ref.watch(reportRepositoryProvider).watchMargin(today.from, today.to);
});

final todayExpensesProvider = StreamProvider<int>((ref) {
  final today = ref.watch(todayRangeProvider);
  return ref.watch(reportRepositoryProvider).watchExpensesTotal(today.from, today.to);
});

final todayNetProfitProvider = StreamProvider<int>((ref) {
  final today = ref.watch(todayRangeProvider);
  return ref.watch(reportRepositoryProvider).watchNetProfit(today.from, today.to);
});

final outstandingCreditProvider = StreamProvider<int>(
  (ref) => ref.watch(reportRepositoryProvider).watchOutstandingCredit(),
);

final lowStockCountProvider = StreamProvider<int>(
  (ref) => ref.watch(reportRepositoryProvider).watchLowStockCount(),
);

final activeHoldCountProvider = StreamProvider<int>(
  (ref) => ref.watch(reportRepositoryProvider).watchActiveReservationCount(),
);
