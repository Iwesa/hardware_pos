import 'package:drift/drift.dart';

import '../../../core/utils/stock_qty.dart';
import '../app_database.dart';
import '../tables/stock_movements.dart';

part 'movement_dao.g.dart';

/// A product whose stored stock disagrees with the sum of its ledger rows.
final class LedgerMismatch {
  const LedgerMismatch({
    required this.productId,
    required this.storedCurrent,
    required this.ledgerCurrent,
    required this.storedReserved,
    required this.ledgerReserved,
  });

  final int productId;
  final StockQty storedCurrent;
  final StockQty ledgerCurrent;
  final StockQty storedReserved;
  final StockQty ledgerReserved;

  @override
  String toString() =>
      'LedgerMismatch(product $productId, current ${storedCurrent.format()} '
      'vs ledger ${ledgerCurrent.format()}, reserved ${storedReserved.format()} '
      'vs ledger ${ledgerReserved.format()})';
}

@DriftAccessor(tables: [StockMovements])
class MovementDao extends DatabaseAccessor<AppDatabase>
    with _$MovementDaoMixin {
  MovementDao(super.attachedDatabase);

  /// The ledger is append-only: there is deliberately no update or delete here.
  Future<int> insertMovement(StockMovementsCompanion movement) =>
      into(stockMovements).insert(movement);

  Stream<List<StockMovement>> watchForProduct(int productId, {int limit = 50}) {
    return (select(stockMovements)
          ..where((m) => m.productId.equals(productId))
          ..orderBy([
            (m) => OrderingTerm.desc(m.createdAt),
            (m) => OrderingTerm.desc(m.id),
          ])
          ..limit(limit))
        .watch();
  }

  Future<List<StockMovement>> pageForProduct(
    int productId, {
    int limit = 50,
    int offset = 0,
  }) {
    return (select(stockMovements)
          ..where((m) => m.productId.equals(productId))
          ..orderBy([
            (m) => OrderingTerm.desc(m.createdAt),
            (m) => OrderingTerm.desc(m.id),
          ])
          ..limit(limit, offset: offset))
        .get();
  }

  Future<bool> hasMovements(int productId) async {
    final row = await customSelect(
      'SELECT 1 AS present FROM stock_movements WHERE product_id = ?1 LIMIT 1',
      variables: [Variable<int>(productId)],
      readsFrom: {stockMovements},
    ).getSingleOrNull();
    return row != null;
  }

  /// Products whose stored `current_stock` or `reserved_stock` differs from
  /// the sum of ledger deltas (R6.5).
  Future<List<LedgerMismatch>> ledgerMismatches() async {
    final rows = await customSelect(
      'SELECT p.id AS id, p.current_stock AS current_stock, '
      'p.reserved_stock AS reserved_stock, '
      "COALESCE(SUM(CASE WHEN m.movement_type IN ('sale','restock','adjustment','return') "
      'THEN m.quantity_delta END), 0) AS ledger_current, '
      "COALESCE(SUM(CASE WHEN m.movement_type IN ('reservation_hold','reservation_release') "
      'THEN m.quantity_delta END), 0) AS ledger_reserved '
      'FROM products p LEFT JOIN stock_movements m ON m.product_id = p.id '
      'GROUP BY p.id '
      'HAVING p.current_stock <> ledger_current OR p.reserved_stock <> ledger_reserved '
      'ORDER BY p.id',
      readsFrom: {stockMovements, attachedDatabase.products},
    ).get();
    StockQty qty(QueryRow row, String column) =>
        StockQty.fromThousandths(row.read<int>(column));
    return [
      for (final row in rows)
        LedgerMismatch(
          productId: row.read<int>('id'),
          storedCurrent: qty(row, 'current_stock'),
          ledgerCurrent: qty(row, 'ledger_current'),
          storedReserved: qty(row, 'reserved_stock'),
          ledgerReserved: qty(row, 'ledger_reserved'),
        ),
    ];
  }
}
