import 'package:drift/drift.dart';

import '../../../core/utils/eat_clock.dart';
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
}
