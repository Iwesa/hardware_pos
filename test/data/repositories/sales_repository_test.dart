import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart' show SqliteException;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/audit_dao.dart';
import 'package:hardware_pos/data/repositories/inventory_repository.dart';
import 'package:hardware_pos/data/repositories/payment_support.dart';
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
  late SalesRepository sales;
  late InventoryRepository inventory;
  late SeededUsers users;

  // Products used by most tests.
  late int nails; // kg, KES 180, cost 120, 20 kg
  late int cement; // bag, KES 750, cost 600, 10 bags
  late int hinges; // pcs, KES 25, cost 15, 100 pcs
  late int customer;

  setUp(() async {
    db = await createTestDb();
    clock = testClock();
    sales = SalesRepository(db, clock);
    inventory = InventoryRepository(db, clock);
    users = await seedUsers(db);

    Future<int> product(String name, UnitOfMeasure unit, int cost, int price, String qty) =>
        inventory.createProduct(
          NewProduct(
            name: name,
            unit: unit,
            costPrice: cost,
            sellingPrice: price,
            openingStock: q(qty),
          ),
          recordedBy: users.ownerId,
        );

    nails = await product('Nails 3in', UnitOfMeasure.kg, 120, 180, '20');
    cement = await product('Cement 50kg', UnitOfMeasure.bag, 600, 750, '10');
    hinges = await product('Hinges', UnitOfMeasure.pcs, 15, 25, '100');
    customer = await insertCustomer(db);
  });

  tearDown(() => db.close());

  Future<Product> product(int id) async => (await db.productDao.byId(id))!;

  Future<List<StockMovement>> saleMovements(int saleId) =>
      (db.select(db.stockMovements)
            ..where((m) => m.referenceId.equals(saleId))
            ..orderBy([(m) => OrderingTerm.asc(m.id)]))
          .get();

  Future<int> countRows(String table) async => (await db
          .customSelect('SELECT COUNT(*) AS c FROM $table')
          .getSingle())
      .read<int>('c');

  CheckoutRequest request(
    List<CheckoutLine> lines, {
    List<Tender> tenders = const [],
    int? customerId,
    int? recordedBy,
  }) => CheckoutRequest(
    lines: lines,
    tenders: tenders,
    customerId: customerId,
    recordedBy: recordedBy ?? users.staffId,
  );

  /// 2.5 kg x 180 = 450, 0.25 bag x 750 = 188 (187.5 rounded up),
  /// 10 pcs x 25 = 250. Total 888.
  List<CheckoutLine> threeLines() => [
    CheckoutLine(productId: nails, quantity: q('2.5')),
    CheckoutLine(productId: cement, quantity: q('0.25')),
    CheckoutLine(productId: hinges, quantity: q('10')),
  ];

  group('T2: multi-item split-payment checkout', () {
    test('cash + M-Pesa pays a three-line decimal cart in full', () async {
      final sale = await sales.checkout(
        request(
          threeLines(),
          tenders: [const Tender.cash(500), const Tender.mpesa(388, 'SK12AB34CD')],
        ),
      );

      expect(sale.totalAmount, 888);
      expect(sale.amountPaid, 888);
      expect(sale.balance, 0);
      expect(sale.status, SaleStatus.completed);
      expect(sale.recordedBy, users.staffId);
      expect(sale.customerId, isNull);
      expect(sale.saleNumber, 'S-20261128-0001');

      final items = await db.saleDao.itemsForSale(sale.id);
      expect(items.map((i) => i.lineTotal), [450, 188, 250]);
      expect(items.map((i) => i.unitPrice), [180, 750, 25]);
      expect(items.map((i) => i.unitCostPrice), [120, 600, 15]);
      expect(items.map((i) => i.quantity.thousandths), [2500, 250, 10000]);

      expect((await product(nails)).currentStock.format(), '17.5');
      expect((await product(cement)).currentStock.format(), '9.75');
      expect((await product(hinges)).currentStock.format(), '90');

      final movements = await saleMovements(sale.id);
      expect(movements, hasLength(3));
      expect(movements.every((m) => m.movementType == MovementType.sale), isTrue);
      expect(movements.map((m) => m.quantityDelta.thousandths), [-2500, -250, -10000]);
      expect(movements.every((m) => m.recordedBy == users.staffId), isTrue);
      expect(await inventory.verifyLedger(), isEmpty);

      final payments = await db.paymentDao.paymentsForSale(sale.id);
      expect(payments, hasLength(2));
      expect(payments[0].method, PaymentMethod.cash);
      expect(payments[0].amount, 500);
      expect(payments[0].mpesaCode, isNull);
      expect(payments[1].method, PaymentMethod.mpesa);
      expect(payments[1].amount, 388);
      expect(payments[1].mpesaCode, 'SK12AB34CD');
      expect(payments.every((p) => !p.isBulkSettlement), isTrue);
      expect(payments.every((p) => p.recordedBy == users.staffId), isTrue);
      expect(payments.every((p) => p.paymentDate.toUtc() == clock.now()), isTrue);
    });

    test('lines are processed in ascending product id order', () async {
      final sale = await sales.checkout(
        request(
          threeLines().reversed.toList(),
          tenders: [const Tender.cash(888)],
        ),
      );
      final items = await db.saleDao.itemsForSale(sale.id);
      expect(items.map((i) => i.productId), [nails, cement, hinges]);
      final itemIds = (await (db.select(db.saleItems)
                ..where((i) => i.saleId.equals(sale.id))
                ..orderBy([(i) => OrderingTerm.asc(i.id)]))
              .get())
          .map((i) => i.productId);
      expect(itemIds, [nails, cement, hinges], reason: 'insert order');
      expect(
        (await saleMovements(sale.id)).map((m) => m.productId),
        [nails, cement, hinges],
      );
    });

    test('sale numbers follow the EAT day sequence', () async {
      final a = await sales.checkout(
        request([CheckoutLine(productId: hinges, quantity: q('1'))], tenders: [const Tender.cash(25)]),
      );
      final b = await sales.checkout(
        request([CheckoutLine(productId: hinges, quantity: q('1'))], tenders: [const Tender.cash(25)]),
      );
      clock.current = DateTime.utc(2026, 11, 28, 21); // 00:00 EAT on the 29th
      final c = await sales.checkout(
        request([CheckoutLine(productId: hinges, quantity: q('1'))], tenders: [const Tender.cash(25)]),
      );
      expect([a.saleNumber, b.saleNumber, c.saleNumber],
          ['S-20261128-0001', 'S-20261128-0002', 'S-20261129-0001']);
    });

    test('partial payment with a customer is partial', () async {
      final sale = await sales.checkout(
        request(threeLines(), tenders: [const Tender.cash(300)], customerId: customer),
      );
      expect(sale.status, SaleStatus.partial);
      expect(sale.amountPaid, 300);
      expect(sale.balance, 588);
      expect(sale.customerId, customer);
    });

    test('no payment with a customer is credit', () async {
      final sale = await sales.checkout(request(threeLines(), customerId: customer));
      expect(sale.status, SaleStatus.credit);
      expect(sale.amountPaid, 0);
      expect(sale.balance, 888);
      expect(await db.paymentDao.paymentsForSale(sale.id), isEmpty);
    });

    test('a balance without a customer is refused and writes nothing', () async {
      for (final tenders in [<Tender>[], [const Tender.cash(100)]]) {
        await expectLater(
          sales.checkout(request(threeLines(), tenders: tenders)),
          throwsA(isA<CustomerRequiredException>()),
        );
      }
      expect(await countRows('sales'), 0);
      expect(await countRows('payments'), 0);
      expect((await product(nails)).currentStock.format(), '20');
    });

    test('a walk-in customer may be attached to a fully paid sale', () async {
      final sale = await sales.checkout(
        request(threeLines(), tenders: [const Tender.cash(888)], customerId: customer),
      );
      expect(sale.customerId, customer);
      expect(sale.status, SaleStatus.completed);
    });

    test('an unknown customer is refused', () async {
      await expectLater(
        sales.checkout(request(threeLines(), customerId: 999)),
        throwsA(isA<NotFoundException>()),
      );
    });

    test('unit_cost_price snapshot survives a later cost change', () async {
      final sale = await sales.checkout(
        request([CheckoutLine(productId: cement, quantity: q('2'))], tenders: [const Tender.cash(1500)]),
      );
      await inventory.updateProductPrices(
        cement,
        costPrice: 700,
        sellingPrice: 900,
        approval: fakeOwnerApproval(OwnerAction.changePrice, now: clock.now()),
      );
      final item = (await db.saleDao.itemsForSale(sale.id)).single;
      expect(item.unitCostPrice, 600);
      expect(item.unitPrice, 750);
      expect((await product(cement)).costPrice, 700);
    });

    test('overpayment is refused', () async {
      await expectLater(
        sales.checkout(
          request(threeLines(), tenders: [const Tender.cash(500), const Tender.mpesa(389, 'SK12AB34CD')]),
        ),
        throwsA(
          isA<OverpaymentException>()
              .having((e) => e.outstanding, 'outstanding', 888)
              .having((e) => e.attempted, 'attempted', 889),
        ),
      );
      await expectLater(
        sales.checkout(request(threeLines(), tenders: [const Tender.mpesa(900, 'SK12AB34CD')])),
        throwsA(isA<OverpaymentException>()),
      );
      expect(await countRows('sales'), 0);
    });

    test('zero or negative tenders are refused', () async {
      for (final amount in [0, -5]) {
        await expectLater(
          sales.checkout(request(threeLines(), tenders: [Tender.cash(amount)], customerId: customer)),
          throwsA(isA<ValidationException>()),
        );
      }
    });

    test('a cash tender with an M-Pesa code is refused', () async {
      await expectLater(
        sales.checkout(
          request(
            threeLines(),
            tenders: [const Tender(method: PaymentMethod.cash, amount: 888, mpesaCode: 'SK12AB34CD')],
          ),
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('duplicate product lines are refused before touching the database', () async {
      await expectLater(
        sales.checkout(
          request(
            [
              CheckoutLine(productId: cement, quantity: q('1')),
              CheckoutLine(productId: cement, quantity: q('2')),
            ],
            tenders: [const Tender.cash(2250)],
          ),
        ),
        throwsA(isA<ValidationException>().having((e) => e.field, 'field', 'lines')),
      );
      expect(await countRows('sales'), 0);
    });

    test('empty carts, zero quantities and whole-only units are validated', () async {
      await expectLater(sales.checkout(request(const [])), throwsA(isA<ValidationException>()));
      await expectLater(
        sales.checkout(request([CheckoutLine(productId: cement, quantity: StockQty.zero)])),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(
        sales.checkout(
          request([CheckoutLine(productId: hinges, quantity: q('1.5'))], tenders: [const Tender.cash(38)]),
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('inactive and unknown products are refused', () async {
      await db.customStatement('UPDATE products SET is_active = 0 WHERE id = ?', [hinges]);
      await expectLater(
        sales.checkout(request([CheckoutLine(productId: hinges, quantity: q('1'))], tenders: [const Tender.cash(25)])),
        throwsA(isA<NotFoundException>()),
      );
      await expectLater(
        sales.checkout(request([CheckoutLine(productId: 999, quantity: q('1'))])),
        throwsA(isA<NotFoundException>()),
      );
    });
  });

  group('insufficient available stock', () {
    test('a later line over stock rolls back earlier lines, the sale and payments',
        () async {
      await expectLater(
        sales.checkout(
          request(
            [
              CheckoutLine(productId: nails, quantity: q('2.5')),
              CheckoutLine(productId: hinges, quantity: q('101')),
            ],
            tenders: [const Tender.mpesa(450, 'SK12AB34CD')],
            customerId: customer,
          ),
        ),
        throwsA(
          isA<InsufficientStockException>()
              .having((e) => e.productId, 'productId', hinges)
              .having((e) => e.requested.format(), 'requested', '101')
              .having((e) => e.available.format(), 'available', '100'),
        ),
      );
      expect((await product(nails)).currentStock.format(), '20');
      expect(await countRows('sales'), 0);
      expect(await countRows('sale_items'), 0);
      expect(await countRows('payments'), 0);
      expect(await saleMovements(1), isEmpty);
      // The M-Pesa code was not consumed by the failed sale.
      await sales.checkout(
        request([CheckoutLine(productId: nails, quantity: q('2.5'))], tenders: [const Tender.mpesa(450, 'SK12AB34CD')]),
      );
    });

    test('reserved stock is not available for sale', () async {
      await db.customStatement('UPDATE products SET reserved_stock = 8000 WHERE id = ?', [cement]);
      await expectLater(
        sales.checkout(request([CheckoutLine(productId: cement, quantity: q('2.5'))], customerId: customer)),
        throwsA(
          isA<InsufficientStockException>()
              .having((e) => e.available.format(), 'available', '2'),
        ),
      );
      final sale = await sales.checkout(
        request([CheckoutLine(productId: cement, quantity: q('2'))], tenders: [const Tender.cash(1500)]),
      );
      expect(sale.status, SaleStatus.completed);
      final p = await product(cement);
      expect((p.currentStock - p.reservedStock), StockQty.zero);
    });

    test('selling exactly the available stock is allowed', () async {
      await sales.checkout(
        request([CheckoutLine(productId: nails, quantity: q('20'))], tenders: [const Tender.cash(3600)]),
      );
      expect((await product(nails)).currentStock, StockQty.zero);
    });
  });

  group('price adjustments (no PIN, audited)', () {
    List<CheckoutLine> discounted() => [CheckoutLine(productId: cement, quantity: q('2'), unitPrice: 700)];

    test('a different price needs no approval and keeps the catalog price on the line', () async {
      final sale = await sales.checkout(
        request(discounted(), tenders: [const Tender.cash(1400)]),
      );
      expect(sale.totalAmount, 1400);
      final item = (await db.saleDao.itemsForSale(sale.id)).single;
      expect(item.unitPrice, 700);
      expect(item.originalUnitPrice, 750);
    });

    test('an adjusted line writes one audit_log record naming the sale and both prices', () async {
      final sale = await sales.checkout(
        request(discounted(), tenders: [const Tender.cash(1400)], recordedBy: users.staffId),
      );
      final item = (await db.saleDao.itemsForSale(sale.id)).single;
      final entries = await db.auditDao.forAction(AuditActions.priceAdjusted);
      expect(entries, hasLength(1));
      expect(entries.single.entityType, AuditActions.saleItemEntity);
      expect(entries.single.entityId, item.id);
      expect(entries.single.recordedBy, users.staffId);
      expect(entries.single.details, contains(sale.saleNumber));
      expect(entries.single.details, contains('KES 750'));
      expect(entries.single.details, contains('KES 700'));
    });

    test('a price above the catalog price is an adjustment too', () async {
      final sale = await sales.checkout(
        request(
          [CheckoutLine(productId: cement, quantity: q('1'), unitPrice: 800)],
          tenders: [const Tender.cash(800)],
        ),
      );
      final item = (await db.saleDao.itemsForSale(sale.id)).single;
      expect((item.unitPrice, item.originalUnitPrice), (800, 750));
      expect(await db.auditDao.forAction(AuditActions.priceAdjusted), hasLength(1));
    });

    test('selling at the catalog price writes no audit record', () async {
      final sale = await sales.checkout(
        request(
          [CheckoutLine(productId: cement, quantity: q('1'), unitPrice: 750)],
          tenders: [const Tender.cash(750)],
        ),
      );
      expect(sale.status, SaleStatus.completed);
      final item = (await db.saleDao.itemsForSale(sale.id)).single;
      expect(item.originalUnitPrice, item.unitPrice);
      expect(await db.auditDao.forAction(AuditActions.priceAdjusted), isEmpty);
    });

    test('a zero or negative price is refused and nothing is written', () async {
      for (final price in [0, -5]) {
        await expectLater(
          sales.checkout(
            request([CheckoutLine(productId: cement, quantity: q('1'), unitPrice: price)]),
          ),
          throwsA(isA<ValidationException>()),
        );
      }
      expect(await countRows('sales'), 0);
      expect(await countRows('audit_log'), 0);
    });

    test('a failed sale rolls back its audit record', () async {
      await expectLater(
        sales.checkout(request(discounted())), // unpaid and no customer
        throwsA(isA<CustomerRequiredException>()),
      );
      expect(await countRows('audit_log'), 0);
    });

    test('receipt lines and sold items report the adjustment', () async {
      final sale = await sales.checkout(
        request(discounted(), tenders: [const Tender.cash(1400)]),
      );
      final receipt = await sales.receipt(sale.id);
      expect(receipt.lines.single.isPriceAdjusted, isTrue);
      expect(receipt.lines.single.originalUnitPrice, 750);
      final adjusted = await sales.priceAdjustedItems();
      expect(adjusted.single.saleNumber, sale.saleNumber);
      expect(adjusted.single.originalUnitPrice, 750);
    });
  });
  group('T3: M-Pesa codes', () {
    test('codes are trimmed and uppercased before validation and storage', () async {
      final sale = await sales.checkout(
        request(threeLines(), tenders: [const Tender.mpesa(888, ' ab12cd34ef ')]),
      );
      final payment = (await db.paymentDao.paymentsForSale(sale.id)).single;
      expect(payment.mpesaCode, 'AB12CD34EF');
    });

    test('a code used on an earlier sale is refused, naming that sale', () async {
      final first = await sales.checkout(
        request(threeLines(), tenders: [const Tender.mpesa(888, 'SK12AB34CD')]),
      );
      await expectLater(
        sales.checkout(
          request(
            [CheckoutLine(productId: hinges, quantity: q('1'))],
            tenders: [const Tender.mpesa(25, 'sk12ab34cd')],
          ),
        ),
        throwsA(
          isA<DuplicateMpesaCodeException>()
              .having((e) => e.code, 'code', 'SK12AB34CD')
              .having((e) => e.usedBy, 'usedBy', 'sale ${first.saleNumber}'),
        ),
      );
      expect(await countRows('sales'), 1);
      expect((await product(hinges)).currentStock.format(), '90');
    });

    test('the same code twice in one request is refused', () async {
      await expectLater(
        sales.checkout(
          request(
            threeLines(),
            tenders: [const Tender.mpesa(400, 'SK12AB34CD'), const Tender.mpesa(488, 'sk12ab34cd ')],
          ),
        ),
        throwsA(isA<DuplicateMpesaCodeException>()),
      );
      expect(await countRows('payments'), 0);
    });

    test('the manual override does not bypass duplicate detection', () async {
      await sales.checkout(
        request(threeLines(), tenders: [const Tender.mpesa(888, 'BANK-REF-77', mpesaOverride: true)]),
      );
      await expectLater(
        sales.checkout(
          request(
            [CheckoutLine(productId: hinges, quantity: q('1'))],
            tenders: [const Tender.mpesa(25, 'bank-ref-77', mpesaOverride: true)],
          ),
        ),
        throwsA(isA<DuplicateMpesaCodeException>()),
      );
    });

    test('a 9 character code is refused without override and accepted with it', () async {
      await expectLater(
        sales.checkout(request(threeLines(), tenders: [const Tender.mpesa(888, 'SK12AB34C')])),
        throwsA(isA<InvalidMpesaCodeException>()),
      );
      expect(await countRows('sales'), 0);
      final sale = await sales.checkout(
        request(
          threeLines(),
          tenders: [const Tender.mpesa(888, 'SK12AB34C', mpesaOverride: true)],
        ),
      );
      expect((await db.paymentDao.paymentsForSale(sale.id)).single.mpesaCode, 'SK12AB34C');
    });

    test('an M-Pesa tender with no code is refused', () async {
      await expectLater(
        sales.checkout(
          request(threeLines(), tenders: [const Tender(method: PaymentMethod.mpesa, amount: 888)]),
        ),
        throwsA(isA<InvalidMpesaCodeException>()),
      );
    });

    test('a code used in a bulk settlement cannot be reused on a sale', () async {
      final credit = await sales.checkout(request(threeLines(), customerId: customer));
      await insertPayment(
        db,
        recordedBy: users.staffId,
        saleId: credit.id,
        amount: 100,
        method: PaymentMethod.mpesa,
        mpesaCode: 'BULKCODE01',
        isBulk: true,
      );
      await expectLater(
        sales.checkout(
          request([CheckoutLine(productId: hinges, quantity: q('1'))], tenders: [const Tender.mpesa(25, 'BULKCODE01')]),
        ),
        throwsA(isA<DuplicateMpesaCodeException>()),
      );
    });

    test('bulk-settlement rows may share a code (index allows it)', () async {
      final a = await sales.checkout(request(threeLines(), customerId: customer));
      final b = await sales.checkout(
        request([CheckoutLine(productId: hinges, quantity: q('4'))], customerId: customer),
      );
      for (final saleId in [a.id, b.id]) {
        await insertPayment(
          db,
          recordedBy: users.staffId,
          saleId: saleId,
          amount: 50,
          method: PaymentMethod.mpesa,
          mpesaCode: 'BULKCODE02',
          isBulk: true,
        );
      }
      final shared = await (db.select(db.payments)
            ..where((p) => p.mpesaCode.equals('BULKCODE02')))
          .get();
      expect(shared, hasLength(2));
    });

    test('an ux_payments_mpesa_code violation becomes DuplicateMpesaCodeException',
        () async {
      final sale = await sales.checkout(
        request(threeLines(), tenders: [const Tender.mpesa(888, 'SK12AB34CD')]),
      );
      // Provoke the real index error by inserting past the repository check.
      Object? raw;
      try {
        await insertPayment(
          db,
          recordedBy: users.staffId,
          saleId: sale.id,
          amount: 1,
          method: PaymentMethod.mpesa,
          mpesaCode: 'SK12AB34CD',
        );
      } catch (e) {
        raw = e;
      }
      expect(raw, isA<SqliteException>());
      expect(PaymentSupport.isDuplicateMpesaCode(raw!), isTrue);

      await expectLater(
        PaymentSupport.translateDbErrors(
          () => insertPayment(
            db,
            recordedBy: users.staffId,
            saleId: sale.id,
            amount: 1,
            method: PaymentMethod.mpesa,
            mpesaCode: 'SK12AB34CD',
          ),
          codeHint: () => 'SK12AB34CD',
        ),
        throwsA(isA<DuplicateMpesaCodeException>().having((e) => e.code, 'code', 'SK12AB34CD')),
      );
    });

    test('other database errors are not mistaken for duplicate codes', () async {
      Object? raw;
      try {
        await db.customStatement('UPDATE products SET current_stock = -1');
      } catch (e) {
        raw = e;
      }
      expect(raw, isNotNull);
      expect(PaymentSupport.isDuplicateMpesaCode(raw!), isFalse);
      await expectLater(
        PaymentSupport.translateDbErrors(
          () => db.customStatement('UPDATE products SET current_stock = -1'),
        ),
        throwsA(isA<SqliteException>()),
      );
    });
  });

  group('recordSalePayment', () {
    late Sale credit;

    setUp(() async {
      credit = await sales.checkout(request(threeLines(), customerId: customer));
    });

    test('moves credit to partial, then to completed', () async {
      clock.advance(const Duration(days: 1));
      var sale = await sales.recordSalePayment(
        credit.id,
        const Tender.cash(300),
        recordedBy: users.ownerId,
      );
      expect(sale.status, SaleStatus.partial);
      expect(sale.amountPaid, 300);
      expect(sale.balance, 588);

      sale = await sales.recordSalePayment(
        credit.id,
        const Tender.mpesa(588, 'qw12er34ty'),
        recordedBy: users.ownerId,
      );
      expect(sale.status, SaleStatus.completed);
      expect(sale.balance, 0);

      final payments = await db.paymentDao.paymentsForSale(credit.id);
      expect(payments.map((p) => p.amount), [300, 588]);
      expect(payments.last.mpesaCode, 'QW12ER34TY');
      expect(payments.every((p) => !p.isBulkSettlement), isTrue);
      expect(payments.first.paymentDate.toUtc(), clock.now());
    });

    test('an amount above the balance is refused', () async {
      await expectLater(
        sales.recordSalePayment(credit.id, const Tender.cash(889), recordedBy: users.ownerId),
        throwsA(
          isA<OverpaymentException>()
              .having((e) => e.outstanding, 'outstanding', 888)
              .having((e) => e.attempted, 'attempted', 889),
        ),
      );
      expect(await db.paymentDao.paymentsForSale(credit.id), isEmpty);
    });

    test('a completed sale cannot take more payments', () async {
      await sales.recordSalePayment(credit.id, const Tender.cash(888), recordedBy: users.ownerId);
      await expectLater(
        sales.recordSalePayment(credit.id, const Tender.cash(1), recordedBy: users.ownerId),
        throwsA(isA<InvalidStateTransitionException>()),
      );
    });

    test('duplicate codes are refused on later payments too', () async {
      await sales.checkout(
        request([CheckoutLine(productId: hinges, quantity: q('1'))], tenders: [const Tender.mpesa(25, 'SK12AB34CD')]),
      );
      await expectLater(
        sales.recordSalePayment(credit.id, const Tender.mpesa(100, 'SK12AB34CD'), recordedBy: users.ownerId),
        throwsA(isA<DuplicateMpesaCodeException>()),
      );
      expect((await db.saleDao.byId(credit.id))!.amountPaid, 0);
    });
  });

  group('cancelSale', () {
    late Sale sale;

    setUp(() async {
      sale = await sales.checkout(
        request(
          threeLines(),
          tenders: [const Tender.cash(500), const Tender.mpesa(300, 'SK12AB34CD')],
          customerId: customer,
        ),
      );
    });

    OwnerApproval approval() => fakeOwnerApproval(OwnerAction.cancelSale, now: clock.now());

    test('needs an Owner approval for cancelSale', () async {
      await expectLater(
        sales.cancelSale(
          sale.id,
          reason: 'Wrong items',
          approval: fakeOwnerApproval(OwnerAction.changePrice, now: clock.now()),
          recordedBy: users.staffId,
        ),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      expect((await db.saleDao.byId(sale.id))!.status, SaleStatus.partial);
    });

    test('needs a reason of 1 to 200 characters', () async {
      for (final reason in ['', '  ', 'x' * 201]) {
        final a = approval();
        await expectLater(
          sales.cancelSale(sale.id, reason: reason, approval: a, recordedBy: users.staffId),
          throwsA(isA<ValidationException>()),
        );
        expect(a.isUsed, isFalse);
      }
    });

    test('returns stock, refunds every payment and marks the sale cancelled', () async {
      clock.advance(const Duration(days: 2));
      final a = approval();
      final cancelled = await sales.cancelSale(
        sale.id,
        reason: 'Customer changed mind',
        approval: a,
        recordedBy: users.ownerId,
      );
      expect(a.isUsed, isTrue);
      expect(cancelled.status, SaleStatus.cancelled);
      // Totals stay as history.
      expect(cancelled.totalAmount, 888);
      expect(cancelled.amountPaid, 800);
      expect(cancelled.notes, contains('Customer changed mind'));

      expect((await product(nails)).currentStock.format(), '20');
      expect((await product(cement)).currentStock.format(), '10');
      expect((await product(hinges)).currentStock.format(), '100');

      final returns = (await saleMovements(sale.id))
          .where((m) => m.movementType == MovementType.saleReturn)
          .toList();
      expect(returns.map((m) => m.productId), [nails, cement, hinges]);
      expect(returns.map((m) => m.quantityDelta.thousandths), [2500, 250, 10000]);
      expect(returns.every((m) => m.reason!.contains('Customer changed mind')), isTrue);
      expect(returns.every((m) => m.recordedBy == users.ownerId), isTrue);
      expect(await inventory.verifyLedger(), isEmpty);

      final payments = await db.paymentDao.paymentsForSale(sale.id);
      expect(payments.map((p) => p.amount), [500, 300, -500, -300]);
      final refunds = payments.where((p) => p.amount < 0).toList();
      expect(refunds.map((p) => p.method), [PaymentMethod.cash, PaymentMethod.mpesa]);
      expect(refunds.every((p) => p.mpesaCode == null), isTrue);
      expect(refunds.every((p) => p.paymentDate.toUtc() == clock.now()), isTrue);
      expect(refunds.first.notes, contains('#${payments.first.id}'));
      expect(payments.fold<int>(0, (s, p) => s + p.amount), 0);
    });

    test('a cancelled sale no longer counts as open', () async {
      expect(await db.saleDao.openSalesForCustomer(customer), hasLength(1));
      await sales.cancelSale(sale.id, reason: 'Error', approval: approval(), recordedBy: users.ownerId);
      expect(await db.saleDao.openSalesForCustomer(customer), isEmpty);
    });

    test('cannot cancel twice', () async {
      await sales.cancelSale(sale.id, reason: 'Error', approval: approval(), recordedBy: users.ownerId);
      final second = approval();
      await expectLater(
        sales.cancelSale(sale.id, reason: 'Again', approval: second, recordedBy: users.ownerId),
        throwsA(isA<InvalidStateTransitionException>()),
      );
      expect(second.isUsed, isFalse);
      expect(await db.paymentDao.paymentsForSale(sale.id), hasLength(4));
    });

    test('a cancelled sale refuses further payments', () async {
      await sales.cancelSale(sale.id, reason: 'Error', approval: approval(), recordedBy: users.ownerId);
      await expectLater(
        sales.recordSalePayment(sale.id, const Tender.cash(10), recordedBy: users.ownerId),
        throwsA(isA<InvalidStateTransitionException>()),
      );
    });
  });

  group('receipt data', () {
    test('collects lines, payments, customer, server and shop', () async {
      await db.settingsDao.put('shop_name', 'Mwangi Hardware');
      await db.settingsDao.put('shop_phone', '0712345678');
      final sale = await sales.checkout(
        request(threeLines(), tenders: [const Tender.cash(500)], customerId: customer),
      );
      final data = await sales.receipt(sale.id);
      expect(data.shopName, 'Mwangi Hardware');
      expect(data.servedBy, 'Staff');
      expect(data.customer!.name, 'Wanjiru');
      expect(data.lines.map((l) => l.productName), ['Nails 3in', 'Cement 50kg', 'Hinges']);
      expect(data.payments.single.amount, 500);
    });
  });
}
