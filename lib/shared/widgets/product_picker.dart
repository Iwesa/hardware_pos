import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/kes.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';

final _pickerProductsProvider = StreamProvider.family<List<Product>, String>(
  (ref, query) => ref.watch(appDatabaseProvider).productDao.watchProducts(query: query),
);

/// Bottom sheet listing active products with search. Resolves to the choice.
abstract final class ProductPicker {
  static Future<Product?> show(BuildContext context) => showModalBottomSheet<Product>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const FractionallySizedBox(heightFactor: 0.9, child: _ProductPickerBody()),
  );
}

class _ProductPickerBody extends ConsumerStatefulWidget {
  const _ProductPickerBody();

  @override
  ConsumerState<_ProductPickerBody> createState() => _ProductPickerBodyState();
}

class _ProductPickerBodyState extends ConsumerState<_ProductPickerBody> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(_pickerProductsProvider(_query));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              key: const ValueKey('picker-search'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: AppStrings.searchProducts,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: products.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
              data: (list) => list.isEmpty
                  ? const Center(child: Text(AppStrings.noProducts))
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final p = list[i];
                        final available = p.currentStock - p.reservedStock;
                        return ListTile(
                          key: ValueKey('pick-product-${p.id}'),
                          title: Text(p.name),
                          subtitle: Text(AppStrings.availableLabel(available.format(), p.unit.label)),
                          trailing: Text(formatKes(p.sellingPrice)),
                          onTap: () => Navigator.of(context).pop(p),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
