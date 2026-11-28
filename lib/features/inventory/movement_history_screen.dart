import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/eat_clock.dart';
import '../../data/database/app_database.dart';
import 'inventory_providers.dart';

/// Stock ledger for one product, newest first, 50 rows at a time (R6.10).
class MovementHistoryScreen extends ConsumerStatefulWidget {
  const MovementHistoryScreen({super.key, required this.productId});

  final int productId;

  static const int pageSize = 50;

  @override
  ConsumerState<MovementHistoryScreen> createState() => _MovementHistoryScreenState();
}

class _MovementHistoryScreenState extends ConsumerState<MovementHistoryScreen> {
  int _limit = MovementHistoryScreen.pageSize;

  @override
  Widget build(BuildContext context) {
    final product = ref.watch(productProvider(widget.productId)).value;
    final movements = ref.watch(
      movementHistoryProvider((productId: widget.productId, limit: _limit)),
    );
    final names = ref.watch(userNamesProvider).value ?? const <int, String>{};
    final unit = product?.unit.label ?? '';

    return Scaffold(
      appBar: AppBar(title: Text(product?.name ?? AppStrings.stockHistory)),
      body: movements.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
        data: (list) {
          if (list.isEmpty) return const Center(child: Text(AppStrings.noMovements));
          final mayHaveMore = list.length >= _limit;
          return ListView.separated(
            itemCount: list.length + (mayHaveMore ? 1 : 0),
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              if (i == list.length) {
                return Padding(
                  padding: const EdgeInsets.all(12),
                  child: OutlinedButton(
                    onPressed: () =>
                        setState(() => _limit += MovementHistoryScreen.pageSize),
                    child: const Text(AppStrings.loadMore),
                  ),
                );
              }
              return _MovementTile(movement: list[i], unit: unit, names: names);
            },
          );
        },
      ),
    );
  }
}

class _MovementTile extends StatelessWidget {
  const _MovementTile({required this.movement, required this.unit, required this.names});

  final StockMovement movement;
  final String unit;
  final Map<int, String> names;

  @override
  Widget build(BuildContext context) {
    final delta = movement.quantityDelta;
    final sign = delta.isPositive ? '+' : '';
    final who = names[movement.recordedBy] ?? AppStrings.unknownUser;
    final when = EatTime.formatDateTime(movement.createdAt);
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      title: Text(AppStrings.movementLabel(movement.movementType)),
      subtitle: Text(
        [
          if (movement.reason != null) movement.reason!,
          AppStrings.recordedByAt(who, when),
        ].join('\n'),
      ),
      isThreeLine: movement.reason != null,
      trailing: Text(
        '$sign${delta.format()} $unit',
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: delta.isNegative ? scheme.error : scheme.primary,
        ),
      ),
    );
  }
}
