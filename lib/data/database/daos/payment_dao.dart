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

  /// Any payment (bulk or not) already carrying [code].
  Future<Payment?> findByMpesaCode(String code) =>
      (select(payments)
            ..where((p) => p.mpesaCode.equals(code))
            ..orderBy([(p) => OrderingTerm.asc(p.id)])
            ..limit(1))
          .getSingleOrNull();

  Future<List<Payment>> paymentsForSale(int saleId) =>
      (select(payments)
            ..where((p) => p.saleId.equals(saleId))
            ..orderBy([(p) => OrderingTerm.asc(p.id)]))
          .get();

  Stream<List<Payment>> watchPaymentsForSale(int saleId) =>
      (select(payments)
            ..where((p) => p.saleId.equals(saleId))
            ..orderBy([(p) => OrderingTerm.asc(p.id)]))
          .watch();
}
