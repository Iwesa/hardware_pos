import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/stock_movements.dart';

part 'movement_dao.g.dart';

@DriftAccessor(tables: [StockMovements])
class MovementDao extends DatabaseAccessor<AppDatabase> with _$MovementDaoMixin {
  MovementDao(super.attachedDatabase);
}
