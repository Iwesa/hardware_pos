@Tags(['performance'])
library;

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/payment_dao.dart';
import 'package:hardware_pos/data/database/daos/report_dao.dart';
import 'package:hardware_pos/data/database/daos/sale_dao.dart';
import 'package:hardware_pos/data/providers.dart';
import 'package:hardware_pos/data/repositories/customer_repository.dart';
import 'package:hardware_pos/data/repositories/report_repository.dart';
import 'package:hardware_pos/data/repositories/sales_models.dart';
import 'package:hardware_pos/data/repositories/sales_repository.dart';
import 'package:hardware_pos/features/pos/cart.dart';

import '../../helpers/test_db.dart';

/// R21.5 on a seeded database: 200 products and 20,000 sales.
///
/// The thresholds are the phone targets from R21.5. This runs on the
/// development machine against an in-memory database, which is faster than a
/// mid-range phone, so a pass here is necessary but not sufficient; Task 6.4
/// covers the device.
const _posOpenLimit = Duration(milliseconds: 500);
const _addLineLimit = Duration(milliseconds: 100);
const _checkoutLimit = Duration(milliseconds: 300);

const int _productCount = 200;
const int _saleCount = 20000;
const int _customerCount = 50;

/// `flutter test --dart-define=PERF_REPORT=true` prints timings and plans.
const bool _report = bool.fromEnvironment('PERF_REPORT');

void _log(String line) {
  // ignore: avoid_print
  if (_report) print('PERF $line');
}

Future<Duration> _time(Future<void> Function() body) async {
  final sw = Stopwatch()..start();
  await body();
  return sw.elapsed;
}

/// Best of [runs], after one warm-up, so one GC pause does not decide it.
Future<Duration> _best(int runs, Future<void> Function() body) async {
  await body();
  Duration? best;
  for (var i = 0; i < runs; i++) {
    final t = await _time(body);
    if (best == null || t < best) best = t;
  }
  return best!;
}

Future<List<String>> _plan(AppDatabase db, String sql, List<Variable<Object>> vars) async {
  final rows = await db.customSelect('EXPLAIN QUERY PLAN $sql', variables: vars).get();
  final details = [for (final r in rows) r.read<String>('detail')];
  _log('plan ${sql.substring(0, 40)}... => ${details.join(' | ')}');
  return details;
}

