import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/utils/csv_writer.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../repositories/report_repository.dart';

/// CSV and PDF exports of a [PeriodReport] (R17.5, R17.6). CSV money is plain
/// integer KES; the PDF uses `KES #,##0`.
abstract final class ReportExporter {
  static List<String> get dayHeader => const [
    AppStrings.colDate,
    AppStrings.colSales,
    AppStrings.colRevenue,
    AppStrings.colCogs,
    AppStrings.colMargin,
    AppStrings.colCashIn,
    AppStrings.colMpesaIn,
    AppStrings.colNetIn,
    AppStrings.colExpenses,
    AppStrings.colNetProfit,
  ];

  static List<Object?> _dayCells(ReportDay d) =>
      [d.day, d.salesCount, d.revenue, d.cogs, d.margin, d.cashIn, d.mpesaIn, d.netIn, d.expenses, d.netProfit];

  static const List<String> expenseHeader = [
    AppStrings.colDate,
    AppStrings.colCategory,
    AppStrings.colMethod,
    AppStrings.colAmount,
    AppStrings.colNote,
    AppStrings.colRecordedBy,
  ];

  static String _method(PaymentMethod m) =>
      m == PaymentMethod.cash ? AppStrings.methodCash : AppStrings.methodMpesa;

  static String toCsv(PeriodReport r) {
    final rows = <List<Object?>>[
      [AppStrings.reportTitle(r.period == ReportPeriod.day ? AppStrings.reportDaily : AppStrings.reportMonthly, r.label)],
      [],
      [AppStrings.colSales, r.salesCount],
      [AppStrings.colRevenue, r.revenue],
      [AppStrings.colCogs, r.cogs],
      [AppStrings.colMargin, r.margin],
      [AppStrings.colCashIn, r.cashIn],
      [AppStrings.colMpesaIn, r.mpesaIn],
      [AppStrings.colNetIn, r.netIn],
      [AppStrings.colTotalExpenses, r.totalExpenses],
      [AppStrings.colNetCash, r.netCash],
      [AppStrings.colNetProfit, r.netProfit],
      [AppStrings.unpaidCreditLabel, r.unpaidCredit],
      [],
      dayHeader,
      for (final d in r.days) _dayCells(d),
      [],
      const [
        AppStrings.colSaleNumber,
        AppStrings.colDateTime,
        AppStrings.colStatus,
        AppStrings.colTotal,
        AppStrings.colPaid,
        AppStrings.colBalance,
      ],
      for (final s in r.sales)
        [
          s.saleNumber,
          EatTime.formatDateTime(s.saleDate),
          AppStrings.saleStatusLabel(s.status),
          s.totalAmount,
          s.amountPaid,
          s.balance,
        ],
      [],
      [AppStrings.expensesSection],
      expenseHeader,
      for (final e in r.expenses)
        [
          EatTime.formatDateTime(e.expense.expenseDate),
          e.categoryName,
          _method(e.expense.paymentMethod),
          e.expense.amount,
          e.expense.note,
          e.recordedByName,
        ],
    ];
    return CsvWriter.table(rows);
  }

  /// UTF-8 bytes of [toCsv] (R17.6).
  static Uint8List toCsvBytes(PeriodReport r) => Uint8List.fromList(utf8.encode(toCsv(r)));

  static Future<Uint8List> toPdf(PeriodReport r, {bool compress = true}) {
    final title = AppStrings.reportTitle(
      r.period == ReportPeriod.day ? AppStrings.reportDaily : AppStrings.reportMonthly,
      r.label,
    );
    final doc = pw.Document(compress: compress, title: title, creator: AppStrings.appName);
    pw.Widget summaryRow(String label, int value) => pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [pw.Text(label), pw.Text(formatKes(value))],
    );
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (context) => [
          pw.Text(title, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 12),
          if (r.isEmpty) pw.Text(AppStrings.reportEmpty),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [pw.Text(AppStrings.colSales), pw.Text('${r.salesCount}')],
          ),
          summaryRow(AppStrings.colRevenue, r.revenue),
          summaryRow(AppStrings.colCogs, r.cogs),
          summaryRow(AppStrings.colMargin, r.margin),
          summaryRow(AppStrings.colCashIn, r.cashIn),
          summaryRow(AppStrings.colMpesaIn, r.mpesaIn),
          summaryRow(AppStrings.colNetIn, r.netIn),
          summaryRow(AppStrings.colTotalExpenses, r.totalExpenses),
          summaryRow(AppStrings.colNetCash, r.netCash),
          summaryRow(AppStrings.colNetProfit, r.netProfit),
          summaryRow(AppStrings.unpaidCreditLabel, r.unpaidCredit),
          if (r.days.isNotEmpty) ...[
            pw.SizedBox(height: 16),
            pw.TableHelper.fromTextArray(
              headers: dayHeader,
              data: [
                for (final d in r.days)
                  [
                    d.day,
                    '${d.salesCount}',
                    for (final v in [d.revenue, d.cogs, d.margin, d.cashIn, d.mpesaIn, d.netIn, d.expenses, d.netProfit])
                      formatKes(v),
                  ],
              ],
              cellStyle: const pw.TextStyle(fontSize: 8),
              headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
            ),
          ],
          if (r.sales.isNotEmpty) ...[
            pw.SizedBox(height: 16),
            pw.TableHelper.fromTextArray(
              headers: const [
                AppStrings.colSaleNumber,
                AppStrings.colDateTime,
                AppStrings.colStatus,
                AppStrings.colTotal,
                AppStrings.colBalance,
              ],
              data: [
                for (final s in r.sales)
                  [
                    s.saleNumber,
                    EatTime.formatDateTime(s.saleDate),
                    AppStrings.saleStatusLabel(s.status),
                    formatKes(s.totalAmount),
                    formatKes(s.balance),
                  ],
              ],
              cellStyle: const pw.TextStyle(fontSize: 8),
              headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
            ),
          ],
          if (r.expenses.isNotEmpty) ...[
            pw.SizedBox(height: 16),
            pw.Text(AppStrings.expensesSection, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              headers: expenseHeader,
              data: [
                for (final e in r.expenses)
                  [
                    EatTime.formatDateTime(e.expense.expenseDate),
                    e.categoryName,
                    _method(e.expense.paymentMethod),
                    formatKes(e.expense.amount),
                    e.expense.note,
                    e.recordedByName,
                  ],
              ],
              cellStyle: const pw.TextStyle(fontSize: 8),
              headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
            ),
          ],
        ],
      ),
    );
    return doc.save();
  }

  /// `report_day_2026-11-28.csv`, `report_month_2026-11.pdf`
  static String fileName(PeriodReport r, String extension) =>
      'report_${r.period.name}_${r.label}.$extension';
}
