import 'package:drift/drift.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/lock_timeouts.dart';
import '../../core/constants/roles.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/pin_hasher.dart';
import '../../core/utils/recovery_code.dart';
import '../../features/auth/owner_approval.dart';
import '../database/app_database.dart';
import '../database/daos/settings_dao.dart';

/// Profiles, PIN verification, lockout and Owner approval (R1, R2).
class AuthRepository {
  AuthRepository(this._db, this._clock, this._hasher, {RecoveryCodeGenerator? recoveryCodes})
    : _recoveryCodes = recoveryCodes ?? RecoveryCodeGenerator();

  final AppDatabase _db;
  final Clock _clock;
  final PinHasher _hasher;
  final RecoveryCodeGenerator _recoveryCodes;

  /// After a lockout ends, the escalated lock level is kept until the profile
  /// has been clear of lockouts for this long.
  static const Duration lockoutCooldown = Duration(hours: 24);

  // --- Setup ---------------------------------------------------------------

  Future<bool> isSetupComplete() async =>
      await _db.settingsDao.get(SettingKeys.setupComplete) == '1';

  /// First-run setup (R1.1): both PINs, shop profile and defaults, atomically.
  ///
  /// [recoveryCode] is the Owner Recovery Code the Owner has already seen and
  /// confirmed saving (from [newRecoveryCode]). Only its hash is stored.
  Future<void> completeSetup({
    required String shopName,
    required String shopPhone,
    required String ownerPin,
    required String staffPin,
    String? recoveryCode,
  }) async {
    final name = shopName.trim();
    final phone = shopPhone.trim();
    if (name.isEmpty || name.length > Validation.productNameMaxLength) {
      throw const ValidationException('shop_name', AppStrings.shopNameRule);
    }
    if (!Validation.kenyanPhone.hasMatch(phone.replaceAll(' ', ''))) {
      throw const ValidationException('shop_phone', AppStrings.phoneRule);
    }
    if (recoveryCode != null && !RecoveryCodeGenerator.isWellFormed(recoveryCode)) {
      throw const ValidationException('recovery_code', AppStrings.recoveryCodeRule);
    }
    final ownerHash = _hasher.hash(ownerPin);
    final staffHash = _hasher.hash(staffPin);
    final now = _clock.now();

    await _db.transaction(() async {
      if (await isSetupComplete()) {
        throw const ValidationException('setup', AppStrings.setupAlreadyDone);
      }
      await _db.authDao.insertUser(
        ShopUsersCompanion.insert(
          role: Role.owner,
          displayName: Role.owner.label,
          pinHash: ownerHash,
          failedAttempts: 0,
          lockoutLevel: 0,
          createdAt: now,
        ),
      );
      await _db.authDao.insertUser(
        ShopUsersCompanion.insert(
          role: Role.staff,
          displayName: Role.staff.label,
          pinHash: staffHash,
          failedAttempts: 0,
          lockoutLevel: 0,
          createdAt: now,
        ),
      );
      final settings = _db.settingsDao;
      await settings.put(SettingKeys.shopName, name);
      await settings.put(SettingKeys.shopPhone, phone);
      await settings.put(
        SettingKeys.lockTimeoutSeconds,
        '${LockTimeout.defaultValue.seconds}',
      );
      await settings.put(SettingKeys.biometricEnabled, '0');
      await settings.put(SettingKeys.setupComplete, '1');
      if (recoveryCode != null) await _storeRecoveryCode(recoveryCode);
    });
  }

  // --- Owner Recovery Code ---------------------------------------------------

  /// A new random code. Nothing is stored until it is saved with
  /// [completeSetup], [regenerateRecoveryCode] or [resetOwnerPinWithRecoveryCode].
  String newRecoveryCode() => _recoveryCodes.generate();

  Future<bool> hasRecoveryCode() async => await _db.settingsDao.recoveryCode() != null;

