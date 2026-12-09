import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// What a database file looks like from the inside, read without letting
/// Drift run migrations or write `user_version`.
final class ProbeResult {
  const ProbeResult({
    required this.integrity,
    required this.foreignKeyProblems,
    required this.userVersion,
    required this.tables,
    required this.columns,
    required this.ownerCount,
    required this.productCount,
    this.newestSaleDate,
  });

  /// Lines returned by `PRAGMA integrity_check`; `['ok']` when healthy.
  final List<String> integrity;
  final int foreignKeyProblems;
  final int userVersion;
  final Set<String> tables;

  /// Column names of every table, from PRAGMA table_info.
  final Map<String, Set<String>> columns;
  final int ownerCount;
  final int productCount;
  final DateTime? newestSaleDate;

  bool get integrityOk => integrity.length == 1 && integrity.single == 'ok';
}

/// Thrown when the file cannot be read as SQLite at all.
final class ProbeFailure implements Exception {
  const ProbeFailure(this.cause);

  /// A description only, so it can cross isolates.
  final String cause;

  @override
  String toString() => 'ProbeFailure($cause)';
}

final class _ProbeDone implements Exception {
  const _ProbeDone();
}

class _NoMigrations extends QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(QueryExecutor executor, OpeningDetails details) async {}
}

/// Checks [file] in a background isolate.
///
/// `PRAGMA integrity_check` is synchronous SQLite work. On the UI isolate a
/// large file would freeze the app and also stop any Dart `.timeout()` from
/// firing until it finished. In its own isolate the UI keeps running and the
/// caller's timeout works.
Future<ProbeResult> probeSqliteFile(File file) {
  final path = file.path;
  return Isolate.run(() => _probe(path), debugName: 'sqlite-probe');
}

/// Opens [path] with a raw SQLite handle inside `NativeDatabase.setup`, runs
/// the checks with `PRAGMA query_only`, then aborts the open on purpose so
/// Drift never runs migrations or writes the file.
///
/// The connection is always closed before this returns: Drift closes the raw
/// handle when `setup` throws, and `executor.close()` runs in `finally`.
Future<ProbeResult> _probe(String path) async {
  ProbeResult? result;
  String? failure;
  final executor = NativeDatabase(
    File(path),
    setup: (raw) {
      try {
        raw.execute('PRAGMA query_only = 1');
        // This isolate does not get drift_flutter's Android temp folder, and
        // SQLite cannot use /tmp there, so keep temporary data in memory.
        raw.execute('PRAGMA temp_store = MEMORY');
        List<String> column(String sql) =>
            [for (final row in raw.select(sql)) '${row.columnAt(0)}'];
        final tables = column("SELECT name FROM sqlite_master WHERE type = 'table'").toSet();
        int count(String table, String sql) =>
            tables.contains(table) ? raw.select(sql).first.columnAt(0) as int : 0;
        final newest = tables.contains('sales')
            ? raw.select('SELECT MAX(sale_date) FROM sales').first.columnAt(0) as int?
            : null;
        result = ProbeResult(
          integrity: column('PRAGMA integrity_check'),
          foreignKeyProblems: raw.select('PRAGMA foreign_key_check').length,
          userVersion: raw.select('PRAGMA user_version').first.columnAt(0) as int,
          tables: tables,
          columns: {
            for (final table in tables)
              table: {
                for (final row in raw.select('PRAGMA table_info("$table")')) '${row['name']}',
              },
          },
          ownerCount: count('shop_users', "SELECT COUNT(*) FROM shop_users WHERE role = 'owner'"),
          productCount: count('products', 'SELECT COUNT(*) FROM products'),
          newestSaleDate: newest == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(newest * 1000, isUtc: true),
        );
      } catch (e) {
        failure = '$e';
      }
      throw const _ProbeDone();
    },
  );
  try {
    await executor.ensureOpen(_NoMigrations());
  } catch (_) {
    // Expected: setup always aborts the open.
  } finally {
    try {
      await executor.close();
    } catch (_) {}
  }
  final probe = result;
  if (probe == null) throw ProbeFailure(failure ?? 'not opened');
  return probe;
}
