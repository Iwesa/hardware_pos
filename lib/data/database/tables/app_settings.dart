import 'package:drift/drift.dart';

/// Key/value settings.
///
/// Keys: shop_name, shop_phone, lock_timeout_seconds, biometric_enabled,
/// last_backup_at, reservation_grace_days, setup_complete.
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}
