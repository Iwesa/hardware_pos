import 'package:drift/drift.dart';

import 'shop_users.dart';

/// Append-only record of Owner-reviewable events (schema v3). Today: a sale
/// line sold at a price other than the catalog price.
@DataClassName('AuditLogEntry')
class AuditLog extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// For example `price_adjusted`.
  TextColumn get action => text()();

  /// For example `sale_item`.
  TextColumn get entityType => text()();
  IntColumn get entityId => integer()();

  /// Human-readable detail, for example `S-20261128-0001 | Cement | KES 800 -> KES 750`.
  TextColumn get details => text().nullable()();
  IntColumn get recordedBy =>
      integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  DateTimeColumn get createdAt => dateTime()();
}
