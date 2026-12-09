import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../constants/app_strings.dart';
import '../constants/validation.dart';
import '../errors/domain_exceptions.dart';

/// Salted, iterated HMAC-SHA256 PIN hashing (PBKDF2-HMAC-SHA256, one block).
///
/// Stored format: `v1$<iterations>$<saltBase64>$<hashBase64>`.
/// A 4 to 6 digit PIN has a tiny search space, so this slows offline guessing
/// but the lockout policy is the main defense.
class PinHasher {
  PinHasher({this.iterations = defaultIterations, Random? random})
    : _random = random ?? Random.secure();

  static const int defaultIterations = 20000;
  static const int _maxAcceptedIterations = 1000000;
  static const int _saltLength = 16;
  static const String _version = 'v1';
  static const String _separator = r'$';

  final int iterations;
  final Random _random;

  /// Throws [ValidationException] when [pin] is not 4 to 6 digits.
  String hash(String pin) {
    _requireValidPin(pin);
    return hashSecret(pin);
  }

  /// Hashes any secret (the Owner Recovery Code) with the same salted,
  /// iterated scheme and no format check. [verify] checks the result.
  String hashSecret(String secret) {
    final salt = Uint8List.fromList(
      List<int>.generate(_saltLength, (_) => _random.nextInt(256)),
    );
    final derived = _derive(secret, salt, iterations);
    return [
      _version,
      '$iterations',
      base64.encode(salt),
      base64.encode(derived),
    ].join(_separator);
  }

  /// The base64 salt inside a stored hash, or null for a malformed value.
  static String? saltOf(String stored) {
    final parts = stored.split(_separator);
    return parts.length == 4 && parts[0] == _version ? parts[2] : null;
  }

  /// Constant-time comparison. Returns false for malformed stored values.
  bool verify(String pin, String stored) {
    final parts = stored.split(_separator);
    if (parts.length != 4 || parts[0] != _version) return false;
    final rounds = int.tryParse(parts[1]);
    if (rounds == null || rounds < 1 || rounds > _maxAcceptedIterations) {
      return false;
    }
    final Uint8List salt;
    final Uint8List expected;
    try {
      salt = base64.decode(parts[2]);
      expected = base64.decode(parts[3]);
    } on FormatException {
      return false;
    }
    final actual = _derive(pin, salt, rounds);
    if (actual.length != expected.length) return false;
    var difference = 0;
    for (var i = 0; i < actual.length; i++) {
      difference |= actual[i] ^ expected[i];
    }
    return difference == 0;
  }

  static void _requireValidPin(String pin) {
    if (!Validation.pin.hasMatch(pin)) {
      throw const ValidationException('pin', AppStrings.pinRule);
    }
  }

  static Uint8List _derive(String pin, List<int> salt, int rounds) {
    final hmac = Hmac(sha256, utf8.encode(pin));
    final blockIndex = Uint8List.fromList(const [0, 0, 0, 1]);
    var u = Uint8List.fromList(
      hmac.convert([...salt, ...blockIndex]).bytes,
    );
    final result = Uint8List.fromList(u);
    for (var i = 1; i < rounds; i++) {
      u = Uint8List.fromList(hmac.convert(u).bytes);
      for (var j = 0; j < result.length; j++) {
        result[j] ^= u[j];
      }
    }
    return result;
  }
}
