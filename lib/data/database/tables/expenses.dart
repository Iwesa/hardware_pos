import 'package:drift/drift.dart';

import '../../../core/constants/domain_enums.dart';
import 'shop_users.dart';

/// Expense categories (schema v2). Names are unique case-insensitively
/// (`ux_expense_categories_name`). Defaults are seeded on create and upgrade.
class ExpenseCategories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 40)();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  List<String> get customConstraints => ['CHECK (length(trim(name)) > 0)'];
}

/// Money paid out of the shop (schema v2). Never deleted: a mistake is
/// voided by the Owner and stays as history.
class Expenses extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get categoryId =>
      integer().references(ExpenseCategories, #id, onDelete: KeyAction.restrict)();

  /// Whole KES.
  IntColumn get amount => integer()();
  TextColumn get paymentMethod => textEnum<PaymentMethod>()();
  TextColumn get note => text().withDefault(const Constant(''))();
  DateTimeColumn get expenseDate => dateTime()();
  IntColumn get recordedBy =>
      integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  TextColumn get status => textEnum<ExpenseStatus>().withDefault(const Constant('active'))();
  IntColumn get voidedBy => integer().nullable().references(
    ShopUsers,
    #id,
    onDelete: KeyAction.restrict,
  )();
  DateTimeColumn get voidedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  List<String> get customConstraints => [
    'CHECK (amount > 0)',
    "CHECK (payment_method IN ('cash','mpesa'))",
    "CHECK (status IN ('active','voided'))",
    "CHECK ((status = 'active' AND voided_by IS NULL AND voided_at IS NULL)"
        " OR (status = 'voided' AND voided_by IS NOT NULL AND voided_at IS NOT NULL))",
  ];
}
