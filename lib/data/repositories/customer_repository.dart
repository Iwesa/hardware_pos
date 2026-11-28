import 'package:drift/drift.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/phone.dart';
import '../database/app_database.dart';

/// Customer profiles (R10). Phase 3 needs creation for credit sales; debt
/// settlement (FIFO) is added in Phase 4.
class CustomerRepository {
  CustomerRepository(this._db, this._clock);

  final AppDatabase _db;
  final Clock _clock;

  /// Creates a customer with a normalized `+254...` phone (R10.2).
  Future<int> createCustomer({
    required String name,
    required String phone,
    String? notes,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty || cleanName.length > Validation.customerNameMaxLength) {
      throw const ValidationException('name', AppStrings.customerNameRule);
    }
    final normalized = KenyanPhone.normalize(phone);
    if (normalized == null) {
      throw const ValidationException('phone', AppStrings.phoneRule);
    }
    final cleanNotes = notes?.trim();
    return _db.transaction(
      () => _db.customerDao.insertCustomer(
        CustomersCompanion.insert(
          name: cleanName,
          phone: normalized,
          notes: Value(cleanNotes == null || cleanNotes.isEmpty ? null : cleanNotes),
          createdAt: _clock.now(),
        ),
      ),
    );
  }

  /// Other customers already using this number, for the duplicate warning
  /// (R10.3). Empty when the number is invalid or unused.
  Future<List<Customer>> customersWithPhone(String phone) async {
    final normalized = KenyanPhone.normalize(phone);
    if (normalized == null) return const [];
    return _db.customerDao.byPhone(normalized);
  }

  Stream<List<Customer>> watchCustomers({String query = ''}) =>
      _db.customerDao.watchCustomers(query: query);
}
