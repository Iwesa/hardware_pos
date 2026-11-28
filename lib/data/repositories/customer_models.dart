import 'package:flutter/foundation.dart';

import '../../core/constants/domain_enums.dart';
import '../database/app_database.dart';

/// A customer and what they owe across open sales.
@immutable
final class CustomerBalance {
  const CustomerBalance({required this.customer, required this.outstanding});

  final Customer customer;
  final int outstanding;
}

/// How much of a lump-sum payment went to one sale.
@immutable
final class Allocation {
  const Allocation({
    required this.saleId,
    required this.saleNumber,
    required this.amount,
    required this.newBalance,
    required this.newStatus,
  });

  final int saleId;
  final String saleNumber;
  final int amount;
  final int newBalance;
  final SaleStatus newStatus;
}

@immutable
final class SettlementResult {
  const SettlementResult({required this.allocations, required this.remainingOutstanding});

  /// Oldest sale first.
  final List<Allocation> allocations;

  /// What the customer still owes after the settlement.
  final int remainingOutstanding;

  int get total => allocations.fold<int>(0, (sum, a) => sum + a.amount);
}

/// FIFO allocation preview: oldest sale first, never more than a sale's
/// balance, so only the last sale touched can stay partly paid (R14.3).
/// Pure so the settle screen can preview exactly what will be stored.
List<({Sale sale, int amount})> allocateFifo(List<Sale> openSalesOldestFirst, int amount) {
  var remaining = amount;
  final result = <({Sale sale, int amount})>[];
  for (final sale in openSalesOldestFirst) {
    if (remaining <= 0) break;
    final applied = remaining < sale.balance ? remaining : sale.balance;
    if (applied <= 0) continue;
    result.add((sale: sale, amount: applied));
    remaining -= applied;
  }
  return result;
}
