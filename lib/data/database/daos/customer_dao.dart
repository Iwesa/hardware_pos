import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/customers.dart';

part 'customer_dao.g.dart';

@DriftAccessor(tables: [Customers])
class CustomerDao extends DatabaseAccessor<AppDatabase> with _$CustomerDaoMixin {
  CustomerDao(super.attachedDatabase);
}
