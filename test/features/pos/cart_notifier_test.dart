import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/providers.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';
import 'package:hardware_pos/features/pos/cart.dart';

import '../../helpers/test_db.dart';

Product _product(int id, {UnitOfMeasure unit = UnitOfMeasure.bag, int price = 750, String stock = '10'}) =>
    Product(
      id: id,
      name: 'P$id',
      unit: unit,
      costPrice: 600,
      sellingPrice: price,
      currentStock: StockQty.tryParse(stock)!,
      reservedStock: StockQty.zero,
      minStockLevel: StockQty.zero,
      isActive: true,
    );

Matcher _unauthorized(UnauthorizedReason reason) =>
    isA<UnauthorizedPinException>().having((e) => e.reason, 'reason', reason);

void main() {
  late ProviderContainer container;
  late CartNotifier cart;
  late FixedClock clock;

  CartState state() => container.read(cartProvider);

  setUp(() {
    clock = testClock();
    container = ProviderContainer(overrides: [clockProvider.overrideWithValue(clock)]);
    cart = container.read(cartProvider.notifier);
  });

  tearDown(() => container.dispose());

  test('adding the same product again increments its single line', () {
    final cement = _product(1);
    cart.add(cement);
    cart.add(cement);
    cart.add(_product(2, price: 100));
    expect(state().lines, hasLength(2));
    expect(state().lineFor(1)!.quantity.format(), '2');
    expect(state().total, 1600);
  });

  test('setQuantity follows the unit rules', () {
    cart.add(_product(1, unit: UnitOfMeasure.kg, price: 180));
    cart.setQuantity(1, StockQty.tryParse('2.5')!);
    expect(state().lineFor(1)!.lineTotal, 450);

    cart.add(_product(2, unit: UnitOfMeasure.pcs, price: 25));
    expect(() => cart.setQuantity(2, StockQty.tryParse('1.5')!), throwsA(isA<ValidationException>()));
    expect(() => cart.setQuantity(2, StockQty.zero), throwsA(isA<ValidationException>()));
    expect(state().lineFor(2)!.quantity, StockQty.one);
  });

  test('a price override needs a valid approval and updates the single line', () {
    cart.add(_product(1));
    cart.add(_product(1));
    expect(() => cart.setPrice(1, 700), throwsA(_unauthorized(UnauthorizedReason.missingApproval)));
    expect(
      () => cart.setPrice(1, 700, approval: fakeOwnerApproval(OwnerAction.changePrice, now: clock.now())),
      throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
    );
    expect(state().lineFor(1)!.unitPrice, 750);

    final approval = fakeOwnerApproval(OwnerAction.priceOverride, now: clock.now());
    cart.setPrice(1, 700, approval: approval);
    expect(state().lines, hasLength(1));
    expect(state().lineFor(1)!.unitPrice, 700);
    expect(state().lineFor(1)!.quantity.format(), '2');
    expect(state().hasPriceOverride, isTrue);
    expect(state().priceApproval, same(approval));
    expect(approval.isUsed, isFalse, reason: 'checkout spends it');

    // Adding more keeps the overridden price on the same line.
    cart.add(_product(1));
    expect(state().lines, hasLength(1));
    expect(state().lineFor(1)!.unitPrice, 700);
    expect(state().total, 2100);
  });

  test('returning to the selling price needs no approval', () {
    cart.add(_product(1));
    cart.setPrice(1, 700, approval: fakeOwnerApproval(OwnerAction.priceOverride, now: clock.now()));
    cart.setPrice(1, 750);
    expect(state().hasPriceOverride, isFalse);
  });

  test('toRequest has one line per product and only overridden prices', () {
    cart.add(_product(1));
    cart.add(_product(2, price: 100));
    cart.setPrice(2, 90, approval: fakeOwnerApproval(OwnerAction.priceOverride, now: clock.now()));
    final request = state().toRequest(tenders: const [], recordedBy: 7);
    expect(request.lines.map((l) => l.productId), [1, 2]);
    expect(request.lines[0].unitPrice, isNull);
    expect(request.lines[1].unitPrice, 90);
    expect(request.priceApproval, isNotNull);
    expect(request.recordedBy, 7);
  });

  test('stockProblems flags lines over the latest available stock', () {
    cart.add(_product(1, stock: '1'));
    cart.add(_product(1, stock: '1'));
    final latest = {1: _product(1, stock: '1.5')};
    expect(state().stockProblems(latest)[1]!.format(), '1.5');
    cart.setQuantity(1, StockQty.tryParse('1.5')!);
    expect(state().stockProblems(latest), isEmpty);
  });

  test('remove and clear', () {
    cart.add(_product(1));
    cart.add(_product(2));
    cart.remove(1);
    expect(state().lines.single.productId, 2);
    cart.clear();
    expect(state().isEmpty, isTrue);
  });

  test('hasUsableApproval reflects expiry', () {
    cart.add(_product(1));
    cart.setPrice(1, 700, approval: fakeOwnerApproval(OwnerAction.priceOverride, now: clock.now()));
    expect(cart.hasUsableApproval(), isTrue);
    clock.advance(const Duration(seconds: 61));
    expect(cart.hasUsableApproval(), isFalse);
  });
}
