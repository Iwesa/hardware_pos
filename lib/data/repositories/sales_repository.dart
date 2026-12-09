import 'package:drift/drift.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/sale_status.dart';
import '../../core/utils/stock_qty.dart';
import '../../features/auth/owner_approval.dart';
import '../database/app_database.dart';
import '../database/daos/audit_dao.dart';
import '../database/daos/settings_dao.dart';
import 'payment_support.dart';
import 'sales_models.dart';

/// Checkout, later payments and cancellation (R8, R9, R15).
class SalesRepository {
  SalesRepository(this._db, this._clock) : _payments = PaymentSupport(_db);

  final AppDatabase _db;
  final Clock _clock;
  final PaymentSupport _payments;

  // --- Checkout ------------------------------------------------------------

  /// Creates a sale, its items, stock movements and payments in one
  /// transaction (R8.1). Any failure rolls everything back (R8.10).
  Future<Sale> checkout(CheckoutRequest request) async {
    // Pre-transaction guards that need no database access.
    if (request.lines.isEmpty) {
      throw const ValidationException('lines', AppStrings.cartEmpty);
    }
    final productIds = <int>{};
    for (final line in request.lines) {
      if (!productIds.add(line.productId)) {
        throw const ValidationException('lines', AppStrings.duplicateCartLine);
      }
      if (!line.quantity.isPositive) {
        throw const ValidationException('quantity', AppStrings.quantityNotZero);
      }
      if (line.unitPrice != null && line.unitPrice! <= 0) {
        throw const ValidationException('unit_price', AppStrings.costPriceRule);
      }
    }
    // Stable lock order: ascending product id.
    final lines = [...request.lines]
      ..sort((a, b) => a.productId.compareTo(b.productId));
    final firstCode = request.tenders
        .where((t) => t.method == PaymentMethod.mpesa)
        .map((t) => t.mpesaCode?.trim().toUpperCase() ?? '')
        .firstOrNull;

    return PaymentSupport.translateDbErrors(
      codeHint: () => firstCode ?? '',
      () => _db.transaction(() async {
        final now = _clock.now();

        // Load products; each must exist and be active.
        final products = {
          for (final p in await _db.productDao.byIds(productIds)) p.id: p,
        };
        for (final id in productIds) {
          final product = products[id];
          if (product == null || !product.isActive) {
            throw NotFoundException('product', id);
          }
        }

        // Prices, fraction rule and totals. A price other than the catalog
        // price is allowed without the Owner PIN; it is recorded for review.
        var total = 0;
        final priced = <({CheckoutLine line, Product product, int price, int lineTotal})>[];
        for (final line in lines) {
          final product = products[line.productId]!;
          if (!product.unit.allowsFraction && !line.quantity.isWhole) {
            throw const ValidationException('quantity', AppStrings.wholeQuantityRule);
          }
          final price = line.unitPrice ?? product.sellingPrice;
          final lineTotal = line.quantity.priceFor(price);
          total += lineTotal;
          priced.add((line: line, product: product, price: price, lineTotal: lineTotal));
        }
        if (total <= 0) {
          throw const ValidationException('total', AppStrings.saleTotalRule);
        }

        // Tenders: positive amounts, no overpayment (R8.3, R8.5).
        final paid = request.tenders.fold<int>(0, (sum, t) => sum + t.amount);
        if (request.tenders.any((t) => t.amount <= 0)) {
          throw const ValidationException('amount', AppStrings.tenderAmountRule);
        }
        if (paid > total) {
          throw OverpaymentException(outstanding: total, attempted: paid);
        }
        final balance = total - paid;

        // Credit needs a customer (R8.8).
        final customerId = request.customerId;
        if (balance > 0 && customerId == null) {
          throw const CustomerRequiredException();
        }
        if (customerId != null && await _db.customerDao.byId(customerId) == null) {
          throw NotFoundException('customer', customerId);
        }

        // M-Pesa normalization, validation and duplicates (R9).
        final tenders = await _payments.validateTenders(request.tenders);

        final status = SaleStatusCalculator.fromAmounts(total, paid);
        final saleNumber = await _db.saleDao.nextSaleNumber(now);
        final saleId = await _db.saleDao.insertSale(
          SalesCompanion.insert(
            saleNumber: saleNumber,
            customerId: Value(customerId),
            saleDate: now,
            status: status,
            totalAmount: total,
            amountPaid: paid,
            balance: balance,
            recordedBy: request.recordedBy,
            notes: Value(_blankToNull(request.notes)),
            createdAt: now,
          ),
        );

        // Items in ascending product id order.
        for (final p in priced) {
          final itemId = await _db.saleDao.insertItem(
            SaleItemsCompanion.insert(
              saleId: saleId,
              productId: p.product.id,
              quantity: p.line.quantity,
              unitPrice: p.price,
              // Catalog price at checkout, so adjustments stay visible later.
              originalUnitPrice: p.product.sellingPrice,
              // Snapshot so later cost changes do not alter margins (R8.2).
              unitCostPrice: p.product.costPrice,
              lineTotal: p.lineTotal,
            ),
          );
          if (p.price != p.product.sellingPrice) {
            await _db.auditDao.insertEntry(
              AuditLogCompanion.insert(
                action: AuditActions.priceAdjusted,
                entityType: AuditActions.saleItemEntity,
                entityId: itemId,
                details: Value(
                  AppStrings.priceAdjustedAudit(
                    saleNumber,
                    p.product.name,
                    p.product.sellingPrice,
                    p.price,
                  ),
                ),
                recordedBy: request.recordedBy,
                createdAt: now,
              ),
            );
          }
          final changed = await _db.productDao.guardedDecreaseAvailable(
            p.product.id,
            p.line.quantity,
          );
          if (changed == 0) {
            final fresh = await _db.productDao.byId(p.product.id);
            final available = fresh == null
                ? StockQty.zero
                : fresh.currentStock - fresh.reservedStock;
            throw InsufficientStockException(
              productId: p.product.id,
              requested: p.line.quantity,
              available: available.isNegative ? StockQty.zero : available,
            );
          }
          await _insertMovement(
            productId: p.product.id,
            type: MovementType.sale,
            delta: -p.line.quantity,
            referenceId: saleId,
            recordedBy: request.recordedBy,
            now: now,
          );
        }

        for (final tender in tenders) {
          await _payments.insertTender(
            tender,
            saleId: saleId,
            now: now,
            recordedBy: request.recordedBy,
          );
        }

        return (await _db.saleDao.byId(saleId))!;
      }),
    );
  }

