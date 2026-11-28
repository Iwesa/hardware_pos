import 'package:drift/drift.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/mpesa_code.dart';
import '../../core/utils/phone.dart';
import '../../core/utils/sale_status.dart';
import '../database/app_database.dart';
import 'customer_models.dart';
import 'payment_support.dart';
import 'sales_models.dart';

/// Customer profiles, balances and FIFO debt settlement (R10, R14).
class CustomerRepository {
  CustomerRepository(this._db, this._clock) : _payments = PaymentSupport(_db);

  final AppDatabase _db;
  final Clock _clock;
  final PaymentSupport _payments;

  // --- Profiles -------------------------------------------------------------

  /// Creates a customer with a normalized `+254...` phone (R10.2).
  Future<int> createCustomer({
    required String name,
    required String phone,
    String? notes,
  }) async {
    final (cleanName, normalized, cleanNotes) = _validate(name, phone, notes);
    return _db.transaction(
      () => _db.customerDao.insertCustomer(
        CustomersCompanion.insert(
          name: cleanName,
          phone: normalized,
          notes: Value(cleanNotes),
          createdAt: _clock.now(),
        ),
      ),
    );
  }

  Future<void> updateCustomer(
    int id, {
    required String name,
    required String phone,
    String? notes,
  }) async {
    final (cleanName, normalized, cleanNotes) = _validate(name, phone, notes);
    await _db.transaction(() async {
      if (await _db.customerDao.byId(id) == null) {
        throw NotFoundException(AppStrings.entityCustomer, id);
      }
      await _db.customerDao.updateCustomer(
        id,
        CustomersCompanion(
          name: Value(cleanName),
          phone: Value(normalized),
          notes: Value(cleanNotes),
        ),
      );
    });
  }

  /// Other customers already using this number, for the duplicate warning
  /// (R10.3). Empty when the number is invalid or unused.
  Future<List<Customer>> customersWithPhone(String phone, {int? excludeId}) async {
    final normalized = KenyanPhone.normalize(phone);
    if (normalized == null) return const [];
    final matches = await _db.customerDao.byPhone(normalized);
    return [for (final c in matches) if (c.id != excludeId) c];
  }

  Stream<List<Customer>> watchCustomers({String query = ''}) =>
      _db.customerDao.watchCustomers(query: query);

  Stream<Customer?> watchCustomer(int id) => _db.customerDao.watchById(id);

  /// Customers with outstanding receivables (R10.4, R10.5).
  Stream<List<CustomerBalance>> watchWithBalances({String query = '', bool withDebtOnly = false}) =>
      _db.customerDao
          .watchWithBalances(query: query, withDebtOnly: withDebtOnly)
          .map((rows) => [
                for (final (customer, outstanding) in rows)
                  CustomerBalance(customer: customer, outstanding: outstanding),
              ]);

  /// Open credit and partial sales, oldest first (`sale_date`, then `id`).
  /// Cancelled sales are never included (R14.10).
  Future<List<Sale>> openSalesFifo(int customerId) =>
      _db.saleDao.openSalesForCustomer(customerId);

  Stream<List<Sale>> watchOpenSalesFifo(int customerId) =>
      _db.saleDao.watchOpenSalesForCustomer(customerId);

  Stream<List<Payment>> watchPayments(int customerId) =>
      _db.paymentDao.watchForCustomer(customerId);

  // --- FIFO settlement (R14) -------------------------------------------------

  /// Applies one lump-sum [tender] to the customer's open sales, oldest first,
  /// in a single transaction. Each allocation is its own `Payment` row with
  /// `is_bulk_settlement = 1`, sharing the tender's M-Pesa code.
  ///
  /// Throws [OverpaymentException] when the amount is more than the customer
  /// owes (no customer credit is created), and [DuplicateMpesaCodeException]
  /// when the code already exists on any payment, bulk or not.
  Future<SettlementResult> settleDebt(
    int customerId,
    Tender tender, {
    required int recordedBy,
  }) async {
    if (tender.amount <= 0) {
      throw const ValidationException('amount', AppStrings.tenderAmountRule);
    }
    // Normalize and validate before touching the database (R9.1 to R9.4).
    String? code;
    if (tender.method == PaymentMethod.mpesa) {
      code = MpesaCode.validate(tender.mpesaCode ?? '', manualOverride: tender.mpesaOverride);
    } else if (tender.mpesaCode != null && tender.mpesaCode!.trim().isNotEmpty) {
      throw const ValidationException('mpesa_code', AppStrings.cashNoCodeRule);
    }

    return PaymentSupport.translateDbErrors(
      codeHint: () => code ?? '',
      () => _db.transaction(() async {
        final now = _clock.now();
        if (await _db.customerDao.byId(customerId) == null) {
          throw NotFoundException(AppStrings.entityCustomer, customerId);
        }

        final open = await _db.saleDao.openSalesForCustomer(customerId);
        final outstanding = open.fold<int>(0, (sum, s) => sum + s.balance);
        if (tender.amount > outstanding) {
          throw OverpaymentException(outstanding: outstanding, attempted: tender.amount);
        }

        // No `is_bulk_settlement` filter: a code used anywhere before, by a
        // sale, a deposit or another settlement, is rejected (R14.6). Rows of
        // this settlement share the code because the unique index only
        // covers `is_bulk_settlement = 0` (R14.7).
        if (code != null) await _payments.ensureCodeUnused(code);

        final allocations = <Allocation>[];
        for (final (:sale, :amount) in allocateFifo(open, tender.amount)) {
          await _payments.insertTender(
            Tender(method: tender.method, amount: amount, mpesaCode: code),
            saleId: sale.id,
            isBulkSettlement: true,
            now: now,
            recordedBy: recordedBy,
          );
          final paid = sale.amountPaid + amount;
          final status = SaleStatusCalculator.fromAmounts(sale.totalAmount, paid);
          await _db.saleDao.updateSale(
            sale.id,
            SalesCompanion(
              amountPaid: Value(paid),
              balance: Value(sale.totalAmount - paid),
              status: Value(status),
            ),
          );
          allocations.add(
            Allocation(
              saleId: sale.id,
              saleNumber: sale.saleNumber,
              amount: amount,
              newBalance: sale.totalAmount - paid,
              newStatus: status,
            ),
          );
        }
        return SettlementResult(
          allocations: allocations,
          remainingOutstanding: outstanding - tender.amount,
        );
      }),
    );
  }

  // --- Helpers --------------------------------------------------------------

  static (String, String, String?) _validate(String name, String phone, String? notes) {
    final cleanName = name.trim();
    if (cleanName.isEmpty || cleanName.length > Validation.customerNameMaxLength) {
      throw const ValidationException('name', AppStrings.customerNameRule);
    }
    final normalized = KenyanPhone.normalize(phone);
    if (normalized == null) {
      throw const ValidationException('phone', AppStrings.phoneRule);
    }
    final cleanNotes = notes?.trim();
    return (cleanName, normalized, cleanNotes == null || cleanNotes.isEmpty ? null : cleanNotes);
  }
}
