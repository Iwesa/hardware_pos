import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/error_messages.dart';

/// Asks for a new PIN (and optionally the current one).
/// [onSubmit] receives the current PIN (empty when not asked) and the new PIN.
/// Resolves to true when it succeeded.
class PinChangeDialog extends StatefulWidget {
  const PinChangeDialog({
    super.key,
    required this.title,
    required this.askCurrent,
    required this.onSubmit,
  });

  final String title;
  final bool askCurrent;
  final Future<void> Function(String current, String next) onSubmit;

  static Future<bool> show(
    BuildContext context, {
    required String title,
    required bool askCurrent,
    required Future<void> Function(String current, String next) onSubmit,
  }) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => PinChangeDialog(
        title: title,
        askCurrent: askCurrent,
        onSubmit: onSubmit,
      ),
    );
    return done ?? false;
  }

  @override
  State<PinChangeDialog> createState() => _PinChangeDialogState();
}

class _PinChangeDialogState extends State<PinChangeDialog> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String? _pinRule(String? v) =>
      Validation.pin.hasMatch(v ?? '') ? null : AppStrings.pinRule;

  Widget _field(TextEditingController controller, String label, String? Function(String?) validator) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextFormField(
        controller: controller,
        decoration: InputDecoration(labelText: label, counterText: ''),
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        keyboardType: TextInputType.number,
        maxLength: 6,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        validator: validator,
      ),
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_current.text, _next.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.askCurrent) _field(_current, AppStrings.currentPinLabel, _pinRule),
              _field(_next, AppStrings.newPinLabel, _pinRule),
              _field(
                _confirm,
                AppStrings.confirmNewPinLabel,
                (v) => v == _next.text ? null : AppStrings.pinMismatch,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text(AppStrings.cancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: const Text(AppStrings.save),
        ),
      ],
    );
  }
}
