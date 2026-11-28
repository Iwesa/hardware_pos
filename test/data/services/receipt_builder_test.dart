import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/inventory_repository.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';
import 'package:hardware_pos/data/services/receipt_builder.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/test_db.dart';

StockQty q(String text) => StockQty.tryParse(text)!;

void main() {
  late AppDatabase db;
  late SalesRepository sales;
  late SeededUsers users;
  late int saleId;

  setUp(() async {
    db = await createTestDb();
    final clock = testClock();
    sales = SalesRepository(db, clock);
    users = await seedUsers(db);
    await db.settingsDao.put('shop_name', 'Mwangi Hardware');
    await db.settingsDao.put('shop_phone', '0712345678');
    final inventory = InventoryRepository(db, clock);
    final cement = await inventory.createProduct(
      NewProduct(
        name: 'Cement 50kg',
        unit: UnitOfMeasure.bag,
        costPrice: 600,
        sellingPrice: 750,
        openingStock: q('10'),
      ),
      recordedBy: users.ownerId,
    );
    final nails = await inventory.createProduct(
      NewProduct(
        name: 'Nails 3in',
        unit: UnitOfMeasure.kg,
        costPrice: 120,
        sellingPrice: 180,
        openingStock: q('20'),
      ),
      recordedBy: users.ownerId,
    );
    final customer = await insertCustomer(db);
    // 2 bags = 1,500 + 2.5 kg = 450. Total 1,950; paid 1,200; balance 750.
    saleId = (await sales.checkout(
      CheckoutRequest(
        lines: [
          CheckoutLine(productId: cement, quantity: q('2')),
          CheckoutLine(productId: nails, quantity: q('2.5')),
        ],
        tenders: const [Tender.cash(700), Tender.mpesa(500, 'SK12AB34CD')],
        customerId: customer,
        recordedBy: users.staffId,
      ),
    )).id;
  });

  tearDown(() => db.close());

  group('buildText', () {
    test('contains the shop, sale, lines, payments and balance', () async {
      final text = ReceiptBuilder.buildText(await sales.receipt(saleId));
      for (final expected in [
        'Mwangi Hardware',
        'Tel: 0712345678',
        'Receipt S-20261128-0001',
        '28 Nov 2026, 12:00', // EAT
        'Served by: Staff',
        'Customer: Wanjiru (+254712345678)',
        'Cement 50kg',
        '  2 bag x KES 750 = KES 1,500',
        'Nails 3in',
        '  2.5 kg x KES 180 = KES 450',
        'Total: KES 1,950',
        'Paid: Cash  KES 700',
        'Paid: M-Pesa SK12AB34CD  KES 500',
        'Amount paid: KES 1,200',
        'Balance due: KES 750',
      ]) {
        expect(text, contains(expected), reason: expected);
      }
      expect(text, isNot(contains('CANCELLED')));
    });

    test('a cancelled sale carries the CANCELLED marker and the refunds', () async {
      await sales.cancelSale(
        saleId,
        reason: 'Wrong items',
        approval: fakeOwnerApproval(OwnerAction.cancelSale),
        recordedBy: users.ownerId,
      );
      final text = ReceiptBuilder.buildText(await sales.receipt(saleId));
      expect(text, contains('*** CANCELLED ***'));
      expect(text, contains('Refund: Cash  KES 700'));
      expect(text, contains('Refund: M-Pesa  KES 500'));
    });

    test('a walk-in sale has no customer line', () async {
      final data = await sales.receipt(saleId);
      final walkIn = SaleReceiptData(
        sale: data.sale,
        lines: data.lines,
        payments: data.payments,
        servedBy: data.servedBy,
        shopName: data.shopName,
        shopPhone: '',
      );
      final text = ReceiptBuilder.buildText(walkIn);
      expect(text, isNot(contains('Customer:')));
      expect(text, isNot(contains('Tel:')));
    });
  });

  group('buildPdf', () {
    test('produces a single-page PDF document', () async {
      final bytes = await ReceiptBuilder.buildPdf(await sales.receipt(saleId));
      expect(bytes.length, greaterThan(500));
      final raw = latin1.decode(bytes);
      expect(raw.startsWith('%PDF-'), isTrue);
      expect(raw.trimRight().endsWith('%%EOF'), isTrue);
      expect(RegExp(r'/Type\s*/Page\b').allMatches(raw), hasLength(1));
    });

    test('embeds the receipt title and creator metadata', () async {
      final bytes = await ReceiptBuilder.buildPdf(
        await sales.receipt(saleId),
        compress: false,
      );
      final raw = latin1.decode(bytes);
      expect(raw, contains('Receipt S-20261128-0001'));
      expect(raw, contains('Hardware POS'));
    });

    test('a cancelled receipt is a different, still valid document', () async {
      final before = await ReceiptBuilder.buildPdf(await sales.receipt(saleId), compress: false);
      await sales.cancelSale(
        saleId,
        reason: 'Wrong items',
        approval: fakeOwnerApproval(OwnerAction.cancelSale),
        recordedBy: users.ownerId,
      );
      final after = await ReceiptBuilder.buildPdf(await sales.receipt(saleId), compress: false);
      expect(latin1.decode(after).startsWith('%PDF-'), isTrue);
      expect(after.length, greaterThan(before.length));
    });

    test('file name uses the sale number', () async {
      final data = await sales.receipt(saleId);
      expect(ReceiptBuilder.pdfFileName(data.sale), 'receipt_S-20261128-0001.pdf');
    });
  });
}
