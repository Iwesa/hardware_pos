import 'package:flutter/foundation.dart';

import '../../core/constants/units.dart';
import '../../core/utils/stock_qty.dart';
import '../../features/auth/owner_approval.dart';
import '../database/app_database.dart';
import 'sales_models.dart';

@immutable
final class ReservationLine {
  const ReservationLine({required this.productId, required this.quantity, this.agreedUnitPrice});

  final int productId;
  final StockQty quantity;

  /// Null locks the product's current `selling_price`. Anything else is a
  /// price override and needs Owner approval (A8).
  final int? agreedUnitPrice;
}

@immutable
final class NewReservation {
  const NewReservation({
    required this.customerId,
    required this.lines,
    required this.recordedBy,
    this.expectedCollectionDate,
    this.deposit,
    this.notes,
    this.priceApproval,
  });

  /// Nullable only so a missing customer is reported as
  /// `CustomerRequiredException` rather than a compile error at the call site.
  final int? customerId;

  /// At most one line per product (`UNIQUE(reservation_id, product_id)`).
  final List<ReservationLine> lines;
  final int recordedBy;

  /// Any instant on the expected day. Stored as the start of that EAT day.
  final DateTime? expectedCollectionDate;
  final Tender? deposit;
  final String? notes;
  final OwnerApproval? priceApproval;
}

@immutable
final class HoldLine {
  const HoldLine({
    required this.productId,
    required this.productName,
    required this.unit,
    required this.quantity,
    required this.agreedUnitPrice,
  });

  final int productId;
  final String productName;
  final UnitOfMeasure unit;
  final StockQty quantity;
  final int agreedUnitPrice;

  int get lineTotal => quantity.priceFor(agreedUnitPrice);
}

/// A reservation with everything the detail screen and hold slip need.
@immutable
final class ReservationDetail {
  const ReservationDetail({
    required this.reservation,
    required this.customer,
    required this.lines,
    required this.payments,
    required this.recordedByName,
    required this.shopName,
    required this.shopPhone,
    this.saleId,
  });

  final Reservation reservation;
  final Customer customer;
  final List<HoldLine> lines;

  /// Deposits and refunds, oldest first.
  final List<Payment> payments;
  final String recordedByName;
  final String shopName;
  final String shopPhone;

  /// Set once the hold has been converted.
  final int? saleId;

  int get total => lines.fold<int>(0, (sum, l) => sum + l.lineTotal);
  int get deposit => reservation.depositAmount;
  int get balanceExpected => total - deposit;
}
