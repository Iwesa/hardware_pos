import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/kes.dart';
import '../../core/utils/stock_qty.dart';
import '../../shared/widgets/kes_widgets.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../../shared/widgets/qty_keypad_dialog.dart';
import '../auth/owner_approval.dart';
import 'cart.dart';

/// Cart lines: quantity (keypad), price override (Owner PIN) and removal.
class CartScreen extends ConsumerWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    final latest = ref.watch(cartProductsProvider).value ?? const {};
    final problems = cart.stockProblems(latest);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text(AppStrings.cartTitle),
        actions: [
          if (!cart.isEmpty)
            IconButton(
              tooltip: AppStrings.clearCart,
              icon: const Icon(Icons.remove_shopping_cart),
              onPressed: () => ref.read(cartProvider.notifier).clear(),
            ),
        ],
      ),
      body: cart.isEmpty
          ? const Center(child: Text(AppStrings.cartIsEmpty))
          : ListView.separated(
              padding: const EdgeInsets.only(bottom: 16),
              itemCount: cart.lines.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final line = cart.lines[i];
                return _CartLineTile(line: line, available: problems[line.productId]);
              },
            ),
      bottomNavigationBar: cart.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (problems.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          AppStrings.fixStockProblems,
                          style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600),
                        ),
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(AppStrings.totalLabel, style: theme.textTheme.titleLarge),
                        Text(
                          formatKes(cart.total),
                          key: const ValueKey('cart-total'),
                          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    FilledButton(
                      key: const ValueKey('go-checkout'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                      // R7.4: checkout is disabled while any line exceeds stock.
                      onPressed: problems.isEmpty ? () => context.push('/pos/checkout') : null,
                      child: const Text(AppStrings.checkout),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _CartLineTile extends ConsumerWidget {
  const _CartLineTile({required this.line, required this.available});

  final CartLine line;

  /// Set when the quantity exceeds this available stock.
  final StockQty? available;

  Future<void> _editQuantity(BuildContext context, WidgetRef ref) async {
    final qty = await QtyKeypadDialog.show(
      context,
      unit: line.product.unit,
      initial: line.quantity,
      title: line.product.name,
    );
    if (qty == null) return;
    try {
      ref.read(cartProvider.notifier).setQuantity(line.productId, qty);
    } catch (e) {
      if (context.mounted) _snack(context, describeError(e));
    }
  }

  Future<void> _editPrice(BuildContext context, WidgetRef ref) async {
    final price = await showDialog<int>(
      context: context,
      builder: (_) => _PriceDialog(initial: line.unitPrice),
    );
    if (price == null || !context.mounted) return;
    final notifier = ref.read(cartProvider.notifier);
    try {
      if (price == line.product.sellingPrice) {
        notifier.setPrice(line.productId, price);
        return;
      }
      final approval = await OwnerPinDialog.show(context, OwnerAction.priceOverride);
      if (approval == null) return; // cancelled: price unchanged
      notifier.setPrice(line.productId, price, approval: approval);
    } catch (e) {
      if (context.mounted) _snack(context, describeError(e));
    }
  }

  void _snack(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final unit = line.product.unit.label;
    return Padding(
      key: ValueKey('cart-line-${line.productId}'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(line.product.name, style: theme.textTheme.titleMedium)),
              Text(
                formatKes(line.lineTotal),
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          Text(AppStrings.lineSummary(line.quantity.format(), unit, formatKes(line.unitPrice))),
          if (line.isPriceOverride)
            Text(AppStrings.priceOverridden, style: TextStyle(color: theme.colorScheme.tertiary)),
          if (available != null)
            Text(
              AppStrings.overAvailable(available!.format(), unit),
              key: ValueKey('stock-error-${line.productId}'),
              style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600),
            ),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: ValueKey('edit-qty-${line.productId}'),
                onPressed: () => _editQuantity(context, ref),
                icon: const Icon(Icons.dialpad),
                label: const Text(AppStrings.editQuantity),
              ),
              TextButton.icon(
                key: ValueKey('edit-price-${line.productId}'),
                onPressed: () => _editPrice(context, ref),
                icon: const Icon(Icons.sell),
                label: const Text(AppStrings.editPrice),
              ),
              TextButton.icon(
                key: ValueKey('remove-${line.productId}'),
                onPressed: () => ref.read(cartProvider.notifier).remove(line.productId),
                icon: const Icon(Icons.delete_outline),
                label: const Text(AppStrings.removeLine),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PriceDialog extends StatefulWidget {
  const _PriceDialog({required this.initial});

  final int initial;

  @override
  State<_PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends State<_PriceDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _controller = TextEditingController(text: '${widget.initial}');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(AppStrings.editPrice),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            KesField(controller: _controller, label: AppStrings.priceLabel),
            const SizedBox(height: 8),
            const Text(AppStrings.priceChangeNote),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text(AppStrings.cancel)),
        FilledButton(
          key: const ValueKey('price-ok'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.of(context).pop(KesField.parse(_controller.text));
          },
          child: const Text(AppStrings.ok),
        ),
      ],
    );
  }
}
