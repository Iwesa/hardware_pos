import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/theme/app_theme.dart';

/// A 3x4 numeric keypad with 48 dp minimum keys.
///
/// The decimal key appears only when [onDecimal] is given, so callers show it
/// for units that allow fractions and hide it for `pcs` and `pair`.
class NumericKeypad extends StatelessWidget {
  const NumericKeypad({
    super.key,
    required this.onDigit,
    required this.onBackspace,
    this.onDecimal,
    this.keyHeight = 64,
  }) : assert(keyHeight >= AppTheme.minTouchTarget);

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;

  /// When null the decimal point key is hidden.
  final VoidCallback? onDecimal;
  final double keyHeight;

  @override
  Widget build(BuildContext context) {
    Widget row(List<Widget> children) => Row(
      children: [for (final child in children) Expanded(child: child)],
    );

    Widget digit(String d) => _KeypadKey(
      key: ValueKey('keypad-$d'),
      height: keyHeight,
      onPressed: () => onDigit(d),
      child: Text(d, style: Theme.of(context).textTheme.headlineSmall),
    );

    return Semantics(
      container: true,
      label: AppStrings.pinKeypadLabel,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          row([digit('1'), digit('2'), digit('3')]),
          row([digit('4'), digit('5'), digit('6')]),
          row([digit('7'), digit('8'), digit('9')]),
          row([
            if (onDecimal != null)
              _KeypadKey(
                key: const ValueKey('keypad-decimal'),
                height: keyHeight,
                semanticLabel: AppStrings.decimalPoint,
                onPressed: onDecimal,
                child: Text('.', style: Theme.of(context).textTheme.headlineSmall),
              )
            else
              SizedBox(height: keyHeight),
            digit('0'),
            _KeypadKey(
              key: const ValueKey('keypad-backspace'),
              height: keyHeight,
              semanticLabel: AppStrings.backspace,
              onPressed: onBackspace,
              child: const Icon(Icons.backspace_outlined),
            ),
          ]),
        ],
      ),
    );
  }
}

class _KeypadKey extends StatelessWidget {
  const _KeypadKey({
    super.key,
    required this.height,
    required this.onPressed,
    required this.child,
    this.semanticLabel,
  });

  final double height;
  final VoidCallback? onPressed;
  final Widget child;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final button = FilledButton.tonal(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: Size(AppTheme.minTouchTarget, height),
        padding: EdgeInsets.zero,
      ),
      child: child,
    );
    return Padding(
      padding: const EdgeInsets.all(3),
      child: SizedBox(
        height: height,
        child: semanticLabel == null
            ? button
            : Semantics(label: semanticLabel, button: true, excludeSemantics: true, child: button),
      ),
    );
  }
}
