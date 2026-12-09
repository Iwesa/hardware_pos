import 'package:flutter/foundation.dart';

import '../../core/constants/domain_enums.dart';
import '../../core/constants/units.dart';
import '../../core/utils/stock_qty.dart';
import '../database/app_database.dart';

/// One payment line: method, applied amount and (for M-Pesa) the code.
///
/// [amount] is what is applied to the sale. For cash the POS passes
/// `min(cashTendered, remainingDue)`; change is never stored.
@immutable
final class Tender {
  const Tender.cash(this.amount)
    : method = PaymentMethod.cash,
      mpesaCode = null,
      mpesaOverride = false;

  const Tender.mpesa(this.amount, String code, {this.mpesaOverride = false})
    : method = PaymentMethod.mpesa,
      mpesaCode = code;

  const Tender({
    required this.method,
    required this.amount,
    this.mpesaCode,
    this.mpesaOverride = false,
  });

  final PaymentMethod method;
  final int amount;

  /// Raw code as typed. Repositories normalize and validate it.
  final String? mpesaCode;

  /// Skips the 10 character rule for bank-to-M-Pesa or paybill transfers.
  final bool mpesaOverride;
}

@immutable
final class CheckoutLine {
  const CheckoutLine({
    required this.productId,
    required this.quantity,
    this.unitPrice,
  });

  final int productId;
  final StockQty quantity;

  /// Null means the product's current `selling_price`. Any other positive
  /// value is a price adjustment: no PIN is needed, but the sale line keeps
  /// the catalog price and an audit entry is written.
  final int? unitPrice;
}

@immutable
final class CheckoutRequest {
  const CheckoutRequest({
    required this.lines,
    required this.recordedBy,
    this.tenders = const [],
    this.customerId,
    this.notes,
  });

  /// At most one line per product (matches `UNIQUE(sale_id, product_id)`).
  final List<CheckoutLine> lines;
  final List<Tender> tenders;
  final int? customerId;
  final String? notes;
  final int recordedBy;
}

/// A sale with everything a receipt needs.
@immutable
final class ReceiptLine {
  const ReceiptLine({
    required this.productName,
    required this.unit,
    required this.quantity,
    required this.unitPrice,
    required this.originalUnitPrice,
    required this.lineTotal,
  });

  final String productName;
  final UnitOfMeasure unit;
  final StockQty quantity;
  final int unitPrice;

  /// Catalog price when the sale was made.
  final int originalUnitPrice;
  final int lineTotal;

  bool get isPriceAdjusted => unitPrice != originalUnitPrice;
}

@immutable
final class SaleReceiptData {
  const SaleReceiptData({
    required this.sale,
    required this.lines,
    required this.payments,
    required this.servedBy,
    required this.shopName,
    required this.shopPhone,
    this.customer,
  });

  final Sale sale;
  final List<ReceiptLine> lines;
  final List<Payment> payments;
  final String servedBy;
  final String shopName;
  final String shopPhone;
  final Customer? customer;
}

/// One line of a non-cancelled sale, for the Items Sold history and for the
/// Owner's price-adjustment review.
@immutable
final class SoldItem {
  const SoldItem({
    required this.itemId,
    required this.saleId,
    required this.saleNumber,
    required this.saleDate,
    required this.productName,
    required this.unit,
    required this.quantity,
    required this.unitPrice,
    required this.originalUnitPrice,
    required this.lineTotal,
    this.customerName,
  });

  final int itemId;
  final int saleId;
  final String saleNumber;
  final DateTime saleDate;
  final String productName;
  final UnitOfMeasure unit;
  final StockQty quantity;
  final int unitPrice;
  final int originalUnitPrice;
  final int lineTotal;
  final String? customerName;

  bool get isPriceAdjusted => unitPrice != originalUnitPrice;
}