  // --- Later payment on an open sale (R8.12) --------------------------------

  Future<Sale> recordSalePayment(
    int saleId,
    Tender tender, {
    required int recordedBy,
  }) {
    return PaymentSupport.translateDbErrors(
      codeHint: () => tender.mpesaCode?.trim().toUpperCase() ?? '',
      () => _db.transaction(() async {
        final now = _clock.now();
        final sale = await _requireSale(saleId);
        if (sale.status != SaleStatus.credit && sale.status != SaleStatus.partial) {
          throw InvalidStateTransitionException(
            entity: AppStrings.entitySale,
            from: sale.status.name,
            to: SaleStatus.completed.name,
          );
        }
        if (tender.amount <= 0) {
          throw const ValidationException('amount', AppStrings.tenderAmountRule);
        }
        if (tender.amount > sale.balance) {
          throw OverpaymentException(outstanding: sale.balance, attempted: tender.amount);
        }
        final validated = (await _payments.validateTenders([tender])).single;
        await _payments.insertTender(
          validated,
          saleId: saleId,
          now: now,
          recordedBy: recordedBy,
        );
        final paid = sale.amountPaid + validated.amount;
        await _db.saleDao.updateSale(
          saleId,
          SalesCompanion(
            amountPaid: Value(paid),
            balance: Value(sale.totalAmount - paid),
            status: Value(SaleStatusCalculator.fromAmounts(sale.totalAmount, paid)),
          ),
        );
        return (await _db.saleDao.byId(saleId))!;
      }),
    );
  }

  // --- Cancellation (R15) ---------------------------------------------------

