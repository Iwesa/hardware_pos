import 'dart:io';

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
      // Disposing the old provider value calls close() again; that is a
      // no-op because AppDatabase.close is idempotent.
      ref.invalidate(appDatabaseProvider);
      final db = ref.read(appDatabaseProvider);
      await db.customSelect('SELECT 1').get(); // opens and runs migrations
      return db;
    },
  );
});

final lastBackupProvider = StreamProvider<DateTime?>(
  (ref) => ref
      .watch(appDatabaseProvider)
      .settingsDao
      .watch(SettingKeys.lastBackupAt)
      .map((raw) => raw == null ? null : DateTime.tryParse(raw)?.toUtc()),
);

/// Copies the file the user picks into [target]. False when cancelled.
typedef BackupFilePicker = Future<bool> Function(File target);

final backupFilePickerProvider = Provider<BackupFilePicker>((ref) {
  return (target) async {
    final picked = await FilePicker.pickFile(type: FileType.any);
    if (picked == null) return false;
    final sink = target.openWrite();
    try {
      await sink.addStream(picked.readAsByteStream());
    } finally {
      await sink.close();
    }
    return true;
  };
});
