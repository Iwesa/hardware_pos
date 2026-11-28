import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../data/database/app_database.dart';
import '../../shared/widgets/kes_widgets.dart';
import '../../shared/widgets/status_badge.dart';
import 'inventory_providers.dart';
import 'inventory_screen.dart';
import 'stock_sheets.dart';

class ProductDetailScreen extends ConsumerWidget {
  const ProductDetailScreen({super.key, required this.productId});

  final int productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final product = ref.watch(productProvider(productId));
    return Scaffold(
      appBar: AppBar(
        title: const Text(AppStrings.productTitle),
        actions: [
          IconButton(
            tooltip: AppStrings.edit,
            icon: const Icon(Icons.edit),
            onPressed: () => context.push('/inventory/$productId/edit'),
          ),
        ],
      ),
      body: product.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
        data: (p) => p == null
            ? const Center(child: Text(AppStrings.noProducts))
            : _Body(product: p),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final available = product.currentStock - product.reservedStock;
    final unit = product.unit.label;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(product.name, style: theme.textTheme.headlineSmall),
        if (product.category != null) Text(product.category!),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          children: [
            if (isLowStock(product)) StatusBadge.lowStock(context),
            if (!product.isActive) StatusBadge.inactive(context),
          ],
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _Stat(AppStrings.availableTitle, '${available.format()} $unit', emphasize: true),
                _Stat(AppStrings.onHand, '${product.currentStock.format()} $unit'),
                _Stat(AppStrings.reservedLabel, '${product.reservedStock.format()} $unit'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              ListTile(
                title: const Text(AppStrings.sellingPriceLabel),
                trailing: KesText(product.sellingPrice),
              ),
              ListTile(
                title: const Text(AppStrings.costPriceLabel),
                trailing: KesText(product.costPrice),
              ),
              ListTile(
                title: const Text(AppStrings.minLevelLabel),
                trailing: Text('${product.minStockLevel.format()} $unit'),
              ),
              if (product.notes != null)
                ListTile(
                  title: const Text(AppStrings.notesLabel),
                  subtitle: Text(product.notes!),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('restock'),
                onPressed: () async {
                  final done = await showRestockSheet(context, product);
                  if (done && context.mounted) _snack(context, AppStrings.restockDone);
                },
                icon: const Icon(Icons.add_box),
                label: const Text(AppStrings.restock),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('adjust'),
                onPressed: () async {
                  final done = await showAdjustmentSheet(context, product);
                  if (done && context.mounted) _snack(context, AppStrings.adjustmentDone);
                },
                icon: const Icon(Icons.tune),
                label: const Text(AppStrings.adjustStock),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => context.push('/inventory/${product.id}/movements'),
          icon: const Icon(Icons.history),
          label: const Text(AppStrings.stockHistory),
        ),
      ],
    );
  }

  void _snack(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {this.emphasize = false});

  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        const SizedBox(height: 4),
        Text(
          value,
          style: (emphasize ? theme.textTheme.titleLarge : theme.textTheme.titleMedium)
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}
