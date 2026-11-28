import '../constants/validation.dart';
import '../errors/domain_exceptions.dart';

/// M-Pesa confirmation code normalization and validation (R9).
abstract final class MpesaCode {
  /// Always applied before validation and persistence.
  static String normalize(String raw) => raw.trim().toUpperCase();

  /// Normalizes and validates [raw], returning the normalized code.
  ///
  /// With [manualOverride] (bank-to-M-Pesa or paybill transfers) the 10
  /// character rule is skipped, but the code must still be 1 to 30 characters.
  /// Throws [InvalidMpesaCodeException].
  static String validate(String raw, {required bool manualOverride}) {
    final code = normalize(raw);
    if (manualOverride) {
      if (code.isEmpty || code.length > Validation.mpesaOverrideMaxLength) {
        throw InvalidMpesaCodeException(code);
      }
      return code;
    }
    if (!Validation.mpesaCode.hasMatch(code)) {
      throw InvalidMpesaCodeException(code);
    }
    return code;
  }
}
