import 'dart:io';

import '../../core/constants/app_strings.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../../features/auth/owner_approval.dart';
import '../database/app_database.dart';
import '../database/schema_sql.dart';
import 'sqlite_probe.dart';

/// Proof that the Owner approved this restore. Created by
/// [RestoreService.begin], which spends the approval, so the 60 second TTL
/// only has to cover the PIN dialog and not the file picker (R20.1).
final class RestoreSession {
  RestoreSession._();

  bool _finished = false;
}

/// A validated copy of the picked backup in app-private storage.
final class RestoreCandidate {
  const RestoreCandidate({
    required this.file,
    required this.productCount,
    this.newestSaleDate,
  });

  final File file;
  final int productCount;
  final DateTime? newestSaleDate;
}

/// Restores a backup without risking the live data (R20).
class RestoreService {
  RestoreService({
    required this.databasePath,
    required this._workDir,
    required this._snapshotDir,
    required this._clock,
    required this._liveDb,
    required this._reopen,
  });

  final String databasePath;
  final Future<Directory> Function() _workDir;
  final Future<Directory> Function() _snapshotDir;
  final Clock _clock;
  final AppDatabase Function() _liveDb;

  /// Opens the database at [databasePath] again (migrations run) and returns it.
  final Future<AppDatabase> Function() _reopen;

  static const int keepSnapshots = 3;
  static const String candidateName = 'restore_candidate.sqlite';

  String get _wal => '$databasePath-wal';
  String get _shm => '$databasePath-shm';
  String get _incoming => '$databasePath.incoming';

  /// Spends the Owner approval and starts a restore.
  RestoreSession begin(OwnerApproval approval) {
    approval.consume(OwnerAction.restoreBackup, _clock.now());
    return RestoreSession._();
  }

  /// Copies the picked bytes into app-private storage, then validates the
  /// copy (R20.2, R20.3). [writePicked] writes the chosen file into the
  /// target it is given and returns false if the user cancelled.
  Future<RestoreCandidate?> prepare(
    RestoreSession session,
    Future<bool> Function(File target) writePicked,
  ) async {
    _requireOpen(session);
    final dir = await _workDir();
    await dir.create(recursive: true);
    final target = File('${dir.path}${Platform.pathSeparator}$candidateName');
    if (await target.exists()) await target.delete();
    if (!await writePicked(target)) return null;
    try {
      return await validate(target);
    } catch (_) {
      await _deleteQuietly(target.path);
      rethrow;
    }
  }

  /// Throws [BackupIntegrityException] unless [file] is a healthy backup of a
  /// compatible schema with exactly one Owner.
  Future<RestoreCandidate> validate(File file) async {
    final ProbeResult probe;
    try {
      probe = await probeSqliteFile(file);
    } on ProbeFailure {
      throw const BackupIntegrityException(AppStrings.backupNotSqlite);
    }
    if (!probe.integrityOk) {
      throw BackupIntegrityException(AppStrings.backupCheckFailed(probe.integrity.first));
    }
    if (probe.foreignKeyProblems > 0) {
      throw const BackupIntegrityException(AppStrings.backupBrokenLinks);
    }
    if (probe.userVersion > AppDatabase.currentSchemaVersion) {
      throw const BackupIntegrityException(AppStrings.backupNewerVersion);
    }
    if (probe.userVersion < 1) {
      throw const BackupIntegrityException(AppStrings.backupNotSqlite);
    }
    final missing = SchemaSql.tableNames.where((t) => !probe.tables.contains(t));
    if (missing.isNotEmpty) {
      throw BackupIntegrityException(AppStrings.backupMissingTables(missing.join(', ')));
    }
    if (probe.ownerCount != 1) {
      throw const BackupIntegrityException(AppStrings.backupNoOwner);
    }
    return RestoreCandidate(
      file: file,
      productCount: probe.productCount,
      newestSaleDate: probe.newestSaleDate,
    );
  }

  /// Replaces the live database with [candidate] (R20.6, R20.7):
  /// snapshot the live data, close it, move the candidate into place, delete
  /// leftover `-wal` and `-shm`, reopen and check. On failure the snapshot is
  /// put back and [BackupIntegrityException] is thrown. Returns the reopened
  /// database.
  Future<AppDatabase> restore(RestoreSession session, RestoreCandidate candidate) async {
    _requireOpen(session);
    session._finished = true;
    // Re-check: the candidate must not have changed since validation.
    await validate(candidate.file);

    final snapshot = await _snapshot();
    await _liveDb().close();
    await _moveIntoPlace(candidate.file);

    try {
      final db = await _reopen();
      final rows = await db.customSelect('PRAGMA integrity_check').get();
      final result = rows.map((r) => '${r.data.values.first}').toList();
      if (result.length != 1 || result.single != 'ok') {
        await db.close();
        throw StateError('post-restore integrity_check: ${result.first}');
      }
      return db;
    } catch (_) {
      // Put the pre-restore snapshot back.
      try {
        if (_liveDbOrNull() case final current? when !current.isClosed) await current.close();
      } catch (_) {}
      await _moveIntoPlace(snapshot, keepSource: true);
      await _reopen();
      throw const BackupIntegrityException(AppStrings.backupRestoreRolledBack);
    }
  }

  AppDatabase? _liveDbOrNull() {
    try {
      return _liveDb();
    } catch (_) {
      return null;
    }
  }

  /// `VACUUM INTO` the live database, keeping the newest [keepSnapshots].
  Future<File> _snapshot() async {
    final dir = await _snapshotDir();
    await dir.create(recursive: true);
    final file = File(
      '${dir.path}${Platform.pathSeparator}pre_restore_${EatTime.fileStamp(_clock.now())}.sqlite',
    );
    if (await file.exists()) await file.delete();
    await _liveDb().customStatement('VACUUM INTO ?', [file.path]);
    final existing = <File>[
      await for (final e in dir.list())
        if (e is File && e.uri.pathSegments.last.startsWith('pre_restore_')) e,
    ]..sort((a, b) => b.path.compareTo(a.path)); // newest first: names hold the time
    for (final old in existing.skip(keepSnapshots)) {
      await old.delete();
    }
    return file;
  }

  /// Copies [source] next to the database, renames it over the database file
  /// (atomic on one filesystem) and deletes any leftover `-wal`/`-shm`, which
  /// belong to the old file and must not be replayed into the new one.
  Future<void> _moveIntoPlace(File source, {bool keepSource = false}) async {
    await _deleteQuietly(_incoming);
    await source.copy(_incoming);
    await File(_incoming).rename(databasePath);
    await _deleteQuietly(_wal);
    await _deleteQuietly(_shm);
    if (!keepSource) await _deleteQuietly(source.path);
  }

  static void _requireOpen(RestoreSession session) {
    if (session._finished) {
      throw const UnauthorizedPinException(UnauthorizedReason.alreadyUsedApproval);
    }
  }

  static Future<void> _deleteQuietly(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
  }
}
