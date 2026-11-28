import 'package:material_ui/material_ui.dart';

/// A label on the left and an amount on the right that never overflows: the
/// label wraps and the amount scales down at large system font sizes (R21.6).
class AmountRow extends StatelessWidget {
  const AmountRow({
    super.key,
    required this.label,
    required this.amount,
    this.amountKey,
    this.style,
    this.bold = true,
  });

  final String label;
  final String amount;
  final Key? amountKey;
  final TextStyle? style;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final base = style ?? Theme.of(context).textTheme.titleMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: Text(label, style: base)),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                amount,
                key: amountKey,
                style: bold ? base?.copyWith(fontWeight: FontWeight.w700) : base,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
