import 'package:drift/drift.dart';

import '../../../core/constants/domain_enums.dart';
import 'reservations.dart';
import 'sales.dart';
import 'shop_users.dart';

/// Immutable cash ledger. A negative amount is a refund.
/// The only permitted update links a deposit to its sale (sale_id NULL -> id).
class Payments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get saleId => integer().nullable().references(
    Sales,
    #id,
    onDelete: KeyAction.restrict,
  )();
  IntColumn get reservationId => integer().nullable().references(
    Reservations,
    #id,
    onDelete: KeyAction.restrict,
  )();
  IntColumn get amount => integer()();
  TextColumn get method => textEnum<PaymentMethod>()();
  TextColumn get mpesaCode => text().nullable()();
  BoolColumn get isBulkSettlement =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get paymentDate => dateTime()();
  IntColumn get recordedBy =>
      integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  TextColumn get notes => text().nullable()();

  @override
  List<String> get customConstraints => [
    'CHECK (sale_id IS NOT NULL OR reservation_id IS NOT NULL)',
    "CHECK (method IN ('cash','mpesa'))",
    'CHECK (amount <> 0)',
    "CHECK ((method = 'cash' AND mpesa_code IS NULL)"
        " OR (method = 'mpesa' AND (mpesa_code IS NOT NULL OR amount < 0)))",
    'CHECK (mpesa_code IS NULL OR (mpesa_code = upper(trim(mpesa_code))'
        ' AND length(mpesa_code) BETWEEN 1 AND 30))',
    'CHECK (is_bulk_settlement = 0 OR (amount > 0 AND sale_id IS NOT NULL))',
  ];
}
