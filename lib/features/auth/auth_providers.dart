import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/lock_timeouts.dart';
import '../../data/providers.dart';
import 'biometric_gateway.dart';

final biometricGatewayProvider = Provider<BiometricGateway>(
  (ref) => LocalAuthBiometricGateway(),
);

/// Whether first-run setup is complete. Invalidate after setup.
final setupCompleteProvider = FutureProvider<bool>(
  (ref) => ref.watch(authRepositoryProvider).isSetupComplete(),
);

final lockTimeoutProvider = StreamProvider<LockTimeout>(
  (ref) => ref.watch(settingsRepositoryProvider).watchLockTimeout(),
);

final biometricEnabledProvider = StreamProvider<bool>(
  (ref) => ref.watch(settingsRepositoryProvider).watchBiometricEnabled(),
);

final biometricAvailableProvider = FutureProvider<bool>(
  (ref) => ref.watch(biometricGatewayProvider).isAvailable(),
);

final shopNameProvider = StreamProvider<String>(
  (ref) => ref.watch(settingsRepositoryProvider).watchShopName(),
);

/// Whether the Owner has a Recovery Code. False on a shop upgraded from an
/// older version until the Owner generates one in Settings.
final hasRecoveryCodeProvider = StreamProvider<bool>(
  (ref) => ref.watch(authRepositoryProvider).watchHasRecoveryCode(),
);
