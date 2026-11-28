import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/kes.dart';

/// Shows whole-shilling money as `KES 1,250`.
class KesText extends StatelessWidget {
  const KesText(this.amount, {super.key, this.style});

  final int amount;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text(formatKes(amount), style: style);
}

/// Whole-shilling input. Digits only.
class KesField extends StatelessWidget {
  const KesField({
    super.key,
    required this.controller,
    required this.label,
    this.allowZero = true,
    this.errorText,
  });

  final TextEditingController controller;
  final String label;
  final bool allowZero;
  final String? errorText;

  /// Parses the field. Null when empty, malformed or (unless [allowZero]) zero.
  static int? parse(String? value, {bool allowZero = true}) {
    final amount = parseKes(value ?? '');
    if (amount == null) return null;
    if (!allowZero && amount == 0) return null;
    return amount;
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      decoration: InputDecoration(labelText: label, prefixText: AppStrings.kesPrefix),
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,]'))],
      validator: (value) =>
          parse(value, allowZero: allowZero) == null ? AppStrings.amountRule : null,
    );
  }
}
