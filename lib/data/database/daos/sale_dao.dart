import 'package:drift/drift.dart';

import '../../../core/utils/eat_clock.dart';
import '../app_database.dart';
import '../tables/sales.dart';

part 'sale_dao.g.dart';

@DriftAccessor(tables: [Sales, SaleItems])
class SaleDao extends DatabaseAccessor<AppDatabase> with _$SaleDaoMixin {
  SaleDao(super.attachedDatabase);

  /// Width of the zero-padded daily sequence. Longer sequences still work.
  static const int sequenceWidth = 4;

  /// `S-YYYYMMDD-` for the EAT day of [instant].
  static String prefixFor(DateTime instant) => 'S-${EatTime.dateKey(instant)}-';

  /// Parses the sequence from a sale number with `split('-').last`, so
  /// suffixes past 9999 (`S-20261128-10000`) parse correctly.
  static int sequenceOf(String saleNumber) =>
      int.parse(saleNumber.split('-').last);

  static String formatSaleNumber(String prefix, int sequence) =>
      '$prefix${sequence.toString().padLeft(sequenceWidth, '0')}';

  /// Next unused sale number for the EAT day of [now].
  ///
  /// Must run inside the checkout transaction so the read and the insert are
  /// atomic. Ordering by length first makes the longest (largest) suffix win,
  /// because plain string ordering would put `10000` before `9999`.
  Future<String> nextSaleNumber(DateTime now) async {
    final prefix = prefixFor(now);
    final row = await customSelect(
      'SELECT sale_number FROM sales WHERE sale_number LIKE ?1 '
      'ORDER BY length(sale_number) DESC, sale_number DESC LIMIT 1',
      variables: [Variable<String>('$prefix%')],
      readsFrom: {sales},
    ).getSingleOrNull();
    final last = row?.read<String>('sale_number');
    final next = last == null ? 1 : sequenceOf(last) + 1;
    return formatSaleNumber(prefix, next);
  }
}
