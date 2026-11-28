import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/customers.dart';

part 'customer_dao.g.dart';

@DriftAccessor(tables: [Customers])
class CustomerDao extends DatabaseAccessor<AppDatabase>
    with _$CustomerDaoMixin {
  CustomerDao(super.attachedDatabase);

  Future<Customer?> byId(int id) =>
      (select(customers)..where((c) => c.id.equals(id))).getSingleOrNull();

  Future<List<Customer>> byPhone(String phone) =>
      (select(customers)..where((c) => c.phone.equals(phone))).get();

  Future<int> insertCustomer(CustomersCompanion customer) =>
      into(customers).insert(customer);

  Future<void> updateCustomer(int id, CustomersCompanion changes) =>
      (update(customers)..where((c) => c.id.equals(id))).write(changes);

  Stream<Customer?> watchById(int id) =>
      (select(customers)..where((c) => c.id.equals(id))).watchSingleOrNull();

  /// Customers with their outstanding receivable: the sum of `balance` over
  /// credit and partial sales (R10.4). With [withDebtOnly], only customers
  /// who owe money, highest balance first (R10.5); otherwise by name.
  Stream<List<(Customer, int)>> watchWithBalances({
    String query = '',
    bool withDebtOnly = false,
    int limit = 200,
  }) {
    final q = query.trim();
    final where = <String>[];
    final variables = <Variable<Object>>[];
    if (q.isNotEmpty) {
      where.add(r"(c.name LIKE ?1 ESCAPE '\' OR c.phone LIKE ?1 ESCAPE '\')");
      variables.add(Variable<String>('%${_escapeLike(q)}%'));
    }
    final having = withDebtOnly ? 'HAVING outstanding > 0' : '';
    final order = withDebtOnly
        ? 'outstanding DESC, c.name COLLATE NOCASE'
        : 'c.name COLLATE NOCASE';
    variables.add(Variable<int>(limit));
    final limitIndex = variables.length;
    return customSelect(
      'SELECT c.*, COALESCE(SUM(CASE WHEN s.status IN (\'credit\',\'partial\') '
      'THEN s.balance END), 0) AS outstanding '
      'FROM customers c LEFT JOIN sales s ON s.customer_id = c.id '
      '${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} '
      'GROUP BY c.id $having ORDER BY $order LIMIT ?$limitIndex',
      variables: variables,
      readsFrom: {customers, attachedDatabase.sales},
    ).watch().map(
      (rows) => [
        for (final row in rows) (customers.map(row.data), row.read<int>('outstanding')),
      ],
    );
  }

  /// Customers whose name or phone contains [query], ordered by name.
  Stream<List<Customer>> watchCustomers({String query = '', int limit = 100}) {
    final q = query.trim();
    final statement = select(customers);
    if (q.isNotEmpty) {
      final pattern = '%${_escapeLike(q)}%';
      statement.where(
        (c) =>
            c.name.like(pattern, escapeChar: r'\') |
            c.phone.like(pattern, escapeChar: r'\'),
      );
    }
    statement
      ..orderBy([(c) => OrderingTerm(expression: c.name.collate(Collate.noCase))])
      ..limit(limit);
    return statement.watch();
  }

  static String _escapeLike(String input) => input
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');
}
