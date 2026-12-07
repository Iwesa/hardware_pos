import 'package:drift/drift.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/eat_clock.dart';
import '../../features/auth/owner_approval.dart';
import '../database/app_database.dart';
import '../database/daos/expense_dao.dart';
import '../database/schema_sql.dart';

/// Shop expenses (schema v2). Anyone signed in can log an expense; adding a
/// category, editing and voiding need a single-use Owner approval, which is
/// spent only after the change commits.
class ExpenseRepository {
  ExpenseRepository(this._db, this._clock);

  final AppDatabase _db;
  final Clock _clock;

  static const int categoryNameMaxLength = 40;
  static const int noteMaxLength = 200;

  // --- Categories ---------------------------------------------------------------

  Stream<List<ExpenseCategory>> watchCategories() => _db.expenseDao.watchCategories();

  /// Adds a custom category. The name is trimmed and must not match an
  /// existing one in any letter case.
  Future<int> createCategory(String name, {required OwnerApproval approval}) async {
    final clean = name.trim();
    if (clean.isEmpty || clean.length > categoryNameMaxLength) {
      throw const ValidationException('name', AppStrings.expenseCategoryNameRule);
    }
    approval.verify(OwnerAction.addExpenseCategory, _clock.now());
    final id = await _db.transaction(() async {
      if (await _db.expenseDao.categoryByName(clean) != null) {
        throw const ValidationException('name', AppStrings.expenseCategoryTaken);
      }
      return _db.expenseDao.insertCategory(
        ExpenseCategoriesCompanion.insert(name: clean, createdAt: _clock.now()),
      );
    });
    approval.consume(OwnerAction.addExpenseCategory, _clock.now());
    return id;
  }

  // --- Expenses -------------------------------------------------------------------

  /// Expenses dated in `[from, to)`, newest first, with category and user names.
  Stream<List<ExpenseRow>> watchExpenses({
    required DateTime from,
    required DateTime to,
    int? categoryId,
    bool includeVoided = false,
  }) => _db.expenseDao.watchExpenses(
    from: from,
    to: to,
    categoryId: categoryId,
    includeVoided: includeVoided,
  );

  Future<int> createExpense({
    required int categoryId,
    required int amount,
    required PaymentMethod paymentMethod,
    String note = '',
    required DateTime expenseDate,
    required int recordedBy,
  }) {
    return _db.transaction(() async {
      final now = _clock.now();
      final cleanNote = await _validate(
        categoryId: categoryId,
        amount: amount,
        note: note,
        expenseDate: expenseDate,
        now: now,
      );
      return _db.expenseDao.insertExpense(
        ExpensesCompanion.insert(
          categoryId: categoryId,
          amount: amount,
          paymentMethod: paymentMethod,
          note: Value(cleanNote),
          expenseDate: expenseDate.toUtc(),
          recordedBy: recordedBy,
          createdAt: now,
          updatedAt: now,
        ),
      );
    });
  }

  /// Replaces every editable field of an active expense. Owner only.
  Future<void> updateExpense(
    int expenseId, {
    required int categoryId,
    required int amount,
    required PaymentMethod paymentMethod,
    String note = '',
    required DateTime expenseDate,
    required OwnerApproval approval,
  }) async {
    approval.verify(OwnerAction.editExpense, _clock.now());
    await _db.transaction(() async {
      final now = _clock.now();
      await _requireActive(expenseId, ExpenseStatus.active.name);
      final cleanNote = await _validate(
        categoryId: categoryId,
        amount: amount,
        note: note,
        expenseDate: expenseDate,
        now: now,
      );
      await _db.expenseDao.updateExpense(
        expenseId,
        ExpensesCompanion(
          categoryId: Value(categoryId),
          amount: Value(amount),
          paymentMethod: Value(paymentMethod),
          note: Value(cleanNote),
          expenseDate: Value(expenseDate.toUtc()),
          updatedAt: Value(now),
        ),
      );
    });
    approval.consume(OwnerAction.editExpense, _clock.now());
  }

  /// Marks an active expense as voided by the approving Owner. It stays as
  /// history but no longer counts in cash flow or profit.
  Future<void> voidExpense(int expenseId, {required OwnerApproval approval}) async {
    approval.verify(OwnerAction.voidExpense, _clock.now());
    await _db.transaction(() async {
      final now = _clock.now();
      await _requireActive(expenseId, ExpenseStatus.voided.name);
      await _db.expenseDao.updateExpense(
        expenseId,
        ExpensesCompanion(
          status: const Value(ExpenseStatus.voided),
          voidedBy: Value(approval.ownerId),
          voidedAt: Value(now),
          updatedAt: Value(now),
        ),
      );
    });
    approval.consume(OwnerAction.voidExpense, _clock.now());
  }

  // --- Helpers --------------------------------------------------------------------

  Future<Expense> _requireActive(int id, String target) async {
    final expense = await _db.expenseDao.byId(id);
    if (expense == null) throw NotFoundException(AppStrings.entityExpense, id);
    if (expense.status != ExpenseStatus.active) {
      throw InvalidStateTransitionException(
        entity: AppStrings.entityExpense,
        from: expense.status.name,
        to: target,
      );
    }
    return expense;
  }

  /// Returns the trimmed note. Throws [ValidationException] or
  /// [NotFoundException].
  Future<String> _validate({
    required int categoryId,
    required int amount,
    required String note,
    required DateTime expenseDate,
    required DateTime now,
  }) async {
    if (amount <= 0) {
      throw const ValidationException('amount', AppStrings.expenseAmountRule);
    }
    // Backdating is allowed; a date after today (EAT) is not.
    if (!expenseDate.toUtc().isBefore(EatTime.endOfDayExclusive(now))) {
      throw const ValidationException('expense_date', AppStrings.expenseFutureDateRule);
    }
    final category = await _db.expenseDao.categoryById(categoryId);
    if (category == null) throw NotFoundException(AppStrings.entityExpenseCategory, categoryId);
    final clean = note.trim();
    if (clean.length > noteMaxLength) {
      throw const ValidationException('note', AppStrings.expenseNoteTooLong);
    }
    if (requiresNote(category) && clean.isEmpty) {
      throw const ValidationException('note', AppStrings.expenseNoteRequired);
    }
    return clean;
  }

  /// The default "Other" category needs a note saying what the money was for.
  static bool requiresNote(ExpenseCategory category) =>
      category.isDefault && category.name.toLowerCase() == SchemaSql.otherCategory.toLowerCase();
}
