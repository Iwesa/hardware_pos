import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/app_harness.dart';

Future<int> _cement(AppDatabase db, {String stock = '10', String min = '0'}) =>
    db.productDao.insertProduct(
      ProductsCompanion.insert(
        name: 'Cement 50kg',
        unit: UnitOfMeasure.bag,
        costPrice: 600,
        sellingPrice: 750,
        currentStock: StockQty.tryParse(stock)!,
        reservedStock: StockQty.zero,
        minStockLevel: StockQty.tryParse(min)!,
        isActive: const Value(true),
      ),
    );

void main() {
  testWidgets('dashboard tiles update live after a sale commits', (tester) async {
    final h = AppHarness(tester);
    late int cement;
    await h.start(seed: (db) async => cement = await _cement(db));
    await h.signInStaff();

    expect(h.textOf(const ValueKey('tile-takings-total')), 'KES 0');
    expect(h.textOf(const ValueKey('tile-sales-value')), 'KES 0');

    await h.real(
      () => SalesRepository(h.db, h.clock).checkout(
        CheckoutRequest(
          lines: [CheckoutLine(productId: cement, quantity: StockQty.tryParse('2')!)],
          tenders: const [Tender.cash(1000), Tender.mpesa(500, 'DS12AB34CD')],
          recordedBy: h.staffId,
        ),
      ),
    );
    await h.settle();

    expect(h.textOf(const ValueKey('tile-takings-total')), 'KES 1,500');
    expect(h.textOf(const ValueKey('tile-takings-cash')), '${AppStrings.takingsCash}: KES 1,000');
    expect(h.textOf(const ValueKey('tile-takings-mpesa')), '${AppStrings.takingsMpesa}: KES 500');
    expect(h.textOf(const ValueKey('tile-sales-value')), 'KES 1,500');
  });

  testWidgets('Staff sees no margin, reports or backup reminder', (tester) async {
    final h = AppHarness(tester);
    await h.start();
    await h.signInStaff();
    expect(find.byKey(const ValueKey('tile-margin')), findsNothing);
    expect(find.byKey(const ValueKey('open-reports')), findsNothing);
    expect(find.byKey(const ValueKey('backup-reminder')), findsNothing);
    expect(find.byKey(const ValueKey('tile-credit')), findsOneWidget);
  });

  testWidgets('Owner sees margin, the backup reminder and reports with export', (tester) async {
    final h = AppHarness(tester);
    late int cement;
    await h.start(seed: (db) async => cement = await _cement(db));
    await h.tap(find.byKey(const ValueKey('profile-owner')));
    await h.typePin('1234');

    expect(find.byKey(const ValueKey('tile-margin')), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-reminder')), findsOneWidget);

    await h.real(
      () => SalesRepository(h.db, h.clock).checkout(
        CheckoutRequest(
          lines: [CheckoutLine(productId: cement, quantity: StockQty.tryParse('2')!)],
          tenders: const [Tender.cash(1500)],
          recordedBy: h.ownerId,
        ),
      ),
    );
    await h.settle();
    expect(h.textOf(const ValueKey('tile-margin-value')), 'KES 300');

    await h.tap(find.byKey(const ValueKey('open-reports')));
    expect(h.textOf(const ValueKey('report-label')), '2026-11-28');
    expect(h.textOf(const ValueKey('report-cash')), 'KES 1,500');
    expect(h.textOf(const ValueKey('report-revenue')), 'KES 1,500');
    expect(h.textOf(const ValueKey('report-margin')), 'KES 300');
    expect(find.text(AppStrings.unpaidCreditLabel), findsOneWidget);

    await h.tap(find.byKey(const ValueKey('export-csv')));
    await h.tap(find.byKey(const ValueKey('export-pdf')));
    expect(h.share.files, ['report_day_2026-11-28.csv', 'report_day_2026-11-28.pdf']);

    // The previous day is empty.
    await h.tap(find.byKey(const ValueKey('report-prev')));
    expect(h.textOf(const ValueKey('report-label')), '2026-11-27');
    expect(find.byKey(const ValueKey('report-empty')), findsOneWidget);

    // Month view.
    await h.tap(find.text(AppStrings.periodMonth));
    expect(h.textOf(const ValueKey('report-label')), '2026-11');
    expect(find.byKey(const ValueKey('report-day-2026-11-28')), findsOneWidget);
  });

  testWidgets('tapping the low-stock tile opens inventory filtered to low stock', (tester) async {
    final h = AppHarness(tester);
    await h.start(
      seed: (db) async {
        await _cement(db, stock: '2', min: '5');
        await db.productDao.insertProduct(
          ProductsCompanion.insert(
            name: 'Sand',
            unit: UnitOfMeasure.kg,
            costPrice: 10,
            sellingPrice: 20,
            currentStock: StockQty.tryParse('100')!,
            reservedStock: StockQty.zero,
            minStockLevel: StockQty.tryParse('5')!,
          ),
        );
      },
    );
    await h.signInStaff();
    expect(h.textOf(const ValueKey('tile-low-stock-value')), '1');

    await h.tap(find.byKey(const ValueKey('tile-low-stock')));
    expect(find.text('Cement 50kg'), findsOneWidget);
    expect(find.text('Sand'), findsNothing);
  });
}
