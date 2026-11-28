import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/lock_timeouts.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/settings_dao.dart';
import 'package:hardware_pos/data/repositories/auth_repository.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/test_db.dart';

const _ownerPin = '1234';
const _staffPin = '5678';
const _wrong = '0000';

Matcher _unauthorized(UnauthorizedReason reason) => isA<UnauthorizedPinException>()
    .having((e) => e.reason, 'reason', reason);

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late AuthRepository repo;

  setUp(() async {
    db = await createTestDb();
    clock = testClock();
    repo = AuthRepository(db, clock, testPinHasher);
    await repo.completeSetup(
      shopName: 'Mwangi Hardware',
      shopPhone: '0712 345 678',
      ownerPin: _ownerPin,
      staffPin: _staffPin,
    );
  });

  tearDown(() => db.close());

  Future<void> failTimes(Role role, int times) async {
    for (var i = 0; i < times; i++) {
      try {
        await repo.signIn(role, _wrong);
      } on UnauthorizedPinException {
        // expected
      }
    }
  }

  Future<ShopUser> user(Role role) => repo.userByRole(role);

  group('setup', () {
    test('creates both profiles with hashed PINs and default settings', () async {
      expect(await repo.isSetupComplete(), isTrue);
      final owner = await user(Role.owner);
      final staff = await user(Role.staff);
      expect(owner.displayName, 'Owner');
      expect(staff.displayName, 'Staff');
      expect(owner.pinHash.contains(_ownerPin), isFalse);
      expect(staff.pinHash.contains(_staffPin), isFalse);
      expect(testPinHasher.verify(_ownerPin, owner.pinHash), isTrue);
      expect(testPinHasher.verify(_staffPin, staff.pinHash), isTrue);
      expect(owner.failedAttempts, 0);
      expect(owner.lockoutLevel, 0);

      expect(await db.settingsDao.get(SettingKeys.shopName), 'Mwangi Hardware');
      expect(await db.settingsDao.get(SettingKeys.lockTimeoutSeconds), '60');
      expect(await db.settingsDao.get(SettingKeys.biometricEnabled), '0');
    });

    test('is not complete on a fresh database', () async {
      final fresh = await createTestDb();
      addTearDown(fresh.close);
      expect(
        await AuthRepository(fresh, clock, testPinHasher).isSetupComplete(),
        isFalse,
      );
    });

    test('cannot run twice', () async {
      await expectLater(
        repo.completeSetup(
          shopName: 'Other',
          shopPhone: '0712345678',
          ownerPin: '9999',
          staffPin: '8888',
        ),
        throwsA(isA<ValidationException>()),
      );
      expect((await db.authDao.all()), hasLength(2));
      expect(await db.settingsDao.get(SettingKeys.shopName), 'Mwangi Hardware');
    });

    test('rejects bad PINs, name and phone without writing anything', () async {
      final fresh = await createTestDb();
      addTearDown(fresh.close);
      final fresher = AuthRepository(fresh, clock, testPinHasher);
      for (final args in [
        ('Shop', '0712345678', '123', '5678'),
        ('Shop', '0712345678', '1234', 'abcd'),
        ('Shop', '0712345678', '1234567', '5678'),
        ('', '0712345678', '1234', '5678'),
        ('Shop', '12345', '1234', '5678'),
      ]) {
        await expectLater(
          fresher.completeSetup(
            shopName: args.$1,
            shopPhone: args.$2,
            ownerPin: args.$3,
            staffPin: args.$4,
          ),
          throwsA(isA<ValidationException>()),
          reason: '$args',
        );
      }
      expect(await fresh.authDao.all(), isEmpty);
      expect(await fresher.isSetupComplete(), isFalse);
    });
  });

  group('signIn', () {
    test('returns the user for the right PIN', () async {
      final signedIn = await repo.signIn(Role.staff, _staffPin);
      expect(signedIn.role, Role.staff);
    });

    test('rejects the wrong PIN and counts the failure', () async {
      await expectLater(
        repo.signIn(Role.owner, _wrong),
        throwsA(_unauthorized(UnauthorizedReason.wrongPin)),
      );
      expect((await user(Role.owner)).failedAttempts, 1);
    });

    test('a staff PIN does not sign in the Owner profile', () async {
      await expectLater(
        repo.signIn(Role.owner, _staffPin),
        throwsA(_unauthorized(UnauthorizedReason.wrongPin)),
      );
    });

    test('a success resets the failed-attempt streak', () async {
      await failTimes(Role.owner, 4);
      expect((await user(Role.owner)).failedAttempts, 4);
      await repo.signIn(Role.owner, _ownerPin);
      expect((await user(Role.owner)).failedAttempts, 0);
      await failTimes(Role.owner, 4);
      // still not locked: the streak restarted from zero
      await repo.signIn(Role.owner, _ownerPin);
    });

    test('the fifth wrong PIN locks the profile for 30 seconds', () async {
      await failTimes(Role.owner, 4);
      await expectLater(
        repo.signIn(Role.owner, _wrong),
        throwsA(
          isA<UnauthorizedPinException>()
              .having((e) => e.reason, 'reason', UnauthorizedReason.lockedOut)
              .having((e) => e.remaining, 'remaining', const Duration(seconds: 30)),
        ),
      );
      final owner = await user(Role.owner);
      expect(owner.lockoutLevel, 1);
      expect(owner.failedAttempts, 0);
      expect(owner.lockedUntil!.toUtc(), clock.now().add(const Duration(seconds: 30)));
    });

    test('a locked profile rejects even the correct PIN, and reports time left',
        () async {
      await failTimes(Role.owner, 5);
      clock.advance(const Duration(seconds: 10));
      await expectLater(
        repo.signIn(Role.owner, _ownerPin),
        throwsA(
          isA<UnauthorizedPinException>()
              .having((e) => e.reason, 'reason', UnauthorizedReason.lockedOut)
              .having((e) => e.remaining, 'remaining', const Duration(seconds: 20)),
        ),
      );
    });

    test('a locked-out attempt is not counted as another failure', () async {
      await failTimes(Role.owner, 5);
      await failTimes(Role.owner, 3);
      expect((await user(Role.owner)).failedAttempts, 0);
      expect((await user(Role.owner)).lockoutLevel, 1);
    });

    test('signing in works once the lock has expired', () async {
      await failTimes(Role.owner, 5);
      clock.advance(const Duration(seconds: 30));
      final signedIn = await repo.signIn(Role.owner, _ownerPin);
      expect(signedIn.role, Role.owner);
    });

    test('lock time doubles per streak: 30s, 60s, 120s, 240s, 480s, then 15 min cap',
        () async {
      final expected = [30, 60, 120, 240, 480, 900, 900];
      for (var i = 0; i < expected.length; i++) {
        await failTimes(Role.owner, 5);
        final owner = await user(Role.owner);
        expect(
          owner.lockedUntil!.difference(clock.now()),
          Duration(seconds: expected[i]),
          reason: 'streak ${i + 1}',
        );
        expect(owner.lockoutLevel, i + 1);
        clock.advance(Duration(seconds: expected[i]));
      }
    });

    test('staff failures do not lock the Owner', () async {
      await failTimes(Role.staff, 5);
      expect((await user(Role.staff)).lockoutLevel, 1);
      expect((await user(Role.owner)).lockoutLevel, 0);
      await repo.signIn(Role.owner, _ownerPin);
    });
  });

  group('24 hour cooldown before lockoutLevel resets', () {
    Future<void> lockTwice() async {
      await failTimes(Role.owner, 5); // level 1
      clock.advance(const Duration(seconds: 30));
      await failTimes(Role.owner, 5); // level 2, 60 s
      clock.advance(const Duration(seconds: 60));
    }

    test('a success shortly after a lock keeps the escalated level', () async {
      await lockTwice();
      await repo.signIn(Role.owner, _ownerPin);
      expect((await user(Role.owner)).lockoutLevel, 2);
    });

    test('the next lock after such a success continues the escalation', () async {
      await lockTwice();
      await repo.signIn(Role.owner, _ownerPin);
      await failTimes(Role.owner, 5);
      final owner = await user(Role.owner);
      expect(owner.lockoutLevel, 3);
      expect(owner.lockedUntil!.difference(clock.now()), const Duration(seconds: 120));
    });

    test('a success just under 24 hours after the lock ended keeps the level',
        () async {
      await lockTwice();
      clock.advance(const Duration(hours: 24) - const Duration(seconds: 1));
      await repo.signIn(Role.owner, _ownerPin);
      expect((await user(Role.owner)).lockoutLevel, 2);
    });

    test('a success 24 hours after the lock ended resets the level to 0', () async {
      await lockTwice();
      clock.advance(const Duration(hours: 24));
      await repo.signIn(Role.owner, _ownerPin);
      final owner = await user(Role.owner);
      expect(owner.lockoutLevel, 0);
      expect(owner.failedAttempts, 0);
    });

    test('after the cooldown, a new lockout starts again at 30 seconds', () async {
      await lockTwice();
      clock.advance(const Duration(hours: 25));
      await failTimes(Role.owner, 5);
      final owner = await user(Role.owner);
      expect(owner.lockoutLevel, 1);
      expect(owner.lockedUntil!.difference(clock.now()), const Duration(seconds: 30));
    });

    test('effectiveLockoutLevel follows the same rule', () async {
      await lockTwice();
      final owner = await user(Role.owner);
      final anchor = owner.lockedUntil!;
      expect(AuthRepository.effectiveLockoutLevel(owner, anchor), 2);
      expect(
        AuthRepository.effectiveLockoutLevel(
          owner,
          anchor.add(AuthRepository.lockoutCooldown),
        ),
        0,
      );
    });
  });

  group('Owner approval', () {
    test('verifyOwnerPin issues a 60 second single-use approval for the action',
        () async {
      final approval = await repo.verifyOwnerPin(_ownerPin, OwnerAction.cancelSale);
      final owner = await user(Role.owner);
      expect(approval.action, OwnerAction.cancelSale);
      expect(approval.ownerId, owner.id);
      expect(approval.expiresAt, clock.now().add(const Duration(seconds: 60)));
      approval.consume(OwnerAction.cancelSale, clock.now());
      expect(approval.isUsed, isTrue);
    });

    test('an approval cannot be used twice', () async {
      final approval = await repo.verifyOwnerPin(_ownerPin, OwnerAction.changePrice);
      approval.consume(OwnerAction.changePrice, clock.now());
      expect(
        () => approval.consume(OwnerAction.changePrice, clock.now()),
        throwsA(_unauthorized(UnauthorizedReason.alreadyUsedApproval)),
      );
    });

    test('an approval is bound to its action', () async {
      final approval = await repo.verifyOwnerPin(_ownerPin, OwnerAction.changePrice);
      expect(
        () => approval.consume(OwnerAction.cancelSale, clock.now()),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      // A wrong-action attempt does not spend it.
      approval.consume(OwnerAction.changePrice, clock.now());
    });

    test('an approval expires after 60 seconds', () async {
      final approval = await repo.verifyOwnerPin(_ownerPin, OwnerAction.restoreBackup);
      expect(
        () => approval.consume(
          OwnerAction.restoreBackup,
          clock.now().add(const Duration(seconds: 60)),
        ),
        throwsA(_unauthorized(UnauthorizedReason.expiredApproval)),
      );
      // Still valid one second earlier.
      approval.consume(
        OwnerAction.restoreBackup,
        clock.now().add(const Duration(seconds: 59)),
      );
    });

    test('the Staff PIN cannot produce an approval', () async {
      await expectLater(
        repo.verifyOwnerPin(_staffPin, OwnerAction.cancelSale),
        throwsA(_unauthorized(UnauthorizedReason.wrongPin)),
      );
    });

    test('wrong Owner PINs count toward Owner lockout and then block approvals',
        () async {
      for (var i = 0; i < 4; i++) {
        await expectLater(
          repo.verifyOwnerPin(_wrong, OwnerAction.cancelSale),
          throwsA(_unauthorized(UnauthorizedReason.wrongPin)),
        );
      }
      await expectLater(
        repo.verifyOwnerPin(_wrong, OwnerAction.cancelSale),
        throwsA(_unauthorized(UnauthorizedReason.lockedOut)),
      );
      await expectLater(
        repo.verifyOwnerPin(_ownerPin, OwnerAction.cancelSale),
        throwsA(_unauthorized(UnauthorizedReason.lockedOut)),
      );
      clock.advance(const Duration(seconds: 30));
      await repo.verifyOwnerPin(_ownerPin, OwnerAction.cancelSale);
    });
  });

  group('PIN changes', () {
    test('changeOwnPin needs the current PIN', () async {
      await expectLater(
        repo.changeOwnPin(Role.staff, _wrong, '4321'),
        throwsA(_unauthorized(UnauthorizedReason.wrongPin)),
      );
      expect((await user(Role.staff)).failedAttempts, 1);
      await repo.signIn(Role.staff, _staffPin); // unchanged
    });

    test('changeOwnPin replaces the PIN', () async {
      await repo.changeOwnPin(Role.staff, _staffPin, '4321');
      await expectLater(
        repo.signIn(Role.staff, _staffPin),
        throwsA(isA<UnauthorizedPinException>()),
      );
      expect((await repo.signIn(Role.staff, '4321')).role, Role.staff);
    });

    test('changeOwnPin rejects an invalid new PIN without changing anything',
        () async {
      await expectLater(
        repo.changeOwnPin(Role.owner, _ownerPin, '12'),
        throwsA(isA<ValidationException>()),
      );
      await repo.signIn(Role.owner, _ownerPin);
    });

    test('resetStaffPin needs an Owner approval for that action', () async {
      final wrongAction = await repo.verifyOwnerPin(_ownerPin, OwnerAction.cancelSale);
      await expectLater(
        repo.resetStaffPin('4321', approval: wrongAction),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      await repo.signIn(Role.staff, _staffPin); // unchanged
    });

    test('resetStaffPin sets a new PIN and clears a Staff lockout', () async {
      await failTimes(Role.staff, 5);
      final approval = await repo.verifyOwnerPin(_ownerPin, OwnerAction.resetStaffPin);
      await repo.resetStaffPin('4321', approval: approval);
      final staff = await user(Role.staff);
      expect(staff.lockoutLevel, 0);
      expect(staff.lockedUntil, isNull);
      expect((await repo.signIn(Role.staff, '4321')).role, Role.staff);
      await expectLater(
        repo.signIn(Role.staff, _staffPin),
        throwsA(isA<UnauthorizedPinException>()),
      );
    });

    test('resetStaffPin cannot reuse an approval', () async {
      final approval = await repo.verifyOwnerPin(_ownerPin, OwnerAction.resetStaffPin);
      await repo.resetStaffPin('4321', approval: approval);
      await expectLater(
        repo.resetStaffPin('9999', approval: approval),
        throwsA(_unauthorized(UnauthorizedReason.alreadyUsedApproval)),
      );
    });
  });

  test('lock timeout default is 60 seconds', () {
    expect(LockTimeout.defaultValue.seconds, 60);
  });
}
