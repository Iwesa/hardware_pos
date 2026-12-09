import 'dart:math';

/// The Owner Recovery Code: 12 characters shown as `XXXX-XXXX-XXXX`.
///
/// Characters that look alike (`I`, `O`, `0`, `1`) are left out so the code
/// can be copied from paper without mistakes.
class RecoveryCodeGenerator {
  RecoveryCodeGenerator({Random? random}) : _random = random ?? Random.secure();

  static const String alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const int length = 12;
  static const int groupSize = 4;

  final Random _random;

  /// A new random code, for example `K7QH-2MPA-XW9D`.
  String generate() => format(
    String.fromCharCodes(
      List<int>.generate(length, (_) => alphabet.codeUnitAt(_random.nextInt(alphabet.length))),
    ),
  );

  /// `ABCDEFGHJKLM` becomes `ABCD-EFGH-JKLM`.
  static String format(String raw) => [
    for (var i = 0; i < raw.length; i += groupSize) raw.substring(i, min(i + groupSize, raw.length)),
  ].join('-');

  /// Trims, upper-cases and removes dashes and spaces, so `k7qh 2mpa-xw9d`
  /// and `K7QH-2MPA-XW9D` compare equal.
  static String normalize(String input) =>
      input.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');

  /// True when [input] is a well-formed code once normalized.
  static bool isWellFormed(String input) {
    final code = normalize(input);
    return code.length == length && code.split('').every(alphabet.contains);
  }
}
