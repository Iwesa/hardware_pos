import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/stock_qty.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../data/repositories/sales_models.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';

/// One product in the cart. There is never more than one line per product.
@immutable
class CartLine {
  const CartLine({required this.product, required this.quantity, required this.unitPrice});

  final Product product;
  final StockQty quantity;
  final int unitPrice;

  int get productId => product.id;
  int get lineTotal => quantity.priceFor(unitPrice);
  bool get isPriceOverride => unitPrice != product.sellingPrice;

  CartLine copyWith({Product? product, StockQty? quantity, int? unitPrice}) => CartLine(
    product: product ?? this.product,
    quantity: quantity ?? this.quantity,
    unitPrice: unitPrice ?? this.unitPrice,
  );
}

@immutable
class CartState {
  const CartState({this.lines = const [], this.customer, this.priceApproval});

  final List<CartLine> lines;
  final Customer? customer;

  /// Latest Owner approval for a price override. Spent by checkout.
  final OwnerApproval? priceApproval;

  bool get isEmpty => lines.isEmpty;
  int get total => lines.fold<int>(0, (sum, l) => sum + l.lineTotal);
  bool get hasPriceOverride => lines.any((l) => l.isPriceOverride);

  CartLine? lineFor(int productId) {
    for (final line in lines) {
      if (line.productId == productId) return line;
    }
    return null;
  }

  CartState copyWith({
    List<CartLine>? lines,
    Customer? customer,
    bool clearCustomer = false,
    OwnerApproval? priceApproval,
  }) => CartState(
    lines: lines ?? this.lines,
    customer: clearCustomer ? null : (customer ?? this.customer),
    priceApproval: priceApproval ?? this.priceApproval,
  );

  /// Products whose cart quantity exceeds the latest available stock (R7.4),
  /// mapped to that available quantity.
  Map<int, StockQty> stockProblems(Map<int, Product> latest) {
    final problems = <int, StockQty>{};
    for (final line in lines) {
      final product = latest[line.productId] ?? line.product;
      final available = product.currentStock - product.reservedStock;
      if (line.quantity > available) problems[line.productId] = available;
    }
    return problems;
  }

  CheckoutRequest toRequest({required List<Tender> tenders, required int recordedBy}) =>
      CheckoutRequest(
        lines: [
          for (final l in lines)
            CheckoutLine(
              productId: l.productId,
              quantity: l.quantity,
              unitPrice: l.isPriceOverride ? l.unitPrice : null,
            ),
        ],
        tenders: tenders,
        customerId: customer?.id,
        recordedBy: recordedBy,
        priceApproval: hasPriceOverride ? priceApproval : null,
      );
}

class CartNotifier extends Notifier<CartState> {
  @override
  CartState build() {
    // Kept while locked, cleared on sign-out (R7.8).
    ref.listen(sessionProvider, (previous, next) {
      if (!next.isSignedIn) state = const CartState();
    });
    return const CartState();
  }

  /// Adds one unit, or one more unit to the product's existing line (R7.1).
  void add(Product product) {
    final existing = state.lineFor(product.id);
    if (existing != null) {
      _replace(existing.copyWith(product: product, quantity: existing.quantity + StockQty.one));
      return;
    }
    state = state.copyWith(
      lines: [
        ...state.lines,
        CartLine(product: product, quantity: StockQty.one, unitPrice: product.sellingPrice),
      ],
    );
  }

  /// Throws [ValidationException] for zero or a fraction on a whole-only unit.
  void setQuantity(int productId, StockQty quantity) {
    final line = _require(productId);
    if (!quantity.isPositive) {
      throw const ValidationException('quantity', AppStrings.quantityNotZero);
    }
    if (!line.product.unit.allowsFraction && !quantity.isWhole) {
      throw const ValidationException('quantity', AppStrings.wholeQuantityRule);
    }
    _replace(line.copyWith(quantity: quantity));
  }

  /// Sets the line's price. Going back to `selling_price` needs nothing; any
  /// other price needs a valid price-override approval (R7.5), which replaces
  /// the price on this product's single line.
  void setPrice(int productId, int unitPrice, {OwnerApproval? approval}) {
    final line = _require(productId);
    if (unitPrice < 0) {
      throw const ValidationException('unit_price', AppStrings.amountRule);
    }
    if (unitPrice == line.product.sellingPrice) {
      _replace(line.copyWith(unitPrice: unitPrice));
      return;
    }
    final now = ref.read(clockProvider).now();
    if (approval == null) {
      throw const UnauthorizedPinException(UnauthorizedReason.missingApproval);
    }
    approval.verify(OwnerAction.priceOverride, now);
    state = state.copyWith(
      lines: [for (final l in state.lines) l.productId == productId ? l.copyWith(unitPrice: unitPrice) : l],
      priceApproval: approval,
    );
  }

  /// Replaces the stored approval (used when it expired before checkout).
  void setPriceApproval(OwnerApproval approval) =>
      state = state.copyWith(priceApproval: approval);

  /// True if checkout can use the stored approval right now.
  bool hasUsableApproval() {
    final approval = state.priceApproval;
    if (approval == null) return false;
    return approval.isValidFor(OwnerAction.priceOverride, ref.read(clockProvider).now());
  }

  void remove(int productId) => state = state.copyWith(
    lines: [for (final l in state.lines) if (l.productId != productId) l],
  );

  void setCustomer(Customer? customer) => customer == null
      ? state = state.copyWith(clearCustomer: true)
      : state = state.copyWith(customer: customer);

  void clear() => state = const CartState();

  CartLine _require(int productId) {
    final line = state.lineFor(productId);
    if (line == null) throw NotFoundException('cart line', productId);
    return line;
  }

  void _replace(CartLine line) => state = state.copyWith(
    lines: [for (final l in state.lines) l.productId == line.productId ? line : l],
  );
}

final cartProvider = NotifierProvider<CartNotifier, CartState>(CartNotifier.new);

/// Latest product rows for the cart, so availability stays current.
final cartProductsProvider = StreamProvider<Map<int, Product>>((ref) {
  // A string key so the stream is only replaced when the set of products changes.
  final key = ref.watch(
    cartProvider.select((c) => (c.lines.map((l) => l.productId).toList()..sort()).join(',')),
  );
  final ids = key.isEmpty ? <int>[] : key.split(',').map(int.parse).toList();
  return ref
      .watch(appDatabaseProvider)
      .productDao
      .watchByIds(ids)
      .map((rows) => {for (final p in rows) p.id: p});
});
