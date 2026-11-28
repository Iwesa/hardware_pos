import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/kes.dart';
import '../../data/database/app_database.dart';
import '../../shared/widgets/status_badge.dart';
import 'inventory_providers.dart';

/// True when the product should show a low-stock alert (R4.11).
bool isLowStock(Product p) =>
    p.isActive && (p.currentStock - p.reservedStock) <= p.minStockLevel;

class InventoryScreen extends ConsumerWidget {
  const InventoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(productFilterProvider);
    final notifier = ref.read(productFilterProvider.notifier);
    final products = ref.watch(productListProvider);

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.inventoryTitle)),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('add-product'),
        onPressed: () => context.push('/inventory/new'),
        icon: const Icon(Icons.add),
        label: const Text(AppStrings.addProduct),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: TextField(
              key: const ValueKey('product-search'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: AppStrings.searchProducts,
              ),
              onChanged: notifier.setQuery,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  label: const Text(AppStrings.lowStockFilter),
                  selected: filter.lowStockOnly,
                  onSelected: notifier.setLowStockOnly,
                ),
                FilterChip(
                  label: const Text(AppStrings.showInactive),
                  selected: filter.includeInactive,
                  onSelected: notifier.setIncludeInactive,
                ),
              ],
            ),
          ),
          Expanded(
            child: products.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
              data: (list) => list.isEmpty
                  ? const Center(child: Text(AppStrings.noProducts))
                  : ListView.separated(
                      padding: const EdgeInsets.only(bottom: 96),
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) => _ProductTile(product: list[i]),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final available = product.currentStock - product.reservedStock;
    final subtitle = [
      if (product.category != null) product.category!,
      '${formatKes(product.sellingPrice)} / ${product.unit.label}',
    ].join(' · ');
    return ListTile(
      key: ValueKey('product-${product.id}'),
      minVerticalPadding: 8,
      title: Text(product.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitle),
          if (isLowStock(product) || !product.isActive)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                children: [
                  if (isLowStock(product)) StatusBadge.lowStock(context),
                  if (!product.isActive) StatusBadge.inactive(context),
                ],
              ),
            ),
        ],
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            available.format(),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(product.unit.label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      onTap: () => context.push('/inventory/${product.id}'),
    );
  }
}
