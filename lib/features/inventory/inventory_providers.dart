import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database/app_database.dart';
import '../../data/providers.dart';

/// Search and filter state of the product list.
@immutable
class ProductFilter {
  const ProductFilter({
    this.query = '',
    this.includeInactive = false,
    this.lowStockOnly = false,
  });

  final String query;
  final bool includeInactive;
  final bool lowStockOnly;

  ProductFilter copyWith({
    String? query,
    bool? includeInactive,
    bool? lowStockOnly,
  }) => ProductFilter(
    query: query ?? this.query,
    includeInactive: includeInactive ?? this.includeInactive,
    lowStockOnly: lowStockOnly ?? this.lowStockOnly,
  );

  @override
  bool operator ==(Object other) =>
      other is ProductFilter &&
      other.query == query &&
      other.includeInactive == includeInactive &&
      other.lowStockOnly == lowStockOnly;

  @override
  int get hashCode => Object.hash(query, includeInactive, lowStockOnly);
}

class ProductFilterNotifier extends Notifier<ProductFilter> {
  @override
  ProductFilter build() => const ProductFilter();

  void setQuery(String query) => state = state.copyWith(query: query);

  void setIncludeInactive(bool value) =>
      state = state.copyWith(includeInactive: value);

  void setLowStockOnly(bool value) => state = state.copyWith(lowStockOnly: value);
}

final productFilterProvider =
    NotifierProvider<ProductFilterNotifier, ProductFilter>(ProductFilterNotifier.new);

/// Products matching the current filter. Updates as stock changes.
final productListProvider = StreamProvider<List<Product>>((ref) {
  final filter = ref.watch(productFilterProvider);
  return ref.watch(appDatabaseProvider).productDao.watchProducts(
    query: filter.query,
    includeInactive: filter.includeInactive,
    lowStockOnly: filter.lowStockOnly,
  );
});

final productProvider = StreamProvider.family<Product?, int>(
  (ref, id) => ref.watch(appDatabaseProvider).productDao.watchById(id),
);

/// Newest movements first. Raise `limit` to load more, 50 at a time (R6.10).
typedef MovementQuery = ({int productId, int limit});

final movementHistoryProvider = StreamProvider.family<List<StockMovement>, MovementQuery>(
  (ref, query) => ref
      .watch(appDatabaseProvider)
      .movementDao
      .watchForProduct(query.productId, limit: query.limit),
);

/// User id to display name, for "recorded by" labels.
final userNamesProvider = StreamProvider<Map<int, String>>(
  (ref) => ref.watch(authRepositoryProvider).watchUsers().map(
    (users) => {for (final u in users) u.id: u.displayName},
  ),
);
