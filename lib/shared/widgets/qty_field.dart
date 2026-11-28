import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/units.dart';
import '../../core/utils/stock_qty.dart';

/// Quantity input that follows the unit: a decimal point only for units that
/// allow fractions, at most 3 decimals, no sign.
class QtyField extends StatelessWidget {
  const QtyField({
    super.key,
    required this.controller,
    required this.unit,
    this.label = AppStrings.quantityLabel,
    this.allowZero = false,
    this.autofocus = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final UnitOfMeasure unit;
  final String label;
  final bool allowZero;
  final bool autofocus;
  final ValueChanged<String>? onChanged;

  /// Validation shared with forms. Returns an error message or null.
  static String? validate(
    String? value,
    UnitOfMeasure unit, {
    bool allowZero = false,
  }) {
    final qty = StockQty.tryParse(value ?? '');
    if (qty == null) return AppStrings.quantityRule;
    if (!unit.allowsFraction && !qty.isWhole) return AppStrings.wholeQuantityRule;
    if (!allowZero && qty.isZero) return AppStrings.quantityNotZero;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      autofocus: autofocus,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        suffixText: unit.label,
      ),
      keyboardType: TextInputType.numberWithOptions(decimal: unit.allowsFraction),
      inputFormatters: [
        FilteringTextInputFormatter.allow(
          unit.allowsFraction ? RegExp(r'[0-9.]') : RegExp(r'[0-9]'),
        ),
      ],
      validator: (value) => validate(value, unit, allowZero: allowZero),
    );
  }
}
