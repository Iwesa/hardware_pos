import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/phone.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/customer_models.dart';
import 'package:hardware_pos/data/repositories/customer_repository.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';

import '../../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late CustomerRepository customers;
  late SalesRepository salesRepo;
  late SeededUsers users;
  late int wanjiru;

  setUp(() async {
    db = await createTestDb();
    clock = testClock();
    customers = CustomerRepository(db, clock);
    salesRepo = SalesRepository(db, clock);
    users = await seedUsers(db);
    wanjiru = await customers.createCustomer(name: 'Wanjiru', phone: '0712345678');
  });

  tearDown(() => db.close());

  Future<Sale> sale(int id) async => (await db.saleDao.byId(id))!;

  Future<int> creditSale(
    int total, {
    int paid = 0,
    required DateTime at,
    int? customerId,
    String? number,
  }) => insertSale(
    db,
    recordedBy: users.staffId,
    customerId: customerId ?? wanjiru,
    total: total,
    paid: paid,
    at: at,
    saleNumber: number,
  );

  Future<List<Payment>> bulkRows() =>
      (db.select(db.payments)
            ..where((p) => p.isBulkSettlement.equals(true))
            ..orderBy([(p) => OrderingTerm.asc(p.id)]))
          .get();

  group('profiles', () {
    test('phone numbers are normalized to +254', () {
      expect(KenyanPhone.normalize('0712345678'), '+254712345678');
      expect(KenyanPhone.normalize('0712 345 678'), '+254712345678');
      expect(KenyanPhone.normalize('+254712345678'), '+254712345678');
      expect(KenyanPhone.normalize('254112345678'), '+254112345678');
      expect(KenyanPhone.normalize('0112-345-678'), '+254112345678');
      for (final bad in ['', '12345', '0812345678', '07123456789', '+255712345678', 'abc']) {
        expect(KenyanPhone.normalize(bad), isNull, reason: bad);
      }
    });

    test('create stores the normalized phone and trimmed fields', () async {
      final id = await customers.createCustomer(name: '  Otieno ', phone: '254 722 000 111', notes: '  ');
      final c = (await db.customerDao.byId(id))!;
      expect(c.name, 'Otieno');
      expect(c.phone, '+254722000111');
      expect(c.notes, isNull);
      expect(c.createdAt.toUtc(), clock.now());
    });

    test('create and update reject a bad name or phone', () async {
      await expectLater(customers.createCustomer(name: ' ', phone: '0712345678'), throwsA(isA<ValidationException>()));
      await expectLater(customers.createCustomer(name: 'x' * 81, phone: '0712345678'), throwsA(isA<ValidationException>()));
      await expectLater(customers.createCustomer(name: 'A', phone: '12345'), throwsA(isA<ValidationException>()));
      await expectLater(customers.updateCustomer(wanjiru, name: 'A', phone: '1'), throwsA(isA<ValidationException>()));
      await expectLater(customers.updateCustomer(999, name: 'A', phone: '0712345678'), throwsA(isA<NotFoundException>()));
    });

    test('update changes name, phone and notes', () async {
      await customers.updateCustomer(wanjiru, name: 'Wanjiru K', phone: '0722000111', notes: 'Pays Fridays');
      final c = (await db.customerDao.byId(wanjiru))!;
      expect(c.name, 'Wanjiru K');
      expect(c.phone, '+254722000111');
      expect(c.notes, 'Pays Fridays');
    });

    test('a repeated phone is a warning, not a block', () async {
      final again = await customers.customersWithPhone('0712 345 678');
      expect(again.single.id, wanjiru);
      expect(await customers.customersWithPhone('0712345678', excludeId: wanjiru), isEmpty);
      await customers.createCustomer(name: 'Wanjiru 2', phone: '0712345678');
      expect(await customers.customersWithPhone('0712345678'), hasLength(2));
    });
  });

  group('balances', () {
    test('outstanding is the sum of open sale balances; cancelled and paid sales are ignored',
        () async {
      final other = await customers.createCustomer(name: 'Achieng', phone: '0700000001');
      await creditSale(1000, at: testNow);
      await creditSale(500, paid: 200, at: testNow);
      await creditSale(800, paid: 800, at: testNow); // completed
      await insertSale(
        db,
        recordedBy: users.staffId,
        customerId: wanjiru,
        total: 900,
        paid: 0,
        status: SaleStatus.cancelled,
      );
      await creditSale(50, at: testNow, customerId: other);

      final all = await customers.watchWithBalances().first;
      expect({for (final b in all) b.customer.name: b.outstanding}, {'Achieng': 50, 'Wanjiru': 1300});
      expect(all.map((b) => b.customer.name), ['Achieng', 'Wanjiru'], reason: 'by name');

      final debtors = await customers.watchWithBalances(withDebtOnly: true).first;
      expect(debtors.map((b) => b.customer.name), ['Wanjiru', 'Achieng'], reason: 'highest first');

      await customers.createCustomer(name: 'Kamau', phone: '0700000002');
      final withDebt = await customers.watchWithBalances(withDebtOnly: true).first;
      expect(withDebt.map((b) => b.customer.name), isNot(contains('Kamau')));
      final search = await customers.watchWithBalances(query: 'kam').first;
      expect(search.single.outstanding, 0);
    });

    test('openSalesFifo orders by sale_date then id, even when ids are out of date order',
        () async {
      final later = await creditSale(300, at: DateTime.utc(2026, 11, 20));
      final earliest = await creditSale(100, at: DateTime.utc(2026, 11, 1));
      final sameDayA = await creditSale(200, at: DateTime.utc(2026, 11, 10));
      final sameDayB = await creditSale(250, at: DateTime.utc(2026, 11, 10));
      final open = await customers.openSalesFifo(wanjiru);
      expect(open.map((s) => s.id), [earliest, sameDayA, sameDayB, later]);
    });
  });

  group('T5: FIFO lump-sum settlement', () {
    late int a;
    late int b;
    late int c;

    setUp(() async {
      // Created out of order on purpose: B has the lowest id but is not oldest.
      b = await creditSale(500, at: DateTime.utc(2026, 11, 5), number: 'S-B');
      c = await creditSale(2000, at: DateTime.utc(2026, 11, 9), number: 'S-C');
      a = await creditSale(1000, at: DateTime.utc(2026, 11, 1), number: 'S-A');
    });

    test('1,200 clears A, part-pays B and leaves C untouched', () async {
      final result = await customers.settleDebt(
        wanjiru,
        const Tender.mpesa(1200, ' qw12er34ty '),
        recordedBy: users.staffId,
      );

      expect(result.allocations.map((x) => (x.saleNumber, x.amount, x.newStatus)), [
        ('S-A', 1000, SaleStatus.completed),
        ('S-B', 200, SaleStatus.partial),
      ]);
      expect(result.total, 1200);
      expect(result.remainingOutstanding, 2300);

      expect((await sale(a)).status, SaleStatus.completed);
      expect((await sale(a)).balance, 0);
      expect((await sale(b)).status, SaleStatus.partial);
      expect((await sale(b)).amountPaid, 200);
      expect((await sale(b)).balance, 300);
      expect((await sale(c)).status, SaleStatus.credit);
      expect((await sale(c)).balance, 2000);

      final rows = await bulkRows();
      expect(rows.map((p) => (p.saleId, p.amount)), [(a, 1000), (b, 200)]);
      expect(rows.every((p) => p.mpesaCode == 'QW12ER34TY'), isTrue);
      expect(rows.every((p) => p.method == PaymentMethod.mpesa), isTrue);
      expect(rows.every((p) => p.recordedBy == users.staffId), isTrue);
      expect(rows.every((p) => p.paymentDate.toUtc() == clock.now()), isTrue);
    });

    test('3,500 settles all three exactly', () async {
      final result = await customers.settleDebt(wanjiru, const Tender.cash(3500), recordedBy: users.staffId);
      expect(result.allocations.map((x) => x.amount), [1000, 500, 2000]);
      expect(result.remainingOutstanding, 0);
      for (final id in [a, b, c]) {
        expect((await sale(id)).status, SaleStatus.completed);
      }
      expect(await customers.openSalesFifo(wanjiru), isEmpty);
      final rows = await bulkRows();
      expect(rows.every((p) => p.mpesaCode == null && p.method == PaymentMethod.cash), isTrue);
    });

    test('3,501 is refused as overpayment and writes nothing', () async {
      await expectLater(
        customers.settleDebt(wanjiru, const Tender.mpesa(3501, 'QW12ER34TY'), recordedBy: users.staffId),
        throwsA(
          isA<OverpaymentException>()
              .having((e) => e.outstanding, 'outstanding', 3500)
              .having((e) => e.attempted, 'attempted', 3501),
        ),
      );
      expect(await db.select(db.payments).get(), isEmpty);
      expect((await sale(a)).balance, 1000);
      // The code was not consumed by the refused attempt.
      await customers.settleDebt(wanjiru, const Tender.mpesa(3500, 'QW12ER34TY'), recordedBy: users.staffId);
    });

    test('a second settlement continues where the first stopped', () async {
      await customers.settleDebt(wanjiru, const Tender.cash(1200), recordedBy: users.staffId);
      final second = await customers.settleDebt(wanjiru, const Tender.cash(500), recordedBy: users.staffId);
      expect(second.allocations.map((x) => (x.saleId, x.amount)), [(b, 300), (c, 200)]);
      expect((await sale(c)).balance, 1800);
    });

    test('cancelled sales are skipped', () async {
      await salesRepo.cancelSale(
        a,
        reason: 'Wrong customer',
        approval: fakeOwnerApproval(OwnerAction.cancelSale),
        recordedBy: users.ownerId,
      );
      final result = await customers.settleDebt(wanjiru, const Tender.cash(600), recordedBy: users.staffId);
      expect(result.allocations.map((x) => (x.saleId, x.amount)), [(b, 500), (c, 100)]);
    });

    test('a customer with no open sales cannot pay anything', () async {
      final other = await customers.createCustomer(name: 'Achieng', phone: '0700000001');
      await expectLater(
        customers.settleDebt(other, const Tender.cash(1), recordedBy: users.staffId),
        throwsA(isA<OverpaymentException>().having((e) => e.outstanding, 'outstanding', 0)),
      );
    });

    test('zero, negative, unknown customer and cash with a code are refused', () async {
      for (final amount in [0, -1]) {
        await expectLater(
          customers.settleDebt(wanjiru, Tender.cash(amount), recordedBy: users.staffId),
          throwsA(isA<ValidationException>()),
        );
      }
      await expectLater(
        customers.settleDebt(999, const Tender.cash(10), recordedBy: users.staffId),
        throwsA(isA<NotFoundException>()),
      );
      await expectLater(
        customers.settleDebt(
          wanjiru,
          const Tender(method: PaymentMethod.cash, amount: 10, mpesaCode: 'QW12ER34TY'),
          recordedBy: users.staffId,
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('an invalid M-Pesa code is refused unless overridden', () async {
      await expectLater(
        customers.settleDebt(wanjiru, const Tender.mpesa(100, 'SHORT'), recordedBy: users.staffId),
        throwsA(isA<InvalidMpesaCodeException>()),
      );
      await customers.settleDebt(
        wanjiru,
        const Tender.mpesa(100, 'short', mpesaOverride: true),
        recordedBy: users.staffId,
      );
      expect((await bulkRows()).single.mpesaCode, 'SHORT');
    });

    test('allocateFifo preview matches what settleDebt stores', () async {
      final preview = allocateFifo(await customers.openSalesFifo(wanjiru), 1200);
      expect(preview.map((x) => (x.sale.id, x.amount)), [(a, 1000), (b, 200)]);
    });
  });

  group('T3 (bulk half): M-Pesa codes on settlements', () {
    late int s1;
    late int s2;
    late int s3;

    setUp(() async {
      s1 = await creditSale(400, at: DateTime.utc(2026, 11, 1));
      s2 = await creditSale(300, at: DateTime.utc(2026, 11, 2));
      s3 = await creditSale(300, at: DateTime.utc(2026, 11, 3));
    });

    test('one code is stored on every allocation row without tripping the unique index',
        () async {
      await customers.settleDebt(wanjiru, const Tender.mpesa(1000, 'BULK123456'), recordedBy: users.staffId);
      final rows = await bulkRows();
      expect(rows.map((p) => p.saleId), [s1, s2, s3]);
      expect(rows.map((p) => p.mpesaCode).toSet(), {'BULK123456'});
      expect(rows.every((p) => p.isBulkSettlement), isTrue);
    });

    test('the same code cannot be used for a second settlement', () async {
      await customers.settleDebt(wanjiru, const Tender.mpesa(400, 'BULK123456'), recordedBy: users.staffId);
      await expectLater(
        customers.settleDebt(wanjiru, const Tender.mpesa(300, 'bulk123456'), recordedBy: users.staffId),
        throwsA(isA<DuplicateMpesaCodeException>().having((e) => e.code, 'code', 'BULK123456')),
      );
      expect(await bulkRows(), hasLength(1));
    });

    test('a code already used by a normal sale payment is refused', () async {
      final paid = await insertSale(db, recordedBy: users.staffId, total: 100, paid: 100);
      await insertPayment(
        db,
        recordedBy: users.staffId,
        saleId: paid,
        amount: 100,
        method: PaymentMethod.mpesa,
        mpesaCode: 'USED123456',
      );
      await expectLater(
        customers.settleDebt(wanjiru, const Tender.mpesa(400, 'USED123456'), recordedBy: users.staffId),
        throwsA(isA<DuplicateMpesaCodeException>()),
      );
      expect(await bulkRows(), isEmpty);
      expect((await sale(s1)).balance, 400);
    });

    test('a settlement code cannot later be reused on a normal sale payment', () async {
      await customers.settleDebt(wanjiru, const Tender.mpesa(400, 'BULK123456'), recordedBy: users.staffId);
      await expectLater(
        salesRepo.recordSalePayment(s2, const Tender.mpesa(100, 'BULK123456'), recordedBy: users.staffId),
        throwsA(isA<DuplicateMpesaCodeException>()),
      );
    });
  });
}
