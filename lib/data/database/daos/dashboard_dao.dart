import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/expenses.dart';
import '../tables/payments.dart';
import '../tables/products.dart';
import '../tables/reservations.dart';
import '../tables/sales.dart';

part 'dashboard_dao.g.dart';

/// Money in and out in a period, split by method. Payments are net of
/// refunds; expenses are active ones only.
final class Takings {
  const Takings({
    required this.cashIn,
    required this.mpesaIn,
    this.cashExpenses = 0,
    this.mpesaExpenses = 0,
  });

  final int cashIn;
  final int mpesaIn;
  final int cashExpenses;
  final int mpesaExpenses;

  /// Net cash: cash received minus cash expenses.
  int get cash => cashIn - cashExpenses;

  /// Net M-Pesa: M-Pesa received minus M-Pesa expenses.
  int get mpesa => mpesaIn - mpesaExpenses;
  int get expenses => cashExpenses + mpesaExpenses;
  int get total => cash + mpesa;
}

/// Live dashboard figures (R16). Every stream lists, in `readsFrom`, each
/// table its SQL reads, so Drift re-runs it after any commit touching them.
@DriftAccessor(tables: [Sales, SaleItems, Payments, Products, Reservations, Expenses])
class DashboardDao extends DatabaseAccessor<AppDatabase> with _$DashboardDaoMixin {
  DashboardDao(super.attachedDatabase);

  static const String _activeExpensesIn =
      "FROM expenses WHERE status = 'active' AND expense_date >= ?1 AND expense_date < ?2";

  static const String _marginSql =
      'SELECT COALESCE(SUM(si.line_total - (si.quantity * si.unit_cost_price + 500) / 1000), 0) '
      'FROM sales s JOIN sale_items si ON si.sale_id = s.id '
      "WHERE s.status <> 'cancelled' AND s.sale_date >= ?1 AND s.sale_date < ?2";

  /// Net cash flow by method dated in `[from, to)` (R16.1, R16.4), minus
  /// active expenses paid by the same method.
  Stream<Takings> watchTakings(DateTime from, DateTime to) => customSelect(
    'SELECT '
    "(SELECT COALESCE(SUM(amount), 0) FROM payments WHERE method = 'cash' "
    'AND payment_date >= ?1 AND payment_date < ?2) AS cash_in, '
    "(SELECT COALESCE(SUM(amount), 0) FROM payments WHERE method = 'mpesa' "
    'AND payment_date >= ?1 AND payment_date < ?2) AS mpesa_in, '
    "(SELECT COALESCE(SUM(amount), 0) $_activeExpensesIn AND payment_method = 'cash') AS cash_out, "
    "(SELECT COALESCE(SUM(amount), 0) $_activeExpensesIn AND payment_method = 'mpesa') AS mpesa_out",
    variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
    readsFrom: {payments, expenses},
  ).watchSingle().map(
    (r) => Takings(
      cashIn: r.read<int>('cash_in'),
      mpesaIn: r.read<int>('mpesa_in'),
      cashExpenses: r.read<int>('cash_out'),
      mpesaExpenses: r.read<int>('mpesa_out'),
    ),
  );

  /// Active expenses dated in `[from, to)`.
  Stream<int> watchExpensesTotal(DateTime from, DateTime to) => customSelect(
    'SELECT COALESCE(SUM(amount), 0) AS v $_activeExpensesIn',
    variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
    readsFrom: {expenses},
  ).watchSingle().map((r) => r.read<int>('v'));

  /// Gross margin minus active expenses, both dated in `[from, to)`.
  Stream<int> watchNetProfit(DateTime from, DateTime to) => customSelect(
    'SELECT ($_marginSql) - (SELECT COALESCE(SUM(amount), 0) $_activeExpensesIn) AS v',
    variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
    readsFrom: {sales, saleItems, expenses},
  ).watchSingle().map((r) => r.read<int>('v'));

  /// Value of non-cancelled sales dated in `[from, to)`.
  Stream<int> watchSalesValue(DateTime from, DateTime to) => customSelect(
    'SELECT COALESCE(SUM(total_amount), 0) AS v FROM sales '
    "WHERE status <> 'cancelled' AND sale_date >= ?1 AND sale_date < ?2",
    variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
    readsFrom: {sales},
  ).watchSingle().map((r) => r.read<int>('v'));

  /// Gross margin (revenue minus snapshotted cost) of non-cancelled sales
  /// dated in `[from, to)`. Owner only in the UI.
  Stream<int> watchMargin(DateTime from, DateTime to) => customSelect(
    'SELECT COALESCE(SUM(si.line_total - (si.quantity * si.unit_cost_price + 500) / 1000), 0) AS m '
    'FROM sales s JOIN sale_items si ON si.sale_id = s.id '
    "WHERE s.status <> 'cancelled' AND s.sale_date >= ?1 AND s.sale_date < ?2",
    variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
    readsFrom: {sales, saleItems},
  ).watchSingle().map((r) => r.read<int>('m'));

  /// Total owed by customers across credit and partial sales.
  Stream<int> watchOutstandingCredit() => customSelect(
    "SELECT COALESCE(SUM(balance), 0) AS v FROM sales WHERE status IN ('credit','partial')",
    readsFrom: {sales},
  ).watchSingle().map((r) => r.read<int>('v'));

  /// Active products with `available_stock <= min_stock_level`.
  Stream<int> watchLowStockCount() => customSelect(
    'SELECT COUNT(*) AS c FROM products '
    'WHERE is_active = 1 AND current_stock - reserved_stock <= min_stock_level',
    readsFrom: {products},
  ).watchSingle().map((r) => r.read<int>('c'));

  Stream<int> watchActiveReservationCount() => customSelect(
    "SELECT COUNT(*) AS c FROM reservations WHERE status = 'active'",
    readsFrom: {reservations},
  ).watchSingle().map((r) => r.read<int>('c'));
}
