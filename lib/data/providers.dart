import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../core/utils/eat_clock.dart';
import '../core/utils/pin_hasher.dart';
import 'database/app_database.dart';
import 'repositories/auth_repository.dart';
import 'repositories/customer_repository.dart';
import 'repositories/expense_repository.dart';
import 'repositories/inventory_repository.dart';
import 'repositories/report_repository.dart';
import 'repositories/reservation_repository.dart';
import 'repositories/sales_repository.dart';
import 'repositories/settings_repository.dart';

/// Absolute path of the SQLite file. Overridden in `main()`.
final databasePathProvider = Provider<String>(
  (ref) => throw UnimplementedError('databasePathProvider must be overridden'),
);

/// The open database. Invalidate to reopen (used by restore). Tests override
/// it with an in-memory database.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = openAppDatabase(ref.watch(databasePathProvider));
  // AppDatabase.close is idempotent, so this is safe after RestoreService
  // has already closed the database before invalidating this provider.
  ref.onDispose(() {
    if (!db.isClosed) db.close();
  });
  return db;
});

/// App temporary directory (backups, shared PDFs, restore candidates).
final tempDirProvider = Provider<Future<Directory> Function()>((ref) => getTemporaryDirectory);

/// App documents directory (database and pre-restore snapshots).
final documentsDirProvider = Provider<Future<Directory> Function()>(
  (ref) => getApplicationDocumentsDirectory,
);

final expenseRepositoryProvider = Provider<ExpenseRepository>(
  (ref) => ExpenseRepository(ref.watch(appDatabaseProvider), ref.watch(clockProvider)),
);

final reportRepositoryProvider = Provider<ReportRepository>(
  (ref) => ReportRepository(ref.watch(appDatabaseProvider)),
);

final clockProvider = Provider<Clock>((ref) => const SystemClock());

final pinHasherProvider = Provider<PinHasher>((ref) => PinHasher());

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(clockProvider),
    ref.watch(pinHasherProvider),
  ),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(appDatabaseProvider)),
);

final salesRepositoryProvider = Provider<SalesRepository>(
  (ref) => SalesRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(clockProvider),
  ),
);

final customerRepositoryProvider = Provider<CustomerRepository>(
  (ref) => CustomerRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(clockProvider),
  ),
);

final reservationRepositoryProvider = Provider<ReservationRepository>(
  (ref) => ReservationRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(clockProvider),
  ),
);

final inventoryRepositoryProvider = Provider<InventoryRepository>(
  (ref) => InventoryRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(clockProvider),
  ),
);
