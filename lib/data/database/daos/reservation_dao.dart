import 'package:drift/drift.dart';

import '../../../core/constants/domain_enums.dart';
import '../app_database.dart';
import '../tables/reservations.dart';

part 'reservation_dao.g.dart';

@DriftAccessor(tables: [Reservations, ReservationItems])
class ReservationDao extends DatabaseAccessor<AppDatabase> with _$ReservationDaoMixin {
  ReservationDao(super.attachedDatabase);

  Future<int> insertReservation(ReservationsCompanion reservation) =>
      into(reservations).insert(reservation);

  Future<int> insertItem(ReservationItemsCompanion item) =>
      into(reservationItems).insert(item);

  Future<Reservation?> byId(int id) =>
      (select(reservations)..where((r) => r.id.equals(id))).getSingleOrNull();

  Stream<Reservation?> watchById(int id) =>
      (select(reservations)..where((r) => r.id.equals(id))).watchSingleOrNull();

  /// Items in ascending product id order (the stock lock order).
  Future<List<ReservationItem>> itemsFor(int reservationId) =>
      (select(reservationItems)
            ..where((i) => i.reservationId.equals(reservationId))
            ..orderBy([(i) => OrderingTerm.asc(i.productId)]))
          .get();

  Future<void> updateReservation(int id, ReservationsCompanion changes) =>
      (update(reservations)..where((r) => r.id.equals(id))).write(changes);

  /// Active holds whose expected collection date is before [cutoff].
  /// Holds without a date are never returned (R13.3).
  Future<List<Reservation>> overdueActive(DateTime cutoff) =>
      (select(reservations)
            ..where(
              (r) =>
                  r.status.equalsValue(ReservationStatus.active) &
                  r.expectedCollectionDate.isNotNull() &
                  r.expectedCollectionDate.isSmallerThanValue(cutoff),
            )
            ..orderBy([(r) => OrderingTerm.asc(r.id)]))
          .get();

  /// Newest first, optionally limited to [statuses].
  Stream<List<Reservation>> watchReservations({Set<ReservationStatus>? statuses, int limit = 200}) {
    final statement = select(reservations);
    if (statuses != null && statuses.isNotEmpty) {
      statement.where((r) => r.status.isInValues(statuses));
    }
    statement
      ..orderBy([
        (r) => OrderingTerm.desc(r.reservationDate),
        (r) => OrderingTerm.desc(r.id),
      ])
      ..limit(limit);
    return statement.watch();
  }

  Stream<List<Reservation>> watchForCustomer(int customerId) =>
      (select(reservations)
            ..where((r) => r.customerId.equals(customerId))
            ..orderBy([(r) => OrderingTerm.desc(r.id)]))
          .watch();
}
