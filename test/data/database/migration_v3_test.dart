// File-backed SQLite is slow on some Windows machines (antivirus scans).
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/audit_dao.dart';
import 'package:hardware_pos/data/database/schema_sql.dart';
import 'package:hardware_pos/data/services/sqlite_probe.dart';

import '../../helpers/legacy_db.dart';
import '../../helpers/test_db.dart';

/// Writes a current-schema file with one sale, two lines, a product and the
/// two users, then rewinds it to [version].
Future<File> _legacyFile(Directory dir, int version) async {
  final file = File('${dir.path}${Platform.pathSeparator}shop_v$version.sqlite');
  final db = openFileDb(file.path);
  final users = await seedUsers(db);
  final cement = await insertProduct(db);
  final nails = await insertProduct(db, name: 'Nails');
  final sale = await insertSale(db, recordedBy: users.ownerId, total: 1450, paid: 1450);
  await db.customStatement(
    'INSERT INTO sale_items (sale_id, product_id, quantity, unit_price, '
    'original_unit_price, unit_cost_price, line_total) VALUES '
    '(?, ?, 2000, 700, 700, 600, 1400), (?, ?, 1000, 50, 50, 30, 50)',
    [sale, cement, sale, nails],
  );
  await db.settingsDao.put('shop_name', 'Mwangi Hardware');
  await db.close();
  await downgradeTo(file, version);
  return file;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('hpos_migration_v3'));
  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Windows can keep a handle for a moment; the OS cleans the temp folder.
    }
  });

  test('schemaVersion is 3', () {
    expect(AppDatabase.currentSchemaVersion, 3);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(db.schemaVersion, 3);
  });

  test('a fresh database has the v3 columns and the audit_log table', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    for (final entry in SchemaSql.v3Columns.entries) {
      expect(await columnsOf(db, entry.key), containsAll(entry.value), reason: entry.key);
    }
    expect(await columnsOf(db, 'audit_log'), containsAll(['id', 'action', 'entity_type', 'entity_id', 'recorded_by', 'created_at']));
  });

  for (final version in [1, 2]) {
    group('upgrade from v$version', () {
      late File file;

      setUp(() async => file = await _legacyFile(dir, version));

      test('the legacy file really lacks the v3 columns', () async {
        final probe = await probeSqliteFile(file);
        expect(probe.userVersion, version);
        expect(probe.columns['sale_items'], isNot(contains('original_unit_price')));
        expect(probe.columns['app_settings'], isNot(contains('owner_recovery_code_hash')));
        expect(probe.tables, isNot(contains('audit_log')));
      });

      test('adds the columns, backfills original_unit_price and keeps the data', () async {
        final db = openFileDb(file.path);
        addTearDown(db.close);

        final items = await db.customSelect(
          'SELECT unit_price, original_unit_price, line_total FROM sale_items ORDER BY id',
        ).get();
        expect(items.map((r) => r.read<int>('unit_price')), [700, 50]);
        expect(items.map((r) => r.read<int>('original_unit_price')), [700, 50],
            reason: 'backfilled to the price the line was sold at');
        expect(items.map((r) => r.read<int>('line_total')), [1400, 50]);

        expect(await columnsOf(db, 'app_settings'),
            containsAll(['owner_recovery_code_hash', 'owner_recovery_code_salt']));
        expect(await db.settingsDao.recoveryCode(), isNull);
        expect(await db.settingsDao.get('shop_name'), 'Mwangi Hardware');
        expect((await db.authDao.all()), hasLength(2));
        expect((await db.select(db.sales).get()).single.totalAmount, 1450);

        final version = await db.customSelect('PRAGMA user_version').getSingle();
        expect(version.read<int>('user_version'), 3);
        expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
        final integrity = await db.customSelect('PRAGMA integrity_check').getSingle();
        expect(integrity.data.values.single, 'ok');
      });

      test('the audit log works and new lines require original_unit_price', () async {
        final db = openFileDb(file.path);
        addTearDown(db.close);
        final owner = (await db.authDao.all()).first;
        await db.auditDao.insertEntry(
          AuditLogCompanion.insert(
            action: AuditActions.priceAdjusted,
            entityType: AuditActions.saleItemEntity,
            entityId: 1,
            recordedBy: owner.id,
            createdAt: testNow,
          ),
        );
        expect(await db.auditDao.forAction(AuditActions.priceAdjusted), hasLength(1));
        final cement = await insertProduct(db, name: 'Paint');
        final sale = await insertSale(db, recordedBy: owner.id, total: 100, paid: 100);
        await db.saleDao.insertItem(
          SaleItemsCompanion.insert(
            saleId: sale,
            productId: cement,
            quantity: StockQty.one,
            unitPrice: 90,
            originalUnitPrice: 100,
            unitCostPrice: 60,
            lineTotal: 90,
          ),
        );
        final rows = await db.saleDao.soldItems(adjustedOnly: true);
        expect(rows.single.originalUnitPrice, 100);
      });

      test('every index and trigger exists after the upgrade', () async {
        final db = openFileDb(file.path);
        addTearDown(db.close);
        final rows = await db.customSelect("SELECT name FROM sqlite_master WHERE type IN ('index','trigger')").get();
        final names = rows.map((r) => r.read<String>('name')).toSet();
        expect(names, containsAll([
          ...SchemaSql.indexNames,
          ...SchemaSql.triggerNames,
          ...SchemaSql.v2IndexNames,
          ...SchemaSql.v2TriggerNames,
        ]));
      });
    });
  }

  test('a v1 file also gets the expense tables and default categories', () async {
    final db = openFileDb((await _legacyFile(dir, 1)).path);
    addTearDown(db.close);
    expect(await columnsOf(db, 'expenses'), isNotEmpty);
    final categories = await db.customSelect('SELECT COUNT(*) AS c FROM expense_categories').getSingle();
    expect(categories.read<int>('c'), SchemaSql.defaultExpenseCategories.length);
  });

  test('a cancelled sale keeps its lines, but Items Sold skips it', () async {
    final db = openFileDb((await _legacyFile(dir, 2)).path);
    addTearDown(db.close);
    expect(await db.saleDao.soldItems(), hasLength(2));
    await db.saleDao.updateSale(
      (await db.select(db.sales).get()).single.id,
      const SalesCompanion(status: Value(SaleStatus.cancelled)),
    );
    expect(await db.saleDao.soldItems(), isEmpty);
  });
}
