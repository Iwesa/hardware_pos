import 'package:material_ui/material_ui.dart';

/// Semantic colors for sale, reservation and stock states.
/// Each pair is a container background plus a high-contrast foreground.
@immutable
class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({
    required this.completed,
    required this.onCompleted,
    required this.partial,
    required this.onPartial,
    required this.credit,
    required this.onCredit,
    required this.cancelled,
    required this.onCancelled,
    required this.lowStock,
    required this.onLowStock,
  });

  final Color completed;
  final Color onCompleted;
  final Color partial;
  final Color onPartial;
  final Color credit;
  final Color onCredit;
  final Color cancelled;
  final Color onCancelled;
  final Color lowStock;
  final Color onLowStock;

  static const StatusColors light = StatusColors(
    completed: Color(0xFFB9F6CA),
    onCompleted: Color(0xFF00330F),
    partial: Color(0xFFFFE082),
    onPartial: Color(0xFF3B2A00),
    credit: Color(0xFFFFCCBC),
    onCredit: Color(0xFF4A1500),
    cancelled: Color(0xFFCFD8DC),
    onCancelled: Color(0xFF1C2529),
    lowStock: Color(0xFFFFCDD2),
    onLowStock: Color(0xFF5F0010),
  );

  static const StatusColors dark = StatusColors(
    completed: Color(0xFF1B5E20),
    onCompleted: Color(0xFFE8F5E9),
    partial: Color(0xFF8D6E00),
    onPartial: Color(0xFFFFF8E1),
    credit: Color(0xFF8A3A12),
    onCredit: Color(0xFFFFF1EB),
    cancelled: Color(0xFF455A64),
    onCancelled: Color(0xFFECEFF1),
    lowStock: Color(0xFF9F1D2B),
    onLowStock: Color(0xFFFFEBEE),
  );

  /// Falls back to the light palette if the theme has no extension.
  static StatusColors of(BuildContext context) =>
      Theme.of(context).extension<StatusColors>() ?? light;

  @override
  StatusColors copyWith({
    Color? completed,
    Color? onCompleted,
    Color? partial,
    Color? onPartial,
    Color? credit,
    Color? onCredit,
    Color? cancelled,
    Color? onCancelled,
    Color? lowStock,
    Color? onLowStock,
  }) {
    return StatusColors(
      completed: completed ?? this.completed,
      onCompleted: onCompleted ?? this.onCompleted,
      partial: partial ?? this.partial,
      onPartial: onPartial ?? this.onPartial,
      credit: credit ?? this.credit,
      onCredit: onCredit ?? this.onCredit,
      cancelled: cancelled ?? this.cancelled,
      onCancelled: onCancelled ?? this.onCancelled,
      lowStock: lowStock ?? this.lowStock,
      onLowStock: onLowStock ?? this.onLowStock,
    );
  }

  @override
  StatusColors lerp(ThemeExtension<StatusColors>? other, double t) {
    if (other is! StatusColors) return this;
    return StatusColors(
      completed: Color.lerp(completed, other.completed, t)!,
      onCompleted: Color.lerp(onCompleted, other.onCompleted, t)!,
      partial: Color.lerp(partial, other.partial, t)!,
      onPartial: Color.lerp(onPartial, other.onPartial, t)!,
      credit: Color.lerp(credit, other.credit, t)!,
      onCredit: Color.lerp(onCredit, other.onCredit, t)!,
      cancelled: Color.lerp(cancelled, other.cancelled, t)!,
      onCancelled: Color.lerp(onCancelled, other.onCancelled, t)!,
      lowStock: Color.lerp(lowStock, other.lowStock, t)!,
      onLowStock: Color.lerp(onLowStock, other.onLowStock, t)!,
    );
  }
}
