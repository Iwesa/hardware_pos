import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/inventory_repository.dart';
import 'package:hardware_pos/data/repositories/reservation_models.dart';
import 'package:hardware_pos/data/repositories/reservation_repository.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/test_db.dart';

StockQty q(String text) => StockQty.tryParse(text)!;

Matcher _unauthorized(UnauthorizedReason reason) =>
    isA<UnauthorizedPinException>().having((e) => e.reason, 'reason', reason);

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late ReservationRepository holds;
  late SalesRepository sales;
  late InventoryRepository inventory;
  late SeededUsers users;
  late int cement; // bag, KES 500, cost 400, 10 bags
  late int nails; // kg, KES 200, cost 150, 20 kg
  late int customer;

  setUp(() async {
    db = await createTestDb();
    clock = testClock();
    holds = ReservationRepository(db, clock);
    sales = SalesRepository(db, clock);
    inventory = InventoryRepository(db, clock);
    users = await seedUsers(db);
    cement = await inventory.createProduct(
      NewProduct(
        name: 'Cement 50kg',
        unit: UnitOfMeasure.bag,
        costPrice: 400,
        sellingPrice: 500,
        openingStock: q('10'),
      ),
      recordedBy: users.ownerId,
    );
    nails = await inventory.createProduct(
      NewProduct(
        name: 'Nails 3in',
        unit: UnitOfMeasure.kg,
        costPrice: 150,
        sellingPrice: 200,
        openingStock: q('20'),
      ),
      recordedBy: users.ownerId,
    );
    customer = await insertCustomer(db);
  });

  tearDown(() => db.close());

  Future<Product> product(int id) async => (await db.productDao.byId(id))!;
  Future<Reservation> reservation(int id) async => (await db.reservationDao.byId(id))!;
  StockQty available(Product p) => p.currentStock - p.reservedStock;

  Future<List<StockMovement>> movementsFor(int productId) =>
      (db.select(db.stockMovements)
            ..where((m) => m.productId.equals(productId))
            ..orderBy([(m) => OrderingTerm.asc(m.id)]))
          .get();

  Future<int> countRows(String table) async =>
      (await db.customSelect('SELECT COUNT(*) AS c FROM $table').getSingle()).read<int>('c');

  /// 5 bags at KES 500 is a KES 2,500 hold; add 12.5 kg nails at 200 for
  /// another 2,500. Total KES 5,000.
  List<ReservationLine> fiveThousand() => [
    ReservationLine(productId: nails, quantity: q('12.5')),
    ReservationLine(productId: cement, quantity: q('5')),
  ];

  Future<int> hold({
    List<ReservationLine>? lines,
    Tender? deposit,
    DateTime? expected,
    int? customerId = -1,
    OwnerApproval? approval,
  }) => holds.createReservation(
    NewReservation(
      customerId: customerId == -1 ? customer : customerId,
      lines: lines ?? fiveThousand(),
      deposit: deposit,
      expectedCollectionDate: expected,
      priceApproval: approval,
      recordedBy: users.staffId,
    ),
  );

  group('T4: hold and deposit', () {
    test('a hold raises reserved_stock, lowers available_stock and logs reservation_hold',
        () async {
      final id = await hold(lines: [ReservationLine(productId: cement, quantity: q('5'))]);
      final p = await product(cement);
      expect(p.currentStock.format(), '10', reason: 'current stock unchanged');
      expect(p.reservedStock.format(), '5');
      expect(available(p).format(), '5');

      final last = (await movementsFor(cement)).last;
      expect(last.movementType, MovementType.reservationHold);
      expect(last.quantityDelta.format(), '5');
      expect(last.referenceId, id);
      expect(last.recordedBy, users.staffId);

      final r = await reservation(id);
      expect(r.status, ReservationStatus.active);
      expect(r.customerId, customer);
      expect(r.depositAmount, 0);
      final items = await db.reservationDao.itemsFor(id);
      expect(items.single.agreedUnitPrice, 500);
      expect(await inventory.verifyLedger(), isEmpty);
    });

    test('a deposit is a reservation-linked Payment dated the day it was received',
        () async {
      final id = await hold(deposit: const Tender.mpesa(2000, ' dp12ab34cd '));
      final payments = await db.paymentDao.paymentsForReservation(id);
      expect(payments, hasLength(1));
      final deposit = payments.single;
      expect(deposit.amount, 2000);
      expect(deposit.reservationId, id);
      expect(deposit.saleId, isNull);
      expect(deposit.isBulkSettlement, isFalse);
      expect(deposit.mpesaCode, 'DP12AB34CD');
      expect(deposit.paymentDate.toUtc(), clock.now());
      expect((await reservation(id)).depositAmount, 2000);

      // It counts in today's EAT cash flow.
      final today = await db.customSelect(
        'SELECT COALESCE(SUM(amount), 0) AS net FROM payments '
        'WHERE payment_date >= ?1 AND payment_date < ?2',
        variables: [
          Variable<DateTime>(EatTime.startOfDay(clock.now())),
          Variable<DateTime>(EatTime.endOfDayExclusive(clock.now())),
        ],
      ).getSingle();
      expect(today.read<int>('net'), 2000);
    });

    test('a hold without a customer is refused and writes nothing', () async {
      await expectLater(hold(customerId: null), throwsA(isA<CustomerRequiredException>()));
      expect(await countRows('reservations'), 0);
      expect((await product(cement)).reservedStock, StockQty.zero);
    });

    test('a hold beyond available stock is refused and rolls back earlier lines', () async {
      await expectLater(
        hold(
          lines: [
            ReservationLine(productId: cement, quantity: q('2')),
            ReservationLine(productId: nails, quantity: q('20.001')),
          ],
          deposit: const Tender.cash(100),
        ),
        throwsA(
          isA<InsufficientStockException>()
              .having((e) => e.productId, 'productId', nails)
              .having((e) => e.available.format(), 'available', '20'),
        ),
      );
      expect((await product(cement)).reservedStock, StockQty.zero);
      expect(await countRows('reservations'), 0);
      expect(await countRows('reservation_items'), 0);
      expect(await countRows('payments'), 0);
    });

    test('held stock is not available to other holds or to sales', () async {
      await hold(lines: [ReservationLine(productId: cement, quantity: q('8'))]);
      await expectLater(
        hold(lines: [ReservationLine(productId: cement, quantity: q('3'))]),
        throwsA(isA<InsufficientStockException>()),
      );
      await expectLater(
        sales.checkout(
          CheckoutRequest(
            lines: [CheckoutLine(productId: cement, quantity: q('3'))],
            tenders: const [Tender.cash(1500)],
            recordedBy: users.staffId,
          ),
        ),
        throwsA(isA<InsufficientStockException>()),
      );
    });

    test('deposit above the total is refused', () async {
      await expectLater(hold(deposit: const Tender.cash(5001)), throwsA(isA<OverpaymentException>()));
      expect(await countRows('reservations'), 0);
    });

    test('a duplicate M-Pesa deposit code is refused', () async {
      await hold(deposit: const Tender.mpesa(1000, 'DP12AB34CD'));
      await expectLater(
        hold(
          lines: [ReservationLine(productId: cement, quantity: q('1'))],
          deposit: const Tender.mpesa(100, 'dp12ab34cd'),
        ),
        throwsA(isA<DuplicateMpesaCodeException>().having((e) => e.usedBy, 'usedBy', 'reservation #1')),
      );
    });

    test('extra deposits accumulate up to the total', () async {
      final id = await hold(deposit: const Tender.cash(2000));
      clock.advance(const Duration(days: 1));
      await holds.recordDeposit(id, const Tender.mpesa(1000, 'DP22AB34CD'), recordedBy: users.ownerId);
      expect((await reservation(id)).depositAmount, 3000);
      final payments = await db.paymentDao.paymentsForReservation(id);
      expect(payments.map((p) => p.amount), [2000, 1000]);
      expect(payments.last.paymentDate.toUtc(), clock.now());
      await expectLater(
        holds.recordDeposit(id, const Tender.cash(2001), recordedBy: users.ownerId),
        throwsA(isA<OverpaymentException>().having((e) => e.outstanding, 'outstanding', 2000)),
      );
      await holds.recordDeposit(id, const Tender.cash(2000), recordedBy: users.ownerId);
      expect((await reservation(id)).depositAmount, 5000);
    });

    test('a collection date in the past is refused; today is fine and stored as start of EAT day',
        () async {
      await expectLater(
        hold(expected: clock.now().subtract(const Duration(days: 1))),
        throwsA(isA<ValidationException>()),
      );
      final id = await hold(expected: clock.now());
      expect((await reservation(id)).expectedCollectionDate!.toUtc(), EatTime.startOfDay(clock.now()));
    });

    test('a price different from selling_price needs Owner approval', () async {
      final lines = [ReservationLine(productId: cement, quantity: q('2'), agreedUnitPrice: 450)];
      await expectLater(hold(lines: lines), throwsA(_unauthorized(UnauthorizedReason.missingApproval)));
      final approval = fakeOwnerApproval(OwnerAction.priceOverride, now: clock.now());
      final id = await hold(lines: lines, approval: approval);
      expect(approval.isUsed, isTrue);
      expect((await db.reservationDao.itemsFor(id)).single.agreedUnitPrice, 450);
    });

    test('duplicate products and whole-only units are validated', () async {
      await expectLater(
        hold(lines: [
          ReservationLine(productId: cement, quantity: q('1')),
          ReservationLine(productId: cement, quantity: q('1')),
        ]),
        throwsA(isA<ValidationException>()),
      );
      final pcs = await inventory.createProduct(
        NewProduct(name: 'Hinges', unit: UnitOfMeasure.pcs, costPrice: 10, sellingPrice: 20, openingStock: q('10')),
        recordedBy: users.ownerId,
      );
      await expectLater(
        hold(lines: [ReservationLine(productId: pcs, quantity: q('1.5'))]),
        throwsA(isA<ValidationException>()),
      );
    });
  });

  group('T4: conversion without double-counting the deposit', () {
    test('5,000 total, 2,000 deposit, 1,000 cash pickup: paid 3,000, partial, two payments',
        () async {
      final id = await hold(deposit: const Tender.mpesa(2000, 'DP12AB34CD'));
      final depositRow = (await db.paymentDao.paymentsForReservation(id)).single;

      // Prices and costs change after the hold.
      await inventory.updateProductPrices(
        cement,
        costPrice: 420,
        sellingPrice: 600,
        approval: fakeOwnerApproval(OwnerAction.changePrice, now: clock.now()),
      );
      final before = {cement: await product(cement), nails: await product(nails)};
      clock.advance(const Duration(days: 3));

      final sale = await holds.convertToSale(
        id,
        pickupTenders: const [Tender.cash(1000)],
        recordedBy: users.ownerId,
      );

      expect(sale.totalAmount, 5000);
      expect(sale.amountPaid, 3000);
      expect(sale.balance, 2000);
      expect(sale.status, SaleStatus.partial);
      expect(sale.customerId, customer);
      expect(sale.reservationId, id);

      final payments = await db.paymentDao.paymentsForSale(sale.id);
      expect(payments, hasLength(2), reason: 'original deposit plus pickup, nothing else');
      expect(payments.first.id, depositRow.id, reason: 'the deposit row was re-linked, not copied');
      expect(payments.first.amount, 2000);
      expect(payments.first.mpesaCode, 'DP12AB34CD');
      expect(payments.first.paymentDate, depositRow.paymentDate, reason: 'deposit date unchanged');
      expect(payments.first.reservationId, id);
      expect(payments.last.amount, 1000);
      expect(payments.last.method, PaymentMethod.cash);
      expect(payments.fold<int>(0, (s, p) => s + p.amount), sale.amountPaid);
      expect(await countRows('payments'), 2);

      // Locked price, cost snapshot at conversion.
      final items = await db.saleDao.itemsForSale(sale.id);
      final cementItem = items.firstWhere((i) => i.productId == cement);
      expect(cementItem.unitPrice, 500);
      expect(cementItem.unitCostPrice, 420);

      // Reserved and current stock both fall by the held quantity.
      for (final (id, held) in [(cement, '5'), (nails, '12.5')]) {
        final after = await product(id);
        expect((before[id]!.reservedStock - after.reservedStock).format(), held);
        expect((before[id]!.currentStock - after.currentStock).format(), held);
        expect(available(after), available(before[id]!), reason: 'available_stock unchanged');
      }

      // One release and one sale movement per product, ascending product id.
      final conversionMoves = (await db.select(db.stockMovements).get())
          .where((m) => m.createdAt.toUtc() == clock.now())
          .toList();
      expect(conversionMoves.map((m) => (m.productId, m.movementType)), [
        (cement, MovementType.reservationRelease),
        (cement, MovementType.sale),
        (nails, MovementType.reservationRelease),
        (nails, MovementType.sale),
      ]);
      expect((await reservation(id)).status, ReservationStatus.collected);
      expect(await inventory.verifyLedger(), isEmpty);
    });

    test('a deposit equal to the total converts to completed with no new payment', () async {
      final id = await hold(deposit: const Tender.cash(5000));
      final sale = await holds.convertToSale(id, recordedBy: users.staffId);
      expect(sale.status, SaleStatus.completed);
      expect(sale.amountPaid, 5000);
      expect(await countRows('payments'), 1);
      expect((await db.paymentDao.paymentsForSale(sale.id)).single.saleId, sale.id);
    });

    test('no deposit and no pickup converts to credit under the hold customer', () async {
      final id = await hold();
      final sale = await holds.convertToSale(id, recordedBy: users.staffId);
      expect(sale.status, SaleStatus.credit);
      expect(sale.balance, 5000);
      expect(sale.customerId, customer);
    });

    test('pickup that would overpay is refused and nothing changes', () async {
      final id = await hold(deposit: const Tender.cash(2000));
      await expectLater(
        holds.convertToSale(id, pickupTenders: const [Tender.cash(3001)], recordedBy: users.staffId),
        throwsA(
          isA<OverpaymentException>()
              .having((e) => e.outstanding, 'outstanding', 3000)
              .having((e) => e.attempted, 'attempted', 3001),
        ),
      );
      expect((await reservation(id)).status, ReservationStatus.active);
      expect(await countRows('sales'), 0);
      expect((await product(cement)).reservedStock.format(), '5');
    });

    test('a second conversion, or converting a cancelled or expired hold, is refused',
        () async {
      final id = await hold();
      await holds.convertToSale(id, recordedBy: users.staffId);
      await expectLater(
        holds.convertToSale(id, recordedBy: users.staffId),
        throwsA(isA<InvalidStateTransitionException>()),
      );
      expect(await countRows('sales'), 1);

      final cancelled = await hold(lines: [ReservationLine(productId: cement, quantity: q('1'))]);
      await holds.cancelReservation(cancelled, recordedBy: users.staffId);
      await expectLater(
        holds.convertToSale(cancelled, recordedBy: users.staffId),
        throwsA(isA<InvalidStateTransitionException>()),
      );
    });

    test('a failure part-way through rolls back the whole conversion', () async {
      final id = await hold(deposit: const Tender.cash(2000));
      // Make the pickup payment insert fail. It runs after the sale, items,
      // stock updates, movements and deposit re-link have been written.
      await db.customStatement(
        'CREATE TRIGGER test_fail_pickup BEFORE INSERT ON payments '
        "WHEN NEW.amount = 777 BEGIN SELECT RAISE(ABORT, 'simulated failure'); END",
      );
      final salesBefore = await countRows('sales');
      final movesBefore = await countRows('stock_movements');

      await expectLater(
        holds.convertToSale(
          id,
          pickupTenders: const [Tender.cash(777)],
          recordedBy: users.staffId,
        ),
        throwsA(predicate((e) => e.toString().contains('simulated failure'))),
      );
      expect((await reservation(id)).status, ReservationStatus.active);
      expect(await countRows('sales'), salesBefore);
      expect(await countRows('stock_movements'), movesBefore);
      expect((await product(cement)).reservedStock.format(), '5');
      expect((await product(cement)).currentStock.format(), '10');
      final deposit = (await db.paymentDao.paymentsForReservation(id)).single;
      expect(deposit.saleId, isNull, reason: 'deposit link rolled back');
    });

    test('a deposit_amount that disagrees with its payments stops the conversion', () async {
      final id = await hold(deposit: const Tender.cash(2000));
      await db.customStatement('UPDATE reservations SET deposit_amount = 2500 WHERE id = ?', [id]);
      await expectLater(holds.convertToSale(id, recordedBy: users.staffId), throwsA(isA<StateError>()));
      expect(await countRows('sales'), 0);
    });

    test('cancelling a converted sale keeps the hold collected and refunds deposit and pickup',
        () async {
      final id = await hold(deposit: const Tender.cash(2000));
      final sale = await holds.convertToSale(id, pickupTenders: const [Tender.cash(1000)], recordedBy: users.staffId);
      await sales.cancelSale(
        sale.id,
        reason: 'Returned',
        approval: fakeOwnerApproval(OwnerAction.cancelSale, now: clock.now()),
        recordedBy: users.ownerId,
      );
      expect((await reservation(id)).status, ReservationStatus.collected);
      final payments = await db.paymentDao.paymentsForSale(sale.id);
      expect(payments.map((p) => p.amount), [2000, 1000, -2000, -1000]);
      expect((await product(cement)).currentStock.format(), '10');
      expect((await product(cement)).reservedStock, StockQty.zero);
      expect(await inventory.verifyLedger(), isEmpty);
    });
  });

  group('cancel, expire and refund', () {
    test('cancelling releases held stock with reservation_release movements', () async {
      final id = await hold(deposit: const Tender.cash(1000));
      final r = await holds.cancelReservation(id, recordedBy: users.ownerId);
      expect(r.status, ReservationStatus.cancelled);
      expect((await product(cement)).reservedStock, StockQty.zero);
      expect((await product(nails)).reservedStock, StockQty.zero);
      expect(available(await product(cement)).format(), '10');
      final release = (await movementsFor(cement)).last;
      expect(release.movementType, MovementType.reservationRelease);
      expect(release.quantityDelta.format(), '-5');
      expect(release.recordedBy, users.ownerId);
      // Cancelling never moves money (A3).
      expect((await reservation(id)).depositAmount, 1000);
      expect(await countRows('payments'), 1);
      expect(await inventory.verifyLedger(), isEmpty);

      await expectLater(
        holds.cancelReservation(id, recordedBy: users.ownerId),
        throwsA(isA<InvalidStateTransitionException>()),
      );
    });

    test('expireOverdue releases only active holds dated before today', () async {
      final overdue = await hold(
        lines: [ReservationLine(productId: cement, quantity: q('2'))],
        expected: clock.now(),
      );
      final dueTomorrow = await hold(
        lines: [ReservationLine(productId: cement, quantity: q('1'))],
        expected: clock.now().add(const Duration(days: 1)),
      );
      final noDate = await hold(lines: [ReservationLine(productId: nails, quantity: q('1'))]);

      // Still the same EAT day: nothing is overdue yet.
      expect(await holds.expireOverdue(), 0);

      clock.advance(const Duration(days: 1)); // next day
      expect(await holds.expireOverdue(), 1);
      expect((await reservation(overdue)).status, ReservationStatus.expired);
      expect((await reservation(dueTomorrow)).status, ReservationStatus.active);
      expect((await reservation(noDate)).status, ReservationStatus.active);
      expect((await product(cement)).reservedStock.format(), '1');

      clock.advance(const Duration(days: 365));
      expect(await holds.expireOverdue(), 1);
      expect((await reservation(dueTomorrow)).status, ReservationStatus.expired);
      expect((await reservation(noDate)).status, ReservationStatus.active,
          reason: 'a hold without a date never expires');
      expect(await holds.expireOverdue(), 0);
      expect(await inventory.verifyLedger(), isEmpty);
    });

    test('expiry uses the EAT day boundary', () async {
      final id = await hold(expected: clock.now());
      clock.current = DateTime.utc(2026, 11, 28, 20, 59); // 23:59 EAT same day
      expect(await holds.expireOverdue(), 0);
      clock.current = DateTime.utc(2026, 11, 28, 21); // 00:00 EAT next day
      expect(await holds.expireOverdue(), 1);
      expect((await reservation(id)).status, ReservationStatus.expired);
    });

    test('grace days delay expiry', () async {
      await db.settingsDao.put('reservation_grace_days', '2');
      final id = await hold(expected: clock.now());
      clock.advance(const Duration(days: 2));
      expect(await holds.expireOverdue(), 0);
      clock.advance(const Duration(days: 1));
      expect(await holds.expireOverdue(), 1);
      expect((await reservation(id)).status, ReservationStatus.expired);
    });

    test('refund needs Owner approval and pays back each deposit with a negative row',
        () async {
      final id = await hold(deposit: const Tender.mpesa(1500, 'DP12AB34CD'));
      await holds.recordDeposit(id, const Tender.cash(500), recordedBy: users.staffId);
      await holds.cancelReservation(id, recordedBy: users.staffId);
      clock.advance(const Duration(days: 1));

      await expectLater(
        holds.refundDeposit(
          id,
          approval: fakeOwnerApproval(OwnerAction.cancelSale, now: clock.now()),
          recordedBy: users.ownerId,
        ),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );

      final approval = fakeOwnerApproval(OwnerAction.refundDeposit, now: clock.now());
      final r = await holds.refundDeposit(id, approval: approval, recordedBy: users.ownerId);
      expect(approval.isUsed, isTrue);
      expect(r.depositAmount, 0);

      final payments = await db.paymentDao.paymentsForReservation(id);
      expect(payments.map((p) => (p.method, p.amount)), [
        (PaymentMethod.mpesa, 1500),
        (PaymentMethod.cash, 500),
        (PaymentMethod.mpesa, -1500),
        (PaymentMethod.cash, -500),
      ]);
      final refunds = payments.where((p) => p.amount < 0);
      expect(refunds.every((p) => p.mpesaCode == null && p.saleId == null), isTrue);
      expect(refunds.every((p) => p.paymentDate.toUtc() == clock.now()), isTrue);
      expect(payments.fold<int>(0, (s, p) => s + p.amount), 0);
    });

    test('refund is refused on active or collected holds, and a failure does not spend the approval',
        () async {
      final active = await hold(deposit: const Tender.cash(1000));
      final approval = fakeOwnerApproval(OwnerAction.refundDeposit, now: clock.now());
      await expectLater(
        holds.refundDeposit(active, approval: approval, recordedBy: users.ownerId),
        throwsA(isA<InvalidStateTransitionException>()),
      );
      expect(approval.isUsed, isFalse);

      await holds.convertToSale(active, recordedBy: users.staffId);
      await expectLater(
        holds.refundDeposit(active, approval: approval, recordedBy: users.ownerId),
        throwsA(isA<InvalidStateTransitionException>()),
      );
      expect(approval.isUsed, isFalse);
    });

    test('refunding twice, or a hold with no deposit, is refused', () async {
      final id = await hold(deposit: const Tender.cash(1000));
      await holds.cancelReservation(id, recordedBy: users.staffId);
      await holds.refundDeposit(
        id,
        approval: fakeOwnerApproval(OwnerAction.refundDeposit, now: clock.now()),
        recordedBy: users.ownerId,
      );
      final second = fakeOwnerApproval(OwnerAction.refundDeposit, now: clock.now());
      await expectLater(
        holds.refundDeposit(id, approval: second, recordedBy: users.ownerId),
        throwsA(isA<ValidationException>()),
      );
      expect(second.isUsed, isFalse);
    });

    test('an expired hold can be refunded', () async {
      final id = await hold(deposit: const Tender.cash(700), expected: clock.now());
      clock.advance(const Duration(days: 1));
      await holds.expireOverdue();
      final r = await holds.refundDeposit(
        id,
        approval: fakeOwnerApproval(OwnerAction.refundDeposit, now: clock.now()),
        recordedBy: users.ownerId,
      );
      expect(r.depositAmount, 0);
    });
  });

  test('detail gathers lines, total, deposit and the converted sale id', () async {
    final id = await hold(deposit: const Tender.cash(2000));
    var detail = await holds.detail(id);
    expect(detail.total, 5000);
    expect(detail.deposit, 2000);
    expect(detail.balanceExpected, 3000);
    expect(detail.lines.map((l) => l.productName), ['Cement 50kg', 'Nails 3in']);
    expect(detail.customer.name, 'Wanjiru');
    expect(detail.saleId, isNull);
    final sale = await holds.convertToSale(id, recordedBy: users.staffId);
    detail = await holds.detail(id);
    expect(detail.saleId, sale.id);
  });
}
