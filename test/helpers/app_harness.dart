import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/app.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/pin_hasher.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/settings_dao.dart';
import 'package:hardware_pos/data/providers.dart';
import 'package:hardware_pos/data/services/share_service.dart';
import 'package:hardware_pos/features/auth/auth_providers.dart';
import 'package:hardware_pos/features/auth/biometric_gateway.dart';
import 'package:hardware_pos/features/pos/pos_providers.dart';
import 'package:material_ui/material_ui.dart';

import 'test_db.dart';

class NoBiometrics implements BiometricGateway {
  @override
  Future<bool> authenticate() async => false;

  @override
  Future<bool> isAvailable() async => false;
}

class RecordingShare implements ShareService {
  final texts = <String>[];
  final files = <String>[];

  @override
  Future<void> shareText(String text, {String? subject}) async => texts.add(text);

  @override
  Future<void> shareFile(Uint8List bytes, String fileName, {required String mimeType}) async =>
      files.add(fileName);

  @override
  Future<void> shareFiles(List<String> paths, {required String mimeType}) async =>
      files.addAll(paths);
}

final PinHasher fastHasher = PinHasher(iterations: 50);

/// Runs the real app on an in-memory database with setup complete, a fixed
/// clock and fake share and biometrics.
///
/// Drift's native connection only progresses in real async, so direct
/// database calls go through [real] and [settle] interleaves real and fake time.
class AppHarness {
  AppHarness(this.tester, {DateTime? now}) : clock = FixedClock(now ?? testNow);

  final WidgetTester tester;
  final FixedClock clock;
  final share = RecordingShare();
  late final AppDatabase db;
  late final int ownerId;
  late final int staffId;

  Future<T> real<T>(Future<T> Function() body) async => (await tester.runAsync(body)) as T;

  /// [seed] runs against the database before the app starts.
  Future<void> start({
    Future<void> Function(AppDatabase db)? seed,
    Size physicalSize = const Size(900, 2600),
    double devicePixelRatio = 1,
  }) async {
    db = await real(createTestDb);
    await real(() async {
      ownerId = await _user(Role.owner, '1234');
      staffId = await _user(Role.staff, '5678');
      await db.settingsDao.put(SettingKeys.shopName, 'Mwangi Hardware');
      await db.settingsDao.put(SettingKeys.setupComplete, '1');
      if (seed != null) await seed(db);
    });
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = devicePixelRatio;
    addTearDown(tester.view.reset);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      var closed = false;
      unawaited(db.close().whenComplete(() => closed = true));
      for (var i = 0; i < 100 && !closed; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(clock),
          pinHasherProvider.overrideWithValue(fastHasher),
          biometricGatewayProvider.overrideWithValue(NoBiometrics()),
          shareServiceProvider.overrideWithValue(share),
        ],
        child: const App(),
      ),
    );
    await settle();
  }

  Future<int> _user(Role role, String pin) => db.authDao.insertUser(
    ShopUsersCompanion.insert(
      role: role,
      displayName: role.label,
      pinHash: fastHasher.hash(pin),
      failedAttempts: 0,
      lockoutLevel: 0,
      createdAt: clock.now(),
    ),
  );

  Future<void> signInStaff() async {
    await tap(find.byKey(const ValueKey('profile-staff')));
    await typePin('5678');
  }

  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 350));
    }
  }

  Future<void> tap(Finder finder) async {
    for (final m in tester.stateList<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))) {
      m.removeCurrentSnackBar();
    }
    await tester.pump();
    await tester.ensureVisible(finder);
    await tester.pump(); // lay out the scrolled position before tapping
    await tester.tap(finder);
    await settle();
  }

  Future<void> typePin(String digits) => typeKeys(digits, then: const ValueKey('pin-submit'));

  Future<void> typeKeys(String digits, {required Key then}) async {
    for (final d in digits.split('')) {
      await tester.tap(find.byKey(ValueKey(d == '.' ? 'keypad-decimal' : 'keypad-$d')));
      await tester.pump();
    }
    await tap(find.byKey(then));
  }

  Future<void> enter(Finder field, String text) async {
    await tester.ensureVisible(field);
    await tester.enterText(field, text);
    await tester.pump();
  }

  String textOf(Key key) => tester.widget<Text>(find.byKey(key)).data!;
}
