import 'package:flutter/foundation.dart';

import '../../core/utils/report_period.dart';
import '../database/app_database.dart';
import '../database/daos/dashboard_dao.dart';
import '../database/daos/expense_dao.dart';
import '../database/daos/report_dao.dart';
import 'sales_models.dart';

export '../../core/utils/report_period.dart' show ReportPeriodType, ReportRange;
export '../database/daos/report_dao.dart' show ExpenseCategoryTotal;

/// One EAT calendar day of a report.
@immutable
final class ReportDay {
  const ReportDay({
    required this.day,
    this.salesCount = 0,
    this.revenue = 0,
    this.cogs = 0,
    this.cashIn = 0,
    this.mpesaIn = 0,
    this.expenses = 0,
  });

  /// `YYYY-MM-DD` (EAT).
  final String day;
  final int salesCount;
  final int revenue;
  final int cogs;

  /// Net of refunds; can be negative on a day with more refunds than takings.
  final int cashIn;
  final int mpesaIn;

  /// Active expenses dated this day.
  final int expenses;

  int get margin => revenue - cogs;
  int get netIn => cashIn + mpesaIn;

  /// Gross margin minus expenses.
  int get netProfit => margin - expenses;

  /// Money in minus expenses.
  int get netCash => netIn - expenses;

  ReportDay copyWith({int? salesCount, int? revenue, int? cogs, int? cashIn, int? mpesaIn, int? expenses}) =>
      ReportDay(
        day: day,
        salesCount: salesCount ?? this.salesCount,
        revenue: revenue ?? this.revenue,
        cogs: cogs ?? this.cogs,
        cashIn: cashIn ?? this.cashIn,
        mpesaIn: mpesaIn ?? this.mpesaIn,
        expenses: expenses ?? this.expenses,
      );
}

@immutable
final class PeriodReport {
  const PeriodReport({
    required this.period,
    required this.from,
    required this.to,
    required this.days,
    required this.unpaidCredit,
    required this.sales,
    this.expenses = const [],
    this.expensesByCategory = const [],
    this.priceAdjustments = const [],
  });

  final ReportPeriodType period;

  /// `[from, to)` as UTC instants of EAT midnights.
  final DateTime from;
  final DateTime to;

  /// Days with any sales or money movement, oldest first.
  final List<ReportDay> days;

  /// Still unpaid, now, on sales made in this period (credit and partial).
  final int unpaidCredit;

  /// Every sale dated in the period, cancelled ones included for the list.
  final List<Sale> sales;

  /// Active expenses dated in the period, newest first.
  final List<ExpenseRow> expenses;

  /// Active expenses grouped by category, biggest total first.
  final List<ExpenseCategoryTotal> expensesByCategory;

  /// Sale lines of non-cancelled sales in the period that were sold at a
  /// price other than the catalog price, newest first.
  final List<SoldItem> priceAdjustments;

  /// Ids of the sales that have at least one adjusted line.
  Set<int> get adjustedSaleIds => {for (final i in priceAdjustments) i.saleId};

  int get salesCount => days.fold(0, (s, d) => s + d.salesCount);
  int get revenue => days.fold(0, (s, d) => s + d.revenue);
  int get cogs => days.fold(0, (s, d) => s + d.cogs);
  int get margin => revenue - cogs;

  /// Revenue minus cost of goods (same as [margin]).
  int get grossMargin => margin;
  int get cashIn => days.fold(0, (s, d) => s + d.cashIn);
  int get mpesaIn => days.fold(0, (s, d) => s + d.mpesaIn);
  int get netIn => cashIn + mpesaIn;
  int get totalExpenses => days.fold(0, (s, d) => s + d.expenses);

  /// Gross margin minus expenses.
  int get netProfit => margin - totalExpenses;

  /// Money in minus expenses.
  int get netCash => netIn - totalExpenses;
  bool get isEmpty => days.isEmpty && sales.isEmpty && expenses.isEmpty;

  ReportRange get range => ReportRange.of(period, from);

  /// `2026-11-28`, `2026-11-23` (the Monday of a week) or `2026-11`.
  String get label => range.fileLabel;

  /// `Sat, 28 Nov 2026`, `23 Nov – 29 Nov 2026` or `November 2026`.
  String get displayLabel => range.displayLabel;

