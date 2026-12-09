import '../constants/app_strings.dart';
import 'domain_exceptions.dart';

/// Turns any thrown error into a plain-language message (R21.9).
/// Stack traces and raw exception text are never shown to users.
String describeError(Object error) {
  if (error is! DomainException) return AppStrings.somethingWentWrong;
  return switch (error) {
    InsufficientStockException e => AppStrings.insufficientStockShort(
      available: e.available,
      requested: e.requested,
    ),
    DuplicateMpesaCodeException e => AppStrings.duplicateMpesaCode(
      e.code,
      e.usedBy ?? AppStrings.anotherPayment,
    ),
    InvalidMpesaCodeException() => AppStrings.invalidMpesaCode,
    UnauthorizedPinException e => switch (e.reason) {
      UnauthorizedReason.wrongPin => AppStrings.incorrectPin,
      UnauthorizedReason.wrongRecoveryCode => AppStrings.incorrectRecoveryCode,
      UnauthorizedReason.lockedOut => AppStrings.lockedOut(e.remaining ?? Duration.zero),
      UnauthorizedReason.notOwner => AppStrings.incorrectOwnerPin,
      UnauthorizedReason.missingApproval => AppStrings.ownerApprovalRequired,
      UnauthorizedReason.expiredApproval => AppStrings.approvalExpired,
      UnauthorizedReason.alreadyUsedApproval ||
      UnauthorizedReason.wrongActionApproval => AppStrings.approvalInvalid,
    },
    CustomerRequiredException() => AppStrings.customerRequired,
    OverpaymentException e => AppStrings.overpayment(e.outstanding),
    InvalidStateTransitionException e => AppStrings.invalidTransition(e.entity, e.from),
    ValidationException e => e.message,
    NotFoundException e => AppStrings.notFound(e.entity),
    BackupIntegrityException e => AppStrings.backupInvalid(e.reason),
  };
}
