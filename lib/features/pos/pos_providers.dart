import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../data/repositories/sales_models.dart';
import '../../data/services/share_service.dart';

final shareServiceProvider = Provider<ShareService>((ref) => SharePlusShareService());

class PosQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void set(String query) => state = query;
}

final posQueryProvider = NotifierProvider<PosQueryNotifier, String>(PosQueryNotifier.new);

/// Active products only: inactive ones are hidden from the POS (R4.7).
final posProductsProvider = StreamProvider<List<Product>>(
  (ref) => ref
      .watch(appDatabaseProvider)
      .productDao
      .watchProducts(query: ref.watch(posQueryProvider)),
);

final saleProvider = StreamProvider.family<Sale?, int>(
  (ref, id) => ref.watch(salesRepositoryProvider).watchSale(id),
);

/// Rebuilt whenever the sale row changes (payment, cancellation).
final receiptProvider = FutureProvider.family<SaleReceiptData, int>((ref, id) async {
  ref.watch(saleProvider(id));
  return ref.watch(salesRepositoryProvider).receipt(id);
});

final recentSalesProvider = StreamProvider<List<Sale>>(
  (ref) => ref.watch(salesRepositoryProvider).watchRecentSales(),
);

/// Items Sold history for a search text and EAT bounds (null = open), newest
/// first. The screen resolves the period against the clock on every build, so
/// "Today" moves to the new day after midnight instead of reusing a cached range.
final soldItemsProvider = StreamProvider.autoDispose
    .family<List<SoldItem>, ({String search, DateTime? from, DateTime? to})>(
      (ref, filter) => ref
          .watch(salesRepositoryProvider)
          .watchSoldItems(from: filter.from, to: filter.to, search: filter.search),
    );

class CustomerQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void set(String query) => state = query;
}

final customerQueryProvider =
    NotifierProvider<CustomerQueryNotifier, String>(CustomerQueryNotifier.new);

final customerSearchProvider = StreamProvider<List<Customer>>(
  (ref) => ref
      .watch(customerRepositoryProvider)
      .watchCustomers(query: ref.watch(customerQueryProvider)),
);
