import 'package:drift/drift.dart';

import '../../../core/constants/units.dart';
import '../../../core/utils/eat_clock.dart';
import '../../../core/utils/stock_qty.dart';
import '../../repositories/sales_models.dart';
import '../app_database.dart';
import '../tables/sales.dart';

part 'sale_dao.g.dart';

@DriftAccessor(tables: [Sales, SaleItems])
class SaleDao extends DatabaseAccessor<AppDatabase> with _$SaleDaoMixin {
  SaleDao(super.attachedDatabase);

  /// Width of the zero-padded daily sequence. Longer sequences still work.
  static const int sequenceWidth = 4;

  /// `S-YYYYMMDD-` for the EAT day of [instant].
  static String prefixFor(DateTime instant) => 'S-${EatTime.dateKey(instant)}-';

  /// Parses the sequence from a sale number with `split('-').last`, so
  /// suffixes past 9999 (`S-20261128-10000`) parse correctly.
  static int sequenceOf(String saleNumber) =>
      int.parse(saleNumber.split('-').last);

  static String formatSaleNumber(String prefix, int sequence) =>
      '$prefix${sequence.toString().padLeft(sequenceWidth, '0')}';

  /// Next unused sale number for the EAT day of [now].
  ///
  /// Must run inside the checkout transaction so the read and the insert are
  /// atomic. Ordering by length first makes the longest (largest) suffix win,
  /// because plain string ordering would put `10000` before `9999`.
  Future<String> nextSaleNumber(DateTime now) async {
    final prefix = prefixFor(now);
    final row = await customSelect(
      'SELECT sale_number FROM sales WHERE sale_number LIKE ?1 '
      'ORDER BY length(sale_number) DESC, sale_number DESC LIMIT 1',
      variables: [Variable<String>('$prefix%')],
      readsFrom: {sales},
    ).getSingleOrNull();
    final last = row?.read<String>('sale_number');
    final next = last == null ? 1 : sequenceOf(last) + 1;
    return formatSaleNumber(prefix, next);
  }

  Future<int> insertSale(SalesCompanion sale) => into(sales).insert(sale);

  Future<int> insertItem(SaleItemsCompanion item) => into(saleItems).insert(item);

  Future<Sale?> byId(int id) =>
      (select(sales)..where((s) => s.id.equals(id))).getSingleOrNull();

  Stream<Sale?> watchById(int id) =>
      (select(sales)..where((s) => s.id.equals(id))).watchSingleOrNull();

  /// Items in ascending product id order (the stock lock order).
  Future<List<SaleItem>> itemsForSale(int saleId) =>
      (select(saleItems)
            ..where((i) => i.saleId.equals(saleId))
            ..orderBy([(i) => OrderingTerm.asc(i.productId)]))
          .get();

  Future<void> updateSale(int id, SalesCompanion changes) =>
      (update(sales)..where((s) => s.id.equals(id))).write(changes);

  /// Newest first.
  Stream<List<Sale>> watchRecent({int limit = 100}) =>
      (select(sales)
            ..orderBy([
              (s) => OrderingTerm.desc(s.saleDate),
              (s) => OrderingTerm.desc(s.id),
            ])
            ..limit(limit))
          .watch();

  /// Open sales of one customer, oldest first (R14.1).
  ///
  /// The statuses are literals, not bound variables, so SQLite can prove the
  /// partial index `idx_sales_open_fifo ... WHERE status IN ('credit','partial')`
  /// applies and read the rows already in FIFO order without a sort.
  static const String openSalesFifoSql =
      'SELECT * FROM sales '
      "WHERE customer_id = ?1 AND status IN ('credit','partial') "
      'ORDER BY sale_date, id';

  Stream<List<Sale>> watchOpenSalesForCustomer(int customerId) => customSelect(
    openSalesFifoSql,
    variables: [Variable<int>(customerId)],
    readsFrom: {sales},
  ).watch().map((rows) => [for (final r in rows) sales.map(r.data)]);

  Future<Sale?> byReservationId(int reservationId) =>
      (select(sales)..where((s) => s.reservationId.equals(reservationId))).getSingleOrNull();

