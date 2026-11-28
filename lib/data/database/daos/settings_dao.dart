import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/app_settings.dart';

part 'settings_dao.g.dart';

/// Setting keys stored in `app_settings`.
abstract final class SettingKeys {
  static const String shopName = 'shop_name';
  static const String shopPhone = 'shop_phone';
  static const String lockTimeoutSeconds = 'lock_timeout_seconds';
  static const String biometricEnabled = 'biometric_enabled';
  static const String lastBackupAt = 'last_backup_at';
  static const String reservationGraceDays = 'reservation_grace_days';
  static const String setupComplete = 'setup_complete';
}

@DriftAccessor(tables: [AppSettings])
class SettingsDao extends DatabaseAccessor<AppDatabase>
    with _$SettingsDaoMixin {
  SettingsDao(super.attachedDatabase);

  Future<String?> get(String key) async {
    final row = await (select(appSettings)..where((s) => s.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Stream<String?> watch(String key) => (select(appSettings)
        ..where((s) => s.key.equals(key)))
      .watchSingleOrNull()
      .map((row) => row?.value);

  Future<void> put(String key, String value) => into(appSettings).insertOnConflictUpdate(
    AppSettingsCompanion.insert(key: key, value: value),
  );
}
