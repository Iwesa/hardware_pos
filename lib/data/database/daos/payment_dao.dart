import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/payments.dart';

part 'payment_dao.g.dart';

/// Payments are immutable: there is no update or delete here. Refunds are
/// negative rows. The only permitted update, linking a deposit to its sale,
/// arrives with reservations in Phase 4.
@DriftAccessor(tables: [Payments])
class PaymentDao extends DatabaseAccessor<AppDatabase> with _$PaymentDaoMixin {
  PaymentDao(super.attachedDatabase);

  Future<int> insertPayment(PaymentsCompanion payment) =>
      into(payments).insert(payment);

  /// Duplicate check lookup. `mpesa_code = ?` implies `IS NOT NULL`, so the
  /// partial index `idx_payments_mpesa_code` (bulk rows included) serves it.
  /// No ORDER BY: the planner could otherwise prefer a rowid scan to avoid a
  /// sort, and any matching row is enough to reject the code.
  static const String findByMpesaCodeSql = 'SELECT * FROM payments WHERE mpesa_code = ?1 LIMIT 1';

  /// Any payment (bulk or not) already carrying [code].
  Future<Payment?> findByMpesaCode(String code) async {
    final row = await customSelect(
      findByMpesaCodeSql,
      variables: [Variable<String>(code)],
      readsFrom: {payments},
    ).getSingleOrNull();
    return row == null ? null : payments.map(row.data);
  }

  Future<List<Payment>> paymentsForSale(int saleId) =>
      (select(payments)
            ..where((p) => p.saleId.equals(saleId))
            ..orderBy([(p) => OrderingTerm.asc(p.id)]))
          .get();

  /// Every payment row of a reservation (deposits, refunds, linked or not).
  Future<List<Payment>> paymentsForReservation(int reservationId) =>
      (select(payments)
            ..where((p) => p.reservationId.equals(reservationId))
            ..orderBy([(p) => OrderingTerm.asc(p.id)]))
          .get();

  /// Deposit rows not yet linked to a sale.
  Future<List<Payment>> unlinkedDeposits(int reservationId) =>
      (select(payments)
            ..where((p) => p.reservationId.equals(reservationId) & p.saleId.isNull())
            ..orderBy([(p) => OrderingTerm.asc(p.id)]))
          .get();

  /// Re-links a reservation's deposits to the sale created from it. This is
  /// the only update the `trg_payments_immutable` trigger allows (R12.3).
  Future<int> linkDepositsToSale(int reservationId, int saleId) => customUpdate(
    'UPDATE payments SET sale_id = ?1 WHERE reservation_id = ?2 AND sale_id IS NULL',
    variables: [Variable<int>(saleId), Variable<int>(reservationId)],
    updates: {payments},
    updateKind: UpdateKind.update,
  );

  Future<int> sumForSale(int saleId) async {
    final row = await customSelect(
      'SELECT COALESCE(SUM(amount), 0) AS total FROM payments WHERE sale_id = ?1',
      variables: [Variable<int>(saleId)],
      readsFrom: {payments},
    ).getSingle();
    return row.read<int>('total');
  }

  /// Payments on a customer's sales and reservations, newest first.
  Stream<List<Payment>> watchForCustomer(int customerId, {int limit = 50}) => customSelect(
    'SELECT p.* FROM payments p '
    'LEFT JOIN sales s ON s.id = p.sale_id '
    'LEFT JOIN reservations r ON r.id = p.reservation_id '
    'WHERE s.customer_id = ?1 OR r.customer_id = ?1 '
    'ORDER BY p.payment_date DESC, p.id DESC LIMIT ?2',
    variables: [Variable<int>(customerId), Variable<int>(limit)],
    readsFrom: {payments, attachedDatabase.sales, attachedDatabase.reservations},
  ).watch().map((rows) => [for (final r in rows) payments.map(r.data)]);

  Stream<List<Payment>> watchForReservation(int reservationId) =>
      (select(payments)
            ..where((p) => p.reservationId.equals(reservationId))
            ..orderBy([(p) => OrderingTerm.asc(p.id)]))
          .watch();

  Stream<List<Payment>> watchPaymentsForSale(int saleId) =>
      (select(payments)
            ..where((p) => p.saleId.equals(saleId))
            ..orderBy([(p) => OrderingTerm.asc(p.id)]))
          .watch();
}
