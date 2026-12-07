import 'package:drift/drift.dart';

import '../../../core/utils/eat_clock.dart';
import '../app_database.dart';
import '../tables/payments.dart';
import '../tables/sales.dart';

part 'report_dao.g.dart';

/// Sales figures for one EAT day (`YYYY-MM-DD`).
final class SalesDayRow {
  const SalesDayRow({required this.day, required this.salesCount, required this.revenue, required this.cogs});

  final String day;
  final int salesCount;
  final int revenue;
  final int cogs;
}

/// Net money in for one EAT day and method.
final class CashDayRow {
  const CashDayRow({required this.day, required this.method, required this.net});

  final String day;
  final String method;
  final int net;
}

/// Report aggregates (R17). Days are EAT calendar days: unix seconds are
/// shifted by +3 h before `date(..., 'unixepoch')`.
@DriftAccessor(tables: [Sales, SaleItems, Payments])
class ReportDao extends DatabaseAccessor<AppDatabase> with _$ReportDaoMixin {
  ReportDao(super.attachedDatabase);

  static const int _offset = EatTime.offsetSeconds;

  /// Active expenses per EAT day (21:00 UTC boundary), using
  /// `idx_expenses_date_status`.
  static const String expensesByDaySql =
      "SELECT date(expense_date + $_offset, 'unixepoch') AS day, SUM(amount) AS total "
      "FROM expenses WHERE status = 'active' AND expense_date >= ?1 AND expense_date < ?2 "
      'GROUP BY day ORDER BY day';

  Future<List<({String day, int total})>> expensesByDay(DateTime from, DateTime to) async {
    final rows = await customSelect(
      expensesByDaySql,
      variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
      readsFrom: {attachedDatabase.expenses},
    ).get();
    return [for (final r in rows) (day: r.read<String>('day'), total: r.read<int>('total'))];
  }

  /// Range on `sale_date` uses `idx_sales_sale_date`; items join through
  /// `idx_sale_items_sale`.
  static const String salesByDaySql =
      "SELECT date(s.sale_date + $_offset, 'unixepoch') AS day, "
      'COUNT(DISTINCT s.id) AS sales_count, '
      'COALESCE(SUM(si.line_total), 0) AS revenue, '
      'COALESCE(SUM((si.quantity * si.unit_cost_price + 500) / 1000), 0) AS cogs '
      'FROM sales s JOIN sale_items si ON si.sale_id = s.id '
      "WHERE s.status <> 'cancelled' AND s.sale_date >= ?1 AND s.sale_date < ?2 "
      'GROUP BY day ORDER BY day';

  /// Range on `payment_date` uses `idx_payments_payment_date`.
  static const String cashByDaySql =
      "SELECT date(payment_date + $_offset, 'unixepoch') AS day, method, SUM(amount) AS net "
      'FROM payments WHERE payment_date >= ?1 AND payment_date < ?2 '
      'GROUP BY day, method ORDER BY day, method';

  /// Revenue from `line_total` and cost from the snapshotted
  /// `unit_cost_price`, per day, for non-cancelled sales dated in the period
  /// (R17.3).
  Future<List<SalesDayRow>> salesByDay(DateTime from, DateTime to) async {
    final rows = await customSelect(
      salesByDaySql,
      variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
      readsFrom: {sales, saleItems},
    ).get();
    return [
      for (final r in rows)
        SalesDayRow(
          day: r.read<String>('day'),
          salesCount: r.read<int>('sales_count'),
          revenue: r.read<int>('revenue'),
          cogs: r.read<int>('cogs'),
        ),
    ];
  }

  /// Money in by `payment_date`, so deposits, debt payments and refunds land
  /// on the day the money moved (R17.4).
  Future<List<CashDayRow>> cashByDay(DateTime from, DateTime to) async {
    final rows = await customSelect(
      cashByDaySql,
      variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
      readsFrom: {payments},
    ).get();
    return [
      for (final r in rows)
        CashDayRow(day: r.read<String>('day'), method: r.read<String>('method'), net: r.read<int>('net')),
    ];
  }

  /// What is still unpaid today on sales made in the period.
  Future<int> unpaidCreditFromPeriodSales(DateTime from, DateTime to) async {
    final row = await customSelect(
      'SELECT COALESCE(SUM(balance), 0) AS v FROM sales '
      "WHERE status IN ('credit','partial') AND sale_date >= ?1 AND sale_date < ?2",
      variables: [Variable<DateTime>(from), Variable<DateTime>(to)],
      readsFrom: {sales},
    ).getSingle();
    return row.read<int>('v');
  }

  /// All sales dated in the period, cancelled included, oldest first.
  Future<List<Sale>> salesInPeriod(DateTime from, DateTime to) =>
      (select(sales)
            ..where((s) => s.saleDate.isBiggerOrEqualValue(from) & s.saleDate.isSmallerThanValue(to))
            ..orderBy([(s) => OrderingTerm.asc(s.saleDate), (s) => OrderingTerm.asc(s.id)]))
          .get();
}
