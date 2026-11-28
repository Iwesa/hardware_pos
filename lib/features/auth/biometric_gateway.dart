import 'package:local_auth/local_auth.dart';

import '../../core/constants/app_strings.dart';

/// Thin wrapper over `local_auth` so tests can fake biometrics.
abstract class BiometricGateway {
  /// True when the device supports and has enrolled biometrics.
  Future<bool> isAvailable();

  /// Prompts for biometrics. False on failure, cancel or any plugin error:
  /// callers fall back to PIN (R1.10).
  Future<bool> authenticate();
}

class LocalAuthBiometricGateway implements BiometricGateway {
  LocalAuthBiometricGateway([LocalAuthentication? auth])
    : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> isAvailable() async {
    try {
      if (!await _auth.isDeviceSupported()) return false;
      if (!await _auth.canCheckBiometrics) return false;
      return (await _auth.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticate() async {
    try {
      return await _auth.authenticate(
        localizedReason: AppStrings.biometricReason,
        biometricOnly: true,
      );
    } catch (_) {
      return false;
    }
  }
}
