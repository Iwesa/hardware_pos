import 'package:drift/drift.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/sale_status.dart';
import '../../core/utils/stock_qty.dart';
import '../../features/auth/owner_approval.dart';
import '../database/app_database.dart';
import '../database/daos/settings_dao.dart';
import 'payment_support.dart';
import 'reservation_models.dart';
import 'sales_models.dart';

/// "Buy now, collect later": holds, deposits, conversion, release and
/// deposit refunds (R11, R12, R13).
class ReservationRepository {
  ReservationRepository(this._db, this._clock) : _payments = PaymentSupport(_db);

  final AppDatabase _db;
  final Clock _clock;
  final PaymentSupport _payments;

  static const String _entity = AppStrings.entityReservation;

  // --- Create (R11.1 to R11.9) ----------------------------------------------

  Future<int> createReservation(NewReservation r) async {
    final customerId = r.customerId;
    if (customerId == null) throw const CustomerRequiredException();
    if (r.lines.isEmpty) {
      throw const ValidationException('lines', AppStrings.cartEmpty);
    }
    final ids = <int>{};
    for (final line in r.lines) {
      if (!ids.add(line.productId)) {
        throw const ValidationException('lines', AppStrings.duplicateCartLine);
      }
      if (!line.quantity.isPositive) {
        throw const ValidationException('quantity', AppStrings.quantityNotZero);
      }
      if (line.agreedUnitPrice != null && line.agreedUnitPrice! < 0) {
        throw const ValidationException('agreed_unit_price', AppStrings.amountRule);
      }
    }
    final lines = [...r.lines]..sort((a, b) => a.productId.compareTo(b.productId));
    final deposit = r.deposit;

    return PaymentSupport.translateDbErrors(
      codeHint: () => deposit?.mpesaCode?.trim().toUpperCase() ?? '',
      () => _db.transaction(() async {
        final now = _clock.now();
        final today = EatTime.startOfDay(now);
        final expected = r.expectedCollectionDate == null
            ? null
            : EatTime.startOfDay(r.expectedCollectionDate!);
        if (expected != null && expected.isBefore(today)) {
          throw const ValidationException(
            'expected_collection_date',
            AppStrings.collectionDateRule,
          );
        }
        if (await _db.customerDao.byId(customerId) == null) {
          throw NotFoundException(AppStrings.entityCustomer, customerId);
        }

        final products = {for (final p in await _db.productDao.byIds(ids)) p.id: p};
        var total = 0;
        var hasOverride = false;
        final priced = <({ReservationLine line, Product product, int price})>[];
        for (final line in lines) {
          final product = products[line.productId];
          if (product == null || !product.isActive) {
            throw NotFoundException('product', line.productId);
          }
          if (!product.unit.allowsFraction && !line.quantity.isWhole) {
            throw const ValidationException('quantity', AppStrings.wholeQuantityRule);
          }
          final price = line.agreedUnitPrice ?? product.sellingPrice;
          if (price != product.sellingPrice) hasOverride = true;
          total += line.quantity.priceFor(price);
          priced.add((line: line, product: product, price: price));
        }
        if (total <= 0) {
          throw const ValidationException('total', AppStrings.saleTotalRule);
        }
        final approval = r.priceApproval;
        if (hasOverride) {
          if (approval == null) {
            throw const UnauthorizedPinException(UnauthorizedReason.missingApproval);
          }
          approval.verify(OwnerAction.priceOverride, now);
        }

        List<Tender> tenders = const [];
        if (deposit != null) {
          if (deposit.amount <= 0) {
            throw const ValidationException('amount', AppStrings.tenderAmountRule);
          }
          if (deposit.amount > total) {
            throw OverpaymentException(outstanding: total, attempted: deposit.amount);
          }
          tenders = await _payments.validateTenders([deposit]);
        }

        final id = await _db.reservationDao.insertReservation(
          ReservationsCompanion.insert(
            customerId: customerId,
            reservationDate: now,
            expectedCollectionDate: Value(expected),
            status: ReservationStatus.active,
            depositAmount: deposit?.amount ?? 0,
            recordedBy: r.recordedBy,
            notes: Value(_blankToNull(r.notes)),
          ),
        );

        for (final p in priced) {
          await _db.reservationDao.insertItem(
            ReservationItemsCompanion.insert(
              reservationId: id,
              productId: p.product.id,
              quantity: p.line.quantity,
              agreedUnitPrice: p.price,
            ),
          );
          final held = await _db.productDao.guardedIncreaseReserved(p.product.id, p.line.quantity);
          if (held == 0) {
            final fresh = await _db.productDao.byId(p.product.id);
            final available = fresh == null ? StockQty.zero : fresh.currentStock - fresh.reservedStock;
            throw InsufficientStockException(
              productId: p.product.id,
              requested: p.line.quantity,
              available: available.isNegative ? StockQty.zero : available,
            );
          }
          await _insertMovement(
            productId: p.product.id,
            type: MovementType.reservationHold,
            delta: p.line.quantity,
            referenceId: id,
            recordedBy: r.recordedBy,
            now: now,
          );
        }

        // The deposit is cash received today, so it is a Payment dated now
        // and linked by reservation_id only (R11.6).
        for (final tender in tenders) {
          await _payments.insertTender(
            tender,
            reservationId: id,
            now: now,
            recordedBy: r.recordedBy,
          );
        }

        if (hasOverride) approval!.consume(OwnerAction.priceOverride, now);
        return id;
      }),
    );
  }

