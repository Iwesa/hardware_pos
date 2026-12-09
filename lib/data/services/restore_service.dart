import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;

import '../../core/constants/app_strings.dart';
import '../../core/constants/roles.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../../features/auth/owner_approval.dart';
import '../database/app_database.dart';
import '../database/daos/settings_dao.dart';
import '../database/schema_sql.dart';
import 'sqlite_probe.dart';

/// Proof that the Owner approved this restore. Created by
/// [RestoreService.begin], which spends the approval, so the 60 second TTL
/// only has to cover the PIN dialog and not the file picker (R20.1).
final class RestoreSession {
  RestoreSession._();

  bool _finished = false;
}

/// A file the Owner chose in the system picker.
final class PickedBackup {
  const PickedBackup({required this.name, required this.readBytes});

  final String name;

  /// Reads the whole file. Called inside the timed "reading" stage.
  final Future<Uint8List> Function() readBytes;
}

/// Opens the system picker. Resolves to null when the Owner cancels. The time
/// spent in the picker is not limited; only reading the file is.
typedef BackupFilePicker = Future<PickedBackup?> Function();

/// The sign-in credentials of the live database, kept across a restore.
final class _CurrentCredentials {
  const _CurrentCredentials({
    required this.pinHashByRole,
    required this.biometricEnabled,
    required this.recovery,
  });

  /// Salted PIN hash (the salt is part of the stored value) by role name.
  final Map<Role, String> pinHashByRole;
  final String? biometricEnabled;
  final ({String hash, String salt})? recovery;

  static Future<_CurrentCredentials> read(AppDatabase db) async => _CurrentCredentials(
    pinHashByRole: {
      for (final user in await db.authDao.all()) user.role: user.pinHash,
    },
    biometricEnabled: await db.settingsDao.get(SettingKeys.biometricEnabled),
    recovery: await db.settingsDao.recoveryCode(),
  );

  /// Writes the credentials onto the restored rows in one transaction.
  /// Rows are updated, never replaced, so their ids do not change.
  Future<void> applyTo(AppDatabase db) => db.transaction(() async {
    for (final entry in pinHashByRole.entries) {
      final user = await db.authDao.byRole(entry.key);
      if (user == null) continue;
      await db.authDao.updateUser(
        user.id,
        ShopUsersCompanion(pinHash: Value(entry.value), failedAttempts: const Value(0)),
      );
    }
    final biometric = biometricEnabled;
    if (biometric != null) await db.settingsDao.put(SettingKeys.biometricEnabled, biometric);
    final current = recovery;
    if (current == null) {
      await db.settingsDao.clearRecoveryCode();
    } else {
      await db.settingsDao.putRecoveryCode(hash: current.hash, salt: current.salt);
    }
  });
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
///
/// Two phases, each limited to [stageTimeout] so the app can never hang
/// silently:
/// 1. [prepare]: read the picked file into `<tmp>/restore_candidate.sqlite`
///    and check it.
/// 2. [restore]: check the candidate again, close the live database, copy the
///    closed file to `<docs>/pre_restore/`, rename the candidate into place,
///    delete `-wal`/`-shm`, reopen and run `PRAGMA integrity_check`.
///
/// A timeout throws [BackupIntegrityException] naming the stage that stopped.
class RestoreService {
  RestoreService({
    required this.databasePath,
    required this._workDir,
    required this._snapshotDir,
    required this._clock,
    required this._liveDb,
    required this._reopen,
    this.stageTimeout = const Duration(seconds: 10),
    this.closeTimeout = const Duration(seconds: 5),
  });

  final String databasePath;
  final Future<Directory> Function() _workDir;
  final Future<Directory> Function() _snapshotDir;
  final Clock _clock;
  final AppDatabase Function() _liveDb;

  /// Opens the database at [databasePath] again (in the app: invalidates
  /// `appDatabaseProvider` and reads it) and returns it. Only called once the
  /// file swap has finished, or to recover when the restore stops early.
  final Future<AppDatabase> Function() _reopen;

  /// Limit for each phase: validation, and the close-and-swap.
  final Duration stageTimeout;

  /// Limit for closing the live database.
  final Duration closeTimeout;

  static const int keepSnapshots = 3;
  static const String candidateName = 'restore_candidate.sqlite';
  static const String snapshotPrefix = 'pre_restore_';

  String get _wal => '$databasePath-wal';
  String get _shm => '$databasePath-shm';
  String get _incoming => '$databasePath.incoming';

  /// Spends the Owner approval and starts a restore.
  RestoreSession begin(OwnerApproval approval) {
    approval.consume(OwnerAction.restoreBackup, _clock.now());
    return RestoreSession._();
  }

