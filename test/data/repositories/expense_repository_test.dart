import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/schema_sql.dart';
import 'package:hardware_pos/data/repositories/expense_repository.dart';
import 'package:hardware_pos/data/services/restore_service.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/test_db.dart';

Matcher _unauthorized(UnauthorizedReason reason) =>
    isA<UnauthorizedPinException>().having((e) => e.reason, 'reason', reason);

void main() {
  late AppDatabase db;
  late FixedClock clock; // 2026-11-28 12:00 EAT
  late ExpenseRepository repo;
  late SeededUsers users;
  late Map<String, int> cat;

  setUp(() async {
    db = await createTestDb();
    clock = testClock();
    repo = ExpenseRepository(db, clock);
    users = await seedUsers(db);
    cat = {for (final c in await repo.watchCategories().first) c.name: c.id};
  });

  tearDown(() => db.close());

  OwnerApproval approval(OwnerAction action) =>
      fakeOwnerApproval(action, ownerId: users.ownerId, now: clock.now());

  Future<int> log({
    String category = 'Transport',
    int amount = 300,
    PaymentMethod method = PaymentMethod.cash,
    String note = '',
    DateTime? at,
    int? by,
  }) => repo.createExpense(
    categoryId: cat[category]!,
    amount: amount,
    paymentMethod: method,
    note: note,
    expenseDate: at ?? clock.now(),
    recordedBy: by ?? users.staffId,
  );

  Future<Expense> expense(int id) async => (await db.expenseDao.byId(id))!;

  final today = (from: EatTime.startOfDay(testNow), to: EatTime.endOfDayExclusive(testNow));

  group('categories', () {
    test('the five defaults are seeded in order and marked default', () async {
      final list = await repo.watchCategories().first;
      expect(list.map((c) => c.name), SchemaSql.defaultExpenseCategories);
      expect(list.every((c) => c.isDefault), isTrue);
    });

    test('a custom category is trimmed, added after the defaults and spends the approval', () async {
      final a = approval(OwnerAction.addExpenseCategory);
      final id = await repo.createCategory('  Rent  ', approval: a);
      expect(a.isUsed, isTrue);
      final list = await repo.watchCategories().first;
      expect(list.last.id, id);
      expect(list.last.name, 'Rent');
      expect(list.last.isDefault, isFalse);
    });

    test('duplicates are refused in any letter case, without spending the approval', () async {
      for (final name in ['transport', 'OTHER', ' Food ']) {
        final a = approval(OwnerAction.addExpenseCategory);
        await expectLater(
          repo.createCategory(name, approval: a),
          throwsA(isA<ValidationException>().having((e) => e.message, 'message', contains('already exists'))),
        );
        expect(a.isUsed, isFalse, reason: name);
      }
      expect(await repo.watchCategories().first, hasLength(5));
    });

    test('the unique index also blocks a case-only duplicate written directly', () async {
      await expectLater(
        db.customStatement(
          "INSERT INTO expense_categories (name, is_default, created_at) VALUES ('TRANSPORT', 0, 0)",
        ),
        throwsA(anything),
      );
    });

    test('needs an addExpenseCategory approval and a valid name', () async {
      await expectLater(
        repo.createCategory('Rent', approval: approval(OwnerAction.voidExpense)),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      for (final bad in ['', '   ', 'x' * 41]) {
        await expectLater(
          repo.createCategory(bad, approval: approval(OwnerAction.addExpenseCategory)),
          throwsA(isA<ValidationException>()),
        );
      }
    });
  });

  group('createExpense', () {
    test('stores the expense with its recorder, active, dated as given', () async {
      final id = await log(amount: 450, method: PaymentMethod.mpesa, note: '  boda to supplier ');
      final e = await expense(id);
      expect(e.amount, 450);
      expect(e.paymentMethod, PaymentMethod.mpesa);
      expect(e.note, 'boda to supplier');
      expect(e.status, ExpenseStatus.active);
      expect(e.recordedBy, users.staffId);
      expect(e.voidedBy, isNull);
      expect(e.expenseDate.toUtc(), clock.now());
    });

    test('the amount must be above zero', () async {
      for (final amount in [0, -100]) {
        await expectLater(log(amount: amount), throwsA(isA<ValidationException>()));
      }
      await expectLater(
        db.customStatement(
          'INSERT INTO expenses (category_id, amount, payment_method, expense_date, recorded_by, created_at, updated_at) '
          "VALUES (?, 0, 'cash', 0, ?, 0, 0)",
          [cat['Food'], users.staffId],
        ),
        throwsA(anything),
        reason: 'CHECK (amount > 0)',
      );
    });

    test('"Other" needs a note; other categories do not', () async {
      await expectLater(log(category: 'Other'), throwsA(isA<ValidationException>()));
      await expectLater(log(category: 'Other', note: '   '), throwsA(isA<ValidationException>()));
      expect(await log(category: 'Other', note: 'Padlock for store'), isPositive);
      expect(await log(category: 'Food'), isPositive);
    });

    test('backdating is allowed; any time after today (EAT) is refused', () async {
      expect(await log(at: DateTime.utc(2026, 10, 1, 9)), isPositive);
      // 23:59 EAT on the 28th is still today.
      expect(await log(at: DateTime.utc(2026, 11, 28, 20, 59)), isPositive);
      // 00:00 EAT on the 29th is tomorrow.
      await expectLater(
        log(at: DateTime.utc(2026, 11, 28, 21)),
        throwsA(isA<ValidationException>().having((e) => e.field, 'field', 'expense_date')),
      );
    });

    test('an unknown category is refused', () async {
      await expectLater(
        repo.createExpense(
          categoryId: 999,
          amount: 10,
          paymentMethod: PaymentMethod.cash,
          expenseDate: clock.now(),
          recordedBy: users.staffId,
        ),
        throwsA(isA<NotFoundException>()),
      );
    });
  });

  group('watchExpenses', () {
    test('newest first by date then id, with category and recorder names', () async {
      final older = await log(at: clock.now().subtract(const Duration(hours: 2)));
      final a = await log(category: 'Food');
      final b = await log(category: 'Electricity', by: users.ownerId);
      final rows = await repo.watchExpenses(from: today.from, to: today.to).first;
      expect(rows.map((r) => r.expense.id), [b, a, older]);
      expect(rows.first.categoryName, 'Electricity');
      expect(rows.first.recordedByName, 'Owner');
      expect(rows.last.recordedByName, 'Staff');
    });

    test('filters by category and period, and hides voided unless asked', () async {
      final food = await log(category: 'Food');
      await log(category: 'Transport');
      await log(category: 'Food', at: DateTime.utc(2026, 11, 1, 9)); // outside today
      await repo.voidExpense(food, approval: approval(OwnerAction.voidExpense));

      final todayFood = repo.watchExpenses(from: today.from, to: today.to, categoryId: cat['Food']);
      expect(await todayFood.first, isEmpty);
      final withVoided = await repo
          .watchExpenses(from: today.from, to: today.to, categoryId: cat['Food'], includeVoided: true)
          .first;
      expect(withVoided.single.expense.id, food);
      expect(withVoided.single.voidedByName, 'Owner');
      expect(await repo.watchExpenses(from: today.from, to: today.to).first, hasLength(1));
    });
  });

  group('updateExpense (Owner PIN)', () {
    test('changes every field and spends the approval', () async {
      final id = await log();
      clock.advance(const Duration(minutes: 5));
      final a = approval(OwnerAction.editExpense);
      await repo.updateExpense(
        id,
        categoryId: cat['Other']!,
        amount: 999,
        paymentMethod: PaymentMethod.mpesa,
        note: 'Corrected',
        expenseDate: DateTime.utc(2026, 11, 27, 9),
        approval: a,
      );
      expect(a.isUsed, isTrue);
      final e = await expense(id);
      expect((e.categoryId, e.amount, e.paymentMethod, e.note), (cat['Other'], 999, PaymentMethod.mpesa, 'Corrected'));
      expect(e.expenseDate.toUtc(), DateTime.utc(2026, 11, 27, 9));
      expect(e.updatedAt.toUtc(), clock.now());
      expect(e.recordedBy, users.staffId, reason: 'who recorded it does not change');
    });

    test('a wrong approval or a failed validation changes nothing and keeps the approval', () async {
      final id = await log(amount: 300);
      await expectLater(
        repo.updateExpense(
          id,
          categoryId: cat['Food']!,
          amount: 1,
          paymentMethod: PaymentMethod.cash,
          expenseDate: clock.now(),
          approval: approval(OwnerAction.voidExpense),
        ),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      final a = approval(OwnerAction.editExpense);
      await expectLater(
        repo.updateExpense(
          id,
          categoryId: cat['Other']!,
          amount: 300,
          paymentMethod: PaymentMethod.cash,
          expenseDate: clock.now(),
          approval: a,
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(a.isUsed, isFalse);
      expect((await expense(id)).amount, 300);
    });

    test('a voided expense cannot be edited', () async {
      final id = await log();
      await repo.voidExpense(id, approval: approval(OwnerAction.voidExpense));
      await expectLater(
        repo.updateExpense(
          id,
          categoryId: cat['Food']!,
          amount: 5,
          paymentMethod: PaymentMethod.cash,
          expenseDate: clock.now(),
          approval: approval(OwnerAction.editExpense),
        ),
        throwsA(isA<InvalidStateTransitionException>()),
      );
    });
  });

  group('voidExpense (Owner PIN)', () {
    test('marks it voided by the approving Owner and spends the approval', () async {
      final id = await log();
      clock.advance(const Duration(minutes: 1));
      final a = approval(OwnerAction.voidExpense);
      await repo.voidExpense(id, approval: a);
      expect(a.isUsed, isTrue);
      final e = await expense(id);
      expect(e.status, ExpenseStatus.voided);
      expect(e.voidedBy, users.ownerId);
      expect(e.voidedAt!.toUtc(), clock.now());
    });

    test('voiding twice is refused and the second approval is kept', () async {
      final id = await log();
      await repo.voidExpense(id, approval: approval(OwnerAction.voidExpense));
      final second = approval(OwnerAction.voidExpense);
      await expectLater(repo.voidExpense(id, approval: second), throwsA(isA<InvalidStateTransitionException>()));
      expect(second.isUsed, isFalse);
    });

    test('needs a voidExpense approval; expired and reused approvals are refused', () async {
      final id = await log();
      await expectLater(
        repo.voidExpense(id, approval: approval(OwnerAction.editExpense)),
        throwsA(_unauthorized(UnauthorizedReason.wrongActionApproval)),
      );
      final stale = fakeOwnerApproval(OwnerAction.voidExpense, now: clock.now().subtract(const Duration(minutes: 2)));
      await expectLater(
        repo.voidExpense(id, approval: stale),
        throwsA(_unauthorized(UnauthorizedReason.expiredApproval)),
      );
      expect((await expense(id)).status, ExpenseStatus.active);
    });

    test('expenses can never be deleted', () async {
      final id = await log();
      await expectLater(db.customStatement('DELETE FROM expenses WHERE id = ?', [id]), throwsA(anything));
      expect(await db.expenseDao.byId(id), isNotNull);
    });

    test('a voided row must name who voided it and when', () async {
      final id = await log();
      await expectLater(
        db.customStatement("UPDATE expenses SET status = 'voided' WHERE id = ?", [id]),
        throwsA(anything),
      );
    });
  });

  group('schema v1 to v2 migration', () {
    late Directory dir;

    setUp(() async => dir = await Directory.systemTemp.createTemp('hpos_migration'));
    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    /// A file that looks exactly like a v1 database with shop data.
    Future<File> makeV1(String name, {int userVersion = 1}) async {
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      // Without this every statement waits on a disk flush (about 17 s on Windows).
      final v2 = AppDatabase(
        NativeDatabase(file, setup: (raw) => raw.execute('PRAGMA synchronous = OFF')),
      );
      final owner = await seedUsers(v2);
      await insertProduct(v2, name: 'Cement', current: StockQty.tryParse('7')!);
      await v2.into(v2.customers).insert(
        CustomersCompanion.insert(name: 'Wanjiru', phone: '+254712345678', createdAt: testNow),
      );
      expect(owner.ownerId, isPositive);
      for (final s in [
        // Schema v3 objects, so the file is what a v1 release wrote.
        'ALTER TABLE sale_items DROP COLUMN original_unit_price',
        'ALTER TABLE app_settings DROP COLUMN owner_recovery_code_hash',
        'ALTER TABLE app_settings DROP COLUMN owner_recovery_code_salt',
        'DROP TABLE audit_log',
        'DROP TRIGGER trg_expenses_no_delete',
        'DROP INDEX idx_expenses_date_status',
        'DROP INDEX ux_expense_categories_name',
        'DROP TABLE expenses',
        'DROP TABLE expense_categories',
        'PRAGMA user_version = $userVersion',
      ]) {
        await v2.customStatement(s);
      }
      await v2.close();
      return file;
    }

    Future<int> userVersion(AppDatabase db) async =>
        (await db.customSelect('PRAGMA user_version').getSingle()).data.values.first as int;

    test('upgrades a v1 file in place: data kept, expense tables, index and defaults added', () async {
      final file = await makeV1('v1.sqlite');
      final upgraded = AppDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);

      final names = (await upgraded.select(upgraded.products).get()).map((p) => p.name);
      expect(names, ['Cement']);
      expect((await upgraded.select(upgraded.products).getSingle()).currentStock.format(), '7');
      expect(await upgraded.select(upgraded.customers).get(), hasLength(1));
      expect(await upgraded.select(upgraded.shopUsers).get(), hasLength(2));
      expect(await userVersion(upgraded), AppDatabase.currentSchemaVersion);

      final cats = await upgraded.expenseDao.watchCategories().first;
      expect(cats.map((c) => c.name), SchemaSql.defaultExpenseCategories);
      final objects = (await upgraded
              .customSelect("SELECT name FROM sqlite_master WHERE type IN ('index','trigger')")
              .get())
          .map((r) => r.read<String>('name'))
          .toSet();
      expect(objects, containsAll([...SchemaSql.v2IndexNames, ...SchemaSql.v2TriggerNames]));

      // And it works.
      final r = ExpenseRepository(upgraded, clock);
      final users = await upgraded.select(upgraded.shopUsers).get();
      final id = await r.createExpense(
        categoryId: cats.first.id,
        amount: 100,
        paymentMethod: PaymentMethod.cash,
        expenseDate: clock.now(),
        recordedBy: users.first.id,
      );
      expect(id, isPositive);
    });

    test('reopening an upgraded file does not seed the defaults twice', () async {
      final file = await makeV1('twice.sqlite');
      final first = AppDatabase(NativeDatabase(file));
      await first.expenseDao.watchCategories().first;
      await first.close();
      final second = AppDatabase(NativeDatabase(file));
      addTearDown(second.close);
      expect(await second.expenseDao.watchCategories().first, hasLength(5));
    });

    test('a v1 backup passes restore validation; v2 backups must have the expense tables', () async {
      final v1 = await makeV1('backup_v1.sqlite');
      final service = RestoreService(
        databasePath: '${dir.path}${Platform.pathSeparator}live.sqlite',
        workDir: () async => dir,
        snapshotDir: () async => dir,
        clock: clock,
        liveDb: () => db,
        reopen: () async => db,
      );
      final candidate = await service.validate(v1);
      expect(candidate.productCount, 1);

      // A file claiming v2 without the expense tables is refused.
      final broken = await makeV1('claims_v2.sqlite', userVersion: 2);
      await expectLater(
        service.validate(broken),
        throwsA(isA<BackupIntegrityException>().having((e) => e.reason, 'reason', contains('expenses'))),
      );
    });
  });
}
