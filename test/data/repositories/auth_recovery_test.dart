import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/lock_timeouts.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/repositories/auth_repository.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/test_db.dart';

const _ownerPin = '1234';
const _staffPin = '5678';
const _newPin = '9090';
const _wrongCode = 'AAAA-AAAA-AAAA';

Matcher _unauthorized(UnauthorizedReason reason) =>
    isA<UnauthorizedPinException>().having((e) => e.reason, 'reason', reason);

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late AuthRepository repo;
  late String code;

  Future<void> setUpShop({bool withCode = true}) async {
    db = await createTestDb();
    clock = testClock();
    repo = AuthRepository(db, clock, testPinHasher);
    code = repo.newRecoveryCode();
    await repo.completeSetup(
      shopName: 'Mwangi Hardware',
      shopPhone: '0712 345 678',
      ownerPin: _ownerPin,
      staffPin: _staffPin,
      recoveryCode: withCode ? code : null,
    );
  }

  setUp(setUpShop);
  tearDown(() => db.close());

  OwnerApproval approval([OwnerAction action = OwnerAction.regenerateRecoveryCode]) =>
      fakeOwnerApproval(action, now: clock.now());

  Future<void> failTimes(int times) async {
    for (var i = 0; i < times; i++) {
      await expectLater(
        repo.resetOwnerPinWithRecoveryCode(_wrongCode, _newPin),
        throwsA(isA<UnauthorizedPinException>()),
      );
    }
  }

  group('generated codes', () {
    test('are 12 unambiguous characters shown as XXXX-XXXX-XXXX', () {
      final pattern = RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}(-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}){2}$');
      for (var i = 0; i < 200; i++) {
        expect(repo.newRecoveryCode(), matches(pattern));
      }
      for (final ch in ['I', 'O', '0', '1']) {
        for (var i = 0; i < 200; i++) {
          expect(repo.newRecoveryCode().contains(ch), isFalse);
        }
      }
    });

    test('are different each time', () {
      expect({for (var i = 0; i < 50; i++) repo.newRecoveryCode()}, hasLength(50));
    });
  });

  group('first-run setup', () {
    test('stores a salted hash and salt, never the code itself', () async {
      final stored = (await db.settingsDao.recoveryCode())!;
      expect(stored.hash.contains(code.replaceAll('-', '')), isFalse);
      expect(stored.salt, isNotEmpty);
      expect(stored.hash, contains(stored.salt));
      expect(testPinHasher.verify(code.replaceAll('-', ''), stored.hash), isTrue);
      expect(await repo.hasRecoveryCode(), isTrue);
    });

    test('a malformed code is refused and nothing is saved', () async {
      final fresh = await createTestDb();
      addTearDown(fresh.close);
      final other = AuthRepository(fresh, clock, testPinHasher);
      await expectLater(
        other.completeSetup(
          shopName: 'Shop',
          shopPhone: '0712 345 678',
          ownerPin: _ownerPin,
          staffPin: _staffPin,
          recoveryCode: 'SHORT',
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(await other.isSetupComplete(), isFalse);
    });

    test('an upgraded shop has no code until the Owner generates one', () async {
      await db.close();
      await setUpShop(withCode: false);
      expect(await repo.hasRecoveryCode(), isFalse);
      expect(await db.settingsDao.recoveryCode(), isNull);

      final fresh = await repo.regenerateRecoveryCode(approval: approval());
      expect(await repo.hasRecoveryCode(), isTrue);
      expect(testPinHasher.verify(fresh.replaceAll('-', ''), (await db.settingsDao.recoveryCode())!.hash), isTrue);
    });
  });

  group('regenerateRecoveryCode', () {
    test('needs an Owner approval for this action and spends it', () async {
      await expectLater(
        repo.regenerateRecoveryCode(approval: approval(OwnerAction.resetStaffPin)),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      final a = approval();
      await repo.regenerateRecoveryCode(approval: a);
      expect(a.isUsed, isTrue);
      await expectLater(
        repo.regenerateRecoveryCode(approval: a),
        throwsA(_unauthorized(UnauthorizedReason.alreadyUsedApproval)),
      );
    });

    test('the old code stops working and the new one works', () async {
      final fresh = await repo.regenerateRecoveryCode(approval: approval());
      expect(fresh, isNot(code));

      await expectLater(
        repo.resetOwnerPinWithRecoveryCode(code, _newPin),
        throwsA(_unauthorized(UnauthorizedReason.wrongRecoveryCode)),
      );
      await repo.resetOwnerPinWithRecoveryCode(fresh, _newPin);
      expect((await repo.signIn(Role.owner, _newPin)).role, Role.owner);
    });
  });

  group('resetOwnerPinWithRecoveryCode', () {
    test('sets the new PIN, retires the old PIN and returns a fresh code', () async {
      final fresh = await repo.resetOwnerPinWithRecoveryCode(code, _newPin);

      expect(fresh, matches(RegExp(r'^[A-Z2-9]{4}(-[A-Z2-9]{4}){2}$')));
      expect(fresh, isNot(code));
      expect((await repo.signIn(Role.owner, _newPin)).role, Role.owner);
      await expectLater(repo.signIn(Role.owner, _ownerPin), throwsA(_unauthorized(UnauthorizedReason.wrongPin)));
    });

    test('the used code cannot be used again; the fresh one can', () async {
      final fresh = await repo.resetOwnerPinWithRecoveryCode(code, _newPin);
      await expectLater(
        repo.resetOwnerPinWithRecoveryCode(code, '1357'),
        throwsA(_unauthorized(UnauthorizedReason.wrongRecoveryCode)),
      );
      // The PIN did not change on the refused attempt.
      expect((await repo.signIn(Role.owner, _newPin)).role, Role.owner);
      final next = await repo.resetOwnerPinWithRecoveryCode(fresh, '1357');
      expect(next, isNot(fresh));
    });

    test('accepts lower case, spaces and missing dashes', () async {
      final typed = code.replaceAll('-', ' ').toLowerCase();
      await repo.resetOwnerPinWithRecoveryCode(' $typed ', _newPin);
      expect((await repo.signIn(Role.owner, _newPin)).role, Role.owner);
      await db.close();
      await setUpShop();
      await repo.resetOwnerPinWithRecoveryCode(code.replaceAll('-', ''), _newPin);
      expect((await repo.signIn(Role.owner, _newPin)).role, Role.owner);
    });

    test('leaves the Staff PIN alone', () async {
      await repo.resetOwnerPinWithRecoveryCode(code, _newPin);
      expect((await repo.signIn(Role.staff, _staffPin)).role, Role.staff);
    });

    test('a bad new PIN is refused before the code is checked or counted', () async {
      await expectLater(
        repo.resetOwnerPinWithRecoveryCode(code, '12'),
        throwsA(isA<ValidationException>()),
      );
      expect((await repo.userByRole(Role.owner)).failedAttempts, 0);
      // The code is still valid.
      await repo.resetOwnerPinWithRecoveryCode(code, _newPin);
    });

    test('refuses with a clear error when the shop has no code', () async {
      await db.close();
      await setUpShop(withCode: false);
      await expectLater(
        repo.resetOwnerPinWithRecoveryCode(code, _newPin),
        throwsA(isA<ValidationException>().having((e) => e.field, 'field', 'recovery_code')),
      );
      expect((await repo.userByRole(Role.owner)).failedAttempts, 0);
    });

    group('lockout is shared with Owner PIN entry', () {
      test('wrong codes count as failed attempts and lock after the maximum', () async {
        await failTimes(PinLockout.maxFailedAttempts - 1);
        expect((await repo.userByRole(Role.owner)).failedAttempts, PinLockout.maxFailedAttempts - 1);

        await expectLater(
          repo.resetOwnerPinWithRecoveryCode(_wrongCode, _newPin),
          throwsA(_unauthorized(UnauthorizedReason.lockedOut)),
        );
        final owner = await repo.userByRole(Role.owner);
        expect(owner.lockoutLevel, 1);
        expect(owner.lockedUntil!.isAtSameMomentAs(clock.now().add(PinLockout.baseDuration)), isTrue);
      });

      test('the correct code is refused while locked, then accepted after the cooldown', () async {
        await failTimes(PinLockout.maxFailedAttempts);

        await expectLater(
          repo.resetOwnerPinWithRecoveryCode(code, _newPin),
          throwsA(_unauthorized(UnauthorizedReason.lockedOut)),
        );
        // The Owner PIN is locked by the same counter.
        await expectLater(
          repo.signIn(Role.owner, _ownerPin),
          throwsA(_unauthorized(UnauthorizedReason.lockedOut)),
        );

        clock.advance(PinLockout.baseDuration + const Duration(seconds: 1));
        await repo.resetOwnerPinWithRecoveryCode(code, _newPin);
        expect((await repo.signIn(Role.owner, _newPin)).role, Role.owner);
      });

      test('failed PIN attempts count towards the code lockout', () async {
        for (var i = 0; i < PinLockout.maxFailedAttempts; i++) {
          await expectLater(repo.signIn(Role.owner, '0000'), throwsA(isA<UnauthorizedPinException>()));
        }
        await expectLater(
          repo.resetOwnerPinWithRecoveryCode(code, _newPin),
          throwsA(_unauthorized(UnauthorizedReason.lockedOut)),
        );
      });

      test('a successful reset clears the Owner lockout', () async {
        await failTimes(PinLockout.maxFailedAttempts);
        clock.advance(PinLockout.baseDuration + const Duration(seconds: 1));
        await repo.resetOwnerPinWithRecoveryCode(code, _newPin);

        final owner = await repo.userByRole(Role.owner);
        expect((owner.failedAttempts, owner.lockoutLevel, owner.lockedUntil), (0, 0, null));
      });

      test('the Staff profile is not affected', () async {
        await failTimes(PinLockout.maxFailedAttempts);
        expect((await repo.signIn(Role.staff, _staffPin)).role, Role.staff);
      });
    });
  });

  group('Security & PINs actions', () {
    test('Change Owner PIN verifies the current Owner PIN', () async {
      await expectLater(
        repo.changeOwnPin(Role.owner, '0000', _newPin),
        throwsA(_unauthorized(UnauthorizedReason.wrongPin)),
      );
      await repo.changeOwnPin(Role.owner, _ownerPin, _newPin);
      expect((await repo.signIn(Role.owner, _newPin)).role, Role.owner);
    });

    test('Change Staff PIN verifies the current Staff PIN', () async {
      await expectLater(
        repo.changeOwnPin(Role.staff, _ownerPin, _newPin),
        throwsA(_unauthorized(UnauthorizedReason.wrongPin)),
      );
      await repo.changeOwnPin(Role.staff, _staffPin, _newPin);
      expect((await repo.signIn(Role.staff, _newPin)).role, Role.staff);
    });

    test('Reset Staff PIN needs the Owner approval and clears the Staff lockout', () async {
      for (var i = 0; i < PinLockout.maxFailedAttempts; i++) {
        await expectLater(repo.signIn(Role.staff, '0000'), throwsA(isA<UnauthorizedPinException>()));
      }
      await expectLater(repo.signIn(Role.staff, _staffPin), throwsA(_unauthorized(UnauthorizedReason.lockedOut)));

      await expectLater(
        repo.resetStaffPin(_newPin, approval: approval(OwnerAction.cancelSale)),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      await repo.resetStaffPin(_newPin, approval: approval(OwnerAction.resetStaffPin));

      final staff = await repo.userByRole(Role.staff);
      expect((staff.failedAttempts, staff.lockoutLevel, staff.lockedUntil), (0, 0, null));
      expect((await repo.signIn(Role.staff, _newPin)).role, Role.staff);
    });
  });
}
