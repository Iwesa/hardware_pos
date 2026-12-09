import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/audit_log.dart';

part 'audit_dao.g.dart';

/// Values written to `audit_log`.
abstract final class AuditActions {
  /// A sale line sold at a price other than the catalog price.
  static const String priceAdjusted = 'price_adjusted';
  static const String saleItemEntity = 'sale_item';
}

@DriftAccessor(tables: [AuditLog])
class AuditDao extends DatabaseAccessor<AppDatabase> with _$AuditDaoMixin {
  AuditDao(super.attachedDatabase);

  Future<int> insertEntry(AuditLogCompanion entry) => into(auditLog).insert(entry);

  Future<List<AuditLogEntry>> forAction(String action) =>
      (select(auditLog)
            ..where((a) => a.action.equals(action))
            ..orderBy([(a) => OrderingTerm.asc(a.id)]))
          .get();
}
