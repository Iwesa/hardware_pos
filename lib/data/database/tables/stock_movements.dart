import 'package:drift/drift.dart';

import '../converters/movement_type_converter.dart';
import '../converters/stock_qty_converter.dart';
import 'products.dart';
import 'shop_users.dart';

/// Append-only stock ledger. Triggers reject UPDATE and DELETE.
///
/// `reference_id` is a sale id for `sale` and `return`, and a reservation id
/// for `reservation_hold` and `reservation_release`.
class StockMovements extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get productId =>
      integer().references(Products, #id, onDelete: KeyAction.restrict)();
  TextColumn get movementType => text().map(const MovementTypeConverter())();
  IntColumn get quantityDelta => integer().map(const StockQtyConverter())();
  IntColumn get referenceId => integer().nullable()();
  TextColumn get reason => text().nullable()();
  IntColumn get recordedBy =>
      integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  DateTimeColumn get createdAt => dateTime()();

  @override
  List<String> get customConstraints => [
    "CHECK (movement_type IN ('sale','restock','adjustment','return','reservation_hold','reservation_release'))",
    'CHECK (quantity_delta <> 0)',
    "CHECK (movement_type NOT IN ('restock','return','reservation_hold') OR quantity_delta > 0)",
    "CHECK (movement_type NOT IN ('sale','reservation_release') OR quantity_delta < 0)",
    "CHECK (movement_type <> 'adjustment' OR (reason IS NOT NULL AND length(trim(reason)) > 0))",
  ];
}
