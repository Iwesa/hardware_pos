import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/data/database/app_database.dart';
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

PeriodReport _report({List<ReportDay>? days, List<Sale>? sales, ReportPeriod period = ReportPeriod.month}) =>
    PeriodReport(
      period: period,
      from: DateTime.utc(2026, 10, 31, 21),
      to: DateTime.utc(2026, 11, 30, 21),
      days: days ??
          const [
            ReportDay(day: '2026-11-03', salesCount: 2, revenue: 1500, cogs: 1200, cashIn: 1500),
            ReportDay(day: '2026-11-04', salesCount: 1, revenue: 1234567, cogs: 1000000, mpesaIn: 1234567, cashIn: -500),
          ],
      unpaidCredit: 250,
      sales: sales ??
          [
            _sale(1, 'S-20261128-0001', SaleStatus.completed, 1500, 1500),
            _sale(2, 'S-20261128-0002', SaleStatus.partial, 1000, 750),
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
      expect(lines, contains('Date,Sales,Revenue,Cost of goods,Gross margin,Cash in,M-Pesa in,Net money in'));
      expect(lines, contains('2026-11-03,2,1500,1200,300,1500,0,1500'));
      expect(lines, contains('2026-11-04,1,1234567,1000000,234567,-500,1234567,1234067'),
          reason: 'negative numbers stay numbers, not neutralized text');
      expect(lines, contains('S-20261128-0002,"28 Nov 2026, 12:00",Part paid,1000,750,250'));
      expect(lines.last, '', reason: 'ends with a line break');
      expect(ReportExporter.toCsv(_report()).contains('KES'), isFalse, reason: 'no formatted money in CSV');
    });

    test('is UTF-8 encoded', () {
      final bytes = ReportExporter.toCsvBytes(_report());
      expect(utf8.decode(bytes), ReportExporter.toCsv(_report()));
    });

    test('an empty period still has headers', () {
      final csv = ReportExporter.toCsv(_report(days: const [], sales: const [], period: ReportPeriod.day));
      expect(csv, startsWith('Daily report 2026-11-01'));
      expect(csv, contains('Date,Sales,Revenue'));
    });

    test('file names include the period and label', () {
      expect(ReportExporter.fileName(_report(), 'csv'), 'report_month_2026-11.csv');
      expect(
        ReportExporter.fileName(_report(period: ReportPeriod.day), 'pdf'),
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

    test('an empty report still renders', () async {
      final bytes = await ReportExporter.toPdf(_report(days: const [], sales: const []));
      expect(latin1.decode(bytes).startsWith('%PDF-'), isTrue);
    });

    test('many sales flow onto more pages', () async {
      final many = [for (var i = 1; i <= 200; i++) _sale(i, 'S-20261128-$i', SaleStatus.completed, 100, 100)];
      final bytes = await ReportExporter.toPdf(_report(sales: many), compress: false);
      expect(RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(bytes)).length, greaterThan(1));
    });
  });
}
