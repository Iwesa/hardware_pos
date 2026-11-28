import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/units.dart';
import '../../core/utils/stock_qty.dart';
import 'numeric_keypad.dart';
import 'qty_field.dart';

/// Quantity entry on the shop-floor keypad. The decimal key appears only for
/// units that allow fractions (R7.2). Resolves to the quantity, or null.
class QtyKeypadDialog extends StatefulWidget {
  const QtyKeypadDialog({super.key, required this.unit, required this.initial, this.title});

  final UnitOfMeasure unit;
  final StockQty initial;
  final String? title;

  static Future<StockQty?> show(
    BuildContext context, {
    required UnitOfMeasure unit,
    required StockQty initial,
    String? title,
  }) => showDialog<StockQty>(
    context: context,
    builder: (_) => QtyKeypadDialog(unit: unit, initial: initial, title: title),
  );

  @override
  State<QtyKeypadDialog> createState() => _QtyKeypadDialogState();
}

class _QtyKeypadDialogState extends State<QtyKeypadDialog> {
  late String _text = widget.initial.format();
  bool _fresh = true; // the first key press replaces the initial value
  String? _error;

  void _digit(String d) => setState(() {
    final base = _fresh ? '' : _text;
    _fresh = false;
    final next = base == '0' ? d : '$base$d';
    final decimals = next.contains('.') ? next.split('.').last.length : 0;
    if (decimals <= 3 && next.replaceAll('.', '').length <= 10) _text = next;
    _error = null;
  });

  void _decimal() => setState(() {
    final base = _fresh ? '0' : _text;
    _fresh = false;
    if (!base.contains('.')) _text = '$base.';
    _error = null;
  });

  void _backspace() => setState(() {
    _fresh = false;
    _text = _text.length <= 1 ? '0' : _text.substring(0, _text.length - 1);
    _error = null;
  });

  void _ok() {
    final error = QtyField.validate(_text, widget.unit);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(StockQty.tryParse(_text));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.title ?? AppStrings.editQuantity),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$_text ${widget.unit.label}',
                key: const ValueKey('qty-display'),
                style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              SizedBox(
                height: 32,
                child: _error == null
                    ? null
                    : Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ),
              NumericKeypad(
                onDigit: _digit,
                onBackspace: _backspace,
                onDecimal: widget.unit.allowsFraction ? _decimal : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text(AppStrings.cancel)),
        FilledButton(
          key: const ValueKey('qty-ok'),
          onPressed: _ok,
          child: const Text(AppStrings.ok),
        ),
      ],
    );
  }
}
