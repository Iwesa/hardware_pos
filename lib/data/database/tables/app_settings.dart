import 'package:drift/drift.dart';

/// Key/value settings.
///
/// Keys: shop_name, shop_phone, lock_timeout_seconds, biometric_enabled,
/// last_backup_at, reservation_grace_days, setup_complete, owner_recovery_code.
///
/// The two nullable recovery columns (schema v3) are only filled on the
/// `owner_recovery_code` row: `owner_recovery_code_hash` holds the salted
/// PBKDF2 hash of the Owner Recovery Code and `owner_recovery_code_salt` its
/// salt (base64). Every other row leaves them null.
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  /// Schema v3. Null until the Owner has a recovery code.
  TextColumn get ownerRecoveryCodeHash => text().nullable()();

  /// Schema v3. Null until the Owner has a recovery code.
  TextColumn get ownerRecoveryCodeSalt => text().nullable()();

  @override
  Set<Column> get primaryKey => {key};
}
