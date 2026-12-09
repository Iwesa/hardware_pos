import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/sold_items_period.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/inventory_repository.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/test_db.dart';

StockQty q(String text) => StockQty.tryParse(text)!;

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late SalesRepository sales;
  late SeededUsers users;
  late int nails;
  late int cement;
  late int customer;

  setUp(() async {
    db = await createTestDb();
    clock = FixedClock(DateTime.utc(2026, 11, 25, 9)); // Wed 12:00 EAT
    sales = SalesRepository(db, clock);
    final inventory = InventoryRepository(db, clock);
    users = await seedUsers(db);
    Future<int> product(String name, UnitOfMeasure unit, int cost, int price) => inventory.createProduct(
      NewProduct(name: name, unit: unit, costPrice: cost, sellingPrice: price, openingStock: q('100')),
      recordedBy: users.ownerId,
    );
    nails = await product('Nails 3in', UnitOfMeasure.kg, 120, 180);
    cement = await product('Cement 50kg', UnitOfMeasure.bag, 600, 750);
    customer = await insertCustomer(db, name: 'Wanjiru');
  });

  tearDown(() => db.close());

  Future<Sale> sell(
    int productId,
    String qty, {
    int? price,
    int? customerId,
    int? paid,
  }) async {
    final product = (await db.productDao.byId(productId))!;
    final unit = price ?? product.sellingPrice;
    final total = q(qty).priceFor(unit);
    return sales.checkout(
      CheckoutRequest(
        lines: [CheckoutLine(productId: productId, quantity: q(qty), unitPrice: price)],
        tenders: [Tender.cash(paid ?? total)],
        customerId: customerId,
        recordedBy: users.staffId,
      ),
    );
  }

  Future<List<SoldItem>> items({String search = '', SoldItemsPeriod period = SoldItemsPeriod.all}) {
    final now = clock.now();
    return sales
        .watchSoldItems(from: period.from(now), to: period.to(now), search: search)
        .first;
  }

  test('lists each sold line with product, unit, quantity, prices, sale number and customer', () async {
    final sale = await sell(nails, '2.5', customerId: customer);
    final list = await items();

    expect(list, hasLength(1));
    final i = list.single;
    expect(i.productName, 'Nails 3in');
    expect(i.unit, UnitOfMeasure.kg);
    expect(i.quantity, q('2.5'));
    expect(i.unitPrice, 180);
    expect(i.originalUnitPrice, 180);
    expect(i.lineTotal, 450);
    expect(i.saleNumber, sale.saleNumber);
    expect(i.saleId, sale.id);
    expect(i.saleDate.isAtSameMomentAs(sale.saleDate), isTrue);
    expect(i.saleDate.isUtc, isTrue);
    expect(i.customerName, 'Wanjiru');
    expect(i.isPriceAdjusted, isFalse);
  });

  test('a walk-in sale has no customer name (the customer join is optional)', () async {
    await sell(cement, '1');
    expect((await items()).single.customerName, isNull);
  });

  test('newest first: created_at DESC, then item id DESC within a sale', () async {
    await sell(nails, '1');
    clock.advance(const Duration(minutes: 5));
    final second = await sales.checkout(
      CheckoutRequest(
        lines: [
          CheckoutLine(productId: nails, quantity: q('1')),
          CheckoutLine(productId: cement, quantity: q('1')),
        ],
        tenders: const [Tender.cash(930)],
        recordedBy: users.staffId,
      ),
    );
    clock.advance(const Duration(minutes: 5));
    await sell(cement, '2');

    final list = await items();
    expect(list.map((i) => '${i.productName} x${i.quantity.format()}'), [
      'Cement 50kg x2',
      // Two lines of one sale: the later item id first.
      'Cement 50kg x1',
      'Nails 3in x1',
      'Nails 3in x1',
    ]);
    expect(list[1].saleId, second.id);
    expect(list[2].saleId, second.id);
    expect(list[1].itemId, greaterThan(list[2].itemId));
  });

  test('cancelled sales are excluded', () async {
    final kept = await sell(nails, '1');
    final gone = await sell(cement, '1');
    await sales.cancelSale(
      gone.id,
      reason: 'Mistake',
      approval: fakeOwnerApproval(OwnerAction.cancelSale, now: clock.now()),
      recordedBy: users.ownerId,
    );
    expect((await items()).map((i) => i.saleNumber), [kept.saleNumber]);
  });

  group('search by product name', () {
    setUp(() async {
      await sell(nails, '1');
      await sell(cement, '1');
    });

    test('matches anywhere in the name, ignoring case and surrounding spaces', () async {
      expect((await items(search: 'ement')).single.productName, 'Cement 50kg');
      expect((await items(search: '  NAILS ')).single.productName, 'Nails 3in');
      expect(await items(search: 'paint'), isEmpty);
    });

    test('an empty search returns everything', () async {
      expect(await items(search: ''), hasLength(2));
      expect(await items(search: '   '), hasLength(2));
    });

    test('% and _ are matched literally, not as wildcards', () async {
      expect(await items(search: '%'), isEmpty);
      expect(await items(search: '_'), isEmpty);
      expect(await items(search: 'C_ment'), isEmpty);
    });

    test('an apostrophe cannot break the query', () async {
      expect(await items(search: "'; DROP TABLE sales; --"), isEmpty);
      expect(await db.select(db.sales).get(), hasLength(2));
    });
  });

  group('EAT date periods', () {
    // Today is Wed 25 Nov 2026 EAT. Boundaries are 21:00 UTC.
    Future<void> sellAt(DateTime utc, int product) async {
      clock.current = utc;
      await sell(product, '1');
    }

    setUp(() async {
      await sellAt(DateTime.utc(2026, 11, 24, 20, 59), nails); // Tue 23:59 EAT
      await sellAt(DateTime.utc(2026, 11, 24, 21), cement); // Wed 00:00 EAT
      await sellAt(DateTime.utc(2026, 11, 25, 20, 59), nails); // Wed 23:59 EAT
      await sellAt(DateTime.utc(2026, 11, 25, 21), cement); // Thu 00:00 EAT
      await sellAt(DateTime.utc(2026, 11, 22, 20, 59), nails); // Sun 23:59 EAT, last week
      await sellAt(DateTime.utc(2026, 10, 31, 20, 59), cement); // Sat 31 Oct 23:59 EAT
      clock.current = DateTime.utc(2026, 11, 25, 9);
    });

    test('Today is [00:00 EAT, next 00:00 EAT): both edges behave', () async {
      final list = await items(period: SoldItemsPeriod.today);
      expect(list.map((i) => EatTime.formatDateTime(i.saleDate)), [
        '25 Nov 2026, 23:59',
        '25 Nov 2026, 00:00',
      ]);
    });

    test('This Week starts Monday 00:00 EAT', () async {
      final list = await items(period: SoldItemsPeriod.thisWeek);
      // Mon 23 Nov .. Sun 29 Nov: Tue 23:59, Wed 00:00, Wed 23:59, Thu 00:00.
      expect(list, hasLength(4));
      expect(list.map((i) => EatTime.formatDateTime(i.saleDate)).last, '24 Nov 2026, 23:59');
    });

    test('This Month starts on the 1st at 00:00 EAT', () async {
      final list = await items(period: SoldItemsPeriod.thisMonth);
      expect(list, hasLength(5), reason: 'everything except 31 Oct 23:59 EAT');
      expect(list.any((i) => EatTime.formatDateTime(i.saleDate) == '31 Oct 2026, 23:59'), isFalse);
    });

    test('All has no date limit', () async {
      expect(await items(), hasLength(6));
    });

    test('search and period combine', () async {
      final list = await items(search: 'nails', period: SoldItemsPeriod.thisWeek);
      expect(list.map((i) => i.productName).toSet(), {'Nails 3in'});
      expect(list, hasLength(2));
    });
  });

  group('price adjustments', () {
    test('an adjusted line carries both prices', () async {
      await sell(cement, '2', price: 700);
      await sell(cement, '1');
      final list = await items();
      final adjusted = list.singleWhere((i) => i.isPriceAdjusted);
      expect((adjusted.unitPrice, adjusted.originalUnitPrice, adjusted.lineTotal), (700, 750, 1400));
      expect(list.where((i) => !i.isPriceAdjusted), hasLength(1));
    });

    test('priceAdjustedItems returns only adjusted lines of non-cancelled sales', () async {
      await sell(cement, '1');
      await sell(cement, '1', price: 800);
      final cancelled = await sell(nails, '1', price: 100);
      await sales.cancelSale(
        cancelled.id,
        reason: 'Mistake',
        approval: fakeOwnerApproval(OwnerAction.cancelSale, now: clock.now()),
        recordedBy: users.ownerId,
      );
      final list = await sales.priceAdjustedItems();
      expect(list.map((i) => i.unitPrice), [800]);
    });

    test('later catalog price changes do not rewrite sold lines', () async {
      await sell(cement, '1', price: 700);
      await (db.update(db.products)..where((p) => p.id.equals(cement)))
          .write(const ProductsCompanion(sellingPrice: Value(900)));
      final i = (await items()).single;
      expect((i.unitPrice, i.originalUnitPrice), (700, 750));
    });
  });
}
