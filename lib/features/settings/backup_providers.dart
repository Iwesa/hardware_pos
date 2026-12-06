import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database/daos/settings_dao.dart';
import '../../data/providers.dart';
import '../../data/services/backup_service.dart';
import '../../data/services/restore_service.dart';
import '../pos/pos_providers.dart';

/// The system "Save as" dialog. Tests override it.
final backupFileSaverProvider = Provider<BackupFileSaver>((ref) => filePickerSaveFile);

final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(
    db: () => ref.read(appDatabaseProvider),
    tempDir: ref.watch(tempDirProvider),
    clock: ref.watch(clockProvider),
    share: ref.watch(shareServiceProvider),
    saveFile: ref.watch(backupFileSaverProvider),
  ),
);

final restoreServiceProvider = Provider<RestoreService>((ref) {
  final docs = ref.watch(documentsDirProvider);
  return RestoreService(
    databasePath: ref.watch(databasePathProvider),
    workDir: ref.watch(tempDirProvider),
    snapshotDir: () async => Directory('${(await docs()).path}${Platform.pathSeparator}pre_restore'),
    clock: ref.watch(clockProvider),
    liveDb: () => ref.read(appDatabaseProvider),
    reopen: () async {
      // Only called after the old database is closed and the file swapped.
      // Invalidating disposes the closed instance (its onDispose close() is a
      // no-op) and rebuilds every provider that watches the database.
      ref.invalidate(appDatabaseProvider);
      final db = ref.read(appDatabaseProvider);
      await db.customSelect('SELECT 1').get(); // opens and runs migrations
      return db;
    },
  );
});

/// True while a restore replaces the database file. The router then shows
/// only the static restoring screen, so nothing reads or opens the database.
class RestoringDatabaseNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool restoring) => state = restoring;
}

final isRestoringDatabaseProvider = NotifierProvider<RestoringDatabaseNotifier, bool>(
  RestoringDatabaseNotifier.new,
);

final lastBackupProvider = StreamProvider<DateTime?>(
  (ref) => ref
      .watch(appDatabaseProvider)
      .settingsDao
      .watch(SettingKeys.lastBackupAt)
      .map((raw) => raw == null ? null : DateTime.tryParse(raw)?.toUtc()),
);

/// The system file picker for restore. Tests override it.
final backupFilePickerProvider = Provider<BackupFilePicker>((ref) {
  return () async {
    final picked = await FilePicker.pickFile(type: FileType.any);
    if (picked == null) return null;
    return PickedBackup(name: picked.name, readBytes: () => readPickedBytes(picked));
  };
});

/// Reads a picked file in one piece.
///
/// file_picker 13 has no `withData` option or `bytes` field. On Android it
/// copies the Storage Access Framework document into the app cache when it is
/// picked, and [PlatformFile.readAsBytes] reads that copy. If that fails, the
/// cached copy is read directly from [PlatformFile.path].
Future<Uint8List> readPickedBytes(PlatformFile picked) async {
  try {
    return await picked.readAsBytes();
  } catch (_) {
    final path = picked.path;
    if (path == null) rethrow;
    return File(path).readAsBytes();
  }
}
