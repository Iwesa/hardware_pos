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
      [AppStrings.reportTitle(kind(r.period), r.label)],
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
      [AppStrings.priceAdjustmentsSection],
      _adjustmentHeader,
      for (final i in r.priceAdjustments)
        [
          i.saleNumber,
          EatTime.formatDateTime(i.saleDate),
          i.productName,
          i.quantity.format(),
          i.unit.label,
          i.unitPrice,
          i.originalUnitPrice,
          i.lineTotal,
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

  /// "Daily report", "Weekly report" or "Monthly report".
  static String kind(ReportPeriodType type) => switch (type) {
    ReportPeriodType.day => AppStrings.reportDaily,
    ReportPeriodType.week => AppStrings.reportWeekly,
    ReportPeriodType.month => AppStrings.reportMonthly,
  };

  /// The exact EAT span, e.g. `23 Nov 2026, 00:00 to 29 Nov 2026, 23:59 EAT`.
  static String spanText(PeriodReport r) {
    final last = r.to.subtract(const Duration(minutes: 1));
    return '${EatTime.formatDateTime(r.from)} to ${EatTime.formatDateTime(last)} EAT';
  }

  static const PdfColor _loss = PdfColor.fromInt(0xFFB00020);
  static const PdfColor _boxFill = PdfColor.fromInt(0xFFEFF3F8);

  static pw.TextStyle _cell(double size) => pw.TextStyle(fontSize: size);
  static pw.TextStyle _head(double size) => pw.TextStyle(fontSize: size, fontWeight: pw.FontWeight.bold);

  static pw.Widget _heading(String text) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 16, bottom: 4),
    child: pw.Text(text, style: _head(12)),
  );

  static pw.Widget _table({
    required List<String> headers,
    required List<List<String>> data,
    List<int> rightAligned = const [],
  }) => pw.TableHelper.fromTextArray(
    headers: headers,
    data: data,
    cellStyle: _cell(8),
    headerStyle: _head(8),
    headerDecoration: const pw.BoxDecoration(color: _boxFill),
    cellAlignments: {for (final i in rightAligned) i: pw.Alignment.centerRight},
    headerAlignments: {for (final i in rightAligned) i: pw.Alignment.centerRight},
    cellPadding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2),
  );

  static pw.Widget _headlineBox(String label, int value, {bool loss = false}) => pw.Expanded(
    child: pw.Container(
      margin: const pw.EdgeInsets.symmetric(horizontal: 3),
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        color: _boxFill,
        border: pw.Border.all(color: loss ? _loss : PdfColors.grey600, width: loss ? 1.5 : 0.5),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(label, style: _cell(9)),
          pw.SizedBox(height: 4),
          pw.Text(
            formatKes(value),
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: loss ? _loss : null),
          ),
          if (loss) pw.Text(AppStrings.netLossTag, style: pw.TextStyle(fontSize: 8, color: _loss)),
        ],
      ),
    ),
  );

  static pw.Widget _summaryRow(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [pw.Text(label, style: _cell(10)), pw.Text(value, style: _cell(10))],
    ),
  );

  /// A4 report: shop header and EAT span, headline block, expenses by
  /// category, day-by-day table (weekly and monthly only), then itemised
  /// sales and active expenses. Long tables continue on further pages.
  static Future<Uint8List> toPdf(PeriodReport r, {bool compress = true, String shopName = ''}) {
    final title = AppStrings.reportTitle(kind(r.period), r.label);
    final doc = pw.Document(compress: compress, title: title, creator: AppStrings.appName);
    final dayTable = r.period != ReportPeriodType.day;
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(AppStrings.reportPageOf(context.pageNumber, context.pagesCount), style: _cell(8)),
        ),
        build: (context) => [
          if (shopName.trim().isNotEmpty) pw.Text(shopName.trim(), style: _head(18)),
          pw.Text(title, style: _head(shopName.trim().isEmpty ? 18 : 13)),
          pw.SizedBox(height: 2),
          pw.Text(r.displayLabel.replaceAll('\u2013', '-'), style: _cell(10)),
          pw.Text(AppStrings.reportPeriodLine(spanText(r)), style: _cell(9)),
          pw.SizedBox(height: 12),
          if (r.isEmpty) pw.Text(AppStrings.reportEmpty),
          pw.Row(
            children: [
              _headlineBox(AppStrings.colMargin, r.grossMargin),
              _headlineBox(AppStrings.headlineExpenses, r.totalExpenses),
              _headlineBox(AppStrings.colNetProfit, r.netProfit, loss: r.netProfit < 0),
            ],
          ),
          pw.SizedBox(height: 10),
          _summaryRow(AppStrings.colSales, '${r.salesCount}'),
          _summaryRow(AppStrings.colRevenue, formatKes(r.revenue)),
          _summaryRow(AppStrings.colCogs, formatKes(r.cogs)),
          _summaryRow(AppStrings.colCashIn, formatKes(r.cashIn)),
          _summaryRow(AppStrings.colMpesaIn, formatKes(r.mpesaIn)),
          _summaryRow(AppStrings.colNetIn, formatKes(r.netIn)),
          _summaryRow(AppStrings.colNetCash, formatKes(r.netCash)),
          _summaryRow(AppStrings.unpaidCreditLabel, formatKes(r.unpaidCredit)),
          _heading(AppStrings.expensesByCategorySection),
          if (r.expensesByCategory.isEmpty)
            pw.Text(AppStrings.noCategoryExpenses, style: _cell(9))
          else
            _table(
              headers: const [AppStrings.colCategory, AppStrings.colCount, AppStrings.colCategoryTotal],
              data: [
                for (final c in r.expensesByCategory) [c.categoryName, '${c.count}', formatKes(c.totalAmount)],
              ],
              rightAligned: const [1, 2],
            ),
          if (dayTable) ...[
            _heading(AppStrings.dayByDaySection),
            _table(
              headers: const [
                AppStrings.colDate,
                AppStrings.colSales,
                AppStrings.colMargin,
                AppStrings.colExpenses,
                AppStrings.colNetProfit,
              ],
              data: [
                for (final d in r.dayRows)
                  [d.date, formatKes(d.netSales), formatKes(d.grossMargin), formatKes(d.expenses), formatKes(d.netProfit)],
              ],
              rightAligned: const [1, 2, 3, 4],
            ),
          ],
          if (r.sales.isNotEmpty) ...[
            _heading(AppStrings.salesListSection),
            _table(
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
              rightAligned: const [3, 4],
            ),
          ],
          if (r.priceAdjustments.isNotEmpty) ...[
            _heading(AppStrings.priceAdjustmentsSection),
            _table(
              headers: _adjustmentHeader,
              data: [
                for (final i in r.priceAdjustments)
                  [
                    i.saleNumber,
                    EatTime.formatDateTime(i.saleDate),
                    i.productName,
                    i.quantity.format(),
                    i.unit.label,
                    formatKes(i.unitPrice),
                    formatKes(i.originalUnitPrice),
                    formatKes(i.lineTotal),
                  ],
              ],
              rightAligned: const [3, 5, 6, 7],
            ),
          ],
          if (r.expenses.isNotEmpty) ...[
            _heading(AppStrings.expensesSection),
            _table(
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
              rightAligned: const [3],
            ),
          ],
        ],
      ),
    );
    return doc.save();
  }
  static const List<String> _adjustmentHeader = [
    AppStrings.colSaleNumber,
    AppStrings.colDateTime,
    AppStrings.colProduct,
    AppStrings.colQuantity,
    AppStrings.colUnit,
    AppStrings.colSoldPrice,
    AppStrings.colCatalogPrice,
    AppStrings.colTotal,
  ];

  /// `report_day_2026-11-28.csv`, `report_month_2026-11.pdf`
  static String fileName(PeriodReport r, String extension) =>
      'report_${r.period.name}_${r.label}.$extension';
}
