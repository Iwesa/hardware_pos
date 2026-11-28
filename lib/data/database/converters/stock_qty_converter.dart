import 'package:drift/drift.dart';

import '../../../core/utils/stock_qty.dart';

/// Maps a scaled integer column (thousandths) to [StockQty].
class StockQtyConverter extends TypeConverter<StockQty, int> {
  const StockQtyConverter();

  @override
  StockQty fromSql(int fromDb) => StockQty.fromThousandths(fromDb);

  @override
  int toSql(StockQty value) => value.thousandths;
}
