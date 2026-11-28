import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/roles.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import 'auth_providers.dart';

/// Immutable session state (R1.5, R1.8).
@immutable
class SessionState {
  const SessionState({this.user, this.locked = false});

  const SessionState.signedOut() : this();

  /// The signed-in profile. Its id becomes `recorded_by` on every write.
  final ShopUser? user;

  /// True while the lock screen is required for [user].
  final bool locked;

  bool get isSignedIn => user != null;

  bool get isOwner => user?.role == Role.owner;

  /// Usable session: signed in and not locked.
  bool get isActive => isSignedIn && !locked;

  SessionState copyWith({ShopUser? user, bool? locked}) =>
      SessionState(user: user ?? this.user, locked: locked ?? this.locked);
}

class SessionNotifier extends Notifier<SessionState> {
  DateTime? _backgroundedAt;

  @override
  SessionState build() => const SessionState.signedOut();

  /// Signs in [role]. Throws `UnauthorizedPinException` on failure.
  Future<void> signIn(Role role, String pin) async {
    final user = await ref.read(authRepositoryProvider).signIn(role, pin);
    state = SessionState(user: user);
  }

  /// Unlocks the current user with their PIN.
  Future<void> unlockWithPin(String pin) async {
    final current = state.user;
    if (current == null) return;
    final user = await ref.read(authRepositoryProvider).signIn(current.role, pin);
    state = SessionState(user: user);
  }

  /// Biometric success only resumes the existing session (A4).
  Future<bool> unlockWithBiometric() async {
    if (!state.isSignedIn || !state.locked) return false;
    final enabled = await ref.read(settingsRepositoryProvider).biometricEnabled();
    if (!enabled) return false;
    final ok = await ref.read(biometricGatewayProvider).authenticate();
    if (ok) state = state.copyWith(locked: false);
    return ok;
  }

  void lock() {
    if (state.isSignedIn) state = state.copyWith(locked: true);
  }

  /// Clears the session and any in-memory approvals (R1.13).
  void signOut() => state = const SessionState.signedOut();

  /// Locks after the configured idle time when the app returns (R1.8).
  Future<void> onLifecycleChanged(AppLifecycleState lifecycle) async {
    final clock = ref.read(clockProvider);
    switch (lifecycle) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _backgroundedAt ??= clock.now();
      case AppLifecycleState.inactive:
        // Also fires while the biometric prompt is showing, so it must not
        // count as leaving the app.
        break;
      case AppLifecycleState.resumed:
        final since = _backgroundedAt;
        _backgroundedAt = null;
        if (since == null || !state.isActive) return;
        final timeout = await ref.read(settingsRepositoryProvider).lockTimeout();
        if (clock.now().difference(since).inSeconds >= timeout.seconds) lock();
      case AppLifecycleState.detached:
        break;
    }
  }
}

final sessionProvider = NotifierProvider<SessionNotifier, SessionState>(
  SessionNotifier.new,
);
