import 'package:drift/drift.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/constants/validation.dart';
import '../../core/constants/units.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/stock_qty.dart';
import '../../features/auth/owner_approval.dart';
import '../database/app_database.dart';
import '../database/daos/movement_dao.dart';

/// Input for [InventoryRepository.createProduct].
final class NewProduct {
  const NewProduct({
    required this.name,
    this.category,
    required this.unit,
    required this.costPrice,
    required this.sellingPrice,
    this.openingStock = StockQty.zero,
    this.minStockLevel = StockQty.zero,
    this.notes,
  });

  final String name;
  final String? category;
  final UnitOfMeasure unit;
  final int costPrice;
  final int sellingPrice;
  final StockQty openingStock;
  final StockQty minStockLevel;
  final String? notes;
}

/// Non-price fields of a product (R4.6). Every field is supplied, so the
/// caller passes unchanged values through.
final class ProductDetails {
  const ProductDetails({
    required this.name,
    this.category,
    required this.unit,
    required this.minStockLevel,
    this.notes,
    required this.isActive,
  });

  final String name;
  final String? category;
  final UnitOfMeasure unit;
  final StockQty minStockLevel;
  final String? notes;
  final bool isActive;
}

/// Catalog and stock ledger writes (R4, R5, R6).
class InventoryRepository {
  InventoryRepository(this._db, this._clock);

  final AppDatabase _db;
  final Clock _clock;

  // --- Products ------------------------------------------------------------

  /// Creates a product. Opening stock above zero is recorded as a `restock`
  /// movement with reason `Opening stock` in the same transaction (R4.4).
  Future<int> createProduct(NewProduct p, {required int recordedBy}) async {
    final name = _requireName(p.name);
    _requirePrices(p.costPrice, p.sellingPrice);
    _requireQuantity(p.unit, p.openingStock, 'opening_stock', allowZero: true);
    _requireQuantity(p.unit, p.minStockLevel, 'min_stock_level', allowZero: true);
    final now = _clock.now();

    return _db.transaction(() async {
      await _requireNameFree(name);
      final id = await _db.productDao.insertProduct(
        ProductsCompanion.insert(
          name: name,
          category: Value(_blankToNull(p.category)),
          unit: p.unit,
          costPrice: p.costPrice,
          sellingPrice: p.sellingPrice,
          currentStock: p.openingStock,
          reservedStock: StockQty.zero,
          minStockLevel: p.minStockLevel,
          notes: Value(_blankToNull(p.notes)),
        ),
      );
      if (p.openingStock.isPositive) {
        await _insertMovement(
          productId: id,
          type: MovementType.restock,
          delta: p.openingStock,
          reason: AppStrings.openingStockReason,
          recordedBy: recordedBy,
          now: now,
        );
      }
      return id;
    });
  }

  /// Updates everything except prices. No Owner approval needed (R4.6).
  Future<void> updateProductDetails(int id, ProductDetails d) async {
    final name = _requireName(d.name);
    _requireQuantity(d.unit, d.minStockLevel, 'min_stock_level', allowZero: true);

    await _db.transaction(() async {
      final product = await _requireProduct(id);
      if (d.unit != product.unit && await _db.movementDao.hasMovements(id)) {
        throw const ValidationException('unit', AppStrings.unitLockedRule);
      }
      if (!d.isActive && product.reservedStock.isPositive) {
        throw const ValidationException('is_active', AppStrings.deactivateReservedRule);
      }
      if (d.isActive) await _requireNameFree(name, excludeId: id);
      await _db.productDao.updateProduct(
        id,
        ProductsCompanion(
          name: Value(name),
          category: Value(_blankToNull(d.category)),
          unit: Value(d.unit),
          minStockLevel: Value(d.minStockLevel),
          notes: Value(_blankToNull(d.notes)),
          isActive: Value(d.isActive),
        ),
      );
    });
  }

  /// Changes `cost_price` and `selling_price`. Needs Owner approval (R2.1).
  /// Historical `SaleItem.unit_cost_price` rows are not touched.
  Future<void> updateProductPrices(
    int id, {
    required int costPrice,
    required int sellingPrice,
    required OwnerApproval approval,
  }) async {
    _requirePrices(costPrice, sellingPrice);
    approval.consume(OwnerAction.changePrice, _clock.now());
    await _db.transaction(() async {
      await _requireProduct(id);
      await _db.productDao.updateProduct(
        id,
        ProductsCompanion(
          costPrice: Value(costPrice),
          sellingPrice: Value(sellingPrice),
        ),
      );
    });
  }

  // --- Stock ---------------------------------------------------------------

