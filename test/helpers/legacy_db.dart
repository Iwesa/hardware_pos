import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:hardware_pos/data/database/app_database.dart';

final class _Edited implements Exception {
  const _Edited();
}

class _NoUser extends QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(QueryExecutor executor, OpeningDetails details) async {}
}

/// Runs raw SQL against [file] without Drift migrations.
Future<void> rawEdit(File file, List<String> statements) async {
  final executor = NativeDatabase(
    file,
    setup: (raw) {
      for (final s in statements) {
        raw.execute(s);
      }
      throw const _Edited();
    },
  );
  try {
    await executor.ensureOpen(_NoUser());
  } catch (_) {
    // Expected: setup always aborts the open.
  } finally {
    await executor.close();
  }
}

/// Rewinds a closed, current-schema database file to what an older release
/// wrote: [version] 2 loses the v3 columns and the audit log; [version] 1 also
/// loses the expense tables. Data in the remaining tables is kept.
Future<void> downgradeTo(File file, int version) {
  assert(version == 1 || version == 2);
  return rawEdit(file, [
    'ALTER TABLE sale_items DROP COLUMN original_unit_price',
    'ALTER TABLE app_settings DROP COLUMN owner_recovery_code_hash',
    'ALTER TABLE app_settings DROP COLUMN owner_recovery_code_salt',
    'DROP TABLE audit_log',
    if (version == 1) ...['DROP TABLE expenses', 'DROP TABLE expense_categories'],
    'PRAGMA user_version = $version',
  ]);
}

/// A production-style (WAL) database file.
AppDatabase openFileDb(String path) => AppDatabase(
  NativeDatabase(File(path), setup: (raw) => raw.execute('PRAGMA journal_mode = WAL')),
);

/// Column names of [table] in an open database.
Future<Set<String>> columnsOf(AppDatabase db, String table) async => {
  for (final row in await db.customSelect('PRAGMA table_info("$table")').get())
    row.read<String>('name'),
};
