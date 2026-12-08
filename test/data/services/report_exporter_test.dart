import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/expense_dao.dart';
import 'package:hardware_pos/data/repositories/report_repository.dart';
import 'package:hardware_pos/data/services/report_exporter.dart';

Sale _sale(int id, String number, SaleStatus status, int total, int paid) => Sale(
  id: id,
  saleNumber: number,
  saleDate: DateTime.utc(2026, 11, 28, 9),
  status: status,
  totalAmount: total,
  amountPaid: paid,
  balance: total - paid,
  recordedBy: 1,
  createdAt: DateTime.utc(2026, 11, 28, 9),
);

/// 07:00 UTC is 10:00 EAT on 3 Nov.
ExpenseRow _expense(int id, int amount, PaymentMethod method, String category, String note, String by) =>
    ExpenseRow(
      expense: Expense(
        id: id,
        categoryId: id,
        amount: amount,
        paymentMethod: method,
        note: note,
        expenseDate: DateTime.utc(2026, 11, 3, 7),
        recordedBy: 1,
        status: ExpenseStatus.active,
        createdAt: DateTime.utc(2026, 11, 3, 7),
        updatedAt: DateTime.utc(2026, 11, 3, 7),
      ),
      categoryName: category,
      recordedByName: by,
    );

PeriodReport _report({
  List<ReportDay>? days,
  List<Sale>? sales,
  List<ExpenseRow>? expenses,
  ReportPeriodType period = ReportPeriodType.month,
}) => PeriodReport(
  period: period,
  from: DateTime.utc(2026, 10, 31, 21),
  to: DateTime.utc(2026, 11, 30, 21),
  days: days ??
      const [
        ReportDay(day: '2026-11-03', salesCount: 2, revenue: 1500, cogs: 1200, cashIn: 1500, expenses: 450),
        ReportDay(day: '2026-11-04', salesCount: 1, revenue: 1234567, cogs: 1000000, mpesaIn: 1234567, cashIn: -500),
      ],
  unpaidCredit: 250,
  sales: sales ??
      [
        _sale(1, 'S-20261128-0001', SaleStatus.completed, 1500, 1500),
        _sale(2, 'S-20261128-0002', SaleStatus.partial, 1000, 750),
      ],
  expenses: expenses ??
      [
        _expense(1, 300, PaymentMethod.cash, 'Transport', '', 'Achieng'),
        _expense(2, 150, PaymentMethod.mpesa, 'Other', 'Padlock, "shop door"', 'Owner'),
      ],
);

PeriodReport _ranged(ReportPeriodType type, DateTime from, DateTime to, {List<ReportDay>? days}) => PeriodReport(
  period: type,
  from: from,
  to: to,
  days: days ??
      const [ReportDay(day: '2026-11-28', salesCount: 1, revenue: 1500, cogs: 1200, cashIn: 1500, expenses: 300)],
  unpaidCredit: 0,
  sales: [_sale(1, 'S-20261128-0001', SaleStatus.completed, 1500, 1500)],
  expenses: [_expense(1, 300, PaymentMethod.cash, 'Transport', '', 'Owner')],
  expensesByCategory: const [
    ExpenseCategoryTotal(categoryId: 1, categoryName: 'Transport', count: 1, totalAmount: 300),
  ],
);

