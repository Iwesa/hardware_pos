import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';

void main() {
  group('StockQty.tryParse', () {
    test('parses reference quantities exactly', () {
      expect(StockQty.tryParse('0.25')!.thousandths, 250);
      expect(StockQty.tryParse('2.5')!.thousandths, 2500);
      expect(StockQty.tryParse('10.0')!.thousandths, 10000);
      expect(StockQty.tryParse('10')!.thousandths, 10000);
      expect(StockQty.tryParse('0.001')!.thousandths, 1);
      expect(StockQty.tryParse('1234567.999')!.thousandths, 1234567999);
      expect(StockQty.tryParse(' 3 ')!.thousandths, 3000);
    });

    test('rejects invalid input', () {
      for (final bad in [
        '0.2505', // over-precise
        '-1',
        '-0.5',
        '',
        '   ',
        'abc',
        '1.',
        '.5',
        '1,5',
        '1e3',
        '12345678', // more than 7 whole digits
        '1.2.3',
      ]) {
        expect(StockQty.tryParse(bad), isNull, reason: 'input "$bad"');
      }
    });

    test('stores thousandths as int, never double', () {
      final qty = StockQty.tryParse('2.5')!;
      expect(qty.thousandths, isA<int>());
    });
  });

  group('StockQty.format', () {
    test('formats without trailing zeros', () {
      expect(const StockQty.fromThousandths(250).format(), '0.25');
      expect(const StockQty.fromThousandths(2500).format(), '2.5');
      expect(const StockQty.fromThousandths(10000).format(), '10');
      expect(const StockQty.fromThousandths(1).format(), '0.001');
      expect(const StockQty.fromThousandths(0).format(), '0');
      expect(const StockQty.fromThousandths(-2500).format(), '-2.5');
    });

    test('parse then format round-trips', () {
      for (final text in ['0.25', '2.5', '10', '0.001', '999.999']) {
        expect(StockQty.tryParse(text)!.format(), text);
      }
    });
  });

  group('StockQty.priceFor', () {
    test('rounds half up to whole KES', () {
      expect(StockQty.tryParse('0.25')!.priceFor(750), 188); // 187.5
      expect(StockQty.tryParse('2.5')!.priceFor(180), 450);
      expect(StockQty.tryParse('10')!.priceFor(25), 250);
      expect(StockQty.tryParse('0.001')!.priceFor(499), 0); // 0.499
      expect(StockQty.tryParse('0.001')!.priceFor(500), 1); // 0.5
      expect(StockQty.zero.priceFor(750), 0);
    });

    test('rejects negative operands', () {
      expect(
        () => const StockQty.fromThousandths(-1).priceFor(100),
        throwsArgumentError,
      );
      expect(() => StockQty.one.priceFor(-1), throwsArgumentError);
    });
  });

  group('StockQty arithmetic and available_stock', () {
    test('adds and subtracts exactly', () {
      final a = StockQty.tryParse('0.25')!;
      final b = StockQty.tryParse('2.5')!;
      final c = StockQty.tryParse('10.0')!;
      expect((a + b + c).format(), '12.75');
      expect((c - b - a).format(), '7.25');
      expect((-a).thousandths, -250);
    });

    test('ten additions of 0.1 are exactly 1', () {
      final tenth = StockQty.tryParse('0.1')!;
      var total = StockQty.zero;
      for (var i = 0; i < 10; i++) {
        total += tenth;
      }
      expect(total, StockQty.one);
    });

    test('available_stock = current - reserved', () {
      final current = StockQty.tryParse('10.0')!;
      final reserved = StockQty.tryParse('2.5')!;
      expect((current - reserved).format(), '7.5');
    });

    test('compares and has value equality', () {
      final a = StockQty.tryParse('0.25')!;
      final b = StockQty.tryParse('0.250')!;
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a < StockQty.one, isTrue);
      expect(StockQty.one > a, isTrue);
      expect(a <= b && a >= b, isTrue);
      expect(a.compareTo(StockQty.one), lessThan(0));
      expect(StockQty.zero.isZero, isTrue);
      expect(StockQty.one.isWhole, isTrue);
      expect(a.isWhole, isFalse);
    });
  });

  group('UnitOfMeasure', () {
    test('only pcs and pair are whole-only', () {
      expect(UnitOfMeasure.pcs.allowsFraction, isFalse);
      expect(UnitOfMeasure.pair.allowsFraction, isFalse);
      for (final unit in [
        UnitOfMeasure.kg,
        UnitOfMeasure.bag,
        UnitOfMeasure.m,
        UnitOfMeasure.litre,
      ]) {
        expect(unit.allowsFraction, isTrue);
      }
    });
  });
}