  // --- Extra deposit (R11.10) ------------------------------------------------

  Future<Reservation> recordDeposit(
    int reservationId,
    Tender tender, {
    required int recordedBy,
  }) {
    return PaymentSupport.translateDbErrors(
      codeHint: () => tender.mpesaCode?.trim().toUpperCase() ?? '',
      () => _db.transaction(() async {
        final now = _clock.now();
        final reservation = await _requireActive(reservationId, ReservationStatus.active);
        if (tender.amount <= 0) {
          throw const ValidationException('amount', AppStrings.tenderAmountRule);
        }
        final total = await _total(reservationId);
        final newDeposit = reservation.depositAmount + tender.amount;
        if (newDeposit > total) {
          throw OverpaymentException(
            outstanding: total - reservation.depositAmount,
            attempted: tender.amount,
          );
        }
        final validated = (await _payments.validateTenders([tender])).single;
        await _payments.insertTender(
          validated,
          reservationId: reservationId,
          now: now,
          recordedBy: recordedBy,
        );
        await _db.reservationDao.updateReservation(
          reservationId,
          ReservationsCompanion(depositAmount: Value(newDeposit)),
        );
        return (await _db.reservationDao.byId(reservationId))!;
      }),
    );
  }

  // --- Conversion to a sale (R12) --------------------------------------------

