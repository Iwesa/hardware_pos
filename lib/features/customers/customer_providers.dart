import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../data/repositories/customer_models.dart';

@immutable
class CustomerFilter {
  const CustomerFilter({this.query = '', this.withDebtOnly = false});

  final String query;
  final bool withDebtOnly;

  CustomerFilter copyWith({String? query, bool? withDebtOnly}) => CustomerFilter(
    query: query ?? this.query,
    withDebtOnly: withDebtOnly ?? this.withDebtOnly,
  );

  @override
  bool operator ==(Object other) =>
      other is CustomerFilter && other.query == query && other.withDebtOnly == withDebtOnly;

  @override
  int get hashCode => Object.hash(query, withDebtOnly);
}

class CustomerFilterNotifier extends Notifier<CustomerFilter> {
  @override
  CustomerFilter build() => const CustomerFilter();

  void setQuery(String query) => state = state.copyWith(query: query);

  void setWithDebtOnly(bool value) => state = state.copyWith(withDebtOnly: value);
}

final customerFilterProvider =
    NotifierProvider<CustomerFilterNotifier, CustomerFilter>(CustomerFilterNotifier.new);

final customerBalancesProvider = StreamProvider<List<CustomerBalance>>((ref) {
  final filter = ref.watch(customerFilterProvider);
  return ref
      .watch(customerRepositoryProvider)
      .watchWithBalances(query: filter.query, withDebtOnly: filter.withDebtOnly);
});

final customerProvider = StreamProvider.family<Customer?, int>(
  (ref, id) => ref.watch(customerRepositoryProvider).watchCustomer(id),
);

final openSalesProvider = StreamProvider.family<List<Sale>, int>(
  (ref, id) => ref.watch(customerRepositoryProvider).watchOpenSalesFifo(id),
);

final customerPaymentsProvider = StreamProvider.family<List<Payment>, int>(
  (ref, id) => ref.watch(customerRepositoryProvider).watchPayments(id),
);

final customerHoldsProvider = StreamProvider.family<List<Reservation>, int>(
  (ref, id) => ref.watch(appDatabaseProvider).reservationDao.watchForCustomer(id),
);
