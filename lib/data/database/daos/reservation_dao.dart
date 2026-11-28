import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/reservations.dart';

part 'reservation_dao.g.dart';

@DriftAccessor(tables: [Reservations, ReservationItems])
class ReservationDao extends DatabaseAccessor<AppDatabase> with _$ReservationDaoMixin {
  ReservationDao(super.attachedDatabase);
}