  /// Open (credit or partial) sales of a customer, oldest first
  /// (`ORDER BY sale_date, id`, served by `idx_sales_open_fifo`).
  Future<List<Sale>> openSalesForCustomer(int customerId) async {
    final rows = await customSelect(
      openSalesFifoSql,
      variables: [Variable<int>(customerId)],
      readsFrom: {sales},
    ).get();
    return [for (final r in rows) sales.map(r.data)];
  }

  /// Lines of non-cancelled sales, newest first (s.created_at DESC, si.id DESC).
  /// [from] is inclusive and [to] exclusive, on sale_date (EAT midnights as UTC
  /// instants); either may be null. The search matches the product name anywhere
  /// in it. Adjusted-only keeps lines sold at a price other than the catalog price.
  static const String soldItemsSql =
      'SELECT si.id AS item_id, si.sale_id, si.quantity, si.unit_price, '
      'si.original_unit_price, si.line_total, s.sale_number, s.sale_date, '
      'p.name AS product_name, p.unit AS unit, c.name AS customer_name '
      'FROM sale_items si '
      'JOIN sales s ON s.id = si.sale_id '
      'JOIN products p ON p.id = si.product_id '
      'LEFT JOIN customers c ON c.id = s.customer_id '
      "WHERE s.status <> 'cancelled' "
      'AND (?1 IS NULL OR s.sale_date >= ?1) '
      'AND (?2 IS NULL OR s.sale_date < ?2) '
      "AND (?3 = '' OR p.name LIKE ?4 ESCAPE '\\') "
      'AND (?5 = 0 OR si.unit_price <> si.original_unit_price) '
      'ORDER BY s.created_at DESC, si.id DESC';

  /// Escapes %, _ and \ so a search for 50% matches those characters.
  static String likePattern(String search) =>
      '%${search.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';

  ({String sql, List<Variable> variables}) _soldItemsQuery({
    DateTime? from,
    DateTime? to,
    String search = '',
    bool adjustedOnly = false,
  }) {
    final term = search.trim();
    return (
      sql: soldItemsSql,
      variables: [
        Variable<DateTime>(from),
        Variable<DateTime>(to),
        Variable<String>(term),
        Variable<String>(likePattern(term)),
        Variable<int>(adjustedOnly ? 1 : 0),
      ],
    );
  }

  SoldItem _soldItem(QueryRow r) => SoldItem(
    itemId: r.read<int>('item_id'),
    saleId: r.read<int>('sale_id'),
    saleNumber: r.read<String>('sale_number'),
    saleDate: DateTime.fromMillisecondsSinceEpoch(r.read<int>('sale_date') * 1000, isUtc: true),
    productName: r.read<String>('product_name'),
    unit: UnitOfMeasure.values.byName(r.read<String>('unit')),
    quantity: StockQty.fromThousandths(r.read<int>('quantity')),
    unitPrice: r.read<int>('unit_price'),
    originalUnitPrice: r.read<int>('original_unit_price'),
    lineTotal: r.read<int>('line_total'),
    customerName: r.readNullable<String>('customer_name'),
  );

  Set<TableInfo> get _soldItemsTables => {
    sales,
    saleItems,
    attachedDatabase.products,
    attachedDatabase.customers,
  };

  Stream<List<SoldItem>> watchSoldItems({
    DateTime? from,
    DateTime? to,
    String search = '',
    bool adjustedOnly = false,
  }) {
    final q = _soldItemsQuery(from: from, to: to, search: search, adjustedOnly: adjustedOnly);
    return customSelect(q.sql, variables: q.variables, readsFrom: _soldItemsTables)
        .watch()
        .map((rows) => [for (final r in rows) _soldItem(r)]);
  }

  Future<List<SoldItem>> soldItems({
    DateTime? from,
    DateTime? to,
    String search = '',
    bool adjustedOnly = false,
  }) async {
    final q = _soldItemsQuery(from: from, to: to, search: search, adjustedOnly: adjustedOnly);
    final rows = await customSelect(q.sql, variables: q.variables, readsFrom: _soldItemsTables).get();
    return [for (final r in rows) _soldItem(r)];
  }
}
