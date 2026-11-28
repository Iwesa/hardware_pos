import '../constants/domain_enums.dart';
import '../errors/domain_exceptions.dart';

/// Derives `Sale.status` from amounts (R8.7). Never returns `cancelled`.
abstract final class SaleStatusCalculator {
  static SaleStatus fromAmounts(int total, int paid) {
    if (total <= 0) {
      throw const ValidationException('total', 'Sale total must be above zero.');
    }
    if (paid < 0) {
      throw const ValidationException('amount_paid', 'Amount paid cannot be negative.');
    }
    if (paid > total) {
      throw OverpaymentException(outstanding: total, attempted: paid);
    }
    if (paid == 0) return SaleStatus.credit;
    if (paid == total) return SaleStatus.completed;
    return SaleStatus.partial;
  }
}
