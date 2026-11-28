import 'package:flutter/foundation.dart';

import '../../core/errors/domain_exceptions.dart';
import '../../data/repositories/sales_models.dart';

/// An M-Pesa line as typed on the checkout screen.
@immutable
class MpesaEntry {
  const MpesaEntry({required this.amount, required this.code, this.override = false});

  final int amount;
  final String code;
  final bool override;
}

/// What the cashier sees and what is persisted (R8.4 to R8.6).
///
/// M-Pesa is applied first because its amount is exact. Cash fills the rest:
/// `cashApplied = min(cashTendered, remainingDue)` and anything above that is
/// change handed back, never stored.
@immutable
class TenderSummary {
  const TenderSummary({
    required this.total,
    required this.mpesaTotal,
    required this.cashTendered,
    required this.cashApplied,
  });

  final int total;
  final int mpesaTotal;
  final int cashTendered;
  final int cashApplied;

  /// Due after M-Pesa, before cash.
  int get remainingDue => total - mpesaTotal;
  int get changeDue => cashTendered - cashApplied;
  int get paid => mpesaTotal + cashApplied;
  int get balance => total - paid;
}

/// Throws [OverpaymentException] when M-Pesa alone exceeds the total, or a
/// negative amount is given as [ArgumentError].
TenderSummary summarizeTenders({
  required int total,
  required int cashTendered,
  required List<int> mpesaAmounts,
}) {
  if (cashTendered < 0 || mpesaAmounts.any((a) => a < 0)) {
    throw ArgumentError('Tender amounts cannot be negative');
  }
  final mpesaTotal = mpesaAmounts.fold<int>(0, (sum, a) => sum + a);
  if (mpesaTotal > total) {
    throw OverpaymentException(outstanding: total, attempted: mpesaTotal);
  }
  final remaining = total - mpesaTotal;
  final cashApplied = cashTendered < remaining ? cashTendered : remaining;
  return TenderSummary(
    total: total,
    mpesaTotal: mpesaTotal,
    cashTendered: cashTendered,
    cashApplied: cashApplied,
  );
}

/// Tenders for `CheckoutRequest`: cash carries only the applied amount.
/// Zero-amount lines are dropped. Throws [OverpaymentException] if the
/// applied tenders exceed the total.
List<Tender> buildTenders({
  required int total,
  required int cashTendered,
  required List<MpesaEntry> mpesa,
}) {
  final summary = summarizeTenders(
    total: total,
    cashTendered: cashTendered,
    mpesaAmounts: [for (final m in mpesa) m.amount],
  );
  final tenders = <Tender>[
    if (summary.cashApplied > 0) Tender.cash(summary.cashApplied),
    for (final m in mpesa)
      if (m.amount > 0) Tender.mpesa(m.amount, m.code, mpesaOverride: m.override),
  ];
  final applied = tenders.fold<int>(0, (sum, t) => sum + t.amount);
  if (applied > total) {
    throw OverpaymentException(outstanding: total, attempted: applied);
  }
  return tenders;
}