  Stream<bool> watchHasRecoveryCode() => _db.settingsDao.watchHasRecoveryCode();

  /// Creates the first code, or replaces the current one; the old code stops
  /// working. Needs Owner approval. Returns the code to show once.
  Future<String> regenerateRecoveryCode({required OwnerApproval approval}) async {
    approval.verify(OwnerAction.regenerateRecoveryCode, _clock.now());
    final code = newRecoveryCode();
    await _db.transaction(() async {
      await _storeRecoveryCode(code);
      approval.consume(OwnerAction.regenerateRecoveryCode, _clock.now());
    });
    return code;
  }

  /// Forgotten Owner PIN: checks [code] against the Owner profile's lockout
  /// rules (the same failed-attempt counter and cooldown as PIN entry), sets
  /// [newPin] and replaces the code with a fresh one, in one transaction.
  /// Returns the fresh code to show once.
  Future<String> resetOwnerPinWithRecoveryCode(String code, String newPin) async {
    final newHash = _hasher.hash(newPin); // validates the format
    final stored = await _db.settingsDao.recoveryCode();
    if (stored == null) {
      throw const ValidationException('recovery_code', AppStrings.noRecoveryCode);
    }
    final entered = RecoveryCodeGenerator.normalize(code);
    final fresh = newRecoveryCode();
    await _verifyCredential(
      Role.owner,
      wrong: UnauthorizedReason.wrongRecoveryCode,
      matches: (_) async {
        // Read again inside the transaction: the code may have changed.
        final current = await _db.settingsDao.recoveryCode();
        return current != null && _hasher.verify(entered, current.hash);
      },
      onVerified: (owner) async {
        await _db.authDao.updateUser(
          owner.id,
          ShopUsersCompanion(
            pinHash: Value(newHash),
            failedAttempts: const Value(0),
            lockoutLevel: const Value(0),
            lockedUntil: const Value(null),
          ),
        );
        await _storeRecoveryCode(fresh);
      },
    );
    return fresh;
  }

  /// Stores only the salted hash of [code] (normalized).
  Future<void> _storeRecoveryCode(String code) {
    final hash = _hasher.hashSecret(RecoveryCodeGenerator.normalize(code));
    return _db.settingsDao.putRecoveryCode(hash: hash, salt: PinHasher.saltOf(hash)!);
  }

  // --- Reads ---------------------------------------------------------------

  Future<ShopUser> userByRole(Role role) async {
    final user = await _db.authDao.byRole(role);
    if (user == null) throw NotFoundException('user', role.name);
    return user;
  }

  Future<ShopUser> userById(int id) async {
    final user = await _db.authDao.byId(id);
    if (user == null) throw NotFoundException('user', id);
    return user;
  }

  Stream<List<ShopUser>> watchUsers() => _db.authDao.watchAll();

  // --- Sign-in and approval ------------------------------------------------

  /// Signs in [role] with [pin]. Throws [UnauthorizedPinException].
  Future<ShopUser> signIn(Role role, String pin) => _verifyPin(role, pin);

  /// Verifies the Owner PIN and issues a single-use approval for [action]
  /// (R2.3). Staff PINs can never produce one (R2.8): only the Owner row is
  /// checked.
  Future<OwnerApproval> verifyOwnerPin(String pin, OwnerAction action) async {
    final owner = await _verifyPin(Role.owner, pin);
    return OwnerApproval.issue(
      action: action,
      ownerId: owner.id,
      expiresAt: _clock.now().add(OwnerApproval.timeToLive),
    );
  }

  /// Changes a profile's own PIN after checking the current one (R1.12).
  Future<void> changeOwnPin(Role role, String currentPin, String newPin) async {
    final newHash = _hasher.hash(newPin); // validates the format
    final user = await _verifyPin(role, currentPin);
    await _db.authDao.updateUser(
      user.id,
      ShopUsersCompanion(pinHash: Value(newHash), failedAttempts: const Value(0)),
    );
  }