  /// Adds [quantity] to `current_stock` with a `restock` movement (R6.6).
  Future<void> recordRestock(
    int productId,
    StockQty quantity, {
    String? reason,
    required int recordedBy,
  }) async {
    final cleanReason = _blankToNull(reason);
    if (cleanReason != null && cleanReason.length > Validation.reasonMaxLength) {
      throw const ValidationException('reason', AppStrings.reasonRule);
    }
    final now = _clock.now();
    await _db.transaction(() async {
      final product = await _requireProduct(productId);
      _requireQuantity(product.unit, quantity, 'quantity');
      await _applyDelta(productId, quantity, product);
      await _insertMovement(
        productId: productId,
        type: MovementType.restock,
        delta: quantity,
        reason: cleanReason,
        recordedBy: recordedBy,
        now: now,
      );
    });
  }

  /// Signed stock correction with a mandatory reason (R6.7). A negative
  /// [delta] needs Owner approval (R6.8) and cannot take `current_stock`
  /// below `reserved_stock` (R6.9).
  Future<void> recordAdjustment(
    int productId,
    StockQty delta, {
    required String reason,
    OwnerApproval? approval,
    required int recordedBy,
  }) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > Validation.reasonMaxLength) {
      throw const ValidationException('reason', AppStrings.reasonRule);
    }
    if (delta.isZero) {
      throw const ValidationException('quantity', AppStrings.quantityNotZero);
    }
    final now = _clock.now();
    if (delta.isNegative) {
      if (approval == null) {
        throw const UnauthorizedPinException(UnauthorizedReason.missingApproval);
      }
      approval.consume(OwnerAction.negativeAdjustment, now);
    }

    await _db.transaction(() async {
      final product = await _requireProduct(productId);
      _requireQuantity(product.unit, delta, 'quantity', allowNegative: true);
      await _applyDelta(productId, delta, product);
      await _insertMovement(
        productId: productId,
        type: MovementType.adjustment,
        delta: delta,
        reason: cleanReason,
        recordedBy: recordedBy,
        now: now,
      );
    });
  }

  /// Products whose stored stock disagrees with the ledger. Empty when healthy.
  Future<List<LedgerMismatch>> verifyLedger() =>
      _db.movementDao.ledgerMismatches();

  // --- Helpers -------------------------------------------------------------

  Future<Product> _requireProduct(int id) async {
    final product = await _db.productDao.byId(id);
    if (product == null) throw NotFoundException('product', id);
    return product;
  }

  /// Guarded stock change. Zero rows changed means `current_stock` would have
  /// fallen below `reserved_stock`.
  Future<void> _applyDelta(int productId, StockQty delta, Product product) async {
    final changed = await _db.productDao.applyCurrentDelta(productId, delta);
    if (changed == 0) {
      final available = product.currentStock - product.reservedStock;
      throw InsufficientStockException(
        productId: productId,
        requested: StockQty.fromThousandths(delta.thousandths.abs()),
        available: available.isNegative ? StockQty.zero : available,
      );
    }
  }

  Future<void> _insertMovement({
    required int productId,
    required MovementType type,
    required StockQty delta,
    String? reason,
    required int recordedBy,
    required DateTime now,
  }) {
    return _db.movementDao.insertMovement(
      StockMovementsCompanion.insert(
        productId: productId,
        movementType: type,
        quantityDelta: delta,
        reason: Value(reason),
        recordedBy: recordedBy,
        createdAt: now,
      ),
    );
  }

  Future<void> _requireNameFree(String name, {int? excludeId}) async {
    final clash = await _db.productDao.findActiveByName(name, excludeId: excludeId);
    if (clash != null) {
      throw const ValidationException('name', AppStrings.productNameTaken);
    }
  }

  static String _requireName(String raw) {
    final name = raw.trim();
    if (name.isEmpty || name.length > Validation.productNameMaxLength) {
      throw const ValidationException('name', AppStrings.productNameRule);
    }
    return name;
  }

  static void _requirePrices(int cost, int selling) {
    if (cost < 0) throw const ValidationException('cost_price', AppStrings.costPriceRule);
    if (selling <= 0) {
      throw const ValidationException('selling_price', AppStrings.sellingPriceRule);
    }
  }

  static void _requireQuantity(
    UnitOfMeasure unit,
    StockQty qty,
    String field, {
    bool allowZero = false,
    bool allowNegative = false,
  }) {
    if (!allowNegative && qty.isNegative) {
      throw ValidationException(field, AppStrings.quantityRule);
    }
    if (!allowZero && qty.isZero) {
      throw ValidationException(field, AppStrings.quantityNotZero);
    }
    if (!unit.allowsFraction && !qty.isWhole) {
      throw ValidationException(field, AppStrings.wholeQuantityRule);
    }
  }

  static String? _blankToNull(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}
