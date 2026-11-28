import 'package:drift/drift.dart';

import '../../../core/constants/units.dart';
import '../converters/stock_qty_converter.dart';

/// `available_stock = current_stock - reserved_stock` (derived, never stored).
class Products extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  TextColumn get category => text().nullable()();
  TextColumn get unit => textEnum<UnitOfMeasure>()();
  IntColumn get costPrice => integer()();
  IntColumn get sellingPrice => integer()();
  IntColumn get currentStock => integer().map(const StockQtyConverter())();
  IntColumn get reservedStock => integer().map(const StockQtyConverter())();
  IntColumn get minStockLevel => integer().map(const StockQtyConverter())();
  TextColumn get notes => text().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  @override
  List<String> get customConstraints => [
    "CHECK (unit IN ('pcs','kg','bag','m','litre','pair'))",
    'CHECK (length(trim(name)) > 0)',
    'CHECK (cost_price >= 0)',
    'CHECK (selling_price > 0)',
    'CHECK (current_stock >= 0)',
    'CHECK (reserved_stock >= 0)',
    'CHECK (reserved_stock <= current_stock)',
    'CHECK (min_stock_level >= 0)',
  ];
}