  /// The Owner sets a new Staff PIN without the old one (R1.11).
  Future<void> resetStaffPin(String newPin, {required OwnerApproval approval}) async {
    final newHash = _hasher.hash(newPin);
    approval.consume(OwnerAction.resetStaffPin, _clock.now());
    final staff = await userByRole(Role.staff);
    await _db.authDao.updateUser(
      staff.id,
      ShopUsersCompanion(
        pinHash: Value(newHash),
        failedAttempts: const Value(0),
        lockoutLevel: const Value(0),
        lockedUntil: const Value(null),
      ),
    );
  }

  // --- Lockout engine ------------------------------------------------------

  /// The lock level that still counts. Once a profile has stayed clear of
  /// lockouts for [lockoutCooldown] after the last lock ended, it is 0.
  static int effectiveLockoutLevel(ShopUser user, DateTime now) {
    final lockedUntil = user.lockedUntil;
    if (user.lockoutLevel == 0 || lockedUntil == null) return user.lockoutLevel;
    return now.isBefore(lockedUntil.add(lockoutCooldown)) ? user.lockoutLevel : 0;
  }

  /// Checks a PIN against [role] and persists the outcome.
  ///
  /// State changes (failed attempt counters, lockouts) are written in a
  /// transaction that commits, and the exception is thrown only afterwards,
  /// so a failed attempt is never rolled back.
  Future<ShopUser> _verifyPin(Role role, String pin) => _verifyCredential(
    role,
    wrong: UnauthorizedReason.wrongPin,
    matches: (user) async => _hasher.verify(pin, user.pinHash),
  );

  /// The lockout engine shared by PIN and Recovery Code checks. [onVerified]
  /// runs inside the same transaction after a successful check.
  Future<ShopUser> _verifyCredential(
    Role role, {
    required Future<bool> Function(ShopUser user) matches,
    required UnauthorizedReason wrong,
    Future<void> Function(ShopUser user)? onVerified,
  }) async {
    final now = _clock.now();
    UnauthorizedPinException? failure;
    ShopUser? signedIn;

    await _db.transaction(() async {
      final user = await userByRole(role);
      final lockedUntil = user.lockedUntil;

      // R1.7: a locked profile is rejected without checking the PIN.
      if (lockedUntil != null && lockedUntil.isAfter(now)) {
        failure = UnauthorizedPinException(
          UnauthorizedReason.lockedOut,
          remaining: lockedUntil.difference(now),
        );
        return;
      }

      if (await matches(user)) {
        // Success: clear the streak. The escalated level only resets after the
        // 24 hour cooldown. lockedUntil is kept as the cooldown anchor.
        final level = effectiveLockoutLevel(user, now);
        await _db.authDao.updateUser(
          user.id,
          ShopUsersCompanion(
            failedAttempts: const Value(0),
            lockoutLevel: Value(level),
          ),
        );
        if (onVerified != null) await onVerified(user);
        signedIn = user;
        return;
      }

      final attempts = user.failedAttempts + 1;
      if (attempts >= PinLockout.maxFailedAttempts) {
        final level = effectiveLockoutLevel(user, now) + 1;
        final lock = PinLockout.durationForLevel(level);
        await _db.authDao.updateUser(
          user.id,
          ShopUsersCompanion(
            failedAttempts: const Value(0),
            lockoutLevel: Value(level),
            lockedUntil: Value(now.add(lock)),
          ),
        );
        failure = UnauthorizedPinException(
          UnauthorizedReason.lockedOut,
          remaining: lock,
        );
      } else {
        await _db.authDao.updateUser(
          user.id,
          ShopUsersCompanion(failedAttempts: Value(attempts)),
        );
        failure = UnauthorizedPinException(wrong);
      }
    });

    final error = failure;
    if (error != null) throw error;
    return signedIn!;
  }
}
