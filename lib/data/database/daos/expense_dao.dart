import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/expenses.dart';
import '../tables/shop_users.dart';

part 'expense_dao.g.dart';

/// An expense with its category name and the names of who recorded and
/// (if voided) who voided it.
final class ExpenseRow {
  const ExpenseRow({
    required this.expense,
    required this.categoryName,
    required this.recordedByName,
    this.voidedByName,
  });

  final Expense expense;
  final String categoryName;
  final String recordedByName;
  final String? voidedByName;
}

/// Expense queries. Writes are called only by `ExpenseRepository`.
@DriftAccessor(tables: [ExpenseCategories, Expenses, ShopUsers])
class ExpenseDao extends DatabaseAccessor<AppDatabase> with _$ExpenseDaoMixin {
  ExpenseDao(super.attachedDatabase);

  /// Defaults first in seeding order, then custom categories by name.
  Stream<List<ExpenseCategory>> watchCategories() =>
      (select(expenseCategories)
            ..orderBy([
              (c) => OrderingTerm.desc(c.isDefault),
              (c) => OrderingTerm.asc(c.id),
            ]))
          .watch();

  Future<ExpenseCategory?> categoryById(int id) =>
      (select(expenseCategories)..where((c) => c.id.equals(id))).getSingleOrNull();

  Future<ExpenseCategory?> categoryByName(String name) => customSelect(
    'SELECT * FROM expense_categories WHERE name = ?1 COLLATE NOCASE LIMIT 1',
    variables: [Variable<String>(name)],
    readsFrom: {expenseCategories},
  ).getSingleOrNull().then((r) => r == null ? null : expenseCategories.map(r.data));

  Future<int> insertCategory(ExpenseCategoriesCompanion row) => into(expenseCategories).insert(row);

  Future<Expense?> byId(int id) =>
      (select(expenses)..where((e) => e.id.equals(id))).getSingleOrNull();

  Future<int> insertExpense(ExpensesCompanion row) => into(expenses).insert(row);

  Future<void> updateExpense(int id, ExpensesCompanion changes) =>
      (update(expenses)..where((e) => e.id.equals(id))).write(changes);

  /// Expenses dated in `[from, to)`, newest first (`expense_date DESC, id DESC`),
  /// served by `idx_expenses_date_status`.
  Stream<List<ExpenseRow>> watchExpenses({
    required DateTime from,
    required DateTime to,
    int? categoryId,
    bool includeVoided = false,
  }) {
    final where = <String>['e.expense_date >= ?1', 'e.expense_date < ?2'];
    final variables = <Variable<Object>>[Variable<DateTime>(from), Variable<DateTime>(to)];
    if (!includeVoided) where.add("e.status = 'active'");
    if (categoryId != null) {
      variables.add(Variable<int>(categoryId));
      where.add('e.category_id = ?${variables.length}');
    }
    return customSelect(
      'SELECT e.*, c.name AS category_name, r.display_name AS recorded_by_name, '
      'v.display_name AS voided_by_name '
      'FROM expenses e '
      'JOIN expense_categories c ON c.id = e.category_id '
      'JOIN shop_users r ON r.id = e.recorded_by '
      'LEFT JOIN shop_users v ON v.id = e.voided_by '
      'WHERE ${where.join(' AND ')} '
      'ORDER BY e.expense_date DESC, e.id DESC',
      variables: variables,
      readsFrom: {expenses, expenseCategories, shopUsers},
    ).watch().map(
      (rows) => [
        for (final r in rows)
          ExpenseRow(
            expense: expenses.map(r.data),
            categoryName: r.read<String>('category_name'),
            recordedByName: r.read<String>('recorded_by_name'),
            voidedByName: r.readNullable<String>('voided_by_name'),
          ),
      ],
    );
  }
}
