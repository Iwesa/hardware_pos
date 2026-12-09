import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/app.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/core/utils/pin_hasher.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/settings_dao.dart';
import 'package:hardware_pos/data/providers.dart';
import 'package:hardware_pos/features/auth/auth_providers.dart';
import 'package:hardware_pos/features/auth/biometric_gateway.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_db.dart';

class _NoBiometrics implements BiometricGateway {
  @override
  Future<bool> authenticate() async => false;

  @override
  Future<bool> isAvailable() async => false;
}

final PinHasher _fastHasher = PinHasher(iterations: 50);

/// Completes first-run setup directly in the database.
Future<void> _seedSetup(AppDatabase db) async {
  for (final (role, pin) in [(Role.owner, '1234'), (Role.staff, '5678')]) {
    await db.authDao.insertUser(
      ShopUsersCompanion.insert(
        role: role,
        displayName: role.label,
        pinHash: _fastHasher.hash(pin),
        failedAttempts: 0,
        lockoutLevel: 0,
        createdAt: testNow,
      ),
    );
  }
  await db.settingsDao.put(SettingKeys.shopName, 'Mwangi Hardware');
  await db.settingsDao.put(SettingKeys.lockTimeoutSeconds, '60');
  await db.settingsDao.put(SettingKeys.biometricEnabled, '0');
  await db.settingsDao.put(SettingKeys.setupComplete, '1');
}

/// Drives the real app (router, providers, screens) on an in-memory database.
///
/// Drift's native connection only progresses in real async, so every direct
/// database call goes through [_Harness.real] (`tester.runAsync`).
class _Harness {
  _Harness(this.tester);

  final WidgetTester tester;
  late final AppDatabase db;

  Future<T> real<T>(Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<void> start({bool seeded = false}) async {
    db = await real(createTestDb);
    if (seeded) await real(() => _seedSetup(db));
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      // Close from the test zone and keep both clocks moving until it finishes,
      // so any query started in fake time can complete first.
      var closed = false;
      unawaited(db.close().whenComplete(() => closed = true));
      for (var i = 0; i < 100 && !closed; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          pinHasherProvider.overrideWithValue(_fastHasher),
          biometricGatewayProvider.overrideWithValue(_NoBiometrics()),
        ],
        child: const App(),
      ),
    );
    await settle();
  }

  /// Lets database work and streams finish, then renders.
  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 350));
    }
  }

  Future<void> enter(String label, String text) async {
    final field = find.widgetWithText(TextFormField, label);
    await tester.ensureVisible(field);
    await tester.enterText(field, text);
  }

  Future<void> tap(Finder finder) async {
    // A floating snack bar can sit over bottom-sheet buttons.
    for (final m in tester.stateList<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))) {
      m.removeCurrentSnackBar();
    }
    await tester.pump();
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle();
  }

  Future<void> typePin(String digits) async {
    for (final d in digits.split('')) {
      await tester.tap(find.byKey(ValueKey('keypad-$d')));
      await tester.pump();
    }
    await tap(find.byKey(const ValueKey('pin-submit')));
  }

  Future<Product> onlyProduct() async =>
      (await real(() => db.select(db.products).get())).single;
}

