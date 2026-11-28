import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../core/constants/domain_enums.dart';
import '../../core/constants/roles.dart';
import '../../core/constants/units.dart';
import '../../core/utils/stock_qty.dart';
import 'converters/movement_type_converter.dart';
import 'converters/stock_qty_converter.dart';
import 'daos/auth_dao.dart';
import 'daos/customer_dao.dart';
import 'daos/dashboard_dao.dart';
import 'daos/movement_dao.dart';
import 'daos/payment_dao.dart';
import 'daos/product_dao.dart';
import 'daos/report_dao.dart';
import 'daos/reservation_dao.dart';
import 'daos/sale_dao.dart';
import 'daos/settings_dao.dart';
import 'schema_sql.dart';
import 'tables/app_settings.dart';
import 'tables/customers.dart';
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
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Tests: `AppDatabase(NativeDatabase.memory())`.
  AppDatabase(super.executor);

  static const int currentSchemaVersion = 1;

  Future<void>? _closing;

  /// Safe to call more than once. Restore closes the live database itself and
  /// then invalidates `appDatabaseProvider`, whose `onDispose` calls this
  /// again; the second call returns the first close instead of closing twice.
  @override
  Future<void> close() => _closing ??= super.close();

  bool get isClosed => _closing != null;

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final statement in SchemaSql.indexesAndTriggers) {
        await customStatement(statement);
      }
    },
    onUpgrade: (m, from, to) async {
      // No upgrades yet. Each future step is explicit and tested.
    },
    beforeOpen: (details) async {
      // Cannot be changed inside a transaction, so it is set here.
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}

/// Opens the production database at [databasePath] in WAL mode.
///
/// A known path lets backup and restore swap the file safely.
AppDatabase openAppDatabase(String databasePath) => AppDatabase(
  driftDatabase(
    name: 'hardware_pos',
    native: DriftNativeOptions(
      databasePath: () async => databasePath,
      setup: (raw) {
        raw.execute('PRAGMA journal_mode = WAL');
        raw.execute('PRAGMA synchronous = FULL');
        raw.execute('PRAGMA busy_timeout = 5000');
      },
    ),
  ),
);
