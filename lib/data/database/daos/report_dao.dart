import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/payments.dart';
import '../tables/sales.dart';

part 'report_dao.g.dart';

@DriftAccessor(tables: [Sales, SaleItems, Payments])
class ReportDao extends DatabaseAccessor<AppDatabase> with _$ReportDaoMixin {
  ReportDao(super.attachedDatabase);
}