  /// Lets the Owner pick a file, then copies it into app-private storage and
  /// validates the copy (R20.2, R20.3). Returns null if the picker was
  /// cancelled. Deletes the candidate on any failure.
  Future<RestoreCandidate?> prepare(RestoreSession session, BackupFilePicker pick) async {
    _requireOpen(session);
    final dir = await _workDir();
    await dir.create(recursive: true);
    final target = File('${dir.path}${Platform.pathSeparator}$candidateName');
    await _deleteQuietly(target.path);

    final picked = await pick();
    if (picked == null) return null;

    var stage = AppStrings.restoreStageReading;
    try {
      return await _bounded(() => stage, () async {
        final bytes = await picked.readBytes();
        await target.writeAsBytes(bytes, flush: true);
        stage = AppStrings.restoreStageChecking;
        return validate(target);
      });
    } catch (_) {
      // Never let cleanup hide the real error. After a timeout the background
      // check may still hold the file open; BackupService.cleanupStaleBackups
      // removes any leftover candidate on the next launch.
      await _tryDelete(target.path);
      rethrow;
    }
  }

  /// Throws [BackupIntegrityException] unless [file] is a healthy backup of a
  /// compatible schema with exactly one Owner. The SQLite connection used for
  /// the checks is closed before this returns.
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
    if (!SchemaSql.supportedBackupVersions.contains(probe.userVersion)) {
      throw const BackupIntegrityException(AppStrings.backupNotSqlite);
    }
    // v1 and v2 backups lack newer tables and columns; Drift adds them when
    // the restored file is reopened.
    final missing = SchemaSql.requiredTables(probe.userVersion).where((t) => !probe.tables.contains(t));
    if (missing.isNotEmpty) {
      throw BackupIntegrityException(AppStrings.backupMissingTables(missing.join(', ')));
    }
    if (probe.userVersion >= 3) {
      final missingColumns = [
        for (final entry in SchemaSql.v3Columns.entries)
          for (final column in entry.value)
            if (!(probe.columns[entry.key]?.contains(column) ?? false)) '${entry.key}.$column',
      ];
      if (missingColumns.isNotEmpty) {
        throw BackupIntegrityException(AppStrings.backupMissingColumns(missingColumns.join(', ')));
      }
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

  /// Replaces the live database with [candidate] (R20.6, R20.7).
  ///
  /// With [preserveCurrentPins] (the default) the Owner and Staff PINs, the
  /// biometric choice and the Owner Recovery Code of this phone are read before
  /// the live database closes and written onto the restored shop_users rows
  /// in place, so shop_users.id and every sale or expense pointing at it stay
  /// valid. Without it the PINs inside the backup apply.
  ///
  /// Order, so nothing opens the live file while it is replaced:
  /// 1. check the candidate again;
  /// 2. [beforeSwap]: the UI shows the static restoring screen and signs out,
  ///    so every screen reading the database unmounts;
  /// 3. checkpoint the WAL and close the live database (not invalidated, so
  ///    nothing can open a new connection yet);
  /// 4. copy the closed file to `<docs>/pre_restore/`, rename the candidate
  ///    over it, delete `-wal` and `-shm`;
  /// 5. only then reopen (the app invalidates `appDatabaseProvider`) and run
  ///    `PRAGMA integrity_check`.
  ///
  /// If anything fails after the candidate has been moved into place, the
  /// safety copy is put back and [BackupIntegrityException] is thrown.
  /// Returns the reopened database.
  Future<AppDatabase> restore(
    RestoreSession session,
    RestoreCandidate candidate, {
    Future<void> Function()? beforeSwap,
    bool preserveCurrentPins = true,
  }) async {
    _requireOpen(session);
    session._finished = true;

    // Phase 1: the candidate must not have changed since it was checked.
    var stage = AppStrings.restoreStageChecking;
    await _bounded(() => stage, () => validate(candidate.file));

    if (beforeSwap != null) await beforeSwap();

    // Phase 2: flush, close, safety copy, swap, then reopen.
    stage = AppStrings.restoreStageFlushing;
    return _bounded(() => stage, () async {
      final old = _liveDb();
      final credentials = preserveCurrentPins ? await _CurrentCredentials.read(old) : null;
      await _checkpoint(old);

      stage = AppStrings.restoreStageClosing;
      await _close(old);

      stage = AppStrings.restoreStageSafetyCopy;
      final File snapshot;
      try {
        snapshot = await _snapshotClosedFile();
      } catch (_) {
        // Nothing was replaced: reopen the untouched live file.
        await _reopenQuietly();
        rethrow;
      }

      try {
        stage = AppStrings.restoreStageReplacing;
        await _moveIntoPlace(candidate.file);
        stage = AppStrings.restoreStageReopening;
        final db = await _reopen();
        await _requireHealthy(db);
        await credentials?.applyTo(db);
        return db;
      } catch (_) {
        stage = AppStrings.restoreStageRollingBack;
        await _rollBack(snapshot);
        throw const BackupIntegrityException(AppStrings.backupRestoreRolledBack);
      }
    });
  }

  // --- Steps ------------------------------------------------------------------

  /// Writes every WAL frame into the main file and empties the WAL, so the
  /// closed file is complete on its own. Errors are ignored: the database
  /// may already be closed, and SQLite also checkpoints when it closes.
  static Future<void> _checkpoint(AppDatabase db) async {
    if (db.isClosed) return;
    try {
      await db.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {}
  }

  /// Closes [old] within [closeTimeout]. On timeout the files are left alone,
  /// the app gets a working database again and the restore stops.
  Future<void> _close(AppDatabase old) async {
    try {
      await old.close().timeout(closeTimeout);
    } on TimeoutException {
      await _reopenQuietly();
      throw BackupIntegrityException(AppStrings.restoreStalled(AppStrings.restoreStageClosing));
    }
  }

  /// Copies the closed live file to `<docs>/pre_restore/pre_restore_<ts>.sqlite`
  /// and keeps the newest [keepSnapshots]. SQLite checkpoints and removes the
  /// WAL when the last connection closes; a leftover `-wal` is copied too so
  /// no committed data is missed.
  Future<File> _snapshotClosedFile() async {
    final dir = await _snapshotDir();
    await dir.create(recursive: true);
    final file = File(
      '${dir.path}${Platform.pathSeparator}$snapshotPrefix${EatTime.fileStamp(_clock.now())}.sqlite',
    );
    await _deleteQuietly(file.path);
    await _deleteQuietly('${file.path}-wal');
    await File(databasePath).copy(file.path);
    final wal = File(_wal);
    if (await wal.exists() && await wal.length() > 0) await wal.copy('${file.path}-wal');

    final existing = <File>[
      await for (final e in dir.list())
        if (e is File && _isSnapshot(e.uri.pathSegments.last)) e,
    ]..sort((a, b) => b.path.compareTo(a.path)); // newest first: names hold the time
    for (final old in existing.skip(keepSnapshots)) {
      await _deleteQuietly(old.path);
      await _deleteQuietly('${old.path}-wal');
    }
    return file;
  }

  static bool _isSnapshot(String name) => name.startsWith(snapshotPrefix) && name.endsWith('.sqlite');

  Future<void> _requireHealthy(AppDatabase db) async {
    final rows = await db.customSelect('PRAGMA integrity_check').get();
    final result = rows.map((r) => '${r.data.values.first}').toList();
    if (result.length != 1 || result.single != 'ok') {
      throw StateError('post-restore integrity_check: ${result.first}');
    }
  }

  /// Puts the safety copy back and reopens it.
  Future<void> _rollBack(File snapshot) async {
    try {
      final current = _liveDbOrNull();
      if (current != null && !current.isClosed) await current.close().timeout(closeTimeout);
    } catch (_) {}
    await _moveIntoPlace(snapshot, keepSource: true);
    final snapshotWal = File('${snapshot.path}-wal');
    if (await snapshotWal.exists()) await snapshotWal.copy(_wal);
    await _reopen();
  }

  /// Copies [source] next to the database, renames it over the database file
  /// (atomic on one filesystem) and deletes leftover `-wal`/`-shm` right after,
  /// so the old WAL is never replayed into the new file.
  Future<void> _moveIntoPlace(File source, {bool keepSource = false}) async {
    await _deleteQuietly(_incoming);
    await source.copy(_incoming);
    await File(_incoming).rename(databasePath);
    await _deleteQuietly(_wal);
    await _deleteQuietly(_shm);
    if (!keepSource) await _deleteQuietly(source.path);
  }

  Future<void> _reopenQuietly() async {
    try {
      await _reopen().timeout(closeTimeout);
    } catch (_) {}
  }

  AppDatabase? _liveDbOrNull() {
    try {
      return _liveDb();
    } catch (_) {
      return null;
    }
  }

  /// Runs [body] within [stageTimeout]; on timeout throws
  /// [BackupIntegrityException] naming [stage] at that moment.
  Future<T> _bounded<T>(String Function() stage, Future<T> Function() body) {
    return body().timeout(
      stageTimeout,
      onTimeout: () => throw BackupIntegrityException(AppStrings.restoreStalled(stage())),
    );
  }

  static void _requireOpen(RestoreSession session) {
    if (session._finished) {
      throw const UnauthorizedPinException(UnauthorizedReason.alreadyUsedApproval);
    }
  }

  /// Deletes [path] if present. Throws if the delete fails: used where a
  /// leftover file would be wrong, such as an old `-wal`.
  static Future<void> _deleteQuietly(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
  }

  /// Best-effort delete for cleanup after an error.
  static Future<void> _tryDelete(String path) async {
    try {
      await _deleteQuietly(path);
    } catch (_) {}
  }
}
