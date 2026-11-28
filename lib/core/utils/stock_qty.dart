import '../constants/validation.dart';

/// A stock quantity stored as an integer count of thousandths.
///
/// `1.000 = 1000`, so `2.5 kg` is `2500`. No `double` is used anywhere:
/// parsing, formatting and pricing are integer arithmetic.
final class StockQty implements Comparable<StockQty> {
  const StockQty.fromThousandths(this.thousandths);

  static const StockQty zero = StockQty.fromThousandths(0);
  static const StockQty one = StockQty.fromThousandths(1000);

  final int thousandths;

  /// Parses `^\d{1,7}(\.\d{1,3})?$`. Returns null for anything else
  /// (negative, empty, over-precise, non-numeric).
  static StockQty? tryParse(String input) {
    final match = Validation.quantity.firstMatch(input.trim());
    if (match == null) return null;
    final whole = int.parse(match.group(1)!);
    final fraction = (match.group(2) ?? '').padRight(3, '0');
    return StockQty.fromThousandths(whole * 1000 + int.parse(fraction));
  }

  /// `0.25`, `2.5`, `10`. Trailing zeros are removed.
  String format() {
    final magnitude = thousandths.abs();
    final whole = magnitude ~/ 1000;
    final fraction = magnitude % 1000;
    final sign = thousandths < 0 ? '-' : '';
    if (fraction == 0) return '$sign$whole';
    final digits = fraction
        .toString()
        .padLeft(3, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '$sign$whole.$digits';
  }

  /// Line total in whole KES, rounded half up:
  /// `(thousandths * unitPrice + 500) ~/ 1000`.
  ///
  /// Defined for non-negative operands only.
  int priceFor(int unitPriceKes) {
    if (thousandths < 0 || unitPriceKes < 0) {
      throw ArgumentError('priceFor requires non-negative quantity and price');
    }
    return (thousandths * unitPriceKes + 500) ~/ 1000;
  }

  bool get isZero => thousandths == 0;
  bool get isPositive => thousandths > 0;
  bool get isNegative => thousandths < 0;
  bool get isWhole => thousandths % 1000 == 0;

  StockQty operator +(StockQty other) =>
      StockQty.fromThousandths(thousandths + other.thousandths);

  StockQty operator -(StockQty other) =>
      StockQty.fromThousandths(thousandths - other.thousandths);

  StockQty operator -() => StockQty.fromThousandths(-thousandths);

  bool operator <(StockQty other) => thousandths < other.thousandths;
  bool operator <=(StockQty other) => thousandths <= other.thousandths;
  bool operator >(StockQty other) => thousandths > other.thousandths;
  bool operator >=(StockQty other) => thousandths >= other.thousandths;

  @override
  int compareTo(StockQty other) => thousandths.compareTo(other.thousandths);

  @override
  bool operator ==(Object other) =>
      other is StockQty && other.thousandths == thousandths;

  @override
  int get hashCode => thousandths.hashCode;

  @override
  String toString() => 'StockQty(${format()})';
}
