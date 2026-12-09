import 'package:drift/drift.dart';

import '../../../core/constants/domain_enums.dart';
import '../converters/stock_qty_converter.dart';
import 'customers.dart';
import 'products.dart';
import 'reservations.dart';
import 'shop_users.dart';

class Sales extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// `S-YYYYMMDD-NNNN` (EAT date, daily sequence).
  TextColumn get saleNumber => text().unique()();
  IntColumn get customerId => integer().nullable().references(
    Customers,
    #id,
    onDelete: KeyAction.restrict,
  )();

  /// Set when the sale came from converting a reservation.
  IntColumn get reservationId => integer().nullable().references(
    Reservations,
    #id,
    onDelete: KeyAction.restrict,
  )();
  DateTimeColumn get saleDate => dateTime()();
  TextColumn get status => textEnum<SaleStatus>()();
  IntColumn get totalAmount => integer()();
  IntColumn get amountPaid => integer()();
  IntColumn get balance => integer()();
  IntColumn get recordedBy =>
      integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  List<String> get customConstraints => [
    "CHECK (status IN ('completed','partial','credit','cancelled'))",
    'CHECK (total_amount > 0)',
    'CHECK (amount_paid >= 0 AND amount_paid <= total_amount)',
    'CHECK (balance = total_amount - amount_paid)',
    "CHECK ((status = 'completed' AND balance = 0)"
        " OR (status = 'partial' AND amount_paid > 0 AND balance > 0)"
        " OR (status = 'credit' AND amount_paid = 0)"
        " OR status = 'cancelled')",
    // Credit and partial sales always name a customer.
    "CHECK (balance = 0 OR customer_id IS NOT NULL OR status = 'cancelled')",
  ];
}

class SaleItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get saleId =>
      integer().references(Sales, #id, onDelete: KeyAction.restrict)();
  IntColumn get productId =>
      integer().references(Products, #id, onDelete: KeyAction.restrict)();
  IntColumn get quantity => integer().map(const StockQtyConverter())();
  /// Price charged. Differs from [originalUnitPrice] when it was adjusted at checkout.
  IntColumn get unitPrice => integer()();

  /// Catalog selling_price at the time of sale (schema v3).
  IntColumn get originalUnitPrice => integer()();

  /// Snapshot of `Product.cost_price` at checkout.
  IntColumn get unitCostPrice => integer()();
  IntColumn get lineTotal => integer()();

  @override
  List<String> get customConstraints => [
    'CHECK (quantity > 0)',
    'CHECK (unit_price >= 0)',
    'CHECK (unit_cost_price >= 0)',
    'CHECK (line_total >= 0)',
    'UNIQUE (sale_id, product_id)',
  ];
}
