import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/pin_hasher.dart';

void main() {
  final hasher = PinHasher(iterations: 100);

  test('hash has v1 format and never contains the PIN', () {
    final stored = hasher.hash('1234');
    final parts = stored.split(r'$');
    expect(parts, hasLength(4));
    expect(parts[0], 'v1');
    expect(parts[1], '100');
    expect(stored.contains('1234'), isFalse);
  });

  test('verify accepts the right PIN and rejects the wrong one', () {
    final stored = hasher.hash('123456');
    expect(hasher.verify('123456', stored), isTrue);
    expect(hasher.verify('123457', stored), isFalse);
    expect(hasher.verify('', stored), isFalse);
  });

  test('same PIN gives different hashes (random salt)', () {
    expect(hasher.hash('1234'), isNot(hasher.hash('1234')));
  });

  test('verify uses the iteration count stored in the hash', () {
    final stored = PinHasher(iterations: 10).hash('4321');
    expect(hasher.verify('4321', stored), isTrue);
  });

  test('verify rejects malformed stored values', () {
    for (final bad in [
      '',
      'garbage',
      r'v2$100$AAAA$AAAA',
      r'v1$0$AAAA$AAAA',
      r'v1$99999999$AAAA$AAAA',
      r'v1$abc$AAAA$AAAA',
      r'v1$100$!!!$AAAA',
      r'v1$100$AAAA',
    ]) {
      expect(hasher.verify('1234', bad), isFalse, reason: bad);
    }
  });

  test('matches the RFC 7914 PBKDF2-HMAC-SHA256 vector (c=1, first block)', () {
    // P="passwd", S="salt", c=1. First 32 bytes of the published DK.
    const expectedHex =
        '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc';
    final expected = List<int>.generate(
      32,
      (i) => int.parse(expectedHex.substring(i * 2, i * 2 + 2), radix: 16),
    );
    final stored = [
      'v1',
      '1',
      base64.encode(utf8.encode('salt')),
      base64.encode(expected),
    ].join(r'$');
    // "passwd" is not a valid PIN, but verify() does not enforce PIN rules.
    expect(hasher.verify('passwd', stored), isTrue);
    expect(hasher.verify('passwx', stored), isFalse);
  });

  test('hash rejects PINs that are not 4 to 6 digits', () {
    for (final bad in ['123', '1234567', 'abcd', '12 34', '']) {
      expect(
        () => hasher.hash(bad),
        throwsA(isA<ValidationException>()),
        reason: bad,
      );
    }
  });

  test('default iteration count is 20000', () {
    expect(PinHasher.defaultIterations, 20000);
    expect(PinHasher().hash('1234').split(r'$')[1], '20000');
  });
}
