// File-backed SQLite is slow on some Windows machines (antivirus scans).
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/pin_hasher.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/settings_dao.dart';
import 'package:hardware_pos/data/repositories/auth_repository.dart';
import 'package:hardware_pos/data/services/restore_service.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/legacy_db.dart';
import '../../helpers/test_db.dart';

final _hasher = PinHasher(iterations: 50);

const _liveCode = 'LIVE-CODE-2345';
const _backupCode = 'BKUP-CODE-6789';

/// Creates a shop database file at [path] and snapshots it with VACUUM INTO.
///
/// [staffFirst] gives the Staff row the lower id, so the Owner row has a
/// different id here than on the live phone.
Future<void> _writeBackup(
  String path,
  String into, {
  required String ownerPin,
  required String staffPin,
  String? recoveryCode,
  String biometric = '0',
  bool staffFirst = false,
}) async {
  final db = openFileDb(path);
  await _seedShop(
    db,
    ownerPin: ownerPin,
    staffPin: staffPin,
    recoveryCode: recoveryCode,
    biometric: biometric,
    staffFirst: staffFirst,
  );
  await db.customStatement("VACUUM INTO '${into.replaceAll("'", "''")}'");
  await db.close();
}

Future<void> _seedShop(
  AppDatabase db, {
  required String ownerPin,
  required String staffPin,
  String? recoveryCode,
  String biometric = '0',
  bool staffFirst = false,
}) async {
  Future<int> user(Role role, String pin) => db.authDao.insertUser(
    ShopUsersCompanion.insert(
      role: role,
      displayName: role.label,
      pinHash: _hasher.hash(pin),
      failedAttempts: 0,
      lockoutLevel: 0,
      createdAt: testNow,
    ),
  );
  late final int ownerId;
  if (staffFirst) {
    await user(Role.staff, staffPin);
    ownerId = await user(Role.owner, ownerPin);
  } else {
    ownerId = await user(Role.owner, ownerPin);
    await user(Role.staff, staffPin);
  }
  await db.settingsDao.put(SettingKeys.setupComplete, '1');
  await db.settingsDao.put(SettingKeys.shopName, 'Shop');
  await db.settingsDao.put(SettingKeys.biometricEnabled, biometric);
  if (recoveryCode != null) {
    final hash = _hasher.hashSecret(recoveryCode.replaceAll('-', ''));
    await db.settingsDao.putRecoveryCode(hash: hash, salt: PinHasher.saltOf(hash)!);
  }
  await insertProduct(db);
  await insertSale(db, recordedBy: ownerId);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory root;
  late String livePath;
  late FixedClock clock;
  late AppDatabase current;
  final opened = <AppDatabase>[];
  var fileCounter = 0;

  String inRoot(String name) => '${root.path}${Platform.pathSeparator}$name';

  AppDatabase open() {
    final db = openFileDb(livePath);
    opened.add(db);
    return db;
  }

  RestoreService service() => RestoreService(
    databasePath: livePath,
    workDir: () async => Directory(inRoot('tmp')),
    snapshotDir: () async => Directory(inRoot('pre_restore')),
    clock: clock,
    liveDb: () => current,
    reopen: () async {
      current = open();
      await current.customSelect('SELECT 1').get();
      return current;
    },
  );

  Future<AppDatabase> restore(File backup, {bool? preserve}) async {
    final s = service();
    final session = s.begin(fakeOwnerApproval(OwnerAction.restoreBackup, now: clock.now()));
    final candidate = (await s.prepare(
      session,
      () async => PickedBackup(name: 'b.sqlite', readBytes: backup.readAsBytes),
    ))!;
    return preserve == null
        ? s.restore(session, candidate)
        : s.restore(session, candidate, preserveCurrentPins: preserve);
  }

  AuthRepository auth(AppDatabase db) => AuthRepository(db, clock, _hasher);

  Future<bool> canSignIn(AppDatabase db, Role role, String pin) async {
    try {
      await auth(db).signIn(role, pin);
      return true;
    } on UnauthorizedPinException {
      return false;
    }
  }

  Future<bool> codeWorks(AppDatabase db, String code) async {
    final stored = await db.settingsDao.recoveryCode();
    return stored != null && _hasher.verify(code.replaceAll('-', ''), stored.hash);
  }

  /// Backup of another phone: different PINs, code and biometric choice.
  Future<File> otherPhoneBackup({int? legacyVersion}) async {
    final n = ++fileCounter;
    await _writeBackup(
      inRoot('other_$n.sqlite'),
      inRoot('backup_$n.sqlite'),
      ownerPin: '3333',
      staffPin: '4444',
      recoveryCode: _backupCode,
      biometric: '0',
      staffFirst: true,
    );
    final file = File(inRoot('backup_$n.sqlite'));
    if (legacyVersion != null) await downgradeTo(file, legacyVersion);
    return file;
  }

  setUp(() async {
    clock = testClock();
    root = await Directory.systemTemp.createTemp('hpos_restore_pins');
    livePath = inRoot('live.sqlite');
    current = open();
    await _seedShop(current, ownerPin: '1111', staffPin: '2222', recoveryCode: _liveCode, biometric: '1');
  });

  tearDown(() async {
    for (final db in opened) {
      await db.close();
    }
    opened.clear();
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      // Windows may hold a handle briefly; the OS cleans the temp folder.
    }
  });

  group('preserveCurrentPins (default true)', () {
    test('keeps this phone\'s PINs, biometric choice and Recovery Code', () async {
      final restored = await restore(await otherPhoneBackup());

      expect(await canSignIn(restored, Role.owner, '1111'), isTrue);
      expect(await canSignIn(restored, Role.staff, '2222'), isTrue);
      expect(await canSignIn(restored, Role.owner, '3333'), isFalse);
      expect(await canSignIn(restored, Role.staff, '4444'), isFalse);
      expect(await codeWorks(restored, _liveCode), isTrue);
      expect(await codeWorks(restored, _backupCode), isFalse);
      expect(await restored.settingsDao.get(SettingKeys.biometricEnabled), '1');
    });

    test('updates the restored rows in place: ids and foreign keys stay valid', () async {
      final restored = await restore(await otherPhoneBackup());

      // The backup had Staff = 1 and Owner = 2; the live phone had Owner = 1.
      final owner = (await restored.authDao.byRole(Role.owner))!;
      final staff = (await restored.authDao.byRole(Role.staff))!;
      expect((owner.id, staff.id), (2, 1));
      expect((await restored.select(restored.sales).get()).single.recordedBy, owner.id);
      expect(await restored.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      // Restored business data is the backup's, not the live phone's.
      expect(await restored.select(restored.shopUsers).get(), hasLength(2));
    });

    test('is the default when the argument is omitted, and true when passed', () async {
      final restored = await restore(await otherPhoneBackup(), preserve: true);
      expect(await canSignIn(restored, Role.owner, '1111'), isTrue);
    });

    test('a Recovery Code created on this phone survives; none on this phone clears the backup\'s', () async {
      await current.settingsDao.clearRecoveryCode();
      final restored = await restore(await otherPhoneBackup());
      expect(await restored.settingsDao.recoveryCode(), isNull,
          reason: 'the backup\'s code must not unlock this phone\'s PIN');
      expect(await canSignIn(restored, Role.owner, '1111'), isTrue);
    });

    test('works for a v2 backup that is upgraded on reopen', () async {
      final restored = await restore(await otherPhoneBackup(legacyVersion: 2));

      final version = await restored.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), 3);
      expect(await canSignIn(restored, Role.owner, '1111'), isTrue);
      expect(await codeWorks(restored, _liveCode), isTrue);
      expect(await columnsOf(restored, 'sale_items'), contains('original_unit_price'));
    });

    test('works for a v1 backup that is upgraded on reopen', () async {
      final restored = await restore(await otherPhoneBackup(legacyVersion: 1));
      expect(await canSignIn(restored, Role.staff, '2222'), isTrue);
      expect(await codeWorks(restored, _liveCode), isTrue);
      expect(await columnsOf(restored, 'expenses'), isNotEmpty);
    });
  });

  group('preserveCurrentPins: false', () {
    test('switches to the PINs, Recovery Code and biometric choice in the backup', () async {
      final restored = await restore(await otherPhoneBackup(), preserve: false);

      expect(await canSignIn(restored, Role.owner, '3333'), isTrue);
      expect(await canSignIn(restored, Role.staff, '4444'), isTrue);
      expect(await canSignIn(restored, Role.owner, '1111'), isFalse);
      expect(await codeWorks(restored, _backupCode), isTrue);
      expect(await codeWorks(restored, _liveCode), isFalse);
      expect(await restored.settingsDao.get(SettingKeys.biometricEnabled), '0');
    });

    test('a v2 backup has no Recovery Code, so the Owner is prompted to make one', () async {
      final restored = await restore(await otherPhoneBackup(legacyVersion: 2), preserve: false);
      expect(await restored.settingsDao.recoveryCode(), isNull);
      expect(await canSignIn(restored, Role.owner, '3333'), isTrue);
    });
  });

  group('backup validation (user_version 1, 2 or 3)', () {
    Future<RestoreCandidate> validate(File file) => service().validate(file);

    test('accepts v1, v2 and v3 backups', () async {
      for (final version in [null, 2, 1]) {
        final file = await otherPhoneBackup(legacyVersion: version);
        final candidate = await validate(file);
        expect(candidate.productCount, 1, reason: 'version ${version ?? 3}');
      }
    });

    test('rejects a v3 backup that lacks a v3 column and names it', () async {
      final file = await otherPhoneBackup();
      await rawEdit(file, ['ALTER TABLE sale_items DROP COLUMN original_unit_price']);
      await expectLater(
        validate(file),
        throwsA(
          isA<BackupIntegrityException>().having(
            (e) => e.reason,
            'reason',
            contains('sale_items.original_unit_price'),
          ),
        ),
      );
    });

    test('rejects a v3 backup without the recovery columns or audit_log', () async {
      final noColumn = await otherPhoneBackup();
      await rawEdit(noColumn, ['ALTER TABLE app_settings DROP COLUMN owner_recovery_code_salt']);
      await expectLater(validate(noColumn), throwsA(isA<BackupIntegrityException>()));

      final noAudit = await otherPhoneBackup();
      await rawEdit(noAudit, ['DROP TABLE audit_log']);
      await expectLater(
        validate(noAudit),
        throwsA(isA<BackupIntegrityException>().having((e) => e.reason, 'reason', contains('audit_log'))),
      );
    });

    test('v1 and v2 backups are not required to have v3 columns', () async {
      // A v2 file with the columns missing is exactly what an old release wrote.
      final probeOk = await validate(await otherPhoneBackup(legacyVersion: 2));
      expect(probeOk.file.existsSync(), isTrue);
    });

    test('rejects a newer version and version 0', () async {
      final newer = await otherPhoneBackup();
      await rawEdit(newer, ['PRAGMA user_version = 4']);
      await expectLater(
        validate(newer),
        throwsA(isA<BackupIntegrityException>().having((e) => e.reason, 'reason', AppStrings.backupNewerVersion)),
      );
      await rawEdit(newer, ['PRAGMA user_version = 0']);
      await expectLater(validate(newer), throwsA(isA<BackupIntegrityException>()));
    });
  });
}
