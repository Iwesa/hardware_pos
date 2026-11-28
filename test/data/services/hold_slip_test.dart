import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/inventory_repository.dart';
import 'package:hardware_pos/data/repositories/reservation_models.dart';
import 'package:hardware_pos/data/repositories/reservation_repository.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/services/receipt_builder.dart';

import '../../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late ReservationRepository holds;
  late int holdId;

  setUp(() async {
    db = await createTestDb();
    final clock = testClock();
    holds = ReservationRepository(db, clock);
    final users = await seedUsers(db);
    await db.settingsDao.put('shop_name', 'Mwangi Hardware');
    final cement = await InventoryRepository(db, clock).createProduct(
      NewProduct(
        name: 'Cement 50kg',
        unit: UnitOfMeasure.bag,
        costPrice: 400,
        sellingPrice: 500,
        openingStock: StockQty.tryParse('10')!,
      ),
      recordedBy: users.ownerId,
    );
    holdId = await holds.createReservation(
      NewReservation(
        customerId: await insertCustomer(db),
        lines: [ReservationLine(productId: cement, quantity: StockQty.tryParse('2.5')!)],
        deposit: const Tender.mpesa(500, 'DP12AB34CD'),
        expectedCollectionDate: testNow.add(const Duration(days: 3)),
        recordedBy: users.staffId,
      ),
    );
  });

  tearDown(() => db.close());

  test('text slip lists items, locked prices, deposit and balance', () async {
    final text = ReceiptBuilder.buildHoldSlipText(await holds.detail(holdId));
    for (final expected in [
      'Mwangi Hardware',
      'Hold #$holdId',
      'Served by: Staff',
      'Customer: Wanjiru (+254712345678)',
      'Collect by: 01 Dec 2026',
      'Cement 50kg',
      '  2.5 bag x KES 500 = KES 1,250',
      'Total: KES 1,250',
      'Paid: M-Pesa DP12AB34CD  KES 500',
      'Deposit paid: KES 500',
      'Balance on collection: KES 750',
      'Status: Active',
      'Prices are locked until collection.',
    ]) {
      expect(text, contains(expected), reason: expected);
    }
  });

  test('PDF slip is a valid one-page document', () async {
    final bytes = await ReceiptBuilder.buildHoldSlipPdf(await holds.detail(holdId), compress: false);
    final raw = latin1.decode(bytes);
    expect(raw.startsWith('%PDF-'), isTrue);
    expect(raw, contains('Hold #$holdId'));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(raw), hasLength(1));
    expect(ReceiptBuilder.holdSlipFileName((await holds.detail(holdId)).reservation), 'hold_$holdId.pdf');
  });
}
