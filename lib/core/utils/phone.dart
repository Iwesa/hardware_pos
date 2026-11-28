import '../constants/validation.dart';

/// Kenyan phone numbers are stored as `+254XXXXXXXXX` (A11).
abstract final class KenyanPhone {
  /// Normalizes `0712 345 678`, `254712345678` or `+254712345678` to
  /// `+254712345678`. Returns null when the number is not a Kenyan mobile.
  static String? normalize(String raw) {
    final compact = raw.replaceAll(RegExp(r'[\s-]'), '');
    if (!Validation.kenyanPhone.hasMatch(compact)) return null;
    final digits = compact.replaceFirst('+', '');
    final local = digits.startsWith('254') ? digits.substring(3) : digits.substring(1);
    return '+254$local';
  }
}
