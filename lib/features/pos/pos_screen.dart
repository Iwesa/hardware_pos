import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/kes.dart';
import '../../data/database/app_database.dart';
import 'cart.dart';
import 'pos_providers.dart';

/// Product picker. Tapping a product adds it to the cart (R7.1).
class PosScreen extends ConsumerWidget {
  const PosScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = ref.watch(posProductsProvider);
    final cart = ref.watch(cartProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(AppStrings.posTitle),
        actions: [
          IconButton(
            tooltip: AppStrings.recentSales,
            icon: const Icon(Icons.receipt_long),
            onPressed: () => context.push('/sales'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              key: const ValueKey('pos-search'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: AppStrings.searchProducts,
              ),
              onChanged: ref.read(posQueryProvider.notifier).set,
            ),
          ),
          Expanded(
            child: products.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
              data: (list) => list.isEmpty
                  ? const Center(child: Text(AppStrings.noProducts))
                  : ListView.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) =>
                          _PosProductTile(product: list[i], inCart: cart.lineFor(list[i].id)),
                    ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: cart.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: FilledButton.icon(
                  key: const ValueKey('view-cart'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: () => context.push('/pos/cart'),
                  icon: const Icon(Icons.shopping_cart),
                  label: Text(
                    '${AppStrings.viewCart}: '
                    '${AppStrings.cartSummary(cart.lines.length, formatKes(cart.total))}',
                  ),
                ),
              ),
            ),
    );
  }
}

class _PosProductTile extends ConsumerWidget {
  const _PosProductTile({required this.product, required this.inCart});

  final Product product;
  final CartLine? inCart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final available = product.currentStock - product.reservedStock;
    final theme = Theme.of(context);
    final soldOut = !available.isPositive;
    return ListTile(
      key: ValueKey('pos-product-${product.id}'),
      title: Text(product.name),
      subtitle: Text(
        soldOut
            ? AppStrings.outOfStock
            : AppStrings.availableLabel(available.format(), product.unit.label),
        style: soldOut ? TextStyle(color: theme.colorScheme.error) : null,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            formatKes(product.sellingPrice),
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          if (inCart != null)
            Text(
              '${inCart!.quantity.format()} ${product.unit.label}',
              style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w700),
            ),
        ],
      ),
      onTap: () => ref.read(cartProvider.notifier).add(product),
    );
  }
}