  /// Turns an active hold into a sale in one transaction. The deposit is
  /// carried into `amount_paid` by re-linking its existing Payment rows; no
  /// new row is inserted for it (R12.3).
  Future<Sale> convertToSale(
    int reservationId, {
    List<Tender> pickupTenders = const [],
    required int recordedBy,
  }) {
    final firstCode = pickupTenders
        .where((t) => t.method == PaymentMethod.mpesa)
        .map((t) => t.mpesaCode?.trim().toUpperCase() ?? '')
        .firstOrNull;

    return PaymentSupport.translateDbErrors(
      codeHint: () => firstCode ?? '',
      () => _db.transaction(() async {
        final now = _clock.now();
        final reservation = await _requireActive(reservationId, ReservationStatus.collected);
        final items = await _db.reservationDao.itemsFor(reservationId); // ascending productId
        final products = {
          for (final p in await _db.productDao.byIds(items.map((i) => i.productId))) p.id: p,
        };
        final total = items.fold<int>(0, (sum, i) => sum + i.quantity.priceFor(i.agreedUnitPrice));

        // The stored deposit must match the unlinked deposit rows exactly.
        final deposit = reservation.depositAmount;
        final depositRows = await _db.paymentDao.unlinkedDeposits(reservationId);
        final depositSum = depositRows.fold<int>(0, (sum, p) => sum + p.amount);
        if (depositSum != deposit) {
          throw StateError(
            'Reservation $reservationId deposit_amount $deposit does not match '
            'its deposit payments ($depositSum)',
          );
        }

        if (pickupTenders.any((t) => t.amount <= 0)) {
          throw const ValidationException('amount', AppStrings.tenderAmountRule);
        }
        final pickup = pickupTenders.fold<int>(0, (sum, t) => sum + t.amount);
        final paid = deposit + pickup;
        if (paid > total) {
          throw OverpaymentException(outstanding: total - deposit, attempted: pickup);
        }
        final tenders = await _payments.validateTenders(pickupTenders);
        final status = SaleStatusCalculator.fromAmounts(total, paid);

        final saleId = await _db.saleDao.insertSale(
          SalesCompanion.insert(
            saleNumber: await _db.saleDao.nextSaleNumber(now),
            customerId: Value(reservation.customerId),
            reservationId: Value(reservationId),
            saleDate: now,
            status: status,
            totalAmount: total,
            amountPaid: paid,
            balance: total - paid,
            recordedBy: recordedBy,
            notes: Value(reservation.notes),
            createdAt: now,
          ),
        );

        for (final item in items) {
          final product = products[item.productId];
          if (product == null) throw NotFoundException('product', item.productId);
          await _db.saleDao.insertItem(
            SaleItemsCompanion.insert(
              saleId: saleId,
              productId: item.productId,
              quantity: item.quantity,
              unitPrice: item.agreedUnitPrice, // locked at hold time
              // The hold price was agreed (and Owner-approved) when the hold
              // was made, so it is not an adjustment at pickup.
              originalUnitPrice: item.agreedUnitPrice,
              unitCostPrice: product.costPrice, // snapshot at conversion
              lineTotal: item.quantity.priceFor(item.agreedUnitPrice),
            ),
          );
          // One statement lowers reserved and current stock together.
          final changed = await _db.productDao.releaseAndSell(item.productId, item.quantity);
          if (changed == 0) {
            throw StateError('Held stock missing for product ${item.productId}');
          }
          await _insertMovement(
            productId: item.productId,
            type: MovementType.reservationRelease,
            delta: -item.quantity,
            referenceId: reservationId,
            recordedBy: recordedBy,
            now: now,
          );
          await _insertMovement(
            productId: item.productId,
            type: MovementType.sale,
            delta: -item.quantity,
            referenceId: saleId,
            recordedBy: recordedBy,
            now: now,
          );
        }

        // Re-link the original deposits. No new rows for them.
        final linked = await _db.paymentDao.linkDepositsToSale(reservationId, saleId);
        if (linked != depositRows.length) {
          throw StateError('Linked $linked of ${depositRows.length} deposit payments');
        }

        for (final tender in tenders) {
          await _payments.insertTender(tender, saleId: saleId, now: now, recordedBy: recordedBy);
        }

        await _db.reservationDao.updateReservation(
          reservationId,
          const ReservationsCompanion(status: Value(ReservationStatus.collected)),
        );

        // The sale's payments must add up to exactly what it says was paid.
        final sale = (await _db.saleDao.byId(saleId))!;
        final paymentSum = await _db.paymentDao.sumForSale(saleId);
        if (paymentSum != sale.amountPaid) {
          throw StateError(
            'Sale $saleId payments ($paymentSum) do not match amount_paid (${sale.amountPaid})',
          );
        }
        return sale;
      }),
    );
  }

  // --- Release (R13.1 to R13.3) ----------------------------------------------

  Future<Reservation> cancelReservation(int reservationId, {required int recordedBy}) =>
      _db.transaction(
        () => _releaseHold(
          reservationId,
          ReservationStatus.cancelled,
          recordedBy: recordedBy,
          reason: AppStrings.holdCancelledReason,
        ),
      );

  /// Expires active holds whose expected collection date is before today
  /// (EAT), minus the configured grace days. Holds without a date never
  /// expire. Each hold is released in its own transaction so one failure does
  /// not block the rest. Returns how many were expired.
  Future<int> expireOverdue() async {
    final now = _clock.now();
    final graceRaw = await _db.settingsDao.get(SettingKeys.reservationGraceDays);
    final grace = int.tryParse(graceRaw ?? '') ?? 0;
    final cutoff = EatTime.startOfDay(now).subtract(Duration(days: grace < 0 ? 0 : grace));
    var expired = 0;
    for (final reservation in await _db.reservationDao.overdueActive(cutoff)) {
      try {
        await _db.transaction(
          () => _releaseHold(
            reservation.id,
            ReservationStatus.expired,
            // System action: attributed to whoever recorded the hold.
            recordedBy: reservation.recordedBy,
            reason: AppStrings.holdExpiredReason,
          ),
        );
        expired++;
      } on InvalidStateTransitionException {
        // Already collected or cancelled meanwhile.
      }
    }
    return expired;
  }

  // --- Deposit refund (R13.5, R13.6) -----------------------------------------

