import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/pin_hasher.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/schema_sql.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

/// 2026-11-28 12:00 EAT (09:00 UTC).
final DateTime testNow = DateTime.utc(2026, 11, 28, 9);

FixedClock testClock([DateTime? start]) => FixedClock(start ?? testNow);

/// Low iteration count keeps tests fast. Hashes embed their own count.
final PinHasher testPinHasher = PinHasher(iterations: 50);

/// Seeded user ids.
class SeededUsers {
  const SeededUsers({required this.ownerId, required this.staffId});

  final int ownerId;
  final int staffId;
}

/// In-memory database with the full schema. Asserts that the partial indexes
/// and triggers exist, so every test relies on a correctly built schema.
Future<AppDatabase> createTestDb() async {
  final db = AppDatabase(NativeDatabase.memory());
  final rows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type IN ('index','trigger')",
      )
      .get();
  final names = rows.map((r) => r.read<String>('name')).toSet();
  for (final expected in [
    ...SchemaSql.indexNames,
    ...SchemaSql.triggerNames,
    ...SchemaSql.v2IndexNames,
    ...SchemaSql.v2TriggerNames,
  ]) {
    if (!names.contains(expected)) {
      throw StateError('Schema object missing in test database: $expected');
    }
  }
  return db;
}

Future<SeededUsers> seedUsers(AppDatabase db, {DateTime? at}) async {
  final created = at ?? testNow;
  final ownerId = await db.into(db.shopUsers).insert(
    ShopUsersCompanion.insert(
      role: Role.owner,
      displayName: 'Owner',
      pinHash: testPinHasher.hash('1234'),
      failedAttempts: 0,
      lockoutLevel: 0,
      createdAt: created,
    ),
  );
  final staffId = await db.into(db.shopUsers).insert(
    ShopUsersCompanion.insert(
      role: Role.staff,
      displayName: 'Staff',
      pinHash: testPinHasher.hash('5678'),
      failedAttempts: 0,
      lockoutLevel: 0,
      createdAt: created,
    ),
  );
  return SeededUsers(ownerId: ownerId, staffId: staffId);
}

Future<int> insertProduct(
  AppDatabase db, {
  String name = 'Cement 50kg',
  UnitOfMeasure unit = UnitOfMeasure.bag,
  int costPrice = 600,
  int sellingPrice = 750,
  StockQty current = const StockQty.fromThousandths(10000),
  StockQty reserved = StockQty.zero,
  StockQty min = StockQty.zero,
  bool isActive = true,
}) {
  return db.into(db.products).insert(
    ProductsCompanion.insert(
      name: name,
      unit: unit,
      costPrice: costPrice,
      sellingPrice: sellingPrice,
      currentStock: current,
      reservedStock: reserved,
      minStockLevel: min,
      isActive: Value(isActive),
    ),
  );
}

Future<int> insertCustomer(
  AppDatabase db, {
  String name = 'Wanjiru',
  String phone = '+254712345678',
  DateTime? at,
}) {
  return db.into(db.customers).insert(
    CustomersCompanion.insert(
      name: name,
      phone: phone,
      createdAt: at ?? testNow,
    ),
  );
}

/// Inserts a sale with consistent amounts.
Future<int> insertSale(
  AppDatabase db, {
  required int recordedBy,
  String? saleNumber,
  int? customerId,
  int? reservationId,
  int total = 1000,
  int paid = 1000,
  SaleStatus? status,
  DateTime? at,
}) {
  final when = at ?? testNow;
  final balance = total - paid;
  final resolved =
      status ??
      (paid == 0
          ? SaleStatus.credit
          : (balance == 0 ? SaleStatus.completed : SaleStatus.partial));
  return db.into(db.sales).insert(
    SalesCompanion.insert(
      saleNumber: saleNumber ?? 'S-${EatTime.dateKey(when)}-${_nextSeq++}',
      customerId: Value(customerId),
      reservationId: Value(reservationId),
      saleDate: when,
      status: resolved,
      totalAmount: total,
      amountPaid: paid,
      balance: balance,
      recordedBy: recordedBy,
      createdAt: when,
    ),
  );
}

int _nextSeq = 90000;

Future<int> insertPayment(
  AppDatabase db, {
  required int recordedBy,
  int? saleId,
  int? reservationId,
  int amount = 1000,
  PaymentMethod method = PaymentMethod.cash,
  String? mpesaCode,
  bool isBulk = false,
  DateTime? at,
}) {
  return db.into(db.payments).insert(
    PaymentsCompanion.insert(
      saleId: Value(saleId),
      reservationId: Value(reservationId),
      amount: amount,
      method: method,
      mpesaCode: Value(mpesaCode),
      isBulkSettlement: Value(isBulk),
      paymentDate: at ?? testNow,
      recordedBy: recordedBy,
    ),
  );
}

Future<int> insertReservation(
  AppDatabase db, {
  required int customerId,
  required int recordedBy,
  ReservationStatus status = ReservationStatus.active,
  int deposit = 0,
}) {
  return db.into(db.reservations).insert(
    ReservationsCompanion.insert(
      customerId: customerId,
      reservationDate: testNow,
      status: status,
      depositAmount: deposit,
      recordedBy: recordedBy,
    ),
  );
}

/// Valid single-use approval for [action], expiring one minute after [now].
OwnerApproval fakeOwnerApproval(
  OwnerAction action, {
  int ownerId = 1,
  DateTime? now,
}) {
  return OwnerApproval.issue(
    action: action,
    ownerId: ownerId,
    expiresAt: (now ?? testNow).add(OwnerApproval.timeToLive),
  );
}

/// Unix seconds, as Drift stores [DateTime].
int unixSeconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
