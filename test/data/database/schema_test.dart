import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/sale_dao.dart';

import '../../helpers/test_db.dart';

/// Runs [action] and asserts it fails with an error whose text contains
/// [fragment]. Works for sqlite errors wrapped by Drift.
Future<void> expectSqlFailure(
  Future<void> Function() action,
  String fragment,
) async {
  Object? error;
  try {
    await action();
  } catch (e) {
    error = e;
  }
  expect(error, isNotNull, reason: 'expected failure containing "$fragment"');
  expect(error.toString(), contains(fragment));
}

void main() {
  late AppDatabase db;
  late SeededUsers users;
  final seconds = unixSeconds(testNow);

  setUp(() async {
    db = await createTestDb();
    users = await seedUsers(db);
  });

  tearDown(() => db.close());

  Future<void> rawProduct({
    String name = 'Widget',
    String unit = 'bag',
    int cost = 10,
    int price = 20,
    int current = 1000,
    int reserved = 0,
    int min = 0,
    int active = 1,
  }) => db.customStatement(
    'INSERT INTO products (name, unit, cost_price, selling_price, '
    'current_stock, reserved_stock, min_stock_level, is_active) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    [name, unit, cost, price, current, reserved, min, active],
  );

  Future<void> rawSale({
    String number = 'S-20261128-0001',
    int? customerId,
    String status = 'completed',
    int total = 1000,
    int paid = 1000,
    int balance = 0,
    int? reservationId,
  }) => db.customStatement(
    'INSERT INTO sales (sale_number, customer_id, reservation_id, sale_date, '
    'status, total_amount, amount_paid, balance, recorded_by, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      number,
      customerId,
      reservationId,
      seconds,
      status,
      total,
      paid,
      balance,
      users.ownerId,
      seconds,
    ],
  );

  Future<void> rawPayment({
    int? saleId,
    int? reservationId,
    int amount = 500,
    String method = 'cash',
    String? code,
    int bulk = 0,
  }) => db.customStatement(
    'INSERT INTO payments (sale_id, reservation_id, amount, method, '
    'mpesa_code, is_bulk_settlement, payment_date, recorded_by) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    [saleId, reservationId, amount, method, code, bulk, seconds, users.ownerId],
  );

  Future<void> rawMovement({
    required int productId,
    String type = 'restock',
    int delta = 1000,
    String? reason,
  }) => db.customStatement(
    'INSERT INTO stock_movements (product_id, movement_type, quantity_delta, '
    'reason, recorded_by, created_at) VALUES (?, ?, ?, ?, ?, ?)',
    [productId, type, delta, reason, users.ownerId, seconds],
  );

  Future<int> idOf(String table, String column, Object value) async {
    final row = await db
        .customSelect(
          'SELECT id FROM $table WHERE $column = ?',
          variables: [Variable(value)],
        )
        .getSingle();
    return row.read<int>('id');
  }

  group('schema objects', () {
    test('foreign keys are enforced', () async {
      final result = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(result.read<int>('foreign_keys'), 1);
    });

    test('partial unique index covers non-bulk M-Pesa codes only', () async {
      final row = await db
          .customSelect(
            "SELECT sql FROM sqlite_master WHERE name = 'ux_payments_mpesa_code'",
          )
          .getSingle();
      final sql = row.read<String>('sql');
      expect(sql, contains('UNIQUE'));
      expect(sql, contains('mpesa_code IS NOT NULL AND is_bulk_settlement = 0'));
    });

    test('payments trigger allow-list includes NEW.id IS OLD.id', () async {
      final row = await db
          .customSelect(
            "SELECT sql FROM sqlite_master WHERE name = 'trg_payments_immutable'",
          )
          .getSingle();
      expect(row.read<String>('sql'), contains('NEW.id IS OLD.id'));
    });
  });

  group('products', () {
    test('rejects negative current stock', () async {
      await expectSqlFailure(
        () => rawProduct(current: -1),
        'CHECK constraint failed',
      );
    });

    test('rejects reserved stock above current stock', () async {
      await expectSqlFailure(
        () => rawProduct(current: 1000, reserved: 1001),
        'reserved_stock <= current_stock',
      );
    });

    test('rejects negative reserved stock, min level and cost price', () async {
      await expectSqlFailure(() => rawProduct(reserved: -1), 'CHECK constraint');
      await expectSqlFailure(() => rawProduct(min: -1), 'CHECK constraint');
      await expectSqlFailure(() => rawProduct(cost: -1), 'cost_price >= 0');
    });

    test('rejects a zero selling price and unknown unit', () async {
      await expectSqlFailure(() => rawProduct(price: 0), 'selling_price > 0');
      await expectSqlFailure(() => rawProduct(unit: 'ton'), 'CHECK constraint');
    });

    test('rejects a blank name', () async {
      await expectSqlFailure(() => rawProduct(name: '   '), 'CHECK constraint');
    });

    test('active names are unique, case-insensitively', () async {
      await rawProduct(name: 'Cement');
      await expectSqlFailure(
        () => rawProduct(name: 'cement'),
        'UNIQUE constraint failed',
      );
    });

    test('an inactive product may share a name with an active one', () async {
      await rawProduct(name: 'Cement', active: 0);
      await rawProduct(name: 'Cement', active: 1);
      await rawProduct(name: 'cement', active: 0);
    });

    test('typed insert and read round-trips StockQty as thousandths', () async {
      final id = await insertProduct(
        db,
        name: 'Nails',
        unit: UnitOfMeasure.kg,
        current: StockQty.tryParse('2.5')!,
        reserved: StockQty.tryParse('0.25')!,
        min: StockQty.tryParse('10.0')!,
      );
      final raw = await db
          .customSelect(
            'SELECT current_stock, reserved_stock, min_stock_level '
            'FROM products WHERE id = ?',
            variables: [Variable(id)],
          )
          .getSingle();
      expect(raw.read<int>('current_stock'), 2500);
      expect(raw.read<int>('reserved_stock'), 250);
      expect(raw.read<int>('min_stock_level'), 10000);

      final product = await (db.select(db.products)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      expect(product.currentStock, StockQty.tryParse('2.5'));
      expect(product.currentStock - product.reservedStock,
          StockQty.tryParse('2.25'));
    });
  });

  group('stock_movements', () {
    late int productId;

    setUp(() async {
      productId = await insertProduct(db);
    });

    test('rejects a zero delta', () async {
      await expectSqlFailure(
        () => rawMovement(productId: productId, delta: 0),
        'CHECK constraint failed',
      );
    });

    test('enforces the sign rule per movement type', () async {
      await expectSqlFailure(
        () => rawMovement(productId: productId, type: 'sale', delta: 1000),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawMovement(productId: productId, type: 'restock', delta: -1000),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawMovement(productId: productId, type: 'return', delta: -1000),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawMovement(
          productId: productId,
          type: 'reservation_hold',
          delta: -1000,
        ),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawMovement(
          productId: productId,
          type: 'reservation_release',
          delta: 1000,
        ),
        'CHECK constraint failed',
      );
    });

    test('accepts the valid sign for every type', () async {
      await rawMovement(productId: productId, type: 'sale', delta: -1000);
      await rawMovement(productId: productId, type: 'restock', delta: 1000);
      await rawMovement(productId: productId, type: 'return', delta: 1000);
      await rawMovement(
        productId: productId,
        type: 'reservation_hold',
        delta: 1000,
      );
      await rawMovement(
        productId: productId,
        type: 'reservation_release',
        delta: -1000,
      );
      await rawMovement(
        productId: productId,
        type: 'adjustment',
        delta: -500,
        reason: 'Damaged',
      );
      await rawMovement(
        productId: productId,
        type: 'adjustment',
        delta: 500,
        reason: 'Found',
      );
    });

    test('adjustment requires a non-blank reason', () async {
      await expectSqlFailure(
        () => rawMovement(productId: productId, type: 'adjustment', delta: 500),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawMovement(
          productId: productId,
          type: 'adjustment',
          delta: 500,
          reason: '   ',
        ),
        'CHECK constraint failed',
      );
    });

    test('rejects an unknown movement type', () async {
      await expectSqlFailure(
        () => rawMovement(productId: productId, type: 'theft', delta: -1000),
        'CHECK constraint failed',
      );
    });

    test('typed insert stores the return type as "return"', () async {
      await db.into(db.stockMovements).insert(
        StockMovementsCompanion.insert(
          productId: productId,
          movementType: MovementType.saleReturn,
          quantityDelta: StockQty.one,
          recordedBy: users.ownerId,
          createdAt: testNow,
        ),
      );
      final raw = await db
          .customSelect('SELECT movement_type FROM stock_movements')
          .getSingle();
      expect(raw.read<String>('movement_type'), 'return');
      final typed = await db.select(db.stockMovements).getSingle();
      expect(typed.movementType, MovementType.saleReturn);
    });

    test('UPDATE and DELETE are blocked (append-only)', () async {
      await rawMovement(productId: productId);
      await expectSqlFailure(
        () => db.customStatement('UPDATE stock_movements SET reason = ?', ['x']),
        'stock_movements is append-only',
      );
      await expectSqlFailure(
        () => db.customStatement('DELETE FROM stock_movements'),
        'stock_movements is append-only',
      );
      final count = await db
          .customSelect('SELECT COUNT(*) AS c FROM stock_movements')
          .getSingle();
      expect(count.read<int>('c'), 1);
    });

    test('rejects a movement for a missing product (foreign key)', () async {
      await expectSqlFailure(
        () => rawMovement(productId: 9999),
        'FOREIGN KEY constraint failed',
      );
    });
  });

  group('sales', () {
    late int customerId;

    setUp(() async {
      customerId = await insertCustomer(db);
    });

    test('rejects balance that is not total - paid', () async {
      await expectSqlFailure(
        () => rawSale(
          customerId: customerId,
          status: 'partial',
          total: 1000,
          paid: 400,
          balance: 500,
        ),
        'balance = total_amount - amount_paid',
      );
    });

    test('rejects a balance without a customer (credit needs a customer)', () async {
      await expectSqlFailure(
        () => rawSale(status: 'credit', total: 1000, paid: 0, balance: 1000),
        'customer_id IS NOT NULL',
      );
      await expectSqlFailure(
        () => rawSale(status: 'partial', total: 1000, paid: 400, balance: 600),
        'customer_id IS NOT NULL',
      );
    });

    test('accepts credit and partial sales with a customer', () async {
      await rawSale(
        number: 'S-20261128-0001',
        customerId: customerId,
        status: 'credit',
        total: 1000,
        paid: 0,
        balance: 1000,
      );
      await rawSale(
        number: 'S-20261128-0002',
        customerId: customerId,
        status: 'partial',
        total: 1000,
        paid: 400,
        balance: 600,
      );
    });

    test('rejects a status that contradicts the amounts', () async {
      await expectSqlFailure(
        () => rawSale(
          customerId: customerId,
          status: 'completed',
          total: 1000,
          paid: 400,
          balance: 600,
        ),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawSale(
          customerId: customerId,
          status: 'partial',
          total: 1000,
          paid: 0,
          balance: 1000,
        ),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawSale(
          customerId: customerId,
          status: 'credit',
          total: 1000,
          paid: 100,
          balance: 900,
        ),
        'CHECK constraint failed',
      );
    });

    test('rejects overpayment and a zero total', () async {
      await expectSqlFailure(
        () => rawSale(
          customerId: customerId,
          status: 'completed',
          total: 1000,
          paid: 1001,
          balance: -1,
        ),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawSale(status: 'completed', total: 0, paid: 0, balance: 0),
        'total_amount > 0',
      );
    });

    test('a cancelled sale keeps its history even with a balance and no customer',
        () async {
      await rawSale(status: 'cancelled', total: 1000, paid: 0, balance: 1000);
    });

    test('rejects an unknown status', () async {
      await expectSqlFailure(
        () => rawSale(status: 'void'),
        'CHECK constraint failed',
      );
    });

    test('sale numbers are unique', () async {
      await rawSale(number: 'S-20261128-0001');
      await expectSqlFailure(
        () => rawSale(number: 'S-20261128-0001'),
        'UNIQUE constraint failed',
      );
    });

    test('a reservation converts to at most one sale', () async {
      final reservationId = await insertReservation(
        db,
        customerId: customerId,
        recordedBy: users.ownerId,
      );
      await rawSale(number: 'S-20261128-0001', reservationId: reservationId);
      await expectSqlFailure(
        () => rawSale(number: 'S-20261128-0002', reservationId: reservationId),
        'UNIQUE constraint failed',
      );
      // Sales without a reservation are unaffected by the partial index.
      await rawSale(number: 'S-20261128-0003');
      await rawSale(number: 'S-20261128-0004');
    });

    test('sale items need a real sale and product, and are unique per product',
        () async {
      await rawSale(number: 'S-20261128-0001');
      final saleId = await idOf('sales', 'sale_number', 'S-20261128-0001');
      final productId = await insertProduct(db);

      Future<void> rawItem(int sale, int product) => db.customStatement(
        'INSERT INTO sale_items (sale_id, product_id, quantity, unit_price, '
        'original_unit_price, unit_cost_price, line_total) VALUES (?, ?, 1000, 100, 100, 60, 100)',
        [sale, product],
      );

      await rawItem(saleId, productId);
      await expectSqlFailure(
        () => rawItem(saleId, productId),
        'UNIQUE constraint failed',
      );
      await expectSqlFailure(
        () => rawItem(saleId, 9999),
        'FOREIGN KEY constraint failed',
      );
      await expectSqlFailure(
        () => rawItem(9999, productId),
        'FOREIGN KEY constraint failed',
      );
    });
  });

  group('payments', () {
    late int saleId;
    late int otherSaleId;

    setUp(() async {
      saleId = await insertSale(db, recordedBy: users.ownerId);
      otherSaleId = await insertSale(db, recordedBy: users.ownerId);
    });

    test('needs a sale or a reservation', () async {
      await expectSqlFailure(
        () => rawPayment(),
        'sale_id IS NOT NULL OR reservation_id IS NOT NULL',
      );
    });

    test('allows a reservation-only payment (deposit)', () async {
      final customerId = await insertCustomer(db);
      final reservationId = await insertReservation(
        db,
        customerId: customerId,
        recordedBy: users.ownerId,
      );
      await rawPayment(reservationId: reservationId, amount: 2000);
    });

    test('cash payments cannot carry an M-Pesa code', () async {
      await expectSqlFailure(
        () => rawPayment(saleId: saleId, method: 'cash', code: 'ABCDEFGHIJ'),
        'CHECK constraint failed',
      );
    });

    test('positive M-Pesa payments need a code, refunds do not', () async {
      await expectSqlFailure(
        () => rawPayment(saleId: saleId, method: 'mpesa', amount: 500),
        'CHECK constraint failed',
      );
      await rawPayment(saleId: saleId, method: 'mpesa', amount: -500);
    });

    test('rejects a zero amount and an unknown method', () async {
      await expectSqlFailure(
        () => rawPayment(saleId: saleId, amount: 0),
        'amount <> 0',
      );
      await expectSqlFailure(
        () => rawPayment(saleId: saleId, method: 'card'),
        'CHECK constraint failed',
      );
    });

    test('codes must be stored normalized', () async {
      await expectSqlFailure(
        () => rawPayment(saleId: saleId, method: 'mpesa', code: 'abcdefghij'),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawPayment(saleId: saleId, method: 'mpesa', code: ' ABCDEFGHIJ'),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => rawPayment(saleId: saleId, method: 'mpesa', code: 'A' * 31),
        'CHECK constraint failed',
      );
    });

    test('bulk settlements must be positive and tied to a sale', () async {
      await expectSqlFailure(
        () => rawPayment(
          saleId: saleId,
          method: 'mpesa',
          code: 'ABCDEFGHIJ',
          amount: -100,
          bulk: 1,
        ),
        'CHECK constraint failed',
      );
    });

    test('a non-bulk M-Pesa code cannot repeat', () async {
      await rawPayment(saleId: saleId, method: 'mpesa', code: 'ABCDEFGHIJ');
      await expectSqlFailure(
        () => rawPayment(
          saleId: otherSaleId,
          method: 'mpesa',
          code: 'ABCDEFGHIJ',
        ),
        'UNIQUE constraint failed: payments.mpesa_code',
      );
    });

    test('a bulk-settlement M-Pesa code may repeat across allocation rows',
        () async {
      await rawPayment(
        saleId: saleId,
        method: 'mpesa',
        code: 'BULKCODE01',
        amount: 300,
        bulk: 1,
      );
      await rawPayment(
        saleId: otherSaleId,
        method: 'mpesa',
        code: 'BULKCODE01',
        amount: 200,
        bulk: 1,
      );
      final count = await db
          .customSelect(
            "SELECT COUNT(*) AS c FROM payments WHERE mpesa_code = 'BULKCODE01'",
          )
          .getSingle();
      expect(count.read<int>('c'), 2);
    });

    test('cash payments without codes never conflict', () async {
      await rawPayment(saleId: saleId);
      await rawPayment(saleId: saleId);
    });

    test('payments are immutable: UPDATE and DELETE are blocked', () async {
      await rawPayment(saleId: saleId);
      final id = await idOf('payments', 'sale_id', saleId);
      await expectSqlFailure(
        () => db.customStatement(
          'UPDATE payments SET amount = 1 WHERE id = ?',
          [id],
        ),
        'payments are immutable',
      );
      await expectSqlFailure(
        () => db.customStatement('DELETE FROM payments WHERE id = ?', [id]),
        'payments are immutable',
      );
    });

    group('linking a deposit to its sale', () {
      late int reservationId;
      late int paymentId;

      setUp(() async {
        final customerId = await insertCustomer(db, phone: '+254700000001');
        reservationId = await insertReservation(
          db,
          customerId: customerId,
          recordedBy: users.ownerId,
          deposit: 2000,
        );
        paymentId = await insertPayment(
          db,
          recordedBy: users.ownerId,
          reservationId: reservationId,
          amount: 2000,
        );
      });

      test('setting sale_id on an unlinked deposit is allowed', () async {
        await db.customStatement(
          'UPDATE payments SET sale_id = ? WHERE id = ?',
          [saleId, paymentId],
        );
        final row = await db
            .customSelect(
              'SELECT sale_id, reservation_id, amount FROM payments WHERE id = ?',
              variables: [Variable(paymentId)],
            )
            .getSingle();
        expect(row.read<int>('sale_id'), saleId);
        expect(row.read<int>('reservation_id'), reservationId);
        expect(row.read<int>('amount'), 2000);
      });

      test('changing id together with sale_id is blocked (NEW.id IS OLD.id)',
          () async {
        await expectSqlFailure(
          () => db.customStatement(
            'UPDATE payments SET id = 999, sale_id = ? WHERE id = ?',
            [saleId, paymentId],
          ),
          'payments are immutable',
        );
      });

      test('changing the amount while linking is blocked', () async {
        await expectSqlFailure(
          () => db.customStatement(
            'UPDATE payments SET sale_id = ?, amount = 1 WHERE id = ?',
            [saleId, paymentId],
          ),
          'payments are immutable',
        );
      });

      test('re-pointing an already linked payment is blocked', () async {
        await db.customStatement(
          'UPDATE payments SET sale_id = ? WHERE id = ?',
          [saleId, paymentId],
        );
        await expectSqlFailure(
          () => db.customStatement(
            'UPDATE payments SET sale_id = ? WHERE id = ?',
            [otherSaleId, paymentId],
          ),
          'payments are immutable',
        );
      });

      test('clearing sale_id is blocked', () async {
        await expectSqlFailure(
          () => db.customStatement(
            'UPDATE payments SET sale_id = NULL WHERE id = ?',
            [paymentId],
          ),
          'payments are immutable',
        );
      });
    });
  });

  group('reservations', () {
    late int customerId;

    setUp(() async {
      customerId = await insertCustomer(db);
    });

    Future<void> rawReservation({
      int? customer,
      String status = 'active',
      int deposit = 0,
    }) => db.customStatement(
      'INSERT INTO reservations (customer_id, reservation_date, status, '
      'deposit_amount, recorded_by) VALUES (?, ?, ?, ?, ?)',
      [customer, seconds, status, deposit, users.ownerId],
    );

    test('a customer is required', () async {
      await expectSqlFailure(
        () => rawReservation(customer: null),
        'NOT NULL constraint failed',
      );
    });

    test('rejects a missing customer row (foreign key)', () async {
      await expectSqlFailure(
        () => rawReservation(customer: 9999),
        'FOREIGN KEY constraint failed',
      );
    });

    test('rejects a negative deposit and an unknown status', () async {
      await expectSqlFailure(
        () => rawReservation(customer: customerId, deposit: -1),
        'deposit_amount >= 0',
      );
      await expectSqlFailure(
        () => rawReservation(customer: customerId, status: 'bogus'),
        'CHECK constraint failed',
      );
    });

    test('accepts every valid status', () async {
      for (final status in ['active', 'collected', 'cancelled', 'expired']) {
        await rawReservation(customer: customerId, status: status);
      }
    });

    test('items need a positive quantity and are unique per product', () async {
      final reservationId = await insertReservation(
        db,
        customerId: customerId,
        recordedBy: users.ownerId,
      );
      final productId = await insertProduct(db);
      Future<void> rawItem(int quantity) => db.customStatement(
        'INSERT INTO reservation_items (reservation_id, product_id, quantity, '
        'agreed_unit_price) VALUES (?, ?, ?, 750)',
        [reservationId, productId, quantity],
      );
      await expectSqlFailure(() => rawItem(0), 'quantity > 0');
      await rawItem(1000);
      await expectSqlFailure(() => rawItem(1000), 'UNIQUE constraint failed');
    });
  });

  group('shop_users', () {
    test('only one profile per role', () async {
      await expectSqlFailure(
        () => db.customStatement(
          'INSERT INTO shop_users (role, display_name, pin_hash, '
          'failed_attempts, lockout_level, created_at) '
          "VALUES ('owner', 'Second owner', 'x', 0, 0, ?)",
          [seconds],
        ),
        'UNIQUE constraint failed: shop_users.role',
      );
    });

    test('rejects an unknown role and negative counters', () async {
      await db.customStatement('DELETE FROM shop_users WHERE role = ?', ['staff']);
      await expectSqlFailure(
        () => db.customStatement(
          'INSERT INTO shop_users (role, display_name, pin_hash, '
          'failed_attempts, lockout_level, created_at) '
          "VALUES ('manager', 'M', 'x', 0, 0, ?)",
          [seconds],
        ),
        'CHECK constraint failed',
      );
      await expectSqlFailure(
        () => db.customStatement(
          'INSERT INTO shop_users (role, display_name, pin_hash, '
          'failed_attempts, lockout_level, created_at) '
          "VALUES ('staff', 'S', 'x', -1, 0, ?)",
          [seconds],
        ),
        'CHECK constraint failed',
      );
    });
  });

  group('SaleDao.nextSaleNumber', () {
    Future<void> addSale(String number, {DateTime? at}) async {
      await insertSale(
        db,
        recordedBy: users.ownerId,
        saleNumber: number,
        at: at,
      );
    }

    test('starts at 0001 for an empty day', () async {
      expect(
        await db.saleDao.nextSaleNumber(testNow),
        'S-20261128-0001',
      );
    });

    test('increments the highest sequence of the same EAT day', () async {
      await addSale('S-20261128-0001');
      await addSale('S-20261128-0002');
      expect(await db.saleDao.nextSaleNumber(testNow), 'S-20261128-0003');
    });

    test('increments safely past 9999 using split(-).last', () async {
      await addSale('S-20261128-9999');
      expect(await db.saleDao.nextSaleNumber(testNow), 'S-20261128-10000');
      await addSale('S-20261128-10000');
      expect(await db.saleDao.nextSaleNumber(testNow), 'S-20261128-10001');
      // 10000 sorts before 9999 as a string; the next number must still win.
      await addSale('S-20261128-10001');
      expect(await db.saleDao.nextSaleNumber(testNow), 'S-20261128-10002');
    });

    test('sequenceOf parses the suffix after the last dash', () {
      expect(SaleDao.sequenceOf('S-20261128-0042'), 42);
      expect(SaleDao.sequenceOf('S-20261128-10000'), 10000);
    });

    test('each EAT day has its own sequence', () async {
      await addSale('S-20261128-0007');
      final nextDay = DateTime.utc(2026, 11, 29, 9);
      expect(await db.saleDao.nextSaleNumber(nextDay), 'S-20261129-0001');
    });

    test('uses the EAT date, not the UTC date', () async {
      // 22:00 UTC on the 28th is 01:00 EAT on the 29th.
      final lateUtc = DateTime.utc(2026, 11, 28, 22);
      expect(await db.saleDao.nextSaleNumber(lateUtc), 'S-20261129-0001');
      // 20:59 UTC on the 28th is 23:59 EAT, still the 28th.
      final lastMinute = DateTime.utc(2026, 11, 28, 20, 59);
      expect(await db.saleDao.nextSaleNumber(lastMinute), 'S-20261128-0001');
    });
  });
}
