import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../database/app_database.dart';
import '../database/daos/settings_dao.dart';
import 'share_service.dart';
import 'sqlite_probe.dart';

/// Opens the system "Save as" dialog and writes [bytes]. Returns where the
/// file was saved, or null when the user cancelled.
typedef BackupFileSaver =
    Future<Uri?> Function({
      required String fileName,
      required Uint8List bytes,
      required String mimeType,
      String? dialogTitle,
    });

/// The real saver: Android's Storage Access Framework through file_picker.
/// Works fully offline and needs no storage permission; the user picks
/// Downloads, a USB drive or an SD card.
Future<Uri?> filePickerSaveFile({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
  String? dialogTitle,
}) => FilePicker.saveFile(
  fileName: fileName,
  bytes: bytes,
  mimeType: mimeType,
  dialogTitle: dialogTitle,
);

/// Single-file backups with `VACUUM INTO` (R19). Never copies the raw
/// `.sqlite`, `-wal` or `-shm` files.
class BackupService {
  BackupService({
    required this._db,
    required this._tempDir,
    required this._clock,
    required this._share,
    this._saveFile = filePickerSaveFile,
  });

  final AppDatabase Function() _db;
  final Future<Directory> Function() _tempDir;
  final Clock _clock;
  final ShareService _share;
  final BackupFileSaver _saveFile;

  static const String sqliteMimeType = 'application/vnd.sqlite3';

  static const String backupsFolder = 'backups';
  static const Duration staleAfter = Duration(days: 1);
  static const Duration reminderAfter = Duration(days: 7);
  static final RegExp _sharedPdf = RegExp(r'^(receipt|hold)_.+\.pdf$');

  /// `hardware_pos_backup_20261128_120000.sqlite` (EAT).
  static String fileNameFor(DateTime instant) =>
      'hardware_pos_backup_${EatTime.fileStamp(instant)}.sqlite';

  /// Writes a consistent snapshot to `<tmp>/backups` and verifies it.
  /// Deletes the file and throws [BackupIntegrityException] on any failure.
  Future<File> createBackupFile() async {
    final dir = Directory('${(await _tempDir()).path}${Platform.pathSeparator}$backupsFolder');
    await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}${fileNameFor(_clock.now())}');
    if (await file.exists()) await file.delete();
    try {
      // Must run outside any transaction. VACUUM INTO checkpoints the WAL
      // into one self-contained file.
      await _db().customStatement('VACUUM INTO ?', [file.path]);
      final probe = await probeSqliteFile(file);
      if (!probe.integrityOk) {
        throw BackupIntegrityException(AppStrings.backupCheckFailed(probe.integrity.first));
      }
      return file;
    } catch (e) {
      if (await file.exists()) await file.delete();
      if (e is BackupIntegrityException) rethrow;
      throw BackupIntegrityException(AppStrings.backupWriteFailed);
    }
  }

  /// Creates, verifies and shares a backup, then records `last_backup_at`.
  /// share_plus copies the file into its own cache before sharing, so ours is
  /// deleted once the share sheet returns.
  Future<File> exportAndShare() async {
    final file = await createBackupFile();
    try {
      await _share.shareFiles([file.path], mimeType: sqliteMimeType);
      await _db().settingsDao.put(SettingKeys.lastBackupAt, _clock.now().toIso8601String());
    } finally {
      if (await file.exists()) await file.delete();
    }
    return file;
  }

  /// Creates and verifies a backup, then lets the Owner save it to Downloads
  /// or external storage with the system "Save as" dialog. The temporary
  /// snapshot is always deleted. `last_backup_at` is recorded only when the
  /// file was actually saved. Returns where it was saved, or null if the
  /// Owner cancelled.
  Future<Uri?> saveBackupToDevice() async {
    final file = await createBackupFile();
    try {
      final bytes = await file.readAsBytes();
      final saved = await _saveFile(
        fileName: file.uri.pathSegments.last,
        bytes: bytes,
        mimeType: sqliteMimeType,
        dialogTitle: AppStrings.backupSaveDialogTitle,
      );
      if (saved != null) {
        await _db().settingsDao.put(SettingKeys.lastBackupAt, _clock.now().toIso8601String());
      }
      return saved;
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  /// Deletes temporary backups, restore candidates and shared receipt or
  /// hold-slip PDFs older than a day. Returns how many files were deleted.
  Future<int> cleanupStaleBackups() async {
    final root = await _tempDir();
    final cutoff = _clock.now().subtract(staleAfter);
    var deleted = 0;
    Future<void> sweep(Directory dir, bool Function(String name) matches) async {
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!matches(name)) continue;
        if ((await entity.lastModified()).isBefore(cutoff)) {
          await entity.delete();
          deleted++;
        }
      }
    }

    await sweep(Directory('${root.path}${Platform.pathSeparator}$backupsFolder'), (_) => true);
    await sweep(root, (name) => _sharedPdf.hasMatch(name) || name.startsWith('restore_candidate'));
    return deleted;
  }

  Future<DateTime?> lastBackupAt() async {
    final raw = await _db().settingsDao.get(SettingKeys.lastBackupAt);
    return raw == null ? null : DateTime.tryParse(raw)?.toUtc();
  }

  /// True when there has never been a backup or the last is over 7 days old.
  static bool needsReminder(DateTime? last, DateTime now) =>
      last == null || now.difference(last) > reminderAfter;
}