  /// Returns stock, refunds every payment with a negative row dated now, and
  /// marks the sale cancelled. Needs Owner approval.
  Future<Sale> cancelSale(
    int saleId, {
    required String reason,
    required OwnerApproval approval,
    required int recordedBy,
  }) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > Validation.reasonMaxLength) {
      throw const ValidationException('reason', AppStrings.reasonRule);
    }
    approval.verify(OwnerAction.cancelSale, _clock.now());

    return _db.transaction(() async {
      final now = _clock.now();
      final sale = await _requireSale(saleId);
      if (sale.status == SaleStatus.cancelled) {
        throw InvalidStateTransitionException(
          entity: AppStrings.entitySale,
          from: sale.status.name,
          to: SaleStatus.cancelled.name,
        );
      }

      // Items come back in ascending product id order.
      for (final item in await _db.saleDao.itemsForSale(saleId)) {
        final changed = await _db.productDao.applyCurrentDelta(
          item.productId,
          item.quantity,
        );
        if (changed == 0) throw StateError('Stock return refused for ${item.productId}');
        await _insertMovement(
          productId: item.productId,
          type: MovementType.saleReturn,
          delta: item.quantity,
          referenceId: saleId,
          reason: AppStrings.saleCancelledReason(cleanReason),
          recordedBy: recordedBy,
          now: now,
        );
      }

      for (final payment in await _db.paymentDao.paymentsForSale(saleId)) {
        if (payment.amount <= 0) continue;
        await _payments.insertTender(
          Tender(method: payment.method, amount: -payment.amount),
          saleId: saleId,
          now: now,
          recordedBy: recordedBy,
          notes: AppStrings.refundOfPayment(payment.id),
        );
      }

      final notes = [
        if (sale.notes != null) sale.notes!,
        AppStrings.saleCancelledReason(cleanReason),
      ].join('\n');
      await _db.saleDao.updateSale(
        saleId,
        SalesCompanion(status: const Value(SaleStatus.cancelled), notes: Value(notes)),
      );
      approval.consume(OwnerAction.cancelSale, now);
      return (await _db.saleDao.byId(saleId))!;
    });
  }

  // --- Reads ----------------------------------------------------------------

  Stream<Sale?> watchSale(int saleId) => _db.saleDao.watchById(saleId);

  Stream<List<Sale>> watchRecentSales({int limit = 100}) =>
      _db.saleDao.watchRecent(limit: limit);

  /// Items Sold history, newest first.
  Stream<List<SoldItem>> watchSoldItems({DateTime? from, DateTime? to, String search = ''}) =>
      _db.saleDao.watchSoldItems(from: from, to: to, search: search);

  /// Lines sold at a price other than the catalog price, for the Owner.
  Future<List<SoldItem>> priceAdjustedItems({DateTime? from, DateTime? to}) =>
      _db.saleDao.soldItems(from: from, to: to, adjustedOnly: true);

  /// Everything a receipt shows (R18.1).
  Future<SaleReceiptData> receipt(int saleId) async {
    final sale = await _requireSale(saleId);
    final items = await _db.saleDao.itemsForSale(saleId);
    final products = {
      for (final p in await _db.productDao.byIds(items.map((i) => i.productId)))
        p.id: p,
    };
    final customerId = sale.customerId;
    final servedBy = await _db.authDao.byId(sale.recordedBy);
    return SaleReceiptData(
      sale: sale,
      lines: [
        for (final item in items)
          ReceiptLine(
            productName: products[item.productId]?.name ?? '#${item.productId}',
            unit: products[item.productId]!.unit,
            quantity: item.quantity,
            unitPrice: item.unitPrice,
            originalUnitPrice: item.originalUnitPrice,
            lineTotal: item.lineTotal,
          ),
      ],
      payments: await _db.paymentDao.paymentsForSale(saleId),
      servedBy: servedBy?.displayName ?? AppStrings.unknownUser,
      shopName: await _db.settingsDao.get(SettingKeys.shopName) ?? AppStrings.appName,
      shopPhone: await _db.settingsDao.get(SettingKeys.shopPhone) ?? '',
      customer: customerId == null ? null : await _db.customerDao.byId(customerId),
    );
  }

  // --- Helpers --------------------------------------------------------------

  Future<Sale> _requireSale(int id) async {
    final sale = await _db.saleDao.byId(id);
    if (sale == null) throw NotFoundException(AppStrings.entitySale, id);
    return sale;
  }

  Future<void> _insertMovement({
    required int productId,
    required MovementType type,
    required StockQty delta,
    required int referenceId,
    String? reason,
    required int recordedBy,
    required DateTime now,
  }) {
    return _db.movementDao.insertMovement(
      StockMovementsCompanion.insert(
        productId: productId,
        movementType: type,
        quantityDelta: delta,
        referenceId: Value(referenceId),
        reason: Value(reason),
        recordedBy: recordedBy,
        createdAt: now,
      ),
    );
  }

  static String? _blankToNull(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}
