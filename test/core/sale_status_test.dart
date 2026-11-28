import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/sale_status.dart';

void main() {
  test('nothing paid is credit', () {
    expect(SaleStatusCalculator.fromAmounts(1000, 0), SaleStatus.credit);
  });

  test('part paid is partial', () {
    expect(SaleStatusCalculator.fromAmounts(1000, 1), SaleStatus.partial);
    expect(SaleStatusCalculator.fromAmounts(1000, 999), SaleStatus.partial);
  });

  test('fully paid is completed', () {
    expect(SaleStatusCalculator.fromAmounts(1000, 1000), SaleStatus.completed);
  });

  test('overpaid throws OverpaymentException', () {
    expect(
      () => SaleStatusCalculator.fromAmounts(1000, 1001),
      throwsA(isA<OverpaymentException>()),
    );
  });

  test('invalid totals and negative payments throw ValidationException', () {
    expect(
      () => SaleStatusCalculator.fromAmounts(0, 0),
      throwsA(isA<ValidationException>()),
    );
    expect(
      () => SaleStatusCalculator.fromAmounts(1000, -1),
      throwsA(isA<ValidationException>()),
    );
  });
}
