import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/dashboard_dao.dart';
import 'package:hardware_pos/data/repositories/customer_repository.dart';
import 'package:hardware_pos/data/repositories/expense_repository.dart';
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

  group('expenses in reports', () {
    late ExpenseRepository expenses;
    late Map<String, int> cat;

    setUp(() async {
      expenses = ExpenseRepository(db, clock);
      cat = {for (final c in await expenses.watchCategories().first) c.name: c.id};
    });

    Future<int> spend(int amount, PaymentMethod method, {String category = 'Transport', String note = ''}) =>
        expenses.createExpense(
          categoryId: cat[category]!,
          amount: amount,
          paymentMethod: method,
          note: note,
          expenseDate: clock.now(),
          recordedBy: users.staffId,
        );

    test('net money after expenses and net profit = gross margin - active expenses', () async {
      await sell('4', tenders: const [Tender.cash(2000), Tender.mpesa(1000, 'EX12AB34CD')]); // margin 600
      await spend(300, PaymentMethod.cash);
      await spend(120, PaymentMethod.mpesa, category: 'Transaction Cost');

      final r = await reports.dailyReport(clock.now());
      expect((r.cashIn, r.mpesaIn, r.netIn), (2000, 1000, 3000), reason: 'money in is unchanged');
      expect(r.totalExpenses, 420);
      expect(r.netCash, 2580);
      expect(r.margin, 600);
      expect(r.netProfit, 180);
      expect(r.days.single.expenses, 420);
      expect(r.days.single.netProfit, 180);
      expect(r.expenses.map((e) => (e.categoryName, e.expense.amount, e.recordedByName)), [
        ('Transaction Cost', 120, 'Staff'),
        ('Transport', 300, 'Staff'),
      ], reason: 'newest first, with category and recorder names');
    });

    test('voided expenses are left out of totals and the itemised list', () async {
      await sell('2', tenders: const [Tender.cash(1500)]); // margin 300
      final id = await spend(500, PaymentMethod.cash);
      await spend(100, PaymentMethod.cash);
      await expenses.voidExpense(
        id,
        approval: fakeOwnerApproval(OwnerAction.voidExpense, ownerId: users.ownerId, now: clock.now()),
      );

      final r = await reports.dailyReport(clock.now());
      expect(r.totalExpenses, 100);
      expect(r.netProfit, 200);
      expect(r.expenses.map((e) => e.expense.amount), [100]);
    });

    test('a day with only expenses gets its own row with a negative net profit', () async {
      await spend(250, PaymentMethod.mpesa);
      final r = await reports.dailyReport(clock.now());
      expect(r.isEmpty, isFalse);
      expect(r.days.single.day, '2026-11-28');
      expect((r.salesCount, r.totalExpenses, r.netProfit, r.netCash), (0, 250, -250, -250));
    });

    test('EAT day boundary: an expense at 21:00 UTC belongs to the next day', () async {
      clock.current = DateTime.utc(2026, 11, 28, 20, 59); // 23:59 EAT, 28th
      await spend(100, PaymentMethod.cash);
      clock.current = DateTime.utc(2026, 11, 28, 21); // 00:00 EAT, 29th
      await spend(40, PaymentMethod.cash);

      final day28 = await reports.dailyReport(DateTime.utc(2026, 11, 28, 9));
      final day29 = await reports.dailyReport(DateTime.utc(2026, 11, 29, 9));
      expect((day28.days.single.day, day28.totalExpenses), ('2026-11-28', 100));
      expect((day29.days.single.day, day29.totalExpenses), ('2026-11-29', 40));
    });

    test('monthly report has one expense total per day that adds up to the month', () async {
      for (final (day, amount) in [(3, 100), (3, 50), (15, 200)]) {
        clock.current = DateTime.utc(2026, 11, day, 9);
        await spend(amount, PaymentMethod.cash);
      }
      clock.current = DateTime.utc(2026, 12, 1, 9); // next month, excluded
      await spend(999, PaymentMethod.cash);

      final r = await reports.monthlyReport(DateTime.utc(2026, 11, 20));
      expect(r.days.map((d) => (d.day, d.expenses)), [('2026-11-03', 150), ('2026-11-15', 200)]);
      expect(r.totalExpenses, 350);
      expect(r.expenses, hasLength(3));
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

    test('takings, expenses total and net profit emit again after an expense is logged and voided',
        () async {
      final expenses = ExpenseRepository(db, clock);
      final transport = (await expenses.watchCategories().first).firstWhere((c) => c.name == 'Transport');
      await sell('2', tenders: const [Tender.cash(1000), Tender.mpesa(500, 'NP12AB34CD')]); // margin 300

      final takings = expectLater(
        reports.watchTakings(from, to).map((t) => (t.cash, t.mpesa)),
        emitsInOrder([(1000, 500), (800, 500), (800, 450), (1000, 450)]),
      );
      final total = expectLater(reports.watchExpensesTotal(from, to), emitsInOrder([0, 200, 250, 50]));
      final profit = expectLater(reports.watchNetProfit(from, to), emitsInOrder([300, 100, 50, 250]));
      await pumpEventQueue();
      final cashId = await expenses.createExpense(
        categoryId: transport.id,
        amount: 200,
        paymentMethod: PaymentMethod.cash,
        expenseDate: clock.now(),
        recordedBy: users.staffId,
      );
      await pumpEventQueue();
      await expenses.createExpense(
        categoryId: transport.id,
        amount: 50,
        paymentMethod: PaymentMethod.mpesa,
        expenseDate: clock.now(),
        recordedBy: users.staffId,
      );
      await pumpEventQueue();
      await expenses.voidExpense(
        cashId,
        approval: fakeOwnerApproval(OwnerAction.voidExpense, ownerId: users.ownerId, now: clock.now()),
      );
      await Future.wait([takings, total, profit]);
    });

    test('Takings.total adds both methods', () {
      const t = Takings(cashIn: 100, mpesaIn: -40, cashExpenses: 30, mpesaExpenses: 5);
      expect((t.cash, t.mpesa, t.expenses, t.total), (70, -45, 35, 25));
    });
  });
}
