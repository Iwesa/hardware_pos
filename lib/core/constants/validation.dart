/// Validation regexes and limits shared by repositories and forms.
abstract final class Validation {
  /// Standard M-Pesa confirmation code, after `.trim().toUpperCase()`.
  static final RegExp mpesaCode = RegExp(r'^[A-Z0-9]{10}$');
  static const int mpesaOverrideMaxLength = 30;

  /// 4 to 6 digit PIN.
  static final RegExp pin = RegExp(r'^\d{4,6}$');

  /// Kenyan mobile numbers: 07XXXXXXXX, 01XXXXXXXX, +2547XXXXXXXX, 2541XXXXXXXX.
  static final RegExp kenyanPhone = RegExp(r'^(?:\+?254|0)[17]\d{8}$');

  /// Non-negative decimal with at most 3 decimal places.
  static final RegExp quantity = RegExp(r'^(\d{1,7})(?:\.(\d{1,3}))?$');

  /// Digits with optional thousands separators.
  static final RegExp kesAmount = RegExp(r'^(?:\d{1,3}(?:,\d{3})+|\d+)$');

  static const int productNameMaxLength = 80;
  static const int customerNameMaxLength = 80;
  static const int reasonMaxLength = 200;
  static const int maxKesDigits = 10;
}
