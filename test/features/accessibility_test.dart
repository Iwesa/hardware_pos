import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/expense_repository.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// R21.6 on a typical phone: 1080 x 2340 px at 3x = 360 x 780 dp, with the
/// system text size at 1.3x. A RenderFlex overflow is reported as a test
/// failure by the framework; `takeException` catches anything else.
const Size _phone = Size(1080, 2340);
const double _dpr = 3;
const double _textScale = 1.3;

Future<void> _checkScreen(WidgetTester tester, String screen) async {
  final error = tester.takeException();
  if (error is FlutterError) printOnFailure(error.toStringDeep());
  expect(error, isNull, reason: '$screen threw during layout');
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline), reason: '$screen: 48 dp targets');
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline), reason: '$screen: labelled targets');
}

Future<int> _product(AppDatabase db, String name, UnitOfMeasure unit, int price) =>
    db.productDao.insertProduct(
      ProductsCompanion.insert(
        name: name,
        unit: unit,
        costPrice: price - 50,
        sellingPrice: price,
        currentStock: StockQty.tryParse('100')!,
        reservedStock: StockQty.zero,
        minStockLevel: StockQty.zero,
        isActive: const Value(true),
      ),
    );

void main() {
  testWidgets('lock, POS, cart, Owner PIN and checkout screens at 1.3x text on a 360 dp phone',
      (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = _textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final h = AppHarness(tester);
    late int cement;
    late int nails;
    await h.start(
      physicalSize: _phone,
      devicePixelRatio: _dpr,
      seed: (db) async {
        cement = await _product(db, 'Cement 50kg (Bamburi Nguvu)', UnitOfMeasure.bag, 750);
        nails = await _product(db, 'Wire nails 3 inch galvanised', UnitOfMeasure.kg, 180);
      },
    );
    expect(MediaQuery.of(tester.element(find.byType(Scaffold).first)).size.width, 360);

    // Profile picker and PIN pad.
    await _checkScreen(tester, 'profile picker');
    await h.tap(find.byKey(const ValueKey('profile-staff')));
    await _checkScreen(tester, 'PIN entry');
    await h.typePin('5678');

    // POS and cart.
    await h.tap(find.text(AppStrings.navSell));
    await h.tap(find.byKey(ValueKey('pos-product-$cement')));
    await h.tap(find.byKey(ValueKey('pos-product-$nails')));
    await _checkScreen(tester, 'POS');
    await h.tap(find.byKey(const ValueKey('view-cart')));
    await _checkScreen(tester, 'cart');

    // Quantity keypad with a decimal key (kg).
    await h.tap(find.byKey(ValueKey('edit-qty-$nails')));
    await _checkScreen(tester, 'quantity keypad');
    await h.typeKeys('2.5', then: const ValueKey('qty-ok'));

    // A price change needs no PIN and leaves a Price adjusted tag.
    await h.tap(find.byKey(ValueKey('edit-price-$cement')));
    await _checkScreen(tester, 'price dialog');
    await h.enter(find.byType(TextFormField).last, '700');
    await h.tap(find.byKey(const ValueKey('price-ok')));
    expect(find.text(AppStrings.ownerApprovalTitle), findsNothing);
    expect(find.byKey(ValueKey('price-adjusted-$cement')), findsOneWidget);
    await _checkScreen(tester, 'cart after price adjustment');

    // Checkout with cash change and an M-Pesa row.
    await h.tap(find.byKey(const ValueKey('go-checkout')));
    await h.enter(find.byKey(const ValueKey('cash-tendered')), '1000');
    await h.tap(find.byKey(const ValueKey('add-mpesa')));
    await h.enter(find.byKey(const ValueKey('mpesa-amount-0')), '200');
    await tester.drag(find.byType(ListView).last, const Offset(0, -200));
    await tester.pump();
    await _checkScreen(tester, 'checkout');
    semantics.dispose();
  });

  testWidgets('dashboard and settings at 1.3x text on a 360 dp phone', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = _textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final h = AppHarness(tester);
    await h.start(physicalSize: _phone, devicePixelRatio: _dpr);
    await h.tap(find.byKey(const ValueKey('profile-owner')));
    await h.typePin('1234');
    await _checkScreen(tester, 'Owner dashboard');
    await h.tap(find.byKey(const ValueKey('open-settings')));
    await _checkScreen(tester, 'settings');
    semantics.dispose();
  });

  testWidgets('reports in Daily, Weekly and Monthly at 1.3x text on a 360 dp phone', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = _textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final h = AppHarness(tester);
    await h.start(
      physicalSize: _phone,
      devicePixelRatio: _dpr,
      seed: (db) async {
        final cement = await _product(db, 'Cement 50kg (Bamburi Nguvu)', UnitOfMeasure.bag, 750);
        final expenses = ExpenseRepository(db, FixedClock(testNow));
        final cats = await expenses.watchCategories().first;
        for (var i = 0; i < 6; i++) {
          final at = testNow.subtract(Duration(days: i));
          await SalesRepository(db, FixedClock(at)).checkout(
            CheckoutRequest(
              lines: [CheckoutLine(productId: cement, quantity: StockQty.tryParse('${10 + i}')!)],
              tenders: [Tender.cash(750 * (10 + i))],
              recordedBy: 1,
            ),
          );
          await expenses.createExpense(
            categoryId: cats[i % cats.length].id,
            amount: 1250000 + i,
            paymentMethod: PaymentMethod.mpesa,
            note: 'Night watchman, December, Kariobangi branch store',
            expenseDate: at,
            recordedBy: 1,
          );
        }
      },
    );
    await h.tap(find.byKey(const ValueKey('profile-owner')));
    await h.typePin('1234');
    await h.tap(find.byKey(const ValueKey('open-reports')));
    await _checkScreen(tester, 'daily report');
    final selector = tester.getSize(find.byKey(const ValueKey('report-period-selector')));
    expect(selector.height, greaterThanOrEqualTo(48));
    for (final key in ['report-prev', 'report-next']) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.height, greaterThanOrEqualTo(48), reason: key);
      expect(size.width, greaterThanOrEqualTo(48), reason: key);
    }
    await h.tap(find.text(AppStrings.periodWeek));
    await _checkScreen(tester, 'weekly report');
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pump();
    await _checkScreen(tester, 'weekly report day table');
    await tester.drag(find.byType(ListView).last, const Offset(0, 3000));
    await tester.pump();
    await h.tap(find.text(AppStrings.periodMonth));
    await _checkScreen(tester, 'monthly report');
    await tester.drag(find.byType(ListView).last, const Offset(0, -1500));
    await tester.pump();
    await _checkScreen(tester, 'monthly report day table');
    semantics.dispose();
  });

  testWidgets('expenses list, log form and actions at 1.3x text on a 360 dp phone', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = _textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final h = AppHarness(tester);
    await h.start(physicalSize: _phone, devicePixelRatio: _dpr);
    await h.signInStaff();
    await h.tap(find.byKey(const ValueKey('open-expenses')));
    await _checkScreen(tester, 'empty expenses list');

    await h.tap(find.byKey(const ValueKey('log-expense')));
    await _checkScreen(tester, 'log expense form');
    await h.tap(find.byKey(const ValueKey('expense-category')));
    await h.tap(find.text('Other').last);
    await h.enter(find.byKey(const ValueKey('expense-amount')), '1250000');
    await h.enter(find.byKey(const ValueKey('expense-note')), 'Night watchman, December, Kariobangi branch store');
    await _checkScreen(tester, 'log expense form filled');
    await h.tap(find.byKey(const ValueKey('expense-save')));
    await _checkScreen(tester, 'expenses list with a long note');

    await h.tap(find.byKey(const ValueKey('expense-1')));
    await _checkScreen(tester, 'expense actions');
    await h.tap(find.byKey(const ValueKey('expense-action-edit')));
    await _checkScreen(tester, 'edit expense form');
    semantics.dispose();
  });
}
