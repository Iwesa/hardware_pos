import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/features/pos/tender_math.dart';

void main() {
  group('summarizeTenders', () {
    test('cash above the amount due becomes change; only the due amount is applied', () {
      final s = summarizeTenders(total: 1500, cashTendered: 2000, mpesaAmounts: const []);
      expect(s.cashApplied, 1500);
      expect(s.changeDue, 500);
      expect(s.paid, 1500);
      expect(s.balance, 0);
    });

    test('M-Pesa is applied first; cash covers the remainder with change', () {
      final s = summarizeTenders(total: 888, cashTendered: 1000, mpesaAmounts: const [388]);
      expect(s.remainingDue, 500);
      expect(s.cashApplied, 500);
      expect(s.changeDue, 500);
      expect(s.balance, 0);
    });

    test('short payment leaves a balance and no change', () {
      final s = summarizeTenders(total: 888, cashTendered: 300, mpesaAmounts: const [100]);
      expect(s.cashApplied, 300);
      expect(s.changeDue, 0);
      expect(s.paid, 400);
      expect(s.balance, 488);
    });

    test('M-Pesa covering everything makes all cash change', () {
      final s = summarizeTenders(total: 500, cashTendered: 200, mpesaAmounts: const [500]);
      expect(s.cashApplied, 0);
      expect(s.changeDue, 200);
      expect(s.balance, 0);
    });

    test('M-Pesa above the total throws OverpaymentException', () {
      expect(
        () => summarizeTenders(total: 500, cashTendered: 0, mpesaAmounts: const [300, 201]),
        throwsA(
          isA<OverpaymentException>()
              .having((e) => e.outstanding, 'outstanding', 500)
              .having((e) => e.attempted, 'attempted', 501),
        ),
      );
    });

    test('negative amounts are rejected', () {
      expect(
        () => summarizeTenders(total: 500, cashTendered: -1, mpesaAmounts: const []),
        throwsArgumentError,
      );
    });
  });

  group('buildTenders', () {
    test('passes min(cashTendered, remainingDue) for cash', () {
      final tenders = buildTenders(
        total: 888,
        cashTendered: 1000,
        mpesa: const [MpesaEntry(amount: 388, code: 'SK12AB34CD')],
      );
      expect(tenders, hasLength(2));
      expect(tenders[0].method, PaymentMethod.cash);
      expect(tenders[0].amount, 500);
      expect(tenders[1].method, PaymentMethod.mpesa);
      expect(tenders[1].amount, 388);
      expect(tenders[1].mpesaCode, 'SK12AB34CD');
      expect(tenders.fold<int>(0, (s, t) => s + t.amount), 888);
    });

    test('drops zero cash and keeps the override flag', () {
      final tenders = buildTenders(
        total: 500,
        cashTendered: 0,
        mpesa: const [MpesaEntry(amount: 500, code: 'BANKREF', override: true)],
      );
      expect(tenders.single.method, PaymentMethod.mpesa);
      expect(tenders.single.mpesaOverride, isTrue);
    });

    test('no payment gives no tenders (credit)', () {
      expect(buildTenders(total: 500, cashTendered: 0, mpesa: const []), isEmpty);
    });

    test('M-Pesa above the total throws OverpaymentException', () {
      expect(
        () => buildTenders(
          total: 500,
          cashTendered: 100,
          mpesa: const [MpesaEntry(amount: 600, code: 'SK12AB34CD')],
        ),
        throwsA(isA<OverpaymentException>()),
      );
    });
  });
}
