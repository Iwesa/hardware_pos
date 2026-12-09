import '../../core/errors/domain_exceptions.dart';

/// Actions that need Owner PIN approval (R2.1).
enum OwnerAction {
  changePrice,
  negativeAdjustment,
  priceOverride,
  cancelSale,
  refundDeposit,
  restoreBackup,
  resetStaffPin,
  regenerateRecoveryCode,
  addExpenseCategory,
  editExpense,
  voidExpense,
}

/// A single-use, short-lived token issued after the Owner PIN is verified.
///
/// Repositories that perform a gated action take one and call [consume] before
/// writing anything. `AuthRepository` issues them (Phase 2). Tests use
/// [OwnerApproval.issue] directly.
final class OwnerApproval {
  OwnerApproval.issue({
    required this.action,
    required this.ownerId,
    required this.expiresAt,
  });

  /// Time-to-live of an approval (R2.3).
  static const Duration timeToLive = Duration(seconds: 60);

  final OwnerAction action;
  final int ownerId;
  final DateTime expiresAt;
  bool _used = false;

  bool get isUsed => _used;

  /// Validates and spends the approval. Throws [UnauthorizedPinException] when
  /// it is already used, expired or issued for a different action.
  void consume(OwnerAction expected, DateTime now) {
    verify(expected, now);
    _used = true;
  }

  /// Same checks as [consume] without spending the approval. Repositories call
  /// this before a transaction and [consume] once every other check passed, so
  /// a failed sale does not burn the Owner's approval.
  void verify(OwnerAction expected, DateTime now) {
    if (_used) {
      throw const UnauthorizedPinException(UnauthorizedReason.alreadyUsedApproval);
    }
    if (!now.isBefore(expiresAt)) {
      throw const UnauthorizedPinException(UnauthorizedReason.expiredApproval);
    }
    if (action != expected) {
      throw const UnauthorizedPinException(UnauthorizedReason.wrongActionApproval);
    }
  }

  /// True while the approval could still be used for [expected].
  bool isValidFor(OwnerAction expected, DateTime now) =>
      !_used && now.isBefore(expiresAt) && action == expected;
}