void main() {
  group('toCsv', () {
    test('writes summary, per-day table and sales with integer KES', () {
      final lines = ReportExporter.toCsv(_report()).split('\r\n');
      expect(lines.first, 'Monthly report 2026-11');
      expect(lines, contains('Revenue,1236067'));
      expect(lines, contains('Cost of goods,1001200'));
      expect(lines, contains('Gross margin,234867'));
      expect(lines, contains('Cash in,1000'));
      expect(lines, contains('M-Pesa in,1234567'));
      expect(lines, contains('Net money in,1235567'));
      expect(lines, contains("Unpaid credit from this period's sales,250"));
      expect(
        lines,
        contains('Date,Sales,Revenue,Cost of goods,Gross margin,Cash in,M-Pesa in,Net money in,Expenses,Net profit'),
      );
      expect(lines, contains('2026-11-03,2,1500,1200,300,1500,0,1500,450,-150'));
      expect(lines, contains('2026-11-04,1,1234567,1000000,234567,-500,1234567,1234067,0,234567'),
          reason: 'negative numbers stay numbers, not neutralized text');
      expect(lines, contains('S-20261128-0002,"28 Nov 2026, 12:00",Part paid,1000,750,250'));
      expect(lines.last, '', reason: 'ends with a line break');
      expect(ReportExporter.toCsv(_report()).contains('KES'), isFalse, reason: 'no formatted money in CSV');
    });

    test('summary has total expenses, net money after expenses and net profit', () {
      final lines = ReportExporter.toCsv(_report()).split('\r\n');
      expect(lines, contains('Total expenses,450'));
      expect(lines, contains('Net money after expenses,1235117'), reason: '1235567 - 450');
      expect(lines, contains('Net profit,234417'), reason: 'gross margin 234867 - expenses 450');
    });

    test('lists each expense with date, category, method, amount, note and recorder', () {
      final lines = ReportExporter.toCsv(_report()).split('\r\n');
      final header = lines.indexOf('Date,Category,Method,Amount,Note,Recorded by');
      expect(header, greaterThan(0));
      expect(lines[header - 1], 'Expenses', reason: 'section title above the table');
      expect(lines[header + 1], '"03 Nov 2026, 10:00",Transport,Cash,300,,Achieng');
      expect(lines[header + 2], '"03 Nov 2026, 10:00",Other,M-Pesa,150,"Padlock, ""shop door""",Owner');
    });

    test('is UTF-8 encoded', () {
      final bytes = ReportExporter.toCsvBytes(_report());
      expect(utf8.decode(bytes), ReportExporter.toCsv(_report()));
    });

    test('an empty period still has headers', () {
      final csv = ReportExporter.toCsv(
        _report(days: const [], sales: const [], expenses: const [], period: ReportPeriodType.day),
      );
      expect(csv, startsWith('Daily report 2026-11-01'));
      expect(csv, contains('Date,Sales,Revenue'));
      expect(csv, contains('Total expenses,0'));
      expect(csv, contains('Net profit,0'));
      expect(csv, contains('Date,Category,Method,Amount,Note,Recorded by'));
    });

    test('file names include the period and label', () {
      expect(ReportExporter.fileName(_report(), 'csv'), 'report_month_2026-11.csv');
      expect(
        ReportExporter.fileName(_report(period: ReportPeriodType.day), 'pdf'),
        'report_day_2026-11-01.pdf',
      );
    });
  });

  group('toPdf', () {
    test('produces a valid PDF with the title and formatted money', () async {
      final bytes = await ReportExporter.toPdf(_report(), compress: false);
      final raw = latin1.decode(bytes);
      expect(raw.startsWith('%PDF-'), isTrue);
      expect(raw.trimRight().endsWith('%%EOF'), isTrue);
      expect(raw, contains('Monthly report 2026-11'));
    });

    test('has the expense summary rows and the itemised expenses table', () async {
      final raw = latin1.decode(await ReportExporter.toPdf(_report(), compress: false));
      // The PDF lays text out word by word, so check single words.
      for (final text in ['(expenses)', '(profit)', '(Category)', '(Method)', '(Transport)', '(Achieng)', '(450)']) {
        expect(raw, contains(text), reason: text);
      }
    });

    test('an empty report still renders', () async {
      final bytes = await ReportExporter.toPdf(_report(days: const [], sales: const [], expenses: const []));
      expect(latin1.decode(bytes).startsWith('%PDF-'), isTrue);
    });

    test('daily, weekly and monthly PDFs are valid with the right title, span and sections', () async {
      final cases = {
        ReportPeriodType.day: (DateTime.utc(2026, 11, 27, 21), DateTime.utc(2026, 11, 28, 21), 'Daily', '2026-11-28'),
        ReportPeriodType.week: (DateTime.utc(2026, 11, 22, 21), DateTime.utc(2026, 11, 29, 21), 'Weekly', '2026-11-23'),
        ReportPeriodType.month: (DateTime.utc(2026, 10, 31, 21), DateTime.utc(2026, 11, 30, 21), 'Monthly', '2026-11'),
      };
      for (final MapEntry(key: type, value: (from, to, kind, label)) in cases.entries) {
        final r = _ranged(type, from, to);
        final bytes = await ReportExporter.toPdf(r, compress: false, shopName: 'Mwangi Hardware');
        final raw = latin1.decode(bytes);
        expect(raw.startsWith('%PDF-'), isTrue, reason: '$type');
        expect(raw.trimRight().endsWith('%%EOF'), isTrue, reason: '$type');
        expect(raw, contains('$kind report $label'), reason: '$type title');
        for (final word in ['(Mwangi)', '(EAT)', '(Gross)', '(active)', '(Net)', '(category)', '(Transport)']) {
          expect(raw, contains(word), reason: '$type: $word');
        }
        final hasDayTable = raw.contains('(Day-by-day)');
        expect(hasDayTable, type != ReportPeriodType.day, reason: '$type day-by-day table');
      }
    });

    test('the exact EAT span covers the first to the last minute of the period', () {
      final week = _ranged(ReportPeriodType.week, DateTime.utc(2026, 11, 22, 21), DateTime.utc(2026, 11, 29, 21));
      expect(ReportExporter.spanText(week), '23 Nov 2026, 00:00 to 29 Nov 2026, 23:59 EAT');
      expect(ReportExporter.kind(ReportPeriodType.week), 'Weekly report');
    });

    test('a negative net profit is marked as a loss', () async {
      final r = _ranged(
        ReportPeriodType.day,
        DateTime.utc(2026, 11, 27, 21),
        DateTime.utc(2026, 11, 28, 21),
        days: const [ReportDay(day: '2026-11-28', revenue: 750, cogs: 600, expenses: 900)],
      );
      expect(r.netProfit, -750);
      final raw = latin1.decode(await ReportExporter.toPdf(r, compress: false));
      expect(raw, contains('(Loss)'));
      expect(raw, contains('(-750)'));
    });

    test('a monthly PDF with many expenses and sales paginates', () async {
      final many = [
        for (var i = 1; i <= 150; i++) _expense(i, 10 + i, PaymentMethod.cash, 'Transport', 'Trip $i', 'Owner'),
      ];
      final sales = [for (var i = 1; i <= 150; i++) _sale(i, 'S-20261128-$i', SaleStatus.completed, 100, 100)];
      final bytes = await ReportExporter.toPdf(_report(expenses: many, sales: sales), compress: false);
      final raw = latin1.decode(bytes);
      expect(RegExp(r'/Type\s*/Page\b').allMatches(raw).length, greaterThan(3));
      expect(raw, contains('(Trip)'));
    });

    test('many sales flow onto more pages', () async {
      final many = [for (var i = 1; i <= 200; i++) _sale(i, 'S-20261128-$i', SaleStatus.completed, 100, 100)];
      final bytes = await ReportExporter.toPdf(_report(sales: many), compress: false);
      expect(RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(bytes)).length, greaterThan(1));
    });
  });
}
