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
