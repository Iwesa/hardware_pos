import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/mpesa_code.dart';

void main() {
  group('MpesaCode.normalize', () {
    test('trims and uppercases', () {
      expect(MpesaCode.normalize('  ab12cd34ef '), 'AB12CD34EF');
    });
  });

  group('MpesaCode.validate', () {
    test('accepts and returns a normalized 10 character code', () {
      expect(
        MpesaCode.validate(' sk12ab34cd ', manualOverride: false),
        'SK12AB34CD',
      );
    });

    test('rejects wrong length or characters without override', () {
      for (final bad in ['SK12AB34C', 'SK12AB34CDE', 'SK12-B34CD', '', '   ']) {
        expect(
          () => MpesaCode.validate(bad, manualOverride: false),
          throwsA(isA<InvalidMpesaCodeException>()),
          reason: 'input "$bad"',
        );
      }
    });

    test('override accepts 1 to 30 characters', () {
      expect(MpesaCode.validate('abc', manualOverride: true), 'ABC');
      final thirty = 'A' * 30;
      expect(MpesaCode.validate(thirty, manualOverride: true), thirty);
    });

    test('override still rejects empty and over-long codes', () {
      expect(
        () => MpesaCode.validate('  ', manualOverride: true),
        throwsA(isA<InvalidMpesaCodeException>()),
      );
      expect(
        () => MpesaCode.validate('A' * 31, manualOverride: true),
        throwsA(isA<InvalidMpesaCodeException>()),
      );
    });
  });
}
