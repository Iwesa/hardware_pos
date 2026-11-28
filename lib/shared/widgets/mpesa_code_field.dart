import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/validation.dart';
import '../../core/utils/mpesa_code.dart';

/// Uppercases as typed. Validates the 10 character rule unless [manualOverride].
class MpesaCodeField extends StatelessWidget {
  const MpesaCodeField({
    super.key,
    required this.controller,
    required this.manualOverride,
    this.onChanged,
  });

  final TextEditingController controller;
  final bool manualOverride;
  final ValueChanged<String>? onChanged;

  static String? validate(String? value, {required bool manualOverride}) {
    final code = MpesaCode.normalize(value ?? '');
    if (manualOverride) {
      return code.isEmpty || code.length > Validation.mpesaOverrideMaxLength
          ? AppStrings.invalidMpesaCode
          : null;
    }
    return Validation.mpesaCode.hasMatch(code) ? null : AppStrings.invalidMpesaCode;
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      onChanged: onChanged,
      decoration: const InputDecoration(labelText: AppStrings.mpesaCodeLabel),
      textCapitalization: TextCapitalization.characters,
      autocorrect: false,
      enableSuggestions: false,
      maxLength: manualOverride ? Validation.mpesaOverrideMaxLength : 10,
      inputFormatters: [
        _UpperCaseFormatter(),
        if (!manualOverride) FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
      ],
      validator: (value) => validate(value, manualOverride: manualOverride),
    );
  }
}

class _UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}
