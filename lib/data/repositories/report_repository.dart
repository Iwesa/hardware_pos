import 'package:flutter/foundation.dart';

import '../../core/utils/eat_clock.dart';
import '../database/app_database.dart';
import '../database/daos/dashboard_dao.dart';

enum ReportPeriod { day, month }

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
  });

  /// `YYYY-MM-DD` (EAT).
  final String day;
  final int salesCount;
  final int revenue;
  final int cogs;

  /// Net of refunds; can be negative on a day with more refunds than takings.
  final int cashIn;
  final int mpesaIn;

  int get margin => revenue - cogs;
  int get netIn => cashIn + mpesaIn;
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
  });

  final ReportPeriod period;

  /// `[from, to)` as UTC instants of EAT midnights.
  final DateTime from;
  final DateTime to;

  /// Days with any sales or money movement, oldest first.
  final List<ReportDay> days;

  /// Still unpaid, now, on sales made in this period (credit and partial).
  final int unpaidCredit;

  /// Every sale dated in the period, cancelled ones included for the list.
  final List<Sale> sales;

  int get salesCount => days.fold(0, (s, d) => s + d.salesCount);
  int get revenue => days.fold(0, (s, d) => s + d.revenue);
  int get cogs => days.fold(0, (s, d) => s + d.cogs);
  int get margin => revenue - cogs;
  int get cashIn => days.fold(0, (s, d) => s + d.cashIn);
  int get mpesaIn => days.fold(0, (s, d) => s + d.mpesaIn);
  int get netIn => cashIn + mpesaIn;
  bool get isEmpty => days.isEmpty && sales.isEmpty;

  /// `2026-11-28` or `2026-11`.
  String get label {
    final key = EatTime.dateKey(from);
    final iso = '${key.substring(0, 4)}-${key.substring(4, 6)}';
    return period == ReportPeriod.month ? iso : '$iso-${key.substring(6)}';
  }
}

/// Read-only reporting (R17) and live dashboard streams (R16).
class ReportRepository {
  ReportRepository(this._db);

  final AppDatabase _db;

  /// The EAT day containing [instant].
  Future<PeriodReport> dailyReport(DateTime instant) =>
      _build(ReportPeriod.day, EatTime.startOfDay(instant), EatTime.endOfDayExclusive(instant));

  /// The EAT month containing [instant], with a per-day breakdown.
  Future<PeriodReport> monthlyReport(DateTime instant) =>
      _build(ReportPeriod.month, EatTime.startOfMonth(instant), EatTime.startOfNextMonth(instant));

  Future<PeriodReport> _build(ReportPeriod period, DateTime from, DateTime to) async {
    final dao = _db.reportDao;
    final salesRows = await dao.salesByDay(from, to);
    final cashRows = await dao.cashByDay(from, to);
    final byDay = <String, ReportDay>{};
    ReportDay get(String day) => byDay[day] ?? ReportDay(day: day);
    for (final r in salesRows) {
      byDay[r.day] = ReportDay(day: r.day, salesCount: r.salesCount, revenue: r.revenue, cogs: r.cogs);
    }
    for (final r in cashRows) {
      final d = get(r.day);
      byDay[r.day] = ReportDay(
        day: d.day,
        salesCount: d.salesCount,
        revenue: d.revenue,
        cogs: d.cogs,
        cashIn: d.cashIn + (r.method == 'cash' ? r.net : 0),
        mpesaIn: d.mpesaIn + (r.method == 'mpesa' ? r.net : 0),
      );
    }
    final days = byDay.values.toList()..sort((a, b) => a.day.compareTo(b.day));
    return PeriodReport(
      period: period,
      from: from,
      to: to,
      days: days,
      unpaidCredit: await dao.unpaidCreditFromPeriodSales(from, to),
      sales: await dao.salesInPeriod(from, to),
    );
  }

  // --- Dashboard streams ------------------------------------------------------

  Stream<Takings> watchTakings(DateTime from, DateTime to) => _db.dashboardDao.watchTakings(from, to);
  Stream<int> watchSalesValue(DateTime from, DateTime to) => _db.dashboardDao.watchSalesValue(from, to);
  Stream<int> watchMargin(DateTime from, DateTime to) => _db.dashboardDao.watchMargin(from, to);
  Stream<int> watchOutstandingCredit() => _db.dashboardDao.watchOutstandingCredit();
  Stream<int> watchLowStockCount() => _db.dashboardDao.watchLowStockCount();
  Stream<int> watchActiveReservationCount() => _db.dashboardDao.watchActiveReservationCount();
}
