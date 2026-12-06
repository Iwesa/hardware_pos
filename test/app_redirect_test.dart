import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/app.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/features/auth/session.dart';
import 'package:hardware_pos/features/settings/restoring_screen.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_db.dart';

ShopUser _user(Role role) => ShopUser(
  id: 1,
  role: role,
  displayName: role.label,
  pinHash: 'x',
  failedAttempts: 0,
  lockoutLevel: 0,
  createdAt: testNow,
);

void main() {
  const signedOut = SessionState.signedOut();

  group('appRedirect', () {
    test('waits on the splash screen while setup state is unknown', () {
      expect(
        appRedirect(setupComplete: null, session: signedOut, location: Routes.dashboard),
        Routes.splash,
      );
      expect(
        appRedirect(setupComplete: null, session: signedOut, location: Routes.splash),
        isNull,
      );
    });

    test('sends everyone to setup until it is complete', () {
      for (final location in [Routes.splash, Routes.lock, Routes.inventory]) {
        expect(
          appRedirect(setupComplete: false, session: signedOut, location: location),
          Routes.setup,
        );
      }
      expect(
        appRedirect(setupComplete: false, session: signedOut, location: Routes.setup),
        isNull,
      );
    });

    test('requires the lock screen when signed out', () {
      expect(
        appRedirect(setupComplete: true, session: signedOut, location: Routes.inventory),
        Routes.lock,
      );
      expect(
        appRedirect(setupComplete: true, session: signedOut, location: Routes.lock),
        isNull,
      );
    });

    test('requires the lock screen while the session is locked', () {
      final locked = SessionState(user: _user(Role.staff), locked: true);
      expect(
        appRedirect(setupComplete: true, session: locked, location: Routes.dashboard),
        Routes.lock,
      );
    });

    test('lets an active session reach the app and leaves entry screens', () {
      final active = SessionState(user: _user(Role.owner));
      expect(active.isActive, isTrue);
      expect(active.isOwner, isTrue);
      expect(
        appRedirect(setupComplete: true, session: active, location: '/inventory/3'),
        isNull,
      );
      for (final entry in [Routes.setup, Routes.lock, Routes.splash]) {
        expect(
          appRedirect(setupComplete: true, session: active, location: entry),
          Routes.dashboard,
        );
      }
    });
  });

  group('restoring', () {
    final active = SessionState(user: _user(Role.owner));

    test('sends every location to /restoring, ahead of setup and session checks', () {
      for (final (setup, session) in [
        (null, signedOut),
        (false, signedOut),
        (true, signedOut),
        (true, active),
      ]) {
        for (final location in [Routes.splash, Routes.lock, Routes.settings, '/inventory/3']) {
          expect(
            appRedirect(restoring: true, setupComplete: setup, session: session, location: location),
            Routes.restoring,
            reason: '$setup $location',
          );
        }
        expect(
          appRedirect(restoring: true, setupComplete: setup, session: session, location: Routes.restoring),
          isNull,
        );
      }
    });

    test('after the restore, /restoring leads to the lock screen or the dashboard', () {
      expect(
        appRedirect(setupComplete: true, session: signedOut, location: Routes.restoring),
        Routes.lock,
      );
      expect(
        appRedirect(setupComplete: true, session: active, location: Routes.restoring),
        Routes.dashboard,
      );
    });

    testWidgets('the restoring screen reads no provider at all', (tester) async {
      // No ProviderScope: reading any provider would throw.
      await tester.pumpWidget(const MaterialApp(home: RestoringScreen()));
      expect(find.text(AppStrings.restoreInProgress), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('reports are Owner only', () {
    final staff = SessionState(user: _user(Role.staff));
    final owner = SessionState(user: _user(Role.owner));
    expect(appRedirect(setupComplete: true, session: staff, location: Routes.reports), Routes.dashboard);
    expect(appRedirect(setupComplete: true, session: owner, location: Routes.reports), isNull);
    expect(appRedirect(setupComplete: true, session: staff, location: Routes.settings), isNull);
  });

  test('SessionState copyWith and flags', () {
    final staff = SessionState(user: _user(Role.staff));
    expect(staff.isOwner, isFalse);
    final locked = staff.copyWith(locked: true);
    expect(locked.isActive, isFalse);
    expect(locked.isSignedIn, isTrue);
    expect(signedOut.isSignedIn, isFalse);
  });
}
