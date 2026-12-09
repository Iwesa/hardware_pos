import '../utils/stock_qty.dart';

/// Typed business-rule failures. Repositories throw these; the UI maps them to
/// plain-language messages from `AppStrings`.
sealed class DomainException implements Exception {
  const DomainException();
}

/// A sale or hold asked for more than `available_stock`.
final class InsufficientStockException extends DomainException {
  const InsufficientStockException({
    required this.productId,
    required this.requested,
    required this.available,
  });

  final int productId;
  final StockQty requested;
  final StockQty available;

  @override
  String toString() =>
      'InsufficientStockException(product $productId, requested '
      '${requested.format()}, available ${available.format()})';
}

/// An M-Pesa code was already used by another payment.
final class DuplicateMpesaCodeException extends DomainException {
  const DuplicateMpesaCodeException(this.code, {this.usedBy});

  final String code;

  /// Human-readable reference such as `sale S-20261128-0001`.
  final String? usedBy;

  /// Masked so an unhandled error never writes a full code to logcat (R21.10).
  @override
  String toString() => 'DuplicateMpesaCodeException(${maskMpesaCode(code)})';
}

/// An M-Pesa code failed format validation.
final class InvalidMpesaCodeException extends DomainException {
  const InvalidMpesaCodeException(this.code);

  final String code;

  @override
  String toString() => 'InvalidMpesaCodeException(${maskMpesaCode(code)})';
}

/// `SK12AB34CD` becomes `********CD`. Used anywhere a code could reach a log.
String maskMpesaCode(String code) {
  if (code.length <= 2) return '*' * code.length;
  return '${'*' * (code.length - 2)}${code.substring(code.length - 2)}';
}

enum UnauthorizedReason {
  wrongPin,
  wrongRecoveryCode,
  lockedOut,
  notOwner,
  missingApproval,
  expiredApproval,
  alreadyUsedApproval,
  wrongActionApproval,
}

/// A PIN check or Owner approval failed.
final class UnauthorizedPinException extends DomainException {
  const UnauthorizedPinException(this.reason, {this.remaining});

  final UnauthorizedReason reason;

  /// Remaining lock time when [reason] is [UnauthorizedReason.lockedOut].
  final Duration? remaining;

  @override
  String toString() => 'UnauthorizedPinException($reason, remaining: $remaining)';
}

/// A sale with a balance, or a reservation, has no customer.
final class CustomerRequiredException extends DomainException {
  const CustomerRequiredException();

  @override
  String toString() => 'CustomerRequiredException()';
}

/// A payment is larger than what is owed.
final class OverpaymentException extends DomainException {
  const OverpaymentException({required this.outstanding, required this.attempted});

  final int outstanding;
  final int attempted;

  @override
  String toString() =>
      'OverpaymentException(outstanding: $outstanding, attempted: $attempted)';
}

/// A sale or reservation is not in a state that allows the action.
final class InvalidStateTransitionException extends DomainException {
  const InvalidStateTransitionException({
    required this.entity,
    required this.from,
    required this.to,
  });

  final String entity;
  final String from;
  final String to;

  @override
  String toString() => 'InvalidStateTransitionException($entity: $from -> $to)';
}

/// Input failed validation.
final class ValidationException extends DomainException {
  const ValidationException(this.field, this.message);

  final String field;
  final String message;

  @override
  String toString() => 'ValidationException($field: $message)';
}

final class NotFoundException extends DomainException {
  const NotFoundException(this.entity, this.id);

  final String entity;
  final Object? id;

  @override
  String toString() => 'NotFoundException($entity, $id)';
}

/// A backup file failed validation.
final class BackupIntegrityException extends DomainException {
  const BackupIntegrityException(this.reason);

  final String reason;

  @override
  String toString() => 'BackupIntegrityException($reason)';
}
