import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/inventory_repository.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/test_db.dart';

StockQty q(String text) => StockQty.tryParse(text)!;

/// Signed quantity for adjustments (tryParse rejects negatives by design).
StockQty sq(String text) => text.startsWith('-') ? -q(text.substring(1)) : q(text);

Matcher _unauthorized(UnauthorizedReason reason) => isA<UnauthorizedPinException>()
    .having((e) => e.reason, 'reason', reason);

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late InventoryRepository repo;
  late SeededUsers users;

  setUp(() async {
    db = await createTestDb();
    clock = testClock();
    repo = InventoryRepository(db, clock);
    users = await seedUsers(db);
  });

  tearDown(() => db.close());

  Future<int> create({
    String name = 'Cement 50kg',
    UnitOfMeasure unit = UnitOfMeasure.bag,
    int cost = 600,
    int price = 750,
    String opening = '0',
    String min = '0',
    String? category,
  }) => repo.createProduct(
    NewProduct(
      name: name,
      category: category,
      unit: unit,
      costPrice: cost,
      sellingPrice: price,
      openingStock: q(opening),
      minStockLevel: q(min),
    ),
    recordedBy: users.staffId,
  );

  Future<Product> product(int id) async => (await db.productDao.byId(id))!;

  Future<List<StockMovement>> movements(int id) =>
      db.movementDao.pageForProduct(id, limit: 1000);

  OwnerApproval approval(OwnerAction action) =>
      fakeOwnerApproval(action, ownerId: users.ownerId, now: clock.now());

  /// Simulates a reservation hold (Phase 4 will do this in a repository).
  Future<void> hold(int productId, String qty) async {
    final amount = q(qty);
    await (db.update(db.products)..where((p) => p.id.equals(productId))).write(
      ProductsCompanion(
        reservedStock: Value((await product(productId)).reservedStock + amount),
      ),
    );
    await db.movementDao.insertMovement(
      StockMovementsCompanion.insert(
        productId: productId,
        movementType: MovementType.reservationHold,
        quantityDelta: amount,
        recordedBy: users.staffId,
        createdAt: clock.now(),
      ),
    );
  }

  group('T1: scaled quantities and available_stock', () {
    test('0.25, 2.5 and 10.0 accumulate exactly', () async {
      final id = await create(opening: '0.25');
      expect((await product(id)).currentStock.thousandths, 250);

      await repo.recordRestock(id, q('2.5'), recordedBy: users.staffId);
      expect((await product(id)).currentStock.thousandths, 2750);

      await repo.recordRestock(id, q('10.0'), recordedBy: users.staffId);
      final p = await product(id);
      expect(p.currentStock.thousandths, 12750);
      expect(p.currentStock.format(), '12.75');

      final deltas = (await movements(id)).map((m) => m.quantityDelta.thousandths);
      expect(deltas.toList(), [10000, 2500, 250]); // newest first
      expect(deltas.reduce((a, b) => a + b), p.currentStock.thousandths);
      expect(await repo.verifyLedger(), isEmpty);
    });

    test('available_stock = current_stock - reserved_stock', () async {
      final id = await create(opening: '12.75');
      await hold(id, '2.5');
      final p = await product(id);
      expect(p.currentStock.format(), '12.75');
      expect(p.reservedStock.format(), '2.5');
      expect((p.currentStock - p.reservedStock).format(), '10.25');
      expect(await repo.verifyLedger(), isEmpty);
    });

    test('decimal units keep fractions, whole-only units reject them', () async {
      final kg = await create(name: 'Nails 3in', unit: UnitOfMeasure.kg, opening: '2.5');
      expect((await product(kg)).currentStock.thousandths, 2500);

      await expectLater(
        create(name: 'Hinges', unit: UnitOfMeasure.pcs, opening: '1.5'),
        throwsA(isA<ValidationException>()),
      );
      final pcs = await create(name: 'Hinges', unit: UnitOfMeasure.pcs, opening: '10');
      await expectLater(
        repo.recordRestock(pcs, q('0.5'), recordedBy: users.staffId),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(
        repo.recordAdjustment(
          pcs,
          q('0.5'),
          reason: 'Found',
          recordedBy: users.staffId,
        ),
        throwsA(isA<ValidationException>()),
      );
      expect((await product(pcs)).currentStock.thousandths, 10000);
    });

    test('a fraction 1/1000 survives a round trip', () async {
      final id = await create(unit: UnitOfMeasure.litre, opening: '0.001');
      expect((await product(id)).currentStock.thousandths, 1);
    });
  });

  group('createProduct', () {
    test('opening stock writes a restock movement with the reason', () async {
      final id = await create(opening: '10.0', category: '  Cement ');
      final p = await product(id);
      expect(p.category, 'Cement');
      expect(p.isActive, isTrue);
      expect(p.reservedStock, StockQty.zero);

      final list = await movements(id);
      expect(list, hasLength(1));
      expect(list.single.movementType, MovementType.restock);
      expect(list.single.quantityDelta.thousandths, 10000);
      expect(list.single.reason, 'Opening stock');
      expect(list.single.recordedBy, users.staffId);
      expect(list.single.createdAt.toUtc(), clock.now());
    });

    test('zero opening stock writes no movement', () async {
      final id = await create(opening: '0');
      expect(await movements(id), isEmpty);
    });

    test('trims the name and turns blank notes and category into null', () async {
      final id = await repo.createProduct(
        const NewProduct(
          name: '  Paint 4L  ',
          category: '   ',
          unit: UnitOfMeasure.litre,
          costPrice: 100,
          sellingPrice: 200,
          notes: '',
        ),
        recordedBy: users.staffId,
      );
      final p = await product(id);
      expect(p.name, 'Paint 4L');
      expect(p.category, isNull);
      expect(p.notes, isNull);
    });

    test('validates name, prices and quantities', () async {
      await expectLater(create(name: '  '), throwsA(isA<ValidationException>()));
      await expectLater(
        create(name: 'x' * 81),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(create(cost: -1), throwsA(isA<ValidationException>()));
      await expectLater(create(price: 0), throwsA(isA<ValidationException>()));
      expect(await db.select(db.products).get(), isEmpty);
    });

    test('rejects a duplicate active name, case-insensitively', () async {
      await create(name: 'Cement');
      await expectLater(
        create(name: ' cement '),
        throwsA(
          isA<ValidationException>().having((e) => e.field, 'field', 'name'),
        ),
      );
      expect(await db.select(db.products).get(), hasLength(1));
    });

    test('a failed create leaves no product behind', () async {
      // The movement insert fails on a missing user, so the product row rolls back.
      await expectLater(
        repo.createProduct(
          NewProduct(
            name: 'Rope',
            unit: UnitOfMeasure.m,
            costPrice: 10,
            sellingPrice: 20,
            openingStock: q('5'),
          ),
          recordedBy: 9999,
        ),
        throwsA(anything),
      );
      expect(await db.select(db.products).get(), isEmpty);
    });
  });

  group('updateProductDetails', () {
    ProductDetails details(
      Product p, {
      String? name,
      UnitOfMeasure? unit,
      bool? isActive,
      String? min,
    }) => ProductDetails(
      name: name ?? p.name,
      category: p.category,
      unit: unit ?? p.unit,
      minStockLevel: min == null ? p.minStockLevel : q(min),
      notes: p.notes,
      isActive: isActive ?? p.isActive,
    );

    test('changes non-price fields without any approval', () async {
      final id = await create(opening: '5');
      final p = await product(id);
      await repo.updateProductDetails(id, details(p, name: 'Cement 42.5', min: '2.5'));
      final updated = await product(id);
      expect(updated.name, 'Cement 42.5');
      expect(updated.minStockLevel.format(), '2.5');
      expect(updated.costPrice, 600);
      expect(updated.sellingPrice, 750);
    });

    test('rejects a unit change once the product has movements', () async {
      final withStock = await create(name: 'A', opening: '5');
      await expectLater(
        repo.updateProductDetails(
          withStock,
          details(await product(withStock), unit: UnitOfMeasure.kg),
        ),
        throwsA(isA<ValidationException>().having((e) => e.field, 'field', 'unit')),
      );

      final fresh = await create(name: 'B', opening: '0');
      await repo.updateProductDetails(
        fresh,
        details(await product(fresh), unit: UnitOfMeasure.kg),
      );
      expect((await product(fresh)).unit, UnitOfMeasure.kg);
    });

    test('cannot deactivate a product with reserved stock', () async {
      final id = await create(opening: '10');
      await hold(id, '1');
      await expectLater(
        repo.updateProductDetails(id, details(await product(id), isActive: false)),
        throwsA(isA<ValidationException>().having((e) => e.field, 'field', 'is_active')),
      );
      expect((await product(id)).isActive, isTrue);
    });

    test('deactivating hides the product from the default list but keeps history',
        () async {
      final id = await create(opening: '10');
      await repo.updateProductDetails(id, details(await product(id), isActive: false));
      expect(await db.productDao.watchProducts().first, isEmpty);
      expect(
        await db.productDao.watchProducts(includeInactive: true).first,
        hasLength(1),
      );
      expect(await movements(id), hasLength(1));
    });

    test('reactivating into a name clash is rejected', () async {
      final old = await create(name: 'Cement');
      await repo.updateProductDetails(old, details(await product(old), isActive: false));
      await create(name: 'Cement'); // allowed: the old one is inactive
      await expectLater(
        repo.updateProductDetails(old, details(await product(old), isActive: true)),
        throwsA(isA<ValidationException>()),
      );
    });

    test('renaming to another active product name is rejected', () async {
      await create(name: 'Cement');
      final other = await create(name: 'Sand');
      await expectLater(
        repo.updateProductDetails(
          other,
          details(await product(other), name: 'CEMENT'),
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('unknown product throws NotFoundException', () async {
      await expectLater(
        repo.updateProductDetails(
          999,
          const ProductDetails(
            name: 'x',
            unit: UnitOfMeasure.pcs,
            minStockLevel: StockQty.zero,
            isActive: true,
          ),
        ),
        throwsA(isA<NotFoundException>()),
      );
    });
  });

  group('updateProductPrices (Owner gate)', () {
    test('changes both prices with a valid approval and spends it', () async {
      final id = await create();
      final ok = approval(OwnerAction.changePrice);
      await repo.updateProductPrices(id, costPrice: 650, sellingPrice: 800, approval: ok);
      final p = await product(id);
      expect(p.costPrice, 650);
      expect(p.sellingPrice, 800);
      expect(ok.isUsed, isTrue);
    });

    test('rejects the wrong action, an expired approval and a reused approval',
        () async {
      final id = await create();
      await expectLater(
        repo.updateProductPrices(
          id,
          costPrice: 1,
          sellingPrice: 2,
          approval: approval(OwnerAction.cancelSale),
        ),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      final stale = fakeOwnerApproval(
        OwnerAction.changePrice,
        now: clock.now().subtract(const Duration(minutes: 5)),
      );
      await expectLater(
        repo.updateProductPrices(id, costPrice: 1, sellingPrice: 2, approval: stale),
        throwsA(_unauthorized(UnauthorizedReason.expiredApproval)),
      );
      final used = approval(OwnerAction.changePrice);
      await repo.updateProductPrices(id, costPrice: 650, sellingPrice: 800, approval: used);
      await expectLater(
        repo.updateProductPrices(id, costPrice: 1, sellingPrice: 2, approval: used),
        throwsA(_unauthorized(UnauthorizedReason.alreadyUsedApproval)),
      );
      final p = await product(id);
      expect(p.costPrice, 650);
      expect(p.sellingPrice, 800);
    });

    test('invalid prices are rejected before the approval is spent', () async {
      final id = await create();
      final ok = approval(OwnerAction.changePrice);
      await expectLater(
        repo.updateProductPrices(id, costPrice: -1, sellingPrice: 800, approval: ok),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(
        repo.updateProductPrices(id, costPrice: 10, sellingPrice: 0, approval: ok),
        throwsA(isA<ValidationException>()),
      );
      expect(ok.isUsed, isFalse);
    });

    test('does not change stock or write movements', () async {
      final id = await create(opening: '5');
      await repo.updateProductPrices(
        id,
        costPrice: 1,
        sellingPrice: 2,
        approval: approval(OwnerAction.changePrice),
      );
      expect((await product(id)).currentStock.format(), '5');
      expect(await movements(id), hasLength(1));
    });
  });

  group('recordRestock', () {
    test('adds stock and writes a +delta restock movement', () async {
      final id = await create(opening: '1');
      clock.advance(const Duration(minutes: 1));
      await repo.recordRestock(id, q('4'), reason: ' Supplier delivery ', recordedBy: users.ownerId);
      expect((await product(id)).currentStock.format(), '5');
      final latest = (await movements(id)).first;
      expect(latest.movementType, MovementType.restock);
      expect(latest.quantityDelta.format(), '4');
      expect(latest.reason, 'Supplier delivery');
      expect(latest.recordedBy, users.ownerId);
    });

    test('rejects zero and over-long reasons', () async {
      final id = await create(opening: '1');
      await expectLater(
        repo.recordRestock(id, StockQty.zero, recordedBy: users.staffId),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(
        repo.recordRestock(id, q('1'), reason: 'x' * 201, recordedBy: users.staffId),
        throwsA(isA<ValidationException>()),
      );
      expect((await product(id)).currentStock.format(), '1');
      expect(await movements(id), hasLength(1));
    });

    test('unknown product throws NotFoundException', () async {
      await expectLater(
        repo.recordRestock(404, q('1'), recordedBy: users.staffId),
        throwsA(isA<NotFoundException>()),
      );
    });
  });

  group('recordAdjustment', () {
    test('a positive adjustment needs a reason but no approval', () async {
      final id = await create(opening: '5');
      await repo.recordAdjustment(id, q('0.5'), reason: 'Found in store', recordedBy: users.staffId);
      expect((await product(id)).currentStock.format(), '5.5');
      final m = (await movements(id)).first;
      expect(m.movementType, MovementType.adjustment);
      expect(m.reason, 'Found in store');
    });

    test('a negative adjustment without approval is refused and writes nothing',
        () async {
      final id = await create(opening: '5');
      await expectLater(
        repo.recordAdjustment(id, sq('-1'), reason: 'Damaged', recordedBy: users.staffId),
        throwsA(_unauthorized(UnauthorizedReason.missingApproval)),
      );
      expect((await product(id)).currentStock.format(), '5');
      expect(await movements(id), hasLength(1));
    });

    test('a negative adjustment with the wrong action approval is refused', () async {
      final id = await create(opening: '5');
      await expectLater(
        repo.recordAdjustment(
          id,
          sq('-1'),
          reason: 'Damaged',
          approval: approval(OwnerAction.changePrice),
          recordedBy: users.staffId,
        ),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      expect((await product(id)).currentStock.format(), '5');
    });

    test('a negative adjustment with approval reduces stock and spends it', () async {
      final id = await create(opening: '5');
      final ok = approval(OwnerAction.negativeAdjustment);
      await repo.recordAdjustment(
        id,
        sq('-1.25'),
        reason: 'Damaged',
        approval: ok,
        recordedBy: users.staffId,
      );
      expect((await product(id)).currentStock.format(), '3.75');
      expect((await movements(id)).first.quantityDelta.thousandths, -1250);
      expect(ok.isUsed, isTrue);
    });

    test('cannot take current_stock below reserved_stock', () async {
      final id = await create(opening: '10');
      await hold(id, '8');
      await expectLater(
        repo.recordAdjustment(
          id,
          sq('-3'),
          reason: 'Damaged',
          approval: approval(OwnerAction.negativeAdjustment),
          recordedBy: users.staffId,
        ),
        throwsA(
          isA<InsufficientStockException>()
              .having((e) => e.requested.format(), 'requested', '3')
              .having((e) => e.available.format(), 'available', '2'),
        ),
      );
      expect((await product(id)).currentStock.format(), '10');
      expect(await repo.verifyLedger(), isEmpty);

      // Exactly down to the reserved quantity is allowed.
      await repo.recordAdjustment(
        id,
        sq('-2'),
        reason: 'Damaged',
        approval: approval(OwnerAction.negativeAdjustment),
        recordedBy: users.staffId,
      );
      final p = await product(id);
      expect(p.currentStock, p.reservedStock);
      expect(p.currentStock - p.reservedStock, StockQty.zero);
    });

    test('a reason is mandatory and capped at 200 characters', () async {
      final id = await create(opening: '5');
      for (final reason in ['', '   ', 'x' * 201]) {
        await expectLater(
          repo.recordAdjustment(id, q('1'), reason: reason, recordedBy: users.staffId),
          throwsA(isA<ValidationException>()),
          reason: 'reason length ${reason.length}',
        );
      }
    });

    test('a zero adjustment is rejected', () async {
      final id = await create(opening: '5');
      await expectLater(
        repo.recordAdjustment(id, StockQty.zero, reason: 'x', recordedBy: users.staffId),
        throwsA(isA<ValidationException>()),
      );
    });

    test('validation failures do not spend an approval', () async {
      final id = await create(opening: '5');
      final ok = approval(OwnerAction.negativeAdjustment);
      await expectLater(
        repo.recordAdjustment(id, sq('-1'), reason: '', approval: ok, recordedBy: users.staffId),
        throwsA(isA<ValidationException>()),
      );
      expect(ok.isUsed, isFalse);
    });
  });

  group('ledger', () {
    test('verifyLedger is empty after a mixed sequence of operations', () async {
      final a = await create(name: 'A', opening: '10');
      final b = await create(name: 'B', unit: UnitOfMeasure.kg, opening: '2.5');
      await repo.recordRestock(a, q('5'), recordedBy: users.staffId);
      await repo.recordAdjustment(a, sq('-2'),
          reason: 'Damaged',
          approval: approval(OwnerAction.negativeAdjustment),
          recordedBy: users.staffId);
      await repo.recordAdjustment(b, q('0.25'), reason: 'Found', recordedBy: users.staffId);
      await hold(a, '3');
      expect(await repo.verifyLedger(), isEmpty);
    });

    test('verifyLedger reports a product whose stored stock was tampered with',
        () async {
      final id = await create(opening: '10');
      await db.customStatement('UPDATE products SET current_stock = 11000 WHERE id = ?', [id]);
      final problems = await repo.verifyLedger();
      expect(problems, hasLength(1));
      expect(problems.single.productId, id);
      expect(problems.single.storedCurrent.format(), '11');
      expect(problems.single.ledgerCurrent.format(), '10');
    });

    test('verifyLedger reports a mismatch in reserved stock too', () async {
      final id = await create(opening: '10');
      await db.customStatement('UPDATE products SET reserved_stock = 1000 WHERE id = ?', [id]);
      final problems = await repo.verifyLedger();
      expect(problems.single.storedReserved.format(), '1');
      expect(problems.single.ledgerReserved, StockQty.zero);
    });

    test('movements cannot be updated or deleted', () async {
      final id = await create(opening: '10');
      await expectLater(
        db.customStatement('UPDATE stock_movements SET quantity_delta = 1 WHERE product_id = ?', [id]),
        throwsA(anything),
      );
      await expectLater(
        db.customStatement('DELETE FROM stock_movements WHERE product_id = ?', [id]),
        throwsA(anything),
      );
      expect(await movements(id), hasLength(1));
    });

    test('history is newest first and pages 50 at a time', () async {
      final id = await create(opening: '1');
      for (var i = 0; i < 59; i++) {
        clock.advance(const Duration(seconds: 1));
        await repo.recordRestock(id, q('1'), reason: 'r$i', recordedBy: users.staffId);
      }
      final page1 = await db.movementDao.pageForProduct(id, limit: 50);
      final page2 = await db.movementDao.pageForProduct(id, limit: 50, offset: 50);
      expect(page1, hasLength(50));
      expect(page2, hasLength(10));
      expect(page1.first.reason, 'r58');
      expect(page2.last.reason, 'Opening stock');
      final stamps = [...page1, ...page2].map((m) => m.createdAt).toList();
      expect(stamps, orderedEquals([...stamps]..sort((a, b) => b.compareTo(a))));
    });
  });

  group('catalog queries', () {
    test('search matches name or category, case-insensitively, and escapes wildcards',
        () async {
      await create(name: 'Cement 50kg', category: 'Building');
      await create(name: 'Sand', category: 'building');
      await create(name: '100% Cotton Rope');
      Future<List<String>> names(String query) async =>
          (await db.productDao.watchProducts(query: query).first)
              .map((p) => p.name)
              .toList();

      expect(await names('CEM'), ['Cement 50kg']);
      expect(await names('build'), unorderedEquals(['Cement 50kg', 'Sand']));
      expect(await names('%'), ['100% Cotton Rope']);
      expect(await names('_'), isEmpty);
      expect(await names(''), hasLength(3));
    });

    test('low stock uses available_stock <= min_stock_level', () async {
      final low = await create(name: 'Low', opening: '3', min: '5');
      await create(name: 'Fine', opening: '10', min: '5');
      final heldDown = await create(name: 'Held', opening: '10', min: '5');
      await hold(heldDown, '5');
      final lowNames = (await db.productDao.watchProducts(lowStockOnly: true).first)
          .map((p) => p.id)
          .toSet();
      expect(lowNames, {low, heldDown});
    });
  });
}
