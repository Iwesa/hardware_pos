import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/domain_enums.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../data/repositories/reservation_models.dart';

class HoldsActiveOnlyNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool value) => state = value;
}

final holdsActiveOnlyProvider =
    NotifierProvider<HoldsActiveOnlyNotifier, bool>(HoldsActiveOnlyNotifier.new);

final reservationListProvider = StreamProvider<List<Reservation>>((ref) {
  final activeOnly = ref.watch(holdsActiveOnlyProvider);
  return ref
      .watch(reservationRepositoryProvider)
      .watchReservations(statuses: activeOnly ? {ReservationStatus.active} : null);
});

final reservationProvider = StreamProvider.family<Reservation?, int>(
  (ref, id) => ref.watch(reservationRepositoryProvider).watchReservation(id),
);

final _reservationPaymentsProvider = StreamProvider.family<List<Payment>, int>(
  (ref, id) => ref.watch(appDatabaseProvider).paymentDao.watchForReservation(id),
);

/// Rebuilt when the hold or its payments change.
final reservationDetailProvider = FutureProvider.family<ReservationDetail, int>((ref, id) {
  ref.watch(reservationProvider(id));
  ref.watch(_reservationPaymentsProvider(id));
  return ref.watch(reservationRepositoryProvider).detail(id);
});

/// Runs hold expiry (R13.2) and never throws: a failure is retried on the
/// next launch, resume or visit to the Holds screen. Called from those three
/// places only; holds without a collection date are never expired.
final holdExpiryProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    try {
      await ref.read(reservationRepositoryProvider).expireOverdue();
    } catch (_) {
      // Not fatal; see above.
    }
  };
});