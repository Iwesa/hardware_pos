import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/payments.dart';

part 'payment_dao.g.dart';

@DriftAccessor(tables: [Payments])
class PaymentDao extends DatabaseAccessor<AppDatabase> with _$PaymentDaoMixin {
  PaymentDao(super.attachedDatabase);
}