void main() {
  late AppDatabase db;
  late SeededUsers users;
  late FixedClock clock;
  late List<int> productIds;
  late List<int> customerIds;

  setUpAll(() async {
    db = await createTestDb();
    users = await seedUsers(db);
    clock = testClock();
    final start = DateTime.utc(2025, 12, 1);

    // One transaction for the whole seed.
    await db.transaction(() async {
      await db.batch((b) {
        b.insertAll(db.products, [
          for (var i = 0; i < _productCount; i++)
            ProductsCompanion.insert(
              name: 'Product ${i.toString().padLeft(3, '0')}',
              category: Value('Category ${i % 12}'),
              unit: UnitOfMeasure.values[i % UnitOfMeasure.values.length],
              costPrice: 100 + i,
              sellingPrice: 150 + i,
              currentStock: const StockQty.fromThousandths(100000000), // 100,000 units
              reservedStock: StockQty.zero,
              minStockLevel: const StockQty.fromThousandths(5000),
            ),
        ]);
        b.insertAll(db.customers, [
          for (var i = 0; i < _customerCount; i++)
            CustomersCompanion.insert(
              name: 'Customer $i',
              phone: '+2547${i.toString().padLeft(8, '0')}',
              createdAt: start,
            ),
        ]);
      });
      productIds = (await db.select(db.products).get()).map((p) => p.id).toList();
      customerIds = (await db.select(db.customers).get()).map((c) => c.id).toList();

      // 20,000 sales over a year: every 10th on credit or part paid.
      await db.batch((b) {
        for (var i = 0; i < _saleCount; i++) {
          final when = start.add(Duration(minutes: i * 26));
          final open = i % 10 == 0;
          final total = 1500;
          final paid = open ? (i % 20 == 0 ? 0 : 500) : total;
          b.insert(
            db.sales,
            SalesCompanion.insert(
              saleNumber: 'P-$i',
              customerId: Value(open ? customerIds[i % _customerCount] : null),
              saleDate: when,
              status: paid == 0
                  ? SaleStatus.credit
                  : (paid == total ? SaleStatus.completed : SaleStatus.partial),
              totalAmount: total,
              amountPaid: paid,
              balance: total - paid,
              recordedBy: users.staffId,
              createdAt: when,
            ),
          );
        }
      });
      final saleIds = (await db.customSelect('SELECT id, amount_paid FROM sales ORDER BY id').get());
      await db.batch((b) {
        for (var i = 0; i < saleIds.length; i++) {
          final saleId = saleIds[i].read<int>('id');
          final paid = saleIds[i].read<int>('amount_paid');
          b.insert(
            db.saleItems,
            SaleItemsCompanion.insert(
              saleId: saleId,
              productId: productIds[i % _productCount],
              quantity: StockQty.one,
              unitPrice: 1500,
              originalUnitPrice: 1500,
              unitCostPrice: 1000,
              lineTotal: 1500,
            ),
          );
          if (paid > 0) {
            b.insert(
              db.payments,
              PaymentsCompanion.insert(
                saleId: Value(saleId),
                amount: paid,
                method: i.isEven ? PaymentMethod.cash : PaymentMethod.mpesa,
                mpesaCode: Value(i.isEven ? null : 'PF${i.toString().padLeft(8, '0')}'),
                paymentDate: start.add(Duration(minutes: i * 26)),
                recordedBy: users.staffId,
              ),
            );
          }
        }
      });
    });
    await db.customStatement('ANALYZE');
  });

  tearDownAll(() => db.close());

  test('seed has the expected size', () async {
    Future<int> count(String t) async =>
        (await db.customSelect('SELECT COUNT(*) AS c FROM $t').getSingle()).read<int>('c');
    expect(await count('products'), _productCount);
    expect(await count('sales'), _saleCount);
    expect(await count('sale_items'), _saleCount);
    expect(await count('payments'), greaterThan(18000));
  });

  group('R21.5 latency', () {
    test('POS product query (first emission) is under 500 ms', () async {
      final elapsed = await _best(5, () async {
        final list = await db.productDao.watchProducts().first;
        expect(list, hasLength(_productCount));
      });
      _log('pos_open ${elapsed.inMicroseconds} us');
      expect(elapsed, lessThan(_posOpenLimit), reason: 'POS open took $elapsed');
    });

    test('POS search is under 500 ms', () async {
      final elapsed = await _best(5, () async {
        await db.productDao.watchProducts(query: 'Category 7').first;
      });
      _log('pos_search ${elapsed.inMicroseconds} us');
      expect(elapsed, lessThan(_posOpenLimit));
    });

    test('adding a cart line is under 100 ms', () async {
      final container = ProviderContainer(overrides: [clockProvider.overrideWithValue(clock)]);
      addTearDown(container.dispose);
      final products = await db.productDao.byIds(productIds.take(10));
      final cart = container.read(cartProvider.notifier);
      final elapsed = await _best(5, () async {
        cart.clear();
        for (final p in products) {
          cart.add(p);
        }
      });
      expect(container.read(cartProvider).lines, hasLength(10));
      // Ten adds measured together, each must fit the per-line budget.
      _log('add_10_lines ${elapsed.inMicroseconds} us');
      expect(elapsed, lessThan(_addLineLimit), reason: '10 adds took $elapsed');
    });

    test('a 10-line checkout is under 300 ms', () async {
      final sales = SalesRepository(db, clock);
      final products = await db.productDao.byIds(productIds.skip(20).take(10));
      final total = products.fold<int>(0, (s, p) => s + StockQty.one.priceFor(p.sellingPrice));
      var n = 0;
      final elapsed = await _best(5, () async {
        n++;
        final sale = await sales.checkout(
          CheckoutRequest(
            lines: [for (final p in products) CheckoutLine(productId: p.id, quantity: StockQty.one)],
            tenders: [Tender.cash(total - 100), Tender.mpesa(100, 'CK${n.toString().padLeft(8, '0')}')],
            recordedBy: users.staffId,
          ),
        );
        expect(sale.status, SaleStatus.completed);
      });
      _log('checkout_10_lines ${elapsed.inMicroseconds} us');
      expect(elapsed, lessThan(_checkoutLimit), reason: 'checkout took $elapsed');
    });

    test('FIFO settlement over a customer with many open sales stays fast', () async {
      final customers = CustomerRepository(db, clock);
      final elapsed = await _time(() async {
        await customers.settleDebt(customerIds.first, const Tender.cash(5000), recordedBy: users.staffId);
      });
      _log('fifo_settle ${elapsed.inMicroseconds} us');
      expect(elapsed, lessThan(_checkoutLimit));
    });

    test('a monthly report is under 500 ms', () async {
      final reports = ReportRepository(db);
      final elapsed = await _best(3, () async {
        final r = await reports.monthlyReport(DateTime.utc(2026, 3, 15));
        expect(r.salesCount, greaterThan(1000));
      });
      _log('monthly_report ${elapsed.inMicroseconds} us');
      expect(elapsed, lessThan(_posOpenLimit));
    });
  });

  group('EXPLAIN QUERY PLAN uses indexes', () {
    test('FIFO open sales use the partial index, already in order', () async {
      final plan = await _plan(db, SaleDao.openSalesFifoSql, [Variable<int>(customerIds.first)]);
      expect(plan.join('\n'), contains('USING INDEX idx_sales_open_fifo'), reason: plan.join('\n'));
      expect(plan.any((d) => d.contains('TEMP B-TREE')), isFalse, reason: 'no sort needed');
      expect(plan.any((d) => d.startsWith('SCAN sales')), isFalse);
    });

    test('with bound status parameters the partial FIFO index cannot be used', () async {
      // Why openSalesFifoSql uses literal statuses: SQLite cannot prove a
      // bound `status IN (?, ?)` matches the index's WHERE clause.
      final plan = await _plan(
        db,
        'SELECT * FROM sales WHERE customer_id = ?1 AND status IN (?2, ?3) ORDER BY sale_date, id',
        [Variable<int>(customerIds.first), const Variable<String>('credit'), const Variable<String>('partial')],
      );
      expect(plan.join('\n'), isNot(contains('idx_sales_open_fifo')), reason: plan.join('\n'));
    });

    test('daily report ranges use the date indexes', () async {
      final from = Variable<DateTime>(EatTime.startOfDay(DateTime.utc(2026, 3, 15)));
      final to = Variable<DateTime>(EatTime.endOfDayExclusive(DateTime.utc(2026, 3, 15)));

      final salesPlan = await _plan(db, ReportDao.salesByDaySql, [from, to]);
      expect(salesPlan.join('\n'), contains('idx_sales_sale_date'), reason: salesPlan.join('\n'));
      expect(salesPlan.join('\n'), contains('idx_sale_items_sale'), reason: salesPlan.join('\n'));
      expect(salesPlan.any((d) => d.startsWith('SCAN s') || d.startsWith('SCAN sales')), isFalse);

      final cashPlan = await _plan(db, ReportDao.cashByDaySql, [from, to]);
      expect(cashPlan.join('\n'), contains('idx_payments_payment_date'), reason: cashPlan.join('\n'));
      expect(cashPlan.any((d) => d.startsWith('SCAN payments')), isFalse);
    });

    test('M-Pesa duplicate lookup uses the code index', () async {
      final plan = await _plan(db, PaymentDao.findByMpesaCodeSql, [Variable<String>('PF00000001')]);
      expect(plan.join('\n'), contains('idx_payments_mpesa_code'), reason: plan.join('\n'));
      expect(plan.any((d) => d.startsWith('SCAN payments')), isFalse);
    });

    test('the FIFO query returns the same rows as the definition', () async {
      // Open sales go to customers 0, 10, 20, 30 and 40 (i % 10 == 0).
      final open = await db.saleDao.openSalesForCustomer(customerIds[10]);
      expect(open, isNotEmpty);
      expect(open.every((s) => s.status == SaleStatus.credit || s.status == SaleStatus.partial), isTrue);
      for (var i = 1; i < open.length; i++) {
        final a = open[i - 1];
        final b = open[i];
        expect(
          a.saleDate.isBefore(b.saleDate) || (a.saleDate == b.saleDate && a.id < b.id),
          isTrue,
        );
      }
    });
  });
}
