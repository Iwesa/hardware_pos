import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/kes.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/app_harness.dart';

Future<int> _cement(AppDatabase db) => db.productDao.insertProduct(
  ProductsCompanion.insert(
    name: 'Cement 50kg',
    unit: UnitOfMeasure.bag,
    costPrice: 600,
    sellingPrice: 750,
    currentStock: StockQty.tryParse('10')!,
    reservedStock: StockQty.zero,
    minStockLevel: StockQty.zero,
    isActive: const Value(true),
  ),
);

extension on AppHarness {
  Future<void> chooseCategory(String name) async {
    await tap(find.byKey(const ValueKey('expense-category')));
    await tap(find.text(name).last);
  }

  Future<void> sellTwoBags(int cement, int recordedBy) => real(
    () => SalesRepository(db, clock).checkout(
      CheckoutRequest(
        lines: [CheckoutLine(productId: cement, quantity: StockQty.tryParse('2')!)],
        tenders: const [Tender.cash(1000), Tender.mpesa(500, 'EF12AB34CD')],
        recordedBy: recordedBy,
      ),
    ),
  );

  String total() => textOf(const ValueKey('expenses-total'));
}

void main() {
  testWidgets('Staff logs a cash expense and the dashboard deducts it from net cash', (tester) async {
    final h = AppHarness(tester);
    late int cement;
    await h.start(seed: (db) async => cement = await _cement(db));
    await h.signInStaff();
    await h.sellTwoBags(cement, h.staffId);
    await h.settle();

    expect(find.byKey(const ValueKey('open-expenses')), findsOneWidget, reason: 'Staff can open Expenses');
    expect(find.byKey(const ValueKey('tile-net-profit')), findsNothing, reason: 'net profit reveals margin');
    expect(h.textOf(const ValueKey('tile-expenses-value')), 'KES 0');

    await h.tap(find.byKey(const ValueKey('open-expenses')));
    expect(find.text(AppStrings.noExpenses), findsOneWidget);
    await h.tap(find.byKey(const ValueKey('log-expense')));
    await h.chooseCategory('Transport');
    await h.enter(find.byKey(const ValueKey('expense-amount')), '300');
    await h.tap(find.byKey(const ValueKey('expense-save')));

    expect(find.byKey(const ValueKey('expense-1')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('expense-1')), matching: find.text('Transport')),
        findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('expense-1')), matching: find.text(AppStrings.methodCash)),
        findsOneWidget);
    expect(find.text(AppStrings.expenseRecordedBy('Staff')), findsOneWidget);
    expect(h.total(), AppStrings.expensesTotal(formatKes(300)));

    final row = (await h.real(() => h.db.expenseDao.byId(1)))!;
    expect((row.amount, row.paymentMethod, row.recordedBy), (300, PaymentMethod.cash, h.staffId));

    await h.tap(find.byType(BackButton));
    expect(h.textOf(const ValueKey('tile-expenses-value')), 'KES 300');
    expect(h.textOf(const ValueKey('tile-takings-cash')), '${AppStrings.takingsCash}: KES 700');
    expect(h.textOf(const ValueKey('tile-takings-mpesa')), '${AppStrings.takingsMpesa}: KES 500');
    expect(h.textOf(const ValueKey('tile-takings-total')), 'KES 1,200');

    // The tile opens the list too.
    await h.tap(find.byKey(const ValueKey('tile-expenses')));
    expect(find.byKey(const ValueKey('expense-1')), findsOneWidget);
  });

  testWidgets('Other needs a note; editing and voiding ask for the Owner PIN', (tester) async {
    final h = AppHarness(tester);
    await h.start();
    await h.signInStaff();
    await h.tap(find.byKey(const ValueKey('open-expenses')));

    await h.tap(find.byKey(const ValueKey('log-expense')));
    await h.chooseCategory('Other');
    await h.enter(find.byKey(const ValueKey('expense-amount')), '200');
    await h.tap(find.byKey(const ValueKey('expense-save')));
    expect(find.text(AppStrings.expenseNoteRequired), findsOneWidget);
    expect(await h.real(() => h.db.expenseDao.byId(1)), isNull);

    await h.enter(find.byKey(const ValueKey('expense-note')), 'Padlock for the store');
    await h.tap(find.byKey(const ValueKey('expense-save')));
    expect(find.text('Padlock for the store'), findsOneWidget);

    // Edit: Staff fills the form, the Owner approves with a PIN.
    await h.tap(find.byKey(const ValueKey('expense-1')));
    await h.tap(find.byKey(const ValueKey('expense-action-edit')));
    await h.enter(find.byKey(const ValueKey('expense-amount')), '450');
    await h.tap(find.byKey(const ValueKey('expense-save')));
    expect(find.text(AppStrings.ownerApprovalTitle), findsOneWidget);
    await h.typePin('1234');
    expect(h.total(), AppStrings.expensesTotal(formatKes(450)));
    expect((await h.real(() => h.db.expenseDao.byId(1)))!.amount, 450);

    // Void: confirm, then the Owner PIN.
    await h.tap(find.byKey(const ValueKey('expense-1')));
    await h.tap(find.byKey(const ValueKey('expense-action-void')));
    await h.tap(find.widgetWithText(FilledButton, AppStrings.voidExpense));
    expect(find.text(AppStrings.ownerApprovalTitle), findsOneWidget);
    await h.typePin('1234');

    final voided = (await h.real(() => h.db.expenseDao.byId(1)))!;
    expect((voided.status, voided.voidedBy), (ExpenseStatus.voided, h.ownerId));
    expect(find.text(AppStrings.noExpenses), findsOneWidget, reason: 'voided rows are hidden by default');
    expect(h.total(), AppStrings.expensesTotal(formatKes(0)));

    await h.tap(find.byKey(const ValueKey('expense-show-voided')));
    expect(find.byKey(const ValueKey('expense-voided-1')), findsOneWidget);
    expect(h.total(), AppStrings.expensesTotal(formatKes(0)), reason: 'voided amounts are not counted');

    // A voided expense offers no actions.
    await h.tap(find.byKey(const ValueKey('expense-1')));
    expect(find.byKey(const ValueKey('expense-action-edit')), findsNothing);
  });

  testWidgets('Owner sees net profit = gross margin - expenses', (tester) async {
    final h = AppHarness(tester);
    late int cement;
    await h.start(seed: (db) async => cement = await _cement(db));
    await h.tap(find.byKey(const ValueKey('profile-owner')));
    await h.typePin('1234');
    await h.sellTwoBags(cement, h.ownerId); // margin 300
    await h.settle();
    expect(h.textOf(const ValueKey('tile-net-profit-value')), 'KES 300');

    await h.tap(find.byKey(const ValueKey('tile-net-profit')));
    await h.tap(find.byKey(const ValueKey('log-expense')));
    await h.chooseCategory('Transaction Cost');
    await h.enter(find.byKey(const ValueKey('expense-amount')), '120');
    await h.tap(find.text(AppStrings.methodMpesa).last);
    await h.tap(find.byKey(const ValueKey('expense-save')));
    expect((await h.real(() => h.db.expenseDao.byId(1)))!.paymentMethod, PaymentMethod.mpesa);

    await h.tap(find.byType(BackButton));
    expect(h.textOf(const ValueKey('tile-net-profit-value')), 'KES 180');
    expect(h.textOf(const ValueKey('tile-takings-mpesa')), '${AppStrings.takingsMpesa}: KES 380');
  });
}
