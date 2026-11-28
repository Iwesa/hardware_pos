import '../utils/kes.dart';
import '../utils/stock_qty.dart';

/// All user-facing strings. Widgets and error mappers read from here.
abstract final class AppStrings {
  static const String appName = 'Hardware POS';

  // Errors (R21.9)
  static String insufficientStock({
    required String productName,
    required String unit,
    required StockQty available,
    required StockQty requested,
  }) =>
      'Only ${available.format()} $unit of $productName available. '
      'You asked for ${requested.format()}.';

  static String duplicateMpesaCode(String code, String usedBy) =>
      'M-Pesa code $code was already used on $usedBy.';

  static const String invalidMpesaCode =
      'M-Pesa code must be 10 letters or digits. '
      'Use manual entry for bank transfers.';

  static const String incorrectOwnerPin = 'Incorrect Owner PIN.';
  static const String incorrectPin = 'Incorrect PIN.';
  static const String approvalExpired = 'Approval expired. Try again.';
  static const String approvalInvalid = 'Owner approval is not valid for this action.';
  static String lockedOut(Duration remaining) {
    final minutes = remaining.inMinutes.toString().padLeft(2, '0');
    final seconds = (remaining.inSeconds % 60).toString().padLeft(2, '0');
    return 'Locked. Try again in $minutes:$seconds.';
  }

  static const String customerRequired =
      'Select a customer for credit sales and holds.';

  static String overpayment(int outstanding) =>
      'Amount is more than the ${formatKes(outstanding)} owed.';

  static String invalidTransition(String entity, String status) =>
      'This $entity is already $status.';

  static String backupInvalid(String reason) =>
      'This file is not a valid backup: $reason.';

  static String notFound(String entity) => '$entity was not found.';

  // Validation
  static const String pinRule = 'PIN must be 4 to 6 digits.';
  static const String quantityRule =
      'Enter a quantity with at most 3 decimal places.';
  static const String wholeQuantityRule = 'This unit is sold in whole numbers.';
}
