import 'package:drift/drift.dart';

import '../../../core/constants/domain_enums.dart';
import '../converters/stock_qty_converter.dart';
import 'customers.dart';
import 'products.dart';
import 'shop_users.dart';

class Reservations extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Required: a hold is always for a named customer.
  IntColumn get customerId =>
      integer().references(Customers, #id, onDelete: KeyAction.restrict)();
  DateTimeColumn get reservationDate => dateTime()();
  DateTimeColumn get expectedCollectionDate => dateTime().nullable()();
  TextColumn get status => textEnum<ReservationStatus>()();

  /// Net deposit held (deposits minus refunds).
  IntColumn get depositAmount => integer()();
  IntColumn get recordedBy =>
      integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  TextColumn get notes => text().nullable()();

  @override
  List<String> get customConstraints => [
    "CHECK (status IN ('active','collected','cancelled','expired'))",
    'CHECK (deposit_amount >= 0)',
  ];
}

class ReservationItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get reservationId =>
      integer().references(Reservations, #id, onDelete: KeyAction.restrict)();
  IntColumn get productId =>
      integer().references(Products, #id, onDelete: KeyAction.restrict)();
  IntColumn get quantity => integer().map(const StockQtyConverter())();

  /// Price locked when the hold was created.
  IntColumn get agreedUnitPrice => integer()();

  @override
  List<String> get customConstraints => [
    'CHECK (quantity > 0)',
    'CHECK (agreed_unit_price >= 0)',
    'UNIQUE (reservation_id, product_id)',
  ];
}
