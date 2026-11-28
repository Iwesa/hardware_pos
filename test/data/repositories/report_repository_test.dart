import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/dashboard_dao.dart';
import 'package:hardware_pos/data/repositories/customer_repository.dart';
import 'package:hardware_pos/data/repositories/inventory_repository.dart';
import 'package:hardware_pos/data/repositories/report_repository.dart';
import 'package:hardware_pos/data/repositories/reservation_models.dart';
import 'package:hardware_pos/data/repositories/reservation_repository.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/test_db.dart';

StockQty q(String text) => StockQty.tryParse(text)!;

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late ReportRepository reports;
  late SalesRepository sales;
  late InventoryRepository inventory;
  late ReservationRepository holds;
  late CustomerRepository customers;
  late SeededUsers users;
  late int cement; // bag, price 750, cost 600
  late int customer;

  setUp(() async {
    db = await createTestDb();
    clock = testClock(); // 2026-11-28 12:00 EAT
    reports = ReportRepository(db);
    sales = SalesRepository(db, clock);
    inventory = InventoryRepository(db, clock);
    holds = ReservationRepository(db, clock);
    customers = CustomerRepository(db, clock);
    users = await seedUsers(db);
    cement = await inventory.createProduct(
      NewProduct(
        name: 'Cement',
        unit: UnitOfMeasure.bag,
        costPrice: 600,
        sellingPrice: 750,
        openingStock: q('100'),
        minStockLevel: q('5'),
      ),
      recordedBy: users.ownerId,
    );
    customer = await insertCustomer(db);
  });

  tearDown(() => db.close());

  Future<Sale> sell(String qty, {List<Tender> tenders = const [], int? customerId}) => sales.checkout(
    CheckoutRequest(
      lines: [CheckoutLine(productId: cement, quantity: q(qty))],
      tenders: tenders,
      customerId: customerId,
      recordedBy: users.staffId,
    ),
  );

  group('daily report', () {
    test('cash flow by method includes sales, deposits and debt payments on the day received',
        () async {
      await sell('2', tenders: const [Tender.cash(1000), Tender.mpesa(500, 'SA12AB34CD')]); // 1,500
      await holds.createReservation(
        NewReservation(
          customerId: customer,
          lines: [ReservationLine(productId: cement, quantity: q('4'))],
          deposit: const Tender.mpesa(800, 'DP12AB34CD'),
          recordedBy: users.staffId,
        ),
      );
      await sell('1', customerId: customer); // 750 on credit
      await customers.settleDebt(customer, const Tender.cash(300), recordedBy: users.staffId);

      final r = await reports.dailyReport(clock.now());
      expect(r.cashIn, 1300);
      expect(r.mpesaIn, 1300);
      expect(r.netIn, 2600);
      expect(r.salesCount, 2);
      expect(r.revenue, 2250);
      expect(r.cogs, 1800);
      expect(r.margin, 450);
      expect(r.unpaidCredit, 450);
      expect(r.sales, hasLength(2));
      expect(r.label, '2026-11-28');
    });

    test('refunds are negative on the day they are paid out, not the sale day', () async {
      final sale = await sell('2', tenders: const [Tender.cash(1500)]);
      clock.advance(const Duration(days: 1));
      await sales.cancelSale(
        sale.id,
        reason: 'Returned',
        approval: fakeOwnerApproval(OwnerAction.cancelSale, now: clock.now()),
        recordedBy: users.ownerId,
      );

      final saleDay = await reports.dailyReport(testNow);
      expect(saleDay.cashIn, 1500, reason: 'the original takings stay on the sale day');
      expect(saleDay.salesCount, 0, reason: 'cancelled sales are excluded from sales figures');
      expect(saleDay.revenue, 0);
      expect(saleDay.sales.single.id, sale.id, reason: 'but still listed');

      final refundDay = await reports.dailyReport(clock.now());
      expect(refundDay.cashIn, -1500);
      expect(refundDay.salesCount, 0);
    });

    test('margin uses the snapshotted cost, not the current one', () async {
      await sell('2', tenders: const [Tender.cash(1500)]);
      await inventory.updateProductPrices(
        cement,
        costPrice: 700,
        sellingPrice: 900,
        approval: fakeOwnerApproval(OwnerAction.changePrice, now: clock.now()),
      );
      final r = await reports.dailyReport(clock.now());
      expect(r.cogs, 1200);
      expect(r.margin, 300);
    });

    test('cost of goods rounds half up per line like StockQty.priceFor', () async {
      // 0.25 bag at cost 600 = 150; 0.001 bag at cost 600 = 0.6 -> 1.
      await sell('0.25', tenders: const [Tender.cash(188)]);
      await sell('0.001', tenders: const [Tender.cash(1)]);
      final r = await reports.dailyReport(clock.now());
      expect(r.revenue, 188 + 1);
      expect(r.cogs, 150 + 1);
    });

    test('EAT day boundary: 21:00 UTC belongs to the next day', () async {
      clock.current = DateTime.utc(2026, 11, 28, 20, 59); // 23:59 EAT, 28th
      await sell('1', tenders: const [Tender.cash(750)]);
      clock.current = DateTime.utc(2026, 11, 28, 21); // 00:00 EAT, 29th
      await sell('1', tenders: const [Tender.mpesa(750, 'NX12AB34CD')]);

      final day28 = await reports.dailyReport(DateTime.utc(2026, 11, 28, 9));
      final day29 = await reports.dailyReport(DateTime.utc(2026, 11, 29, 9));
      expect((day28.cashIn, day28.mpesaIn, day28.salesCount), (750, 0, 1));
      expect((day29.cashIn, day29.mpesaIn, day29.salesCount), (0, 750, 1));
      expect(day28.days.single.day, '2026-11-28');
      expect(day29.days.single.day, '2026-11-29');
    });

    test('an empty day is empty', () async {
      final r = await reports.dailyReport(DateTime.utc(2026, 1, 1, 9));
      expect(r.isEmpty, isTrue);
      expect((r.netIn, r.revenue, r.unpaidCredit), (0, 0, 0));
    });

    test('unpaid credit counts what is still owed on that period’s sales', () async {
      await sell('2', customerId: customer); // 1,500 credit
      clock.advance(const Duration(days: 1));
      await customers.settleDebt(customer, const Tender.cash(1000), recordedBy: users.staffId);
      await sell('1', customerId: customer); // new credit today, not in the 28th

      final r = await reports.dailyReport(testNow);
      expect(r.unpaidCredit, 500);
      expect(r.cashIn, 0, reason: 'the debt payment was received on the 29th');
    });
  });

  group('monthly report', () {
    test('per-day rows add up to the month totals', () async {
      for (final day in [3, 3, 15, 28]) {
        clock.current = DateTime.utc(2026, 11, day, 9);
        await sell('1', tenders: const [Tender.cash(750)]);
      }
      clock.current = DateTime.utc(2026, 12, 1, 9); // next month, excluded
      await sell('1', tenders: const [Tender.cash(750)]);

      final r = await reports.monthlyReport(DateTime.utc(2026, 11, 20));
      expect(r.label, '2026-11');
      expect(r.days.map((d) => (d.day, d.salesCount)), [
        ('2026-11-03', 2),
        ('2026-11-15', 1),
        ('2026-11-28', 1),
      ]);
      expect(r.salesCount, 4);
      expect(r.revenue, r.days.fold<int>(0, (s, d) => s + d.revenue));
      expect(r.cashIn, 3000);
      expect(r.margin, 600);
    });

    test('the month starts at 00:00 EAT on the 1st', () async {
      clock.current = DateTime.utc(2026, 10, 31, 21, 30); // 00:30 EAT on 1 Nov
      await sell('1', tenders: const [Tender.cash(750)]);
      expect((await reports.monthlyReport(DateTime.utc(2026, 11, 10))).salesCount, 1);
      expect((await reports.monthlyReport(DateTime.utc(2026, 10, 10))).salesCount, 0);
    });
  });

  group('dashboard streams', () {
    final from = EatTime.startOfDay(testNow);
    final to = EatTime.endOfDayExclusive(testNow);

    test('takings emit again after a sale commits', () async {
      final stream = reports.watchTakings(from, to).map((t) => (t.cash, t.mpesa));
      final expectation = expectLater(stream, emitsInOrder([(0, 0), (500, 250)]));
      await pumpEventQueue();
      await sell('1', tenders: const [Tender.cash(500), Tender.mpesa(250, 'DB12AB34CD')]);
      await expectation;
    });

    test('sales value, margin and credit react to checkout and cancellation', () async {
      final value = expectLater(reports.watchSalesValue(from, to), emitsInOrder([0, 1500, 0]));
      final margin = expectLater(reports.watchMargin(from, to), emitsInOrder([0, 300, 0]));
      final credit = expectLater(reports.watchOutstandingCredit(), emitsInOrder([0, 1500, 0]));
      await pumpEventQueue();
      final sale = await sell('2', customerId: customer);
      await pumpEventQueue();
      await sales.cancelSale(
        sale.id,
        reason: 'Error',
        approval: fakeOwnerApproval(OwnerAction.cancelSale, now: clock.now()),
        recordedBy: users.ownerId,
      );
      await Future.wait([value, margin, credit]);
    });

    test('low stock count follows available stock, including holds', () async {
      final stream = expectLater(reports.watchLowStockCount(), emitsInOrder([0, 1]));
      await pumpEventQueue();
      // 100 bags, minimum 5: hold 96 leaves 4 available.
      await holds.createReservation(
        NewReservation(
          customerId: customer,
          lines: [ReservationLine(productId: cement, quantity: q('96'))],
          recordedBy: users.staffId,
        ),
      );
      await stream;
    });

    test('active hold count reacts to create and cancel', () async {
      final stream = expectLater(reports.watchActiveReservationCount(), emitsInOrder([0, 1, 0]));
      await pumpEventQueue();
      final id = await holds.createReservation(
        NewReservation(
          customerId: customer,
          lines: [ReservationLine(productId: cement, quantity: q('1'))],
          recordedBy: users.staffId,
        ),
      );
      await pumpEventQueue();
      await holds.cancelReservation(id, recordedBy: users.staffId);
      await stream;
    });

    test('Takings.total adds both methods', () {
      expect(const Takings(cash: 100, mpesa: -40).total, 60);
    });
  });
}
