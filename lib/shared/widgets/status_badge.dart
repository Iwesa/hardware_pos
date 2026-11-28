import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/theme/status_colors.dart';

/// A small pill showing a state such as "Low stock" or "Inactive".
class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
  });

  factory StatusBadge.lowStock(BuildContext context) {
    final colors = StatusColors.of(context);
    return StatusBadge(
      label: AppStrings.lowStockBadge,
      background: colors.lowStock,
      foreground: colors.onLowStock,
    );
  }

  factory StatusBadge.inactive(BuildContext context) {
    final colors = StatusColors.of(context);
    return StatusBadge(
      label: AppStrings.inactiveBadge,
      background: colors.cancelled,
      foreground: colors.onCancelled,
    );
  }

  factory StatusBadge.sale(BuildContext context, SaleStatus status) {
    final colors = StatusColors.of(context);
    final (bg, fg) = switch (status) {
      SaleStatus.completed => (colors.completed, colors.onCompleted),
      SaleStatus.partial => (colors.partial, colors.onPartial),
      SaleStatus.credit => (colors.credit, colors.onCredit),
      SaleStatus.cancelled => (colors.cancelled, colors.onCancelled),
    };
    return StatusBadge(
      key: ValueKey('sale-status-${status.name}'),
      label: AppStrings.saleStatusLabel(status),
      background: bg,
      foreground: fg,
    );
  }

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: foreground,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
