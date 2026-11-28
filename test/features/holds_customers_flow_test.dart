import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

Future<int> _cement(AppDatabase db) => db.productDao.insertProduct(
  ProductsCompanion.insert(
    name: 'Cement 50kg',
    unit: UnitOfMeasure.bag,
    costPrice: 400,
    sellingPrice: 500,
    currentStock: StockQty.tryParse('10')!,
    reservedStock: StockQty.zero,
    minStockLevel: StockQty.zero,
    isActive: const Value(true),
  ),
);

void main() {
  testWidgets('debt payment clears the oldest sale first and shows the allocation',
      (tester) async {
    final h = AppHarness(tester);
    late int customerId;
    late int oldest;
    late int newer;
    await h.start(
      seed: (db) async {
        customerId = await insertCustomer(db);
        newer = await insertSale(db, recordedBy: 1, customerId: customerId, total: 500, paid: 0,
            at: DateTime.utc(2026, 11, 20), saleNumber: 'S-NEW');
        oldest = await insertSale(db, recordedBy: 1, customerId: customerId, total: 1000, paid: 0,
            at: DateTime.utc(2026, 11, 1), saleNumber: 'S-OLD');
      },
    );
    await h.signInStaff();

    await h.tap(find.text(AppStrings.navCustomers));
    await h.tap(find.byKey(const ValueKey('with-debt')));
    expect(find.text('Wanjiru'), findsOneWidget);
    await h.tap(find.byKey(ValueKey('customer-row-$customerId')));
    expect(h.textOf(const ValueKey('customer-outstanding')), 'KES 1,500');

    await h.tap(find.byKey(const ValueKey('settle-debt')));
    await h.enter(find.byKey(const ValueKey('settle-amount')), '1600');
    expect(find.byKey(const ValueKey('settle-over')), findsOneWidget);

    await h.enter(find.byKey(const ValueKey('settle-amount')), '1200');
    expect(find.byKey(const ValueKey('settle-over')), findsNothing);
    expect(find.byKey(ValueKey('preview-$oldest')), findsOneWidget);
    expect(find.byKey(ValueKey('preview-$newer')), findsOneWidget);

    await h.tap(find.byKey(const ValueKey('settle-submit')));
    expect(find.text(AppStrings.allocationDone), findsOneWidget);
    expect(find.text(AppStrings.remainingOwed('KES 300')), findsOneWidget);
    await h.tap(find.byKey(const ValueKey('allocation-ok')));

    final rows = await h.real(() => h.db.select(h.db.sales).get());
    final byNumber = {for (final s in rows) s.saleNumber: s};
    expect(byNumber['S-OLD']!.status, SaleStatus.completed);
    expect(byNumber['S-NEW']!.status, SaleStatus.partial);
    expect(byNumber['S-NEW']!.balance, 300);
    final payments = await h.real(() => h.db.select(h.db.payments).get());
    expect(payments.every((p) => p.isBulkSettlement), isTrue);
    expect(payments.map((p) => p.amount), unorderedEquals([1000, 200]));
  });

  testWidgets('create a hold with a deposit, then convert it with a pickup payment',
      (tester) async {
    final h = AppHarness(tester);
    late int productId;
    late int customerId;
    await h.start(
      seed: (db) async {
        productId = await _cement(db);
        customerId = await insertCustomer(db);
      },
    );
    await h.signInStaff();

    await h.tap(find.text(AppStrings.navHolds));
    expect(find.text(AppStrings.noHolds), findsOneWidget);
    await h.tap(find.byKey(const ValueKey('new-hold')));

    // Saving without a customer or items is refused on screen.
    await h.tap(find.byKey(const ValueKey('create-hold')));
    expect(find.text(AppStrings.holdNeedsItems), findsOneWidget);

    await h.tap(find.byKey(const ValueKey('hold-customer')));
    await h.tap(find.byKey(ValueKey('customer-$customerId')));
    await h.tap(find.byKey(const ValueKey('hold-add-item')));
    await h.tap(find.byKey(ValueKey('pick-product-$productId')));
    await h.typeKeys('5', then: const ValueKey('qty-ok'));
    expect(h.textOf(const ValueKey('hold-total')), 'KES 2,500');

    await h.enter(find.byKey(const ValueKey('hold-deposit')), '1000');
    await h.tap(find.byKey(const ValueKey('create-hold')));

    expect(h.textOf(const ValueKey('hold-detail-total')), 'KES 2,500');
    expect(h.textOf(const ValueKey('hold-detail-deposit')), 'KES 1,000');
    expect(h.textOf(const ValueKey('hold-detail-balance')), 'KES 1,500');
    var cement = await h.real<Product?>(() => h.db.productDao.byId(productId));
    expect(cement!.reservedStock.format(), '5');

    await h.tap(find.byKey(const ValueKey('share-slip')));
    expect(h.share.texts.single, contains('Deposit paid: KES 1,000'));
    expect(h.share.texts.single, contains('Balance on collection: KES 1,500'));

    // Collect: the dialog defaults to the remaining 1,500 in cash.
    await h.tap(find.byKey(const ValueKey('convert-hold')));
    expect(find.text(AppStrings.convertTitle), findsOneWidget);
    await h.tap(find.byKey(const ValueKey('tender-save')));
    await h.settle();

    expect(find.byKey(const ValueKey('receipt-text')), findsOneWidget);
    final sale = (await h.real(() => h.db.select(h.db.sales).get())).single;
    expect(sale.status, SaleStatus.completed);
    expect(sale.amountPaid, 2500);
    final payments = await h.real(() => h.db.paymentDao.paymentsForSale(sale.id));
    expect(payments.map((p) => p.amount), [1000, 1500], reason: 'deposit re-linked, not duplicated');
    expect(await h.real(() => h.db.select(h.db.payments).get()), hasLength(2));
    cement = await h.real<Product?>(() => h.db.productDao.byId(productId));
    expect(cement!.reservedStock, StockQty.zero);
    expect(cement.currentStock.format(), '5');
  });

  Future<(AppHarness, int, int)> startWithHolds(WidgetTester tester) async {
    // Launch on 10 Nov: the dated hold is due that day, so launch expiry
    // leaves it alone.
    final h = AppHarness(tester, now: DateTime.utc(2026, 11, 10, 9));
    late int overdue;
    late int undated;
    await h.start(
      seed: (db) async {
        final productId = await _cement(db);
        final customerId = await insertCustomer(db);
        Future<int> holdOf(DateTime? expected) async {
          final id = await db.reservationDao.insertReservation(
            ReservationsCompanion.insert(
              customerId: customerId,
              reservationDate: DateTime.utc(2026, 11, 1),
              expectedCollectionDate: Value(expected),
              status: ReservationStatus.active,
              depositAmount: 0,
              recordedBy: 1,
            ),
          );
          await db.reservationDao.insertItem(
            ReservationItemsCompanion.insert(
              reservationId: id,
              productId: productId,
              quantity: StockQty.one,
              agreedUnitPrice: 500,
            ),
          );
          await db.customStatement(
            'UPDATE products SET reserved_stock = reserved_stock + 1000 WHERE id = ?',
            [productId],
          );
          await db.movementDao.insertMovement(
            StockMovementsCompanion.insert(
              productId: productId,
              movementType: MovementType.reservationHold,
              quantityDelta: StockQty.one,
              referenceId: Value(id),
              recordedBy: 1,
              createdAt: DateTime.utc(2026, 11, 1),
            ),
          );
          return id;
        }

        // Start of 10 Nov in EAT.
        overdue = await holdOf(DateTime.utc(2026, 11, 9, 21));
        undated = await holdOf(null);
      },
    );
    await h.signInStaff();
    return (h, overdue, undated);
  }

  Future<Map<int, ReservationStatus>> statuses(AppHarness h) async {
    final rows = await h.real(() => h.db.select(h.db.reservations).get());
    return {for (final r in rows) r.id: r.status};
  }

  testWidgets('opening the Holds screen expires overdue holds but not undated ones',
      (tester) async {
    final (h, overdue, undated) = await startWithHolds(tester);
    expect((await statuses(h))[overdue], ReservationStatus.active, reason: 'not overdue at launch');

    h.clock.current = DateTime.utc(2026, 11, 28, 9);
    await h.tap(find.text(AppStrings.navHolds));
    await h.settle();

    final status = await statuses(h);
    expect(status[overdue], ReservationStatus.expired);
    expect(status[undated], ReservationStatus.active);
    final cement = (await h.real(() => h.db.select(h.db.products).get())).single;
    expect(cement.reservedStock.format(), '1');
  });

  testWidgets('resuming the app expires overdue holds', (tester) async {
    final (h, overdue, undated) = await startWithHolds(tester);
    h.clock.current = DateTime.utc(2026, 11, 28, 9);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await h.settle();
    await h.settle();

    final status = await statuses(h);
    expect(status[overdue], ReservationStatus.expired);
    expect(status[undated], ReservationStatus.active);
  });

  testWidgets('launching the app expires holds that are already overdue', (tester) async {
    final h = AppHarness(tester, now: DateTime.utc(2026, 11, 28, 9));
    late int overdue;
    await h.start(
      seed: (db) async {
        final customerId = await insertCustomer(db);
        overdue = await db.reservationDao.insertReservation(
          ReservationsCompanion.insert(
            customerId: customerId,
            reservationDate: DateTime.utc(2026, 11, 1),
            expectedCollectionDate: Value(DateTime.utc(2026, 11, 9, 21)),
            status: ReservationStatus.active,
            depositAmount: 0,
            recordedBy: 1,
          ),
        );
      },
    );
    await h.settle();
    // Still on the lock screen: only the launch trigger has run.
    expect(find.text(AppStrings.chooseProfile), findsOneWidget);
    expect((await statuses(h))[overdue], ReservationStatus.expired);
  });
}