  /// One row for every EAT day in the period, oldest first, so the rows add
  /// up exactly to the period totals.
  List<DaySummary> get dayRows {
    final byDay = {for (final d in days) d.day: d};
    return [
      for (final key in range.dayKeys)
        DaySummary(
          date: key,
          netSales: byDay[key]?.revenue ?? 0,
          grossMargin: byDay[key]?.margin ?? 0,
          expenses: byDay[key]?.expenses ?? 0,
        ),
    ];
  }
}

/// One EAT calendar day of the day-by-day table.
@immutable
final class DaySummary {
  const DaySummary({
    required this.date,
    required this.netSales,
    required this.grossMargin,
    required this.expenses,
  });

  /// `YYYY-MM-DD` (EAT).
  final String date;

  /// Sales value of non-cancelled sales dated this day.
  final int netSales;
  final int grossMargin;

  /// Active expenses dated this day.
  final int expenses;

  int get netProfit => grossMargin - expenses;
}

/// Read-only reporting (R17) and live dashboard streams (R16).
class ReportRepository {
  ReportRepository(this._db);

  final AppDatabase _db;

  /// The report of [type] for the EAT day, week (Monday to Sunday) or month
  /// containing [anchor].
  Future<PeriodReport> report(ReportPeriodType type, DateTime anchor) {
    final range = ReportRange.of(type, anchor);
    return _build(type, range.from, range.to);
  }

  Future<PeriodReport> dailyReport(DateTime instant) => report(ReportPeriodType.day, instant);

  Future<PeriodReport> weeklyReport(DateTime instant) => report(ReportPeriodType.week, instant);

  Future<PeriodReport> monthlyReport(DateTime instant) => report(ReportPeriodType.month, instant);

  Future<PeriodReport> _build(ReportPeriodType period, DateTime from, DateTime to) async {
    final dao = _db.reportDao;
    final salesRows = await dao.salesByDay(from, to);
    final cashRows = await dao.cashByDay(from, to);
    final expenseRows = await dao.expensesByDay(from, to);
    final byDay = <String, ReportDay>{};
    ReportDay get(String day) => byDay[day] ?? ReportDay(day: day);
    for (final r in salesRows) {
      byDay[r.day] = ReportDay(day: r.day, salesCount: r.salesCount, revenue: r.revenue, cogs: r.cogs);
    }
    for (final r in cashRows) {
      final d = get(r.day);
      byDay[r.day] = d.copyWith(
        cashIn: d.cashIn + (r.method == 'cash' ? r.net : 0),
        mpesaIn: d.mpesaIn + (r.method == 'mpesa' ? r.net : 0),
      );
    }
    for (final r in expenseRows) {
      byDay[r.day] = get(r.day).copyWith(expenses: r.total);
    }
    final days = byDay.values.toList()..sort((a, b) => a.day.compareTo(b.day));
    return PeriodReport(
      period: period,
      from: from,
      to: to,
      days: days,
      unpaidCredit: await dao.unpaidCreditFromPeriodSales(from, to),
      sales: await dao.salesInPeriod(from, to),
      expenses: await _db.expenseDao.watchExpenses(from: from, to: to).first,
      expensesByCategory: await dao.expensesByCategory(from, to),
      priceAdjustments: await _db.saleDao.soldItems(from: from, to: to, adjustedOnly: true),
    );
  }

  // --- Dashboard streams ------------------------------------------------------

  Stream<Takings> watchTakings(DateTime from, DateTime to) => _db.dashboardDao.watchTakings(from, to);
  Stream<int> watchSalesValue(DateTime from, DateTime to) => _db.dashboardDao.watchSalesValue(from, to);
  Stream<int> watchMargin(DateTime from, DateTime to) => _db.dashboardDao.watchMargin(from, to);
  Stream<int> watchExpensesTotal(DateTime from, DateTime to) =>
      _db.dashboardDao.watchExpensesTotal(from, to);
  Stream<int> watchNetProfit(DateTime from, DateTime to) => _db.dashboardDao.watchNetProfit(from, to);
  Stream<int> watchOutstandingCredit() => _db.dashboardDao.watchOutstandingCredit();
  Stream<int> watchLowStockCount() => _db.dashboardDao.watchLowStockCount();
  Stream<int> watchActiveReservationCount() => _db.dashboardDao.watchActiveReservationCount();
}
