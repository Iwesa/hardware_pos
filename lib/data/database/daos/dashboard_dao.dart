import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/payments.dart';
import '../tables/products.dart';
import '../tables/reservations.dart';
import '../tables/sales.dart';

part 'dashboard_dao.g.dart';

@DriftAccessor(tables: [Sales, Payments, Products, Reservations])
class DashboardDao extends DatabaseAccessor<AppDatabase> with _$DashboardDaoMixin {
  DashboardDao(super.attachedDatabase);
}
