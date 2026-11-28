import '../../core/constants/lock_timeouts.dart';
import '../database/app_database.dart';
import '../database/daos/settings_dao.dart';

/// Shop profile and app preferences. Reads are used by providers; writes are
/// exposed here so UI never touches the DAO.
class SettingsRepository {
  SettingsRepository(this._db);

  final AppDatabase _db;

  SettingsDao get _dao => _db.settingsDao;

  Future<String> shopName() async =>
      await _dao.get(SettingKeys.shopName) ?? '';

  Future<String> shopPhone() async =>
      await _dao.get(SettingKeys.shopPhone) ?? '';

  Stream<String> watchShopName() =>
      _dao.watch(SettingKeys.shopName).map((v) => v ?? '');

  Future<LockTimeout> lockTimeout() async {
    final raw = await _dao.get(SettingKeys.lockTimeoutSeconds);
    return LockTimeout.fromSeconds(int.tryParse(raw ?? '') ?? -1);
  }

  Stream<LockTimeout> watchLockTimeout() =>
      _dao.watch(SettingKeys.lockTimeoutSeconds).map(
        (raw) => LockTimeout.fromSeconds(int.tryParse(raw ?? '') ?? -1),
      );

  Future<void> setLockTimeout(LockTimeout timeout) =>
      _dao.put(SettingKeys.lockTimeoutSeconds, '${timeout.seconds}');

  Future<bool> biometricEnabled() async =>
      await _dao.get(SettingKeys.biometricEnabled) == '1';

  Stream<bool> watchBiometricEnabled() =>
      _dao.watch(SettingKeys.biometricEnabled).map((v) => v == '1');

  Future<void> setBiometricEnabled(bool enabled) =>
      _dao.put(SettingKeys.biometricEnabled, enabled ? '1' : '0');
}
