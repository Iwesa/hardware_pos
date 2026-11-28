import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/payments.dart';
import '../tables/products.dart';
import '../tables/reservations.dart';
import '../tables/sales.dart';

part 'dashboard_dao.g.dart';

/// Net money received in a period, split by method. Refunds are negative.
final class Takings {
  const Takings({required this.cash, required this.mpesa});

  final int cash;
  final int mpesa;

  int get total => cash + mpesa;
}

/// Live dashboard figures (R16). Every stream lists, in `readsFrom`, each
/// table its SQL reads, so Drift re-runs it after any commit touching them.
@DriftAccessor(tables: [Sales, SaleItems, Payments, Products, Reservations])
class DashboardDao extends DatabaseAccessor<AppDatabase> with _$DashboardDaoMixin {
  DashboardDao(super.attachedDatabase);

  /// Net cash flow by method dated in `[from, to)` (R16.1, R16.4).
  Stream<Takings> watchTakings(DateTime from, DateTime to) => customSelect(
    'SELECT '
    "COALESCE(SUM(CASE WHEN method = 'cash' THEN amount END), 0) AS cash, "
    "COALESCE(SUM(CASE WHEN method = 'mpesa' THEN amount END), 0) AS mpesa "
    'FROM payments WHERE payment_date >= ?1 AND payment_date < ?2',
    variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
    readsFrom: {payments},
  ).watchSingle().map((r) => Takings(cash: r.read<int>('cash'), mpesa: r.read<int>('mpesa')));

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
