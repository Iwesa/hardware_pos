import 'package:intl/intl.dart';

import '../constants/validation.dart';

final NumberFormat _kesFormat = NumberFormat('#,##0', 'en_US');

/// `KES 1,250`. Money is always whole shillings.
String formatKes(int amount) => 'KES ${_kesFormat.format(amount)}';

/// Digits only with `#,##0` style separators, no sign. Null when invalid.
int? parseKes(String input) {
  final text = input.trim();
  if (!Validation.kesAmount.hasMatch(text)) return null;
  final digits = text.replaceAll(',', '');
  if (digits.length > Validation.maxKesDigits) return null;
  return int.parse(digits);
}
