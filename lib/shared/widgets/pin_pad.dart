import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';

import 'numeric_keypad.dart';

/// PIN entry: dots, a keypad and a submit button.
///
/// [onSubmit] returns an error message to show, or null on success. The PIN
/// is cleared after a failed attempt and is never logged.
class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.submitLabel,
    required this.onSubmit,
    this.minLength = 4,
    this.maxLength = 6,
  });

  final String submitLabel;
  final Future<String?> Function(String pin) onSubmit;
  final int minLength;
  final int maxLength;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String _pin = '';
  String? _error;
  bool _busy = false;

  void _addDigit(String digit) {
    if (_busy || _pin.length >= widget.maxLength) return;
    setState(() {
      _pin += digit;
      _error = null;
    });
  }

  void _backspace() {
    if (_busy || _pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_busy || _pin.length < widget.minLength) return;
    setState(() => _busy = true);
    final error = await widget.onSubmit(_pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (error != null) {
        _error = error;
        _pin = '';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: AppStrings.pinDigitsEntered(_pin.length),
          child: ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < widget.maxLength; i++)
                  Container(
                    key: ValueKey('pin-dot-$i'),
                    width: 16,
                    height: 16,
                    margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _pin.length ? scheme.primary : Colors.transparent,
                      border: Border.all(color: scheme.primary, width: 2),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SizedBox(
          height: 40,
          child: Center(
            child: _error == null
                ? null
                : Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600),
                    ),
                  ),
          ),
        ),
        NumericKeypad(onDigit: _addDigit, onBackspace: _backspace),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const ValueKey('pin-submit'),
            onPressed: _busy || _pin.length < widget.minLength ? null : _submit,
            child: _busy
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(widget.submitLabel),
          ),
        ),
      ],
    );
  }
}
