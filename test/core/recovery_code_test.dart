import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/utils/pin_hasher.dart';
import 'package:hardware_pos/core/utils/recovery_code.dart';

void main() {
  test('the alphabet leaves out I, O, 0 and 1', () {
    expect(RecoveryCodeGenerator.alphabet, 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789');
    expect(RecoveryCodeGenerator.alphabet.length, 32);
    for (final ch in ['I', 'O', '0', '1']) {
      expect(RecoveryCodeGenerator.alphabet.contains(ch), isFalse);
    }
  });

  test('generate gives XXXX-XXXX-XXXX from the alphabet only', () {
    final generator = RecoveryCodeGenerator(random: Random(7));
    for (var i = 0; i < 100; i++) {
      final code = generator.generate();
      expect(code.length, 14);
      expect(code, matches(RegExp(r'^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$')));
      expect(RecoveryCodeGenerator.isWellFormed(code), isTrue);
    }
  });

  test('a seeded generator is repeatable and the secure default varies', () {
    expect(RecoveryCodeGenerator(random: Random(1)).generate(), RecoveryCodeGenerator(random: Random(1)).generate());
    final secure = RecoveryCodeGenerator();
    expect(secure.generate(), isNot(secure.generate()));
  });

  test('normalize ignores case, dashes and spaces', () {
    expect(RecoveryCodeGenerator.normalize(' abcd-efgh jklm '), 'ABCDEFGHJKLM');
    expect(RecoveryCodeGenerator.format('ABCDEFGHJKLM'), 'ABCD-EFGH-JKLM');
  });

  test('isWellFormed rejects wrong length and characters outside the alphabet', () {
    expect(RecoveryCodeGenerator.isWellFormed('ABCD-EFGH-JKLM'), isTrue);
    expect(RecoveryCodeGenerator.isWellFormed('abcdefghjklm'), isTrue);
    expect(RecoveryCodeGenerator.isWellFormed('ABCD-EFGH-JKL'), isFalse);
    expect(RecoveryCodeGenerator.isWellFormed('ABCD-EFGH-JKLMN'), isFalse);
    expect(RecoveryCodeGenerator.isWellFormed('ABCD-EFGH-JKL0'), isFalse);
    expect(RecoveryCodeGenerator.isWellFormed('ABCD-EFGH-JKLI'), isFalse);
    expect(RecoveryCodeGenerator.isWellFormed(''), isFalse);
  });

  group('hashed with the PIN hasher', () {
    final hasher = PinHasher(iterations: 50);

    test('hashSecret round-trips through verify and embeds the salt', () {
      final stored = hasher.hashSecret('ABCDEFGHJKLM');
      expect(hasher.verify('ABCDEFGHJKLM', stored), isTrue);
      expect(hasher.verify('ABCDEFGHJKLN', stored), isFalse);
      expect(stored.contains('ABCDEFGHJKLM'), isFalse);
      expect(stored, startsWith(r'v1$50$'));
      expect(PinHasher.saltOf(stored), isNotNull);
      expect(stored, contains(PinHasher.saltOf(stored)!));
    });

    test('the same code gets a different salt every time', () {
      final a = hasher.hashSecret('ABCDEFGHJKLM');
      final b = hasher.hashSecret('ABCDEFGHJKLM');
      expect(a, isNot(b));
      expect(PinHasher.saltOf(a), isNot(PinHasher.saltOf(b)));
    });

    test('saltOf rejects malformed values', () {
      expect(PinHasher.saltOf('nonsense'), isNull);
    });

    test('hash still validates PINs', () {
      expect(() => hasher.hash('12'), throwsA(anything));
      expect(hasher.verify('1234', hasher.hash('1234')), isTrue);
    });
  });
}