void main() {
  testWidgets(
    'first run: setup, add a product, restock, and an Owner-gated adjustment',
    (tester) async {
      final h = _Harness(tester);
      await h.start();

      // --- Setup (R1.1). A PIN mismatch is caught before anything is saved.
      expect(find.text(AppStrings.setupTitle), findsOneWidget);
      await h.enter(AppStrings.shopNameLabel, 'Mwangi Hardware');
      await h.enter(AppStrings.shopPhoneLabel, '0712 345 678');
      await h.enter(AppStrings.ownerPinLabel, '1234');
      await h.enter(AppStrings.confirmOwnerPinLabel, '1234');
      await h.enter(AppStrings.staffPinLabel, '5678');
      await h.enter(AppStrings.confirmStaffPinLabel, '9999');
      await h.tap(find.byKey(const ValueKey('setup-continue')));
      expect(find.text(AppStrings.pinMismatch), findsOneWidget);
      expect(await h.real(() => h.db.authDao.all()), isEmpty);

      await h.enter(AppStrings.confirmStaffPinLabel, '5678');
      await h.tap(find.byKey(const ValueKey('setup-continue')));

      // --- The Owner Recovery Code must be confirmed as saved before finishing.
      expect(find.text(AppStrings.recoveryCodeTitle), findsWidgets);
      final code = tester.widget<SelectableText>(find.byKey(const ValueKey('recovery-code'))).data!;
      expect(RegExp(r'^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$').hasMatch(code), isTrue);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('recovery-confirm'))).onPressed, isNull);
      expect(await h.real(() => h.db.authDao.all()), isEmpty, reason: 'nothing saved before confirming');
      await h.tap(find.byKey(const ValueKey('recovery-saved')));
      await h.tap(find.byKey(const ValueKey('recovery-confirm')));
      await h.settle();
      expect(await h.real(() => h.db.settingsDao.recoveryCode()), isNotNull);

      // --- Signed in as Owner on the dashboard.
      expect(find.text(AppStrings.welcome('Owner')), findsOneWidget);
      expect(await h.real(() => h.db.authDao.all()), hasLength(2));

      // --- Create a product with decimal opening stock (no PIN, A7).
      await h.tap(find.text(AppStrings.navInventory));
      expect(find.text(AppStrings.noProducts), findsOneWidget);
      await h.tap(find.byKey(const ValueKey('add-product')));
      await tester.enterText(find.byKey(const ValueKey('field-name')), 'Cement 50kg');
      await tester.enterText(find.byKey(const ValueKey('field-cost')), '600');
      await tester.enterText(find.byKey(const ValueKey('field-selling')), '750');
      // Unit defaults to pcs (whole numbers); switch to bag to allow 2.5.
      await h.tap(find.byKey(const ValueKey('field-unit')));
      await h.tap(find.text('bag').last);
      await tester.enterText(find.byKey(const ValueKey('field-opening')), '2.5');
      await h.tap(find.byKey(const ValueKey('product-save')));

      final created = await h.onlyProduct();
      expect(created.name, 'Cement 50kg');
      expect(created.currentStock.format(), '2.5');
      expect(find.text('Cement 50kg'), findsOneWidget);

      // --- Restock 0.25 bag.
      await h.tap(find.text('Cement 50kg'));
      await h.tap(find.byKey(const ValueKey('restock')));
      await tester.enterText(find.byType(TextFormField).first, '0.25');
      await h.tap(find.byKey(const ValueKey('stock-save')));
      expect((await h.onlyProduct()).currentStock.format(), '2.75');

      final owner = (await h.real(() => h.db.authDao.byRole(Role.owner)))!;
      final movements = await h.real(() => h.db.select(h.db.stockMovements).get());
      expect(movements, hasLength(2));
      expect(movements.every((m) => m.recordedBy == owner.id), isTrue);

      // --- Removing stock asks for the Owner PIN (R2.1, R2.2).
      await h.tap(find.byKey(const ValueKey('adjust')));
      await h.tap(find.text(AppStrings.removeStock));
      await tester.enterText(find.byType(TextFormField).first, '1');
      await tester.enterText(find.byType(TextFormField).last, 'Damaged');
      await h.tap(find.byKey(const ValueKey('stock-save')));
      expect(find.text(AppStrings.ownerApprovalTitle), findsOneWidget);

      // A wrong PIN keeps the dialog open and changes nothing (R2.4).
      await h.typePin('0000');
      expect(find.text(AppStrings.incorrectOwnerPin), findsOneWidget);
      expect((await h.onlyProduct()).currentStock.format(), '2.75');

      // The right PIN completes the adjustment.
      await h.typePin('1234');
      expect(find.text(AppStrings.ownerApprovalTitle), findsNothing);
      expect((await h.onlyProduct()).currentStock.format(), '1.75');
      expect(
        await h.real(() => h.db.select(h.db.stockMovements).get()),
        hasLength(3),
      );
    },
  );

  testWidgets('sign-in asks for a profile and PIN and rejects a wrong PIN',
      (tester) async {
    final h = _Harness(tester);
    await h.start(seeded: true);

    expect(find.text(AppStrings.chooseProfile), findsOneWidget);
    await h.tap(find.byKey(const ValueKey('profile-staff')));
    expect(find.text(AppStrings.enterPinFor(Role.staff)), findsOneWidget);

    await h.typePin('1111');
    expect(find.text(AppStrings.incorrectPin), findsOneWidget);

    await h.typePin('5678');
    expect(find.text(AppStrings.welcome('Staff')), findsOneWidget);
  });

  testWidgets('Staff sees no Owner-only settings', (tester) async {
    final h = _Harness(tester);
    await h.start(seeded: true);
    await h.tap(find.byKey(const ValueKey('profile-staff')));
    await h.typePin('5678');
    await h.tap(find.byKey(const ValueKey('open-settings')));

    expect(find.text(AppStrings.changeStaffPin), findsOneWidget);
    expect(find.text(AppStrings.regenerateRecoveryCode), findsNothing);
    expect(find.text(AppStrings.resetStaffPin), findsNothing);
    expect(find.byKey(const ValueKey('lock-timeout')), findsNothing);
    expect(find.byKey(const ValueKey('biometric-switch')), findsNothing);

    await h.tap(find.text(AppStrings.signOut));
    expect(find.text(AppStrings.chooseProfile), findsOneWidget);
  });
}
