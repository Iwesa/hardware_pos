import 'package:drift/drift.dart';

import '../../../core/utils/stock_qty.dart';
import '../app_database.dart';
import '../tables/products.dart';

part 'product_dao.g.dart';

@DriftAccessor(tables: [Products])
class ProductDao extends DatabaseAccessor<AppDatabase> with _$ProductDaoMixin {
  ProductDao(super.attachedDatabase);

  Future<Product?> byId(int id) =>
      (select(products)..where((p) => p.id.equals(id))).getSingleOrNull();

  Stream<Product?> watchById(int id) =>
      (select(products)..where((p) => p.id.equals(id))).watchSingleOrNull();

  /// Products matching [query] (name or category, case-insensitive substring).
  /// Inactive products are hidden unless [includeInactive].
  /// With [lowStockOnly], only active products with
  /// `available_stock <= min_stock_level`.
  Stream<List<Product>> watchProducts({
    String query = '',
    bool includeInactive = false,
    bool lowStockOnly = false,
  }) {
    final q = query.trim();
    final statement = select(products);
    statement.where((p) {
      Expression<bool> condition = const Constant(true);
      if (!includeInactive || lowStockOnly) {
        condition = condition & p.isActive.equals(true);
      }
      if (lowStockOnly) {
        condition = condition &
            CustomExpression<bool>(
              'current_stock - reserved_stock <= min_stock_level',
            );
      }
      if (q.isNotEmpty) {
        final pattern = '%${_escapeLike(q)}%';
        condition = condition &
            (p.name.like(pattern, escapeChar: r'\') |
                p.category.like(pattern, escapeChar: r'\'));
      }
      return condition;
    });
    statement.orderBy([
      (p) => OrderingTerm(expression: p.isActive, mode: OrderingMode.desc),
      (p) => OrderingTerm(expression: p.name.collate(Collate.noCase)),
    ]);
    return statement.watch();
  }

  /// An active product with this name (case-insensitive), optionally ignoring one id.
  Future<Product?> findActiveByName(String name, {int? excludeId}) {
    final statement = select(products)
      ..where((p) {
        var condition = p.isActive.equals(true) &
            p.name.lower().equals(name.trim().toLowerCase());
        if (excludeId != null) condition = condition & p.id.equals(excludeId).not();
        return condition;
      });
    return statement.getSingleOrNull();
  }

  Future<int> insertProduct(ProductsCompanion product) =>
      into(products).insert(product);

  Future<void> updateProduct(int id, ProductsCompanion changes) =>
      (update(products)..where((p) => p.id.equals(id))).write(changes);

  Stream<List<Product>> watchByIds(Iterable<int> ids) {
    final list = ids.toList();
    if (list.isEmpty) return Stream.value(const []);
    return (select(products)..where((p) => p.id.isIn(list))).watch();
  }

  Future<List<Product>> byIds(Iterable<int> ids) {
    final list = ids.toList();
    if (list.isEmpty) return Future.value(const []);
    return (select(products)..where((p) => p.id.isIn(list))).get();
  }

  /// Sells [quantity] from an active product's available stock in one
  /// statement: `current_stock - reserved_stock >= quantity` is checked and
  /// applied atomically. Returns 0 when there is not enough available stock.
  Future<int> guardedDecreaseAvailable(int productId, StockQty quantity) {
    return customUpdate(
      'UPDATE products SET current_stock = current_stock - ?1 '
      'WHERE id = ?2 AND is_active = 1 AND current_stock - reserved_stock >= ?1',
      variables: [
        Variable<int>(quantity.thousandths),
        Variable<int>(productId),
      ],
      updates: {products},
      updateKind: UpdateKind.update,
    );
  }

  /// Holds [quantity] of an active product's available stock (R11.2).
  /// Returns 0 when there is not enough available stock.
  Future<int> guardedIncreaseReserved(int productId, StockQty quantity) => customUpdate(
    'UPDATE products SET reserved_stock = reserved_stock + ?1 '
    'WHERE id = ?2 AND is_active = 1 AND current_stock - reserved_stock >= ?1',
    variables: [Variable<int>(quantity.thousandths), Variable<int>(productId)],
    updates: {products},
    updateKind: UpdateKind.update,
  );

  /// Gives held stock back to available stock (cancel or expire).
  Future<int> releaseReserved(int productId, StockQty quantity) => customUpdate(
    'UPDATE products SET reserved_stock = reserved_stock - ?1 '
    'WHERE id = ?2 AND reserved_stock >= ?1',
    variables: [Variable<int>(quantity.thousandths), Variable<int>(productId)],
    updates: {products},
    updateKind: UpdateKind.update,
  );

  /// Sells held stock: lowers `reserved_stock` and `current_stock` together in
  /// one statement, so `CHECK (reserved_stock <= current_stock)` only ever
  /// sees the final values and `available_stock` does not change (R12.8).
  Future<int> releaseAndSell(int productId, StockQty quantity) => customUpdate(
    'UPDATE products SET reserved_stock = reserved_stock - ?1, '
    'current_stock = current_stock - ?1 '
    'WHERE id = ?2 AND reserved_stock >= ?1 AND current_stock >= ?1',
    variables: [Variable<int>(quantity.thousandths), Variable<int>(productId)],
    updates: {products},
    updateKind: UpdateKind.update,
  );

  /// Adds [delta] (which may be negative) to `current_stock`, refusing any
  /// change that would drop it below `reserved_stock`.
  /// Returns the number of rows changed: 0 means the guard refused.
  Future<int> applyCurrentDelta(int productId, StockQty delta) {
    return customUpdate(
      'UPDATE products SET current_stock = current_stock + ?1 '
      'WHERE id = ?2 AND current_stock + ?1 >= reserved_stock',
      variables: [
        Variable<int>(delta.thousandths),
        Variable<int>(productId),
      ],
      updates: {products},
      updateKind: UpdateKind.update,
    );
  }

  static String _escapeLike(String input) => input
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');
}
