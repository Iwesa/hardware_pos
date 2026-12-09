import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../../core/constants/domain_enums.dart';
import '../../core/constants/roles.dart';
import '../../core/constants/units.dart';
import '../../core/utils/stock_qty.dart';
import 'converters/movement_type_converter.dart';
import 'converters/stock_qty_converter.dart';
import 'daos/audit_dao.dart';
import 'daos/auth_dao.dart';
import 'daos/customer_dao.dart';
import 'daos/dashboard_dao.dart';
import 'daos/expense_dao.dart';
import 'daos/movement_dao.dart';
import 'daos/payment_dao.dart';
import 'daos/product_dao.dart';
import 'daos/report_dao.dart';
import 'daos/reservation_dao.dart';
import 'daos/sale_dao.dart';
import 'daos/settings_dao.dart';
import 'schema_sql.dart';
import 'tables/app_settings.dart';
import 'tables/audit_log.dart';
import 'tables/customers.dart';
import 'tables/expenses.dart';
import 'tables/payments.dart';
import 'tables/products.dart';
import 'tables/reservations.dart';
import 'tables/sales.dart';
import 'tables/shop_users.dart';
import 'tables/stock_movements.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    ShopUsers,
    AppSettings,
    Products,
    StockMovements,
    Customers,
    Sales,
    SaleItems,
    Reservations,
    ReservationItems,
    Payments,
    ExpenseCategories,
    Expenses,
    AuditLog,
  ],
  daos: [
    AuthDao,
    SettingsDao,
    ProductDao,
    MovementDao,
    CustomerDao,
    SaleDao,
    ReservationDao,
    PaymentDao,
    DashboardDao,
    ReportDao,
    ExpenseDao,
    AuditDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Tests: `AppDatabase(NativeDatabase.memory())`.
  AppDatabase(super.executor);

  /// v1: Phases 1 to 6. v2: expense categories and expenses. v3: Owner recovery
  /// code columns, sale_items.original_unit_price and the audit log.
  static const int currentSchemaVersion = 3;

  Future<void>? _closing;

  /// Closes the connection. Safe to call more than once: restore closes the
  /// database itself and then invalidates `appDatabaseProvider`, whose
  /// `onDispose` calls this again and gets the first close back.
  ///
  /// Drift's own `close()` first waits until every stream listener has
  /// received its "done" event. Riverpod 3 pauses a `StreamProvider`'s
  /// subscription when nothing listens to it (an unmounted screen, a hidden
  /// route), and a paused subscription never receives "done", so drift's
  /// `close()` never finished. This was the restore hang on Android. Here the
  /// connection is closed first and the streams are left to finish on their
  /// own.
  @override
  Future<void> close() => _closing ??= _closeConnection();

  Future<void> _closeConnection() async {
    // Starts closing every query stream and stops new ones from running.
    final streamsClosed = streamQueries.close();
    await executor.close();
    unawaited(streamsClosed.catchError((Object _) {}));
  }

  bool get isClosed => _closing != null;

  /// Inserts the default categories that are missing (by name, any case).
  Future<void> _seedExpenseCategories() async {
    final now = DateTime.now().toUtc();
    for (final name in SchemaSql.defaultExpenseCategories) {
      await customStatement(
        'INSERT INTO expense_categories (name, is_default, created_at) '
        'SELECT ?1, 1, ?2 WHERE NOT EXISTS '
        '(SELECT 1 FROM expense_categories WHERE name = ?1 COLLATE NOCASE)',
        [name, now.millisecondsSinceEpoch ~/ 1000],
      );
    }
  }

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final statement in [...SchemaSql.indexesAndTriggers, ...SchemaSql.v2Statements]) {
        await customStatement(statement);
      }
      await _seedExpenseCategories();
    },
    onUpgrade: (m, from, to) async {
      // Each step is explicit and tested. Drift runs this in one transaction,
      // so a failed upgrade leaves the v1 data untouched.
      if (from < 2) {
        // v2: expenses. Restored v1 backups come through here too.
        await m.createTable(expenseCategories);
        await m.createTable(expenses);
        for (final statement in SchemaSql.v2Statements) {
          await customStatement(statement);
        }
        await _seedExpenseCategories();
      }
      if (from < 3) {
        // v3: recovery code, original price per sale line, audit log.
        for (final statement in SchemaSql.v3UpgradeStatements) {
          await customStatement(statement);
        }
        await m.createTable(auditLog);
      }
    },
    beforeOpen: (details) async {
      // Cannot be changed inside a transaction, so it is set here.
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}

/// Opens the production database at [databasePath] in WAL mode, on a
/// background isolate that `close()` shuts down. After `close()` the
/// connection does not reopen; later queries fail instead of touching the
/// file. A known path lets backup and restore swap the file safely.
AppDatabase openAppDatabase(String databasePath) => AppDatabase(
  NativeDatabase.createInBackground(
    File(databasePath),
    setup: (raw) {
      raw.execute('PRAGMA journal_mode = WAL');
      raw.execute('PRAGMA synchronous = FULL');
      raw.execute('PRAGMA busy_timeout = 5000');
      // drift_flutter used to point SQLite at the app's temp folder; Android
      // has no usable /tmp, so keep temporary data in memory instead.
      raw.execute('PRAGMA temp_store = MEMORY');
    },
  ),
);
