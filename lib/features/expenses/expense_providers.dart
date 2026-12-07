import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/eat_clock.dart';
import '../../data/database/app_database.dart';
import '../../data/database/daos/expense_dao.dart';
import '../../data/providers.dart';
import '../dashboard/dashboard_providers.dart';

enum ExpensePeriod { today, week, month }

@immutable
class ExpenseFilter {
  const ExpenseFilter({this.period = ExpensePeriod.today, this.categoryId, this.includeVoided = false});

  final ExpensePeriod period;

  /// Null means every category.
  final int? categoryId;
  final bool includeVoided;

  ExpenseFilter copyWith({ExpensePeriod? period, int? categoryId, bool clearCategory = false, bool? includeVoided}) =>
      ExpenseFilter(
        period: period ?? this.period,
        categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
        includeVoided: includeVoided ?? this.includeVoided,
      );

  /// `[from, to)` for [period], with "to" at the end of today (EAT).
  ({DateTime from, DateTime to}) range(DateTime now) {
    final to = EatTime.endOfDayExclusive(now);
    final from = switch (period) {
      ExpensePeriod.today => EatTime.startOfDay(now),
      ExpensePeriod.week => EatTime.startOfWeek(now),
      ExpensePeriod.month => EatTime.startOfMonth(now),
    };
    return (from: from, to: to);
  }

  @override
  bool operator ==(Object other) =>
      other is ExpenseFilter &&
      other.period == period &&
      other.categoryId == categoryId &&
      other.includeVoided == includeVoided;

  @override
  int get hashCode => Object.hash(period, categoryId, includeVoided);
}

class ExpenseFilterNotifier extends Notifier<ExpenseFilter> {
  @override
  ExpenseFilter build() => const ExpenseFilter();

  void setPeriod(ExpensePeriod period) => state = state.copyWith(period: period);

  void setCategory(int? categoryId) =>
      state = categoryId == null ? state.copyWith(clearCategory: true) : state.copyWith(categoryId: categoryId);

  void setIncludeVoided(bool value) => state = state.copyWith(includeVoided: value);
}

final expenseFilterProvider = NotifierProvider<ExpenseFilterNotifier, ExpenseFilter>(ExpenseFilterNotifier.new);

final expenseCategoriesProvider = StreamProvider<List<ExpenseCategory>>(
  (ref) => ref.watch(expenseRepositoryProvider).watchCategories(),
);

/// Expenses for the current filter. Rebuilds when the EAT day changes.
final expenseListProvider = StreamProvider<List<ExpenseRow>>((ref) {
  final filter = ref.watch(expenseFilterProvider);
  ref.watch(todayRangeProvider);
  final range = filter.range(ref.read(clockProvider).now());
  return ref.watch(expenseRepositoryProvider).watchExpenses(
    from: range.from,
    to: range.to,
    categoryId: filter.categoryId,
    includeVoided: filter.includeVoided,
  );
});
