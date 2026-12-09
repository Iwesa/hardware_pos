import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/theme/app_theme.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/pin_hasher.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';
import 'package:hardware_pos/data/services/receipt_builder.dart';
import 'package:hardware_pos/features/settings/restore_confirm_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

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

void _expectAtLeast48(WidgetTester tester, Finder finder, String what) {
  final size = tester.getSize(finder);
  expect(size.height, greaterThanOrEqualTo(48), reason: '$what height');
  expect(size.width, greaterThanOrEqualTo(48), reason: '$what width');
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

/// Two sales today: one at the catalog price for a customer, one adjusted.
Future<void> _seedSales(AppDatabase db) async {
  final cement = await _product(db, 'Cement 50kg (Bamburi Nguvu)', UnitOfMeasure.bag, 750);
  final nails = await _product(db, 'Wire nails 3 inch galvanised', UnitOfMeasure.kg, 180);
  final customer = await insertCustomer(db, name: 'Wanjiru Kamau');
  final repo = SalesRepository(db, FixedClock(testNow));
  await repo.checkout(
    CheckoutRequest(
      lines: [CheckoutLine(productId: nails, quantity: StockQty.tryParse('2.5')!)],
      tenders: const [Tender.cash(450)],
      customerId: customer,
      recordedBy: 1,
    ),
  );
  await SalesRepository(db, FixedClock(testNow.add(const Duration(minutes: 5)))).checkout(
    CheckoutRequest(
      lines: [CheckoutLine(productId: cement, quantity: StockQty.tryParse('2')!, unitPrice: 700)],
      tenders: const [Tender.cash(1400)],
      recordedBy: 1,
    ),
  );
}

void main() {
  group('Items Sold tab', () {
    testWidgets('lists sold items, filters by name and period, and opens the receipt', (tester) async {
      final h = AppHarness(tester);
      await h.start(seed: _seedSales);
      await h.signInStaff();
      await h.tap(find.text(AppStrings.navSell));
      await h.tap(find.byTooltip(AppStrings.recentSales));

      expect(find.text(AppStrings.salesTabReceipts), findsOneWidget);
      expect(find.text(AppStrings.salesTabItemsSold), findsOneWidget);
      await h.tap(find.text(AppStrings.salesTabItemsSold));

      // Newest first, with unit, prices, customer and the adjustment tag.
      final tiles = find.byWidgetPredicate((w) => w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('sold-item-') &&
          !(w.key! as ValueKey<String>).value.contains('adjusted'));
      expect(tiles, findsNWidgets(2));
      final first = tester.getTopLeft(find.text('Cement 50kg (Bamburi Nguvu)')).dy;
      final second = tester.getTopLeft(find.text('Wire nails 3 inch galvanised')).dy;
      expect(first, lessThan(second), reason: 'newest first');
      expect(find.text(AppStrings.priceAdjustedWas('KES 750')), findsOneWidget);
      expect(find.text(AppStrings.lineSummary('2.5', 'kg', 'KES 180')), findsOneWidget);
      expect(find.text('Wanjiru Kamau'), findsOneWidget);
      expect(find.text('KES 1,400'), findsOneWidget);

      // Search by product name.
      await h.enter(find.byKey(const ValueKey('items-sold-search')), 'nails');
      await h.settle();
      expect(find.text('Cement 50kg (Bamburi Nguvu)'), findsNothing);
      expect(find.text('Wire nails 3 inch galvanised'), findsOneWidget);
      await h.enter(find.byKey(const ValueKey('items-sold-search')), '');
      await h.settle();

      // Period chips: everything is today, so This Week and All show both.
      for (final key in ['period-thisWeek', 'period-thisMonth', 'period-all', 'period-today']) {
        await h.tap(find.byKey(ValueKey(key)));
        expect(tiles, findsNWidgets(2), reason: key);
      }
      h.clock.advance(const Duration(days: 1));
      await h.tap(find.byKey(const ValueKey('period-all')));
      await h.tap(find.byKey(const ValueKey('period-today')));
      expect(find.text(AppStrings.noItemsSold), findsOneWidget, reason: 'yesterday is not today');
      await h.tap(find.byKey(const ValueKey('period-all')));

      // Tapping a row opens that sale's receipt.
      await h.tap(find.text('Cement 50kg (Bamburi Nguvu)'));
      expect(find.text(AppStrings.receiptTitle), findsOneWidget);
      final receipt = tester.widget<SelectableText>(find.byKey(const ValueKey('receipt-text'))).data!;
      expect(receipt, contains(AppStrings.priceAdjustedWas('KES 750')));
    });

    testWidgets('the tab selector and rows are at least 48 dp at 1.3x text', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = _textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = AppHarness(tester);
      await h.start(seed: _seedSales, physicalSize: _phone, devicePixelRatio: _dpr);
      await h.signInStaff();
      await h.tap(find.text(AppStrings.navSell));
      await h.tap(find.byTooltip(AppStrings.recentSales));
      await _checkScreen(tester, 'receipts tab');
      for (final label in [AppStrings.salesTabReceipts, AppStrings.salesTabItemsSold]) {
        final segment = find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first;
        _expectAtLeast48(tester, segment, label);
      }
      await h.tap(find.text(AppStrings.salesTabItemsSold));
      await _checkScreen(tester, 'items sold tab');
      for (final key in ['period-today', 'period-thisWeek', 'period-thisMonth', 'period-all']) {
        _expectAtLeast48(tester, find.byKey(ValueKey(key)), key);
      }
      semantics.dispose();
    });
  });

  group('PIN-free price adjustment', () {
    testWidgets('a Staff user changes a cart price without a PIN; the sale records it', (tester) async {
      final h = AppHarness(tester);
      late int cement;
      await h.start(seed: (db) async => cement = await _product(db, 'Cement 50kg', UnitOfMeasure.bag, 750));
      await h.signInStaff();
      await h.tap(find.text(AppStrings.navSell));
      await h.tap(find.byKey(ValueKey('pos-product-$cement')));
      await h.tap(find.byKey(const ValueKey('view-cart')));

      // Zero is refused by the dialog.
      await h.tap(find.byKey(ValueKey('edit-price-$cement')));
      await h.enter(find.byType(TextFormField).last, '0');
      await h.tap(find.byKey(const ValueKey('price-ok')));
      expect(find.text(AppStrings.amountRule), findsOneWidget);
      await h.enter(find.byType(TextFormField).last, '700');
      await h.tap(find.byKey(const ValueKey('price-ok')));

      expect(find.text(AppStrings.ownerApprovalTitle), findsNothing);
      expect(find.byKey(ValueKey('price-adjusted-$cement')), findsOneWidget);
      expect(find.text(AppStrings.priceAdjustedWas('KES 750')), findsOneWidget);
      expect(h.textOf(const ValueKey('cart-total')), 'KES 700');

      await h.tap(find.byKey(const ValueKey('go-checkout')));
      await h.enter(find.byKey(const ValueKey('cash-tendered')), '700');
      await h.tap(find.byKey(const ValueKey('complete-sale')));
      expect(find.text(AppStrings.ownerApprovalTitle), findsNothing);
      expect(find.text(AppStrings.receiptTitle), findsOneWidget);

      final item = await h.real(() async => (await h.db.select(h.db.saleItems).get()).single);
      expect((item.unitPrice, item.originalUnitPrice), (700, 750));
      final audit = await h.real(() => h.db.select(h.db.auditLog).get());
      expect(audit.single.recordedBy, h.staffId);
    });

    testWidgets('the Owner report lists adjusted lines and tags the sale', (tester) async {
      final h = AppHarness(tester);
      await h.start(seed: _seedSales);
      await h.tap(find.byKey(const ValueKey('profile-owner')));
      await h.typePin('1234');
      await h.tap(find.byKey(const ValueKey('open-reports')));
      await tester.scrollUntilVisible(
        find.text(AppStrings.priceAdjustmentsSection),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await h.settle();
      expect(find.text(AppStrings.priceAdjustmentsSection), findsOneWidget);
      expect(find.text(AppStrings.priceAdjustedWas('KES 750')), findsOneWidget);
      expect(find.text(AppStrings.priceAdjusted), findsOneWidget, reason: 'the adjusted sale is tagged');
    });

    test('the receipt text and PDF carry the Price adjusted tag', () async {
      final db = await createTestDb();
      addTearDown(db.close);
      await seedUsers(db);
      await _seedSales(db);
      final repo = SalesRepository(db, FixedClock(testNow));
      final sales = await db.select(db.sales).get();
      final adjusted = await repo.receipt(sales.last.id);
      final plain = await repo.receipt(sales.first.id);
      expect(ReceiptBuilder.buildText(adjusted), contains(AppStrings.priceAdjustedWas('KES 750')));
      expect(ReceiptBuilder.buildText(plain), isNot(contains(AppStrings.priceAdjusted)));
      // PDF text is glyph-encoded, so compare against the same receipt with the
      // tag removed: the tagged PDF has the extra line.
      final untagged = SaleReceiptData(
        sale: adjusted.sale,
        lines: [
          for (final l in adjusted.lines)
            ReceiptLine(
              productName: l.productName,
              unit: l.unit,
              quantity: l.quantity,
              unitPrice: l.unitPrice,
              originalUnitPrice: l.unitPrice,
              lineTotal: l.lineTotal,
            ),
        ],
        payments: adjusted.payments,
        servedBy: adjusted.servedBy,
        shopName: adjusted.shopName,
        shopPhone: adjusted.shopPhone,
      );
      final tagged = await ReceiptBuilder.buildPdf(adjusted, compress: false);
      final plainPdf = await ReceiptBuilder.buildPdf(untagged, compress: false);
      expect(tagged.length, greaterThan(plainPdf.length));
    });
  });

  group('Forgot Owner PIN', () {
    Future<String> seedCode(AppHarness h, AppDatabase db) async {
      const code = 'ABCD-EFGH-JKLM';
      final hash = fastHasher.hashSecret(code.replaceAll('-', ''));
      await db.settingsDao.putRecoveryCode(hash: hash, salt: PinHasher.saltOf(hash)!);
      return code;
    }

    testWidgets('the link shows on the Owner PIN screen only and is at least 48 dp', (tester) async {
      final h = AppHarness(tester);
      await h.start();
      await h.tap(find.byKey(const ValueKey('profile-staff')));
      expect(find.byKey(const ValueKey('forgot-owner-pin')), findsNothing);
      await h.tap(find.text(AppStrings.switchProfile));
      await h.tap(find.byKey(const ValueKey('profile-owner')));
      expect(find.text(AppStrings.forgotOwnerPin), findsOneWidget);
      _expectAtLeast48(tester, find.byKey(const ValueKey('forgot-owner-pin')), 'forgot link');
    });

    testWidgets('a wrong code is refused; the right code sets a new PIN and shows a fresh code', (tester) async {
      final h = AppHarness(tester);
      late String code;
      await h.start(seed: (db) async => code = await seedCode(h, db));
      await h.tap(find.byKey(const ValueKey('profile-owner')));
      await h.tap(find.byKey(const ValueKey('forgot-owner-pin')));
      expect(find.text(AppStrings.forgotOwnerPinTitle), findsOneWidget);

      Future<void> fill(String c) async {
        await h.enter(find.byKey(const ValueKey('recovery-code-field')), c);
        await h.enter(find.widgetWithText(TextFormField, AppStrings.newPinLabel), '9090');
        await h.enter(find.widgetWithText(TextFormField, AppStrings.confirmNewPinLabel), '9090');
        await h.tap(find.byKey(const ValueKey('forgot-submit')));
      }

      await fill('BBBB-BBBB-BBBB');
      expect(find.text(AppStrings.incorrectRecoveryCode), findsOneWidget);
      final owner = await h.real(() async => (await h.db.authDao.byRole(Role.owner))!);
      expect(owner.failedAttempts, 1, reason: 'counts like a wrong PIN');

      await fill(code.toLowerCase());
      expect(find.text(AppStrings.recoveryCodeTitle), findsWidgets);
      final fresh = tester.widget<SelectableText>(find.byKey(const ValueKey('recovery-code'))).data!;
      expect(fresh, isNot(code));
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('recovery-confirm'))).onPressed, isNull);
      await h.tap(find.byKey(const ValueKey('recovery-saved')));
      await h.tap(find.byKey(const ValueKey('recovery-confirm')));

      // Back on the Owner PIN screen: the new PIN works.
      await h.typePin('9090');
      expect(find.text(AppStrings.welcome('Owner')), findsOneWidget);
    });

    testWidgets('five wrong codes lock the Owner profile', (tester) async {
      final h = AppHarness(tester);
      await h.start(seed: (db) async => seedCode(h, db));
      await h.tap(find.byKey(const ValueKey('profile-owner')));
      await h.tap(find.byKey(const ValueKey('forgot-owner-pin')));
      for (var i = 0; i < 5; i++) {
        await h.enter(find.byKey(const ValueKey('recovery-code-field')), 'BBBB-BBBB-BBBB');
        await h.enter(find.widgetWithText(TextFormField, AppStrings.newPinLabel), '9090');
        await h.enter(find.widgetWithText(TextFormField, AppStrings.confirmNewPinLabel), '9090');
        await h.tap(find.byKey(const ValueKey('forgot-submit')));
      }
      expect(h.textOf(const ValueKey('forgot-error')), startsWith('Locked.'));
    });

    testWidgets('forgot PIN screens are usable at 1.3x text', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = _textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = AppHarness(tester);
      late String code;
      await h.start(physicalSize: _phone, devicePixelRatio: _dpr, seed: (db) async => code = await seedCode(h, db));
      await h.tap(find.byKey(const ValueKey('profile-owner')));
      await _checkScreen(tester, 'Owner PIN with forgot link');
      await h.tap(find.byKey(const ValueKey('forgot-owner-pin')));
      await _checkScreen(tester, 'forgot Owner PIN form');
      await h.enter(find.byKey(const ValueKey('recovery-code-field')), code);
      await h.enter(find.widgetWithText(TextFormField, AppStrings.newPinLabel), '9090');
      await h.enter(find.widgetWithText(TextFormField, AppStrings.confirmNewPinLabel), '9090');
      await h.tap(find.byKey(const ValueKey('forgot-submit')));
      await _checkScreen(tester, 'fresh recovery code');
      for (final key in ['recovery-copy', 'recovery-saved', 'recovery-confirm']) {
        _expectAtLeast48(tester, find.byKey(ValueKey(key)), key);
      }
      semantics.dispose();
    });
  });

  group('Settings > Security & PINs', () {
    testWidgets('an upgraded shop prompts the Owner to generate a Recovery Code', (tester) async {
      final h = AppHarness(tester);
      await h.start();
      await h.tap(find.byKey(const ValueKey('profile-owner')));
      await h.typePin('1234');
      await h.tap(find.byKey(const ValueKey('open-settings')));

      expect(find.byKey(const ValueKey('recovery-prompt')), findsOneWidget);
      expect(find.text(AppStrings.securityAndPins), findsOneWidget);
      expect(find.text(AppStrings.changeOwnerPin), findsOneWidget);
      expect(find.text(AppStrings.resetStaffPin), findsOneWidget);
      expect(find.text(AppStrings.regenerateRecoveryCode), findsNothing);

      await h.tap(find.byKey(const ValueKey('generate-recovery')));
      expect(find.text(AppStrings.ownerApprovalTitle), findsOneWidget);
      await h.typePin('1234');
      final code = tester.widget<SelectableText>(find.byKey(const ValueKey('recovery-code'))).data!;
      expect(code, matches(RegExp(r'^[A-Z2-9]{4}(-[A-Z2-9]{4}){2}$')));
      await h.tap(find.byKey(const ValueKey('recovery-saved')));
      await h.tap(find.byKey(const ValueKey('recovery-confirm')));

      expect(find.byKey(const ValueKey('recovery-prompt')), findsNothing);
      expect(find.text(AppStrings.regenerateRecoveryCode), findsOneWidget);
      expect(await h.real(() => h.db.settingsDao.recoveryCode()), isNotNull);
    });

    testWidgets('Regenerate Recovery Code verifies the Owner PIN and replaces the code', (tester) async {
      final h = AppHarness(tester);
      await h.start(seed: (db) async {
        final hash = fastHasher.hashSecret('ABCDEFGHJKLM');
        await db.settingsDao.putRecoveryCode(hash: hash, salt: PinHasher.saltOf(hash)!);
      });
      await h.tap(find.byKey(const ValueKey('profile-owner')));
      await h.typePin('1234');
      await h.tap(find.byKey(const ValueKey('open-settings')));
      expect(find.byKey(const ValueKey('recovery-prompt')), findsNothing);

      await h.tap(find.byKey(const ValueKey('regenerate-recovery')));
      await h.typePin('0000');
      expect(find.text(AppStrings.incorrectOwnerPin), findsOneWidget);
      await h.typePin('1234');
      expect(find.byKey(const ValueKey('recovery-note')), findsOneWidget);
      await h.tap(find.byKey(const ValueKey('recovery-saved')));
      await h.tap(find.byKey(const ValueKey('recovery-confirm')));

      final stored = await h.real(() => h.db.settingsDao.recoveryCode());
      expect(fastHasher.verify('ABCDEFGHJKLM', stored!.hash), isFalse, reason: 'old code retired');
    });

    testWidgets('Staff sees only Change Staff PIN and no recovery prompt', (tester) async {
      final h = AppHarness(tester);
      await h.start();
      await h.signInStaff();
      await h.tap(find.byKey(const ValueKey('open-settings')));
      expect(find.text(AppStrings.changeStaffPin), findsOneWidget);
      expect(find.text(AppStrings.changeOwnerPin), findsNothing);
      expect(find.byKey(const ValueKey('recovery-prompt')), findsNothing);
      expect(find.byKey(const ValueKey('regenerate-recovery')), findsNothing);
      expect(find.byKey(const ValueKey('reset-staff-pin')), findsNothing);
    });

    testWidgets('security settings are usable at 1.3x text', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = _textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = AppHarness(tester);
      await h.start(physicalSize: _phone, devicePixelRatio: _dpr);
      await h.tap(find.byKey(const ValueKey('profile-owner')));
      await h.typePin('1234');
      await h.tap(find.byKey(const ValueKey('open-settings')));
      await _checkScreen(tester, 'settings with recovery prompt');
      _expectAtLeast48(tester, find.byKey(const ValueKey('generate-recovery')), 'generate button');
      await h.tap(find.byKey(const ValueKey('generate-recovery')));
      await h.typePin('1234');
      await _checkScreen(tester, 'recovery code dialog');
      semantics.dispose();
    });
  });

  group('Restore confirmation dialog', () {
    Future<bool? Function()> pump(WidgetTester tester, {double scale = 1}) async {
      bool? result;
      var closed = false;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.light,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await RestoreConfirmDialog.show(context, message: 'Replace?');
                      closed = true;
                    },
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      return () => closed ? result : throw StateError('dialog still open');
    }

    testWidgets('keeps PINs by default, explains the switch, and returns the choice', (tester) async {
      final read = await pump(tester);
      await tester.pump();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.restoreKeepPins), findsOneWidget);
      expect(find.text(AppStrings.restoreKeepPinsHelp), findsOneWidget);
      expect(tester.widget<SwitchListTile>(find.byKey(const ValueKey('restore-keep-pins'))).value, isTrue);
      await tester.tap(find.byKey(const ValueKey('restore-replace')));
      await tester.pumpAndSettle();
      expect(read(), isTrue);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('restore-keep-pins')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('restore-replace')));
      await tester.pumpAndSettle();
      expect(read(), isFalse);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.cancel));
      await tester.pumpAndSettle();
      expect(read(), isNull);
    });

    testWidgets('is usable at 1.3x text', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = _phone;
      tester.view.devicePixelRatio = _dpr;
      addTearDown(tester.view.reset);
      await pump(tester, scale: _textScale);
      await tester.pump();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await _checkScreen(tester, 'restore dialog');
      _expectAtLeast48(tester, find.byKey(const ValueKey('restore-keep-pins')), 'keep PINs switch');
      semantics.dispose();
    });
  });
}
