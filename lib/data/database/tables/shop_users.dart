import 'package:drift/drift.dart';

import '../../../core/constants/roles.dart';

/// The two local profiles. At most one row per role.
class ShopUsers extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get role => textEnum<Role>().unique()();
  TextColumn get displayName => text().withLength(min: 1, max: 40)();
  TextColumn get pinHash => text()();

  /// Consecutive wrong PINs in the current streak.
  IntColumn get failedAttempts => integer()();

  /// 0 = none. Drives the lock duration: 30 s * 2^(level - 1), capped at 15 min.
  IntColumn get lockoutLevel => integer()();
  DateTimeColumn get lockedUntil => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  List<String> get customConstraints => [
    "CHECK (role IN ('owner','staff'))",
    'CHECK (failed_attempts >= 0 AND lockout_level >= 0)',
  ];
}