  /// Pays back the deposit of a cancelled or expired hold with one negative
  /// Payment per original deposit row. The Owner approval is spent only if
  /// the refund commits.
  Future<Reservation> refundDeposit(
    int reservationId, {
    required OwnerApproval approval,
    required int recordedBy,
  }) async {
    approval.verify(OwnerAction.refundDeposit, _clock.now());
    final reservation = await _db.transaction(() async {
      final now = _clock.now();
      final reservation = await _require(reservationId);
      if (reservation.status != ReservationStatus.cancelled &&
          reservation.status != ReservationStatus.expired) {
        throw InvalidStateTransitionException(
          entity: _entity,
          from: reservation.status.name,
          to: AppStrings.refundedState,
        );
      }
      if (reservation.depositAmount <= 0) {
        throw const ValidationException('deposit_amount', AppStrings.noDepositToRefund);
      }
      final deposits = await _db.paymentDao.unlinkedDeposits(reservationId);
      for (final payment in deposits) {
        if (payment.amount <= 0) continue;
        await _payments.insertTender(
          Tender(method: payment.method, amount: -payment.amount),
          reservationId: reservationId,
          now: now,
          recordedBy: recordedBy,
          notes: AppStrings.refundOfPayment(payment.id),
        );
      }
      await _db.reservationDao.updateReservation(
        reservationId,
        const ReservationsCompanion(depositAmount: Value(0)),
      );
      return (await _db.reservationDao.byId(reservationId))!;
    });
    approval.consume(OwnerAction.refundDeposit, _clock.now());
    return reservation;
  }

  // --- Reads ------------------------------------------------------------------

  Stream<List<Reservation>> watchReservations({Set<ReservationStatus>? statuses}) =>
      _db.reservationDao.watchReservations(statuses: statuses);

  Stream<Reservation?> watchReservation(int id) => _db.reservationDao.watchById(id);

  Future<ReservationDetail> detail(int reservationId) async {
    final reservation = await _require(reservationId);
    final items = await _db.reservationDao.itemsFor(reservationId);
    final products = {
      for (final p in await _db.productDao.byIds(items.map((i) => i.productId))) p.id: p,
    };
    final customer = await _db.customerDao.byId(reservation.customerId);
    final user = await _db.authDao.byId(reservation.recordedBy);
    final sale = await _db.saleDao.byReservationId(reservationId);
    return ReservationDetail(
      reservation: reservation,
      customer: customer!,
      lines: [
        for (final item in items)
          HoldLine(
            productId: item.productId,
            productName: products[item.productId]?.name ?? '#${item.productId}',
            unit: products[item.productId]!.unit,
            quantity: item.quantity,
            agreedUnitPrice: item.agreedUnitPrice,
          ),
      ],
      payments: await _db.paymentDao.paymentsForReservation(reservationId),
      recordedByName: user?.displayName ?? AppStrings.unknownUser,
      shopName: await _db.settingsDao.get(SettingKeys.shopName) ?? AppStrings.appName,
      shopPhone: await _db.settingsDao.get(SettingKeys.shopPhone) ?? '',
      saleId: sale?.id,
    );
  }

  // --- Helpers ------------------------------------------------------------------

  Future<Reservation> _releaseHold(
    int reservationId,
    ReservationStatus newStatus, {
    required int recordedBy,
    required String reason,
  }) async {
    final now = _clock.now();
    await _requireActive(reservationId, newStatus);
    for (final item in await _db.reservationDao.itemsFor(reservationId)) {
      final changed = await _db.productDao.releaseReserved(item.productId, item.quantity);
      if (changed == 0) {
        throw StateError('Held stock missing for product ${item.productId}');
      }
      await _insertMovement(
        productId: item.productId,
        type: MovementType.reservationRelease,
        delta: -item.quantity,
        referenceId: reservationId,
        reason: reason,
        recordedBy: recordedBy,
        now: now,
      );
    }
    await _db.reservationDao.updateReservation(
      reservationId,
      ReservationsCompanion(status: Value(newStatus)),
    );
    return (await _db.reservationDao.byId(reservationId))!;
  }

  Future<Reservation> _require(int id) async {
    final reservation = await _db.reservationDao.byId(id);
    if (reservation == null) throw NotFoundException(_entity, id);
    return reservation;
  }

  /// Throws [InvalidStateTransitionException] unless the hold is active.
  Future<Reservation> _requireActive(int id, ReservationStatus target) async {
    final reservation = await _require(id);
    if (reservation.status != ReservationStatus.active) {
      throw InvalidStateTransitionException(
        entity: _entity,
        from: reservation.status.name,
        to: target.name,
      );
    }
    return reservation;
  }

  Future<int> _total(int reservationId) async {
    final items = await _db.reservationDao.itemsFor(reservationId);
    return items.fold<int>(0, (sum, i) => sum + i.quantity.priceFor(i.agreedUnitPrice));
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
