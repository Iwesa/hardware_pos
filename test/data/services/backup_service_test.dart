// File-backed SQLite is slow on some Windows machines (antivirus scans), and the
// full suite runs files in parallel.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart' show XFile;
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:hardware_pos/core/theme/app_theme.dart';
import 'package:hardware_pos/data/providers.dart';
import 'package:hardware_pos/features/auth/session.dart';
import 'package:hardware_pos/features/pos/pos_providers.dart';
import 'package:hardware_pos/features/settings/backup_providers.dart';
import 'package:hardware_pos/features/settings/backup_section.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';
import 'package:hardware_pos/core/utils/eat_clock.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/settings_dao.dart';
import 'package:hardware_pos/data/services/backup_service.dart';
import 'package:hardware_pos/data/services/restore_service.dart';
import 'package:hardware_pos/data/services/share_service.dart';
import 'package:hardware_pos/data/services/sqlite_probe.dart';
import 'package:hardware_pos/features/auth/owner_approval.dart';

import '../../helpers/test_db.dart';

class _Share implements ShareService {
  final shared = <String>[];
  bool existedWhenShared = false;

  @override
  Future<void> shareFiles(List<String> paths, {required String mimeType}) async {
    shared.addAll(paths);
    existedWhenShared = paths.every((p) => File(p).existsSync());
  }

  @override
  Future<void> shareFile(Uint8List bytes, String fileName, {required String mimeType}) async {}

  @override
  Future<void> shareText(String text, {String? subject}) async {}
}

/// Stands in for the system "Save as" dialog. Returns [result] (null means
/// the Owner cancelled) and records what it was asked to save.
class _FakeSaver {
  _FakeSaver(this.result, {this.writeTo, this.onCall});

  final Uri? result;

  /// When set, the bytes are written here, as the real dialog would.
  final File? writeTo;

  /// Runs while the dialog is "open", to inspect the temp snapshot.
  final void Function()? onCall;

  int calls = 0;
  String? fileName;
  String? mimeType;
  String? dialogTitle;
  Uint8List? bytes;

  Future<Uri?> call({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
  }) async {
    calls++;
    this.fileName = fileName;
    this.bytes = bytes;
    this.mimeType = mimeType;
    this.dialogTitle = dialogTitle;
    onCall?.call();
    if (result != null && writeTo != null) await writeTo!.writeAsBytes(bytes, flush: true);
    return result;
  }
}

/// A database whose close() never finishes, like a stuck background isolate.
class _HangingCloseDb extends AppDatabase {
  _HangingCloseDb() : super(NativeDatabase.memory());

  @override
  Future<void> close() => Completer<void>().future;

  Future<void> reallyClose() => super.close();
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A WAL-mode file database whose close() never finishes.
class _HangingFileDb extends AppDatabase {
  _HangingFileDb(String path)
    : super(NativeDatabase(File(path), setup: (raw) => raw.execute('PRAGMA journal_mode = WAL')));

  @override
  Future<void> close() => Completer<void>().future;

  Future<void> reallyClose() => super.close();
}

/// A picked file. [failRead] makes readAsBytes fail, as an unreadable SAF
/// handle would; [noPath] removes the cached file path.
final class _FakePlatformFile extends PlatformFile {
  _FakePlatformFile(this._file, {this.failRead = false, this.noPath = false});

  final File _file;
  final bool failRead;
  final bool noPath;

  @override
  String get name => _file.uri.pathSegments.last;

  @override
  Uri get uri => noPath ? Uri.parse('content://provider/doc/1') : _file.uri;

  @override
  XFile get xFile => XFile(_file.path);

  @override
  int? lengthSync() => null;

  @override
  Future<int?> length() async => _file.lengthSync();

  @override
  Future<Uint8List> readAsBytes() async =>
      failRead ? throw const FileSystemException('SAF read failed') : _file.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() => _file.openRead().map(Uint8List.fromList);
}

/// File database in WAL mode, as in production.
AppDatabase _openFileDb(String path) => AppDatabase(
  NativeDatabase(File(path), setup: (raw) => raw.execute('PRAGMA journal_mode = WAL')),
);

final class _Edited implements Exception {
  const _Edited();
}

/// Runs raw SQL against a file without Drift migrations (for tampering).
Future<void> _rawEdit(File file, List<String> statements) async {
  final executor = NativeDatabase(
    file,
    setup: (raw) {
      for (final s in statements) {
        raw.execute(s);
      }
      throw const _Edited();
    },
  );
  try {
    await executor.ensureOpen(_NoUser());
  } catch (_) {
  } finally {
    await executor.close();
  }
}

class _NoUser extends QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(QueryExecutor executor, OpeningDetails details) async {}
}

Future<void> _seed(AppDatabase db, String productName, {bool withProduct = true}) async {
  for (final (role, pin) in [(Role.owner, '1234'), (Role.staff, '5678')]) {
    await db.authDao.insertUser(
      ShopUsersCompanion.insert(
        role: role,
        displayName: role.label,
        pinHash: testPinHasher.hash(pin),
        failedAttempts: 0,
        lockoutLevel: 0,
        createdAt: testNow,
      ),
    );
  }
  if (!withProduct) return;
  await db.productDao.insertProduct(
    ProductsCompanion.insert(
      name: productName,
      unit: UnitOfMeasure.pcs,
      costPrice: 10,
      sellingPrice: 20,
      currentStock: StockQty.one,
      reservedStock: StockQty.zero,
      minStockLevel: StockQty.zero,
    ),
  );
}

Future<List<String>> _productNames(AppDatabase db) async =>
    (await db.select(db.products).get()).map((p) => p.name).toList();

void main() {
  late Directory root;
  late Directory temp;
  late Directory docs;
  late FixedClock clock;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('hpos_backup_test');
    temp = Directory('${root.path}${Platform.pathSeparator}tmp'); // created by the service
    docs = Directory('${root.path}${Platform.pathSeparator}docs')..createSync();
    clock = testClock();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  String inDocs(String name) => '${docs.path}${Platform.pathSeparator}$name';

  BackupService backupFor(AppDatabase db, {ShareService? share, BackupFileSaver? saver}) => BackupService(
    db: () => db,
    tempDir: () async => temp,
    clock: clock,
    share: share ?? _Share(),
    saveFile: saver ?? _FakeSaver(null).call,
  );

  group('BackupService', () {
    late AppDatabase db;

    setUp(() async {
      db = _openFileDb(inDocs('live.sqlite'));
      await _seed(db, 'Cement');
    });

    tearDown(() => db.close());

    test('creates <tmp>/backups recursively and writes a verified VACUUM INTO file', () async {
      expect(await temp.exists(), isFalse);
      final file = await backupFor(db).createBackupFile();

      expect(file.path, endsWith('backups${Platform.pathSeparator}hardware_pos_backup_20261128_120000.sqlite'));
      expect(await file.exists(), isTrue);
      expect(await File('${file.path}-wal').exists(), isFalse, reason: 'a single self-contained file');
      final probe = await probeSqliteFile(file);
      expect(probe.integrityOk, isTrue);
      expect(probe.productCount, 1);
      expect(probe.ownerCount, 1);
      expect(probe.userVersion, AppDatabase.currentSchemaVersion);
    });

    test('includes rows still sitting in the WAL', () async {
      await db.productDao.insertProduct(
        ProductsCompanion.insert(
          name: 'Nails',
          unit: UnitOfMeasure.kg,
          costPrice: 1,
          sellingPrice: 2,
          currentStock: StockQty.one,
          reservedStock: StockQty.zero,
          minStockLevel: StockQty.zero,
        ),
      );
      expect(await File(inDocs('live.sqlite-wal')).exists(), isTrue);
      final backup = _openFileDb((await backupFor(db).createBackupFile()).path);
      addTearDown(backup.close);
      expect(await _productNames(backup), unorderedEquals(['Cement', 'Nails']));
    });

    test('a failed backup leaves no file and throws BackupIntegrityException', () async {
      final service = backupFor(db);
      // A directory where the backup file should go makes VACUUM INTO fail.
      final target = Directory(
        '${temp.path}${Platform.pathSeparator}backups${Platform.pathSeparator}'
        '${BackupService.fileNameFor(clock.now())}',
      );
      await target.create(recursive: true);
      await expectLater(service.createBackupFile(), throwsA(isA<BackupIntegrityException>()));
      expect(await File(target.path).exists(), isFalse);
    });

    test('exportAndShare shares the file, records last_backup_at and deletes the temp file',
        () async {
      final share = _Share();
      final file = await backupFor(db, share: share).exportAndShare();
      expect(share.shared.single, file.path);
      expect(share.existedWhenShared, isTrue);
      expect(await file.exists(), isFalse);
      expect(await db.settingsDao.get(SettingKeys.lastBackupAt), clock.now().toIso8601String());
      expect(await backupFor(db).lastBackupAt(), clock.now());
    });

    group('saveBackupToDevice', () {
      File tempSnapshot() => File(
        '${temp.path}${Platform.pathSeparator}backups${Platform.pathSeparator}'
        '${BackupService.fileNameFor(clock.now())}',
      );

      test('a successful save writes a verified backup, records last_backup_at and removes the temp file',
          () async {
        final saved = File(inDocs('Downloads_backup.sqlite'));
        var tempExistedDuringSave = false;
        final saver = _FakeSaver(
          saved.uri,
          writeTo: saved,
          onCall: () => tempExistedDuringSave = tempSnapshot().existsSync(),
        );

        final result = await backupFor(db, saver: saver.call).saveBackupToDevice();

        expect(result, saved.uri);
        expect(saver.calls, 1);
        expect(saver.fileName, 'hardware_pos_backup_20261128_120000.sqlite');
        expect(saver.mimeType, BackupService.sqliteMimeType);
        expect(saver.dialogTitle, isNotEmpty);
        expect(tempExistedDuringSave, isTrue, reason: 'snapshot made in the temp folder first');
        expect(tempSnapshot().existsSync(), isFalse, reason: 'temp snapshot deleted afterwards');

        expect(await db.settingsDao.get(SettingKeys.lastBackupAt), clock.now().toIso8601String());

        // What reached the device is a complete, healthy backup.
        final probe = await probeSqliteFile(saved);
        expect(probe.integrityOk, isTrue);
        expect(probe.productCount, 1);
        expect(probe.ownerCount, 1);
        expect(saver.bytes!.length, saved.lengthSync());
      });

      test('a cancelled dialog leaves last_backup_at unchanged and removes the temp file', () async {
        const earlier = '2026-11-01T09:00:00.000Z';
        await db.settingsDao.put(SettingKeys.lastBackupAt, earlier);
        final saver = _FakeSaver(null);

        final result = await backupFor(db, saver: saver.call).saveBackupToDevice();

        expect(result, isNull);
        expect(saver.calls, 1);
        expect(await db.settingsDao.get(SettingKeys.lastBackupAt), earlier);
        expect(tempSnapshot().existsSync(), isFalse);
      });

      test('a cancelled first backup still records nothing', () async {
        await backupFor(db, saver: _FakeSaver(null).call).saveBackupToDevice();
        expect(await db.settingsDao.get(SettingKeys.lastBackupAt), isNull);
      });

      test('a failing dialog removes the temp file and records nothing', () async {
        Future<Uri?> failing({
          required String fileName,
          required Uint8List bytes,
          required String mimeType,
          String? dialogTitle,
        }) async => throw const FileSystemException('storage unavailable');

        await expectLater(
          backupFor(db, saver: failing).saveBackupToDevice(),
          throwsA(isA<FileSystemException>()),
        );
        expect(tempSnapshot().existsSync(), isFalse);
        expect(await db.settingsDao.get(SettingKeys.lastBackupAt), isNull);
      });

      test('a backup that fails to write never opens the dialog', () async {
        await Directory(tempSnapshot().path).create(recursive: true); // blocks VACUUM INTO
        final saver = _FakeSaver(Uri.file('x'));
        await expectLater(
          backupFor(db, saver: saver.call).saveBackupToDevice(),
          throwsA(isA<BackupIntegrityException>()),
        );
        expect(saver.calls, 0);
        expect(await db.settingsDao.get(SettingKeys.lastBackupAt), isNull);
      });
    });

    test('cleanup deletes stale backups, candidates and shared PDFs but keeps fresh and other files',
        () async {
      final backups = Directory('${temp.path}${Platform.pathSeparator}backups');
      await backups.create(recursive: true);
      final old = DateTime.now().subtract(const Duration(days: 2));
      File make(Directory dir, String name, {bool stale = true}) {
        final f = File('${dir.path}${Platform.pathSeparator}$name')..writeAsStringSync('x');
        if (stale) f.setLastModifiedSync(old);
        return f;
      }

      final oldBackup = make(backups, 'hardware_pos_backup_1.sqlite');
      final freshBackup = make(backups, 'hardware_pos_backup_2.sqlite', stale: false);
      final oldReceipt = make(temp, 'receipt_S-20261101-0001.pdf');
      final oldSlip = make(temp, 'hold_7.pdf');
      final oldCandidate = make(temp, 'restore_candidate.sqlite');
      final freshReceipt = make(temp, 'receipt_S-20261128-0001.pdf', stale: false);
      final unrelated = make(temp, 'something_else.pdf');

      final service = BackupService(
        db: () => db,
        tempDir: () async => temp,
        clock: const SystemClock(),
        share: _Share(),
      );
      expect(await service.cleanupStaleBackups(), 4);
      for (final gone in [oldBackup, oldReceipt, oldSlip, oldCandidate]) {
        expect(gone.existsSync(), isFalse, reason: gone.path);
      }
      for (final kept in [freshBackup, freshReceipt, unrelated]) {
        expect(kept.existsSync(), isTrue, reason: kept.path);
      }
    });

    test('cleanup with no temp folders does nothing', () async {
      expect(await backupFor(db).cleanupStaleBackups(), 0);
    });

    test('reminder after 7 days or when never backed up', () {
      final now = DateTime.utc(2026, 11, 28);
      expect(BackupService.needsReminder(null, now), isTrue);
      expect(BackupService.needsReminder(now.subtract(const Duration(days: 7)), now), isFalse);
      expect(BackupService.needsReminder(now.subtract(const Duration(days: 7, minutes: 1)), now), isTrue);
    });
  });

  group('RestoreService', () {
    late AppDatabase live;
    late File goodBackup;
    late String livePath;
    int reopenCount = 0;
    bool failNextReopen = false;

    RestoreService serviceFor({
      AppDatabase Function()? liveDb,
      Duration stageTimeout = const Duration(seconds: 10),
      Duration closeTimeout = const Duration(seconds: 5),
    }) => RestoreService(
      databasePath: livePath,
      workDir: () async => temp,
      snapshotDir: () async => Directory(inDocs('pre_restore')),
      clock: clock,
      liveDb: liveDb ?? () => live,
      stageTimeout: stageTimeout,
      closeTimeout: closeTimeout,
      reopen: () async {
        reopenCount++;
        live = _openFileDb(livePath);
        if (failNextReopen) {
          failNextReopen = false;
          await live.close();
          throw StateError('simulated reopen failure');
        }
        await live.customSelect('SELECT 1').get();
        return live;
      },
    );

    OwnerApproval approval() => fakeOwnerApproval(OwnerAction.restoreBackup, now: clock.now());

    Future<File> copyOf(File f, String name) => f.copy(inDocs(name));

    setUp(() async {
      reopenCount = 0;
      failNextReopen = false;
      // A backup made from another phone.
      final source = _openFileDb(inDocs('source.sqlite'));
      await _seed(source, 'From backup');
      goodBackup = await backupFor(source).createBackupFile();
      goodBackup = await goodBackup.copy(inDocs('good_backup.sqlite'));
      await source.close();

      livePath = inDocs('live.sqlite');
      live = _openFileDb(livePath);
      await _seed(live, 'Live product');
    });

    tearDown(() async {
      await live.close();
    });

    Future<RestoreCandidate?> prepare(RestoreService s, RestoreSession session, File from) =>
        s.prepare(session, () async => PickedBackup(name: 'backup.sqlite', readBytes: from.readAsBytes));

    test('begin needs a restoreBackup approval and spends it', () {
      final s = serviceFor();
      expect(
        () => s.begin(fakeOwnerApproval(OwnerAction.cancelSale, now: clock.now())),
        throwsA(isA<UnauthorizedPinException>()),
      );
      final a = approval();
      s.begin(a);
      expect(a.isUsed, isTrue);
      expect(() => s.begin(a), throwsA(isA<UnauthorizedPinException>()));
    });

    test('a valid backup is copied into app storage and summarized', () async {
      final s = serviceFor();
      final candidate = await prepare(s, s.begin(approval()), goodBackup);
      expect(candidate!.file.path, startsWith(temp.path));
      expect(candidate.file.path, endsWith(RestoreService.candidateName));
      expect(candidate.productCount, 1);
      expect(candidate.newestSaleDate, isNull);
    });

    test('cancelling the picker returns null', () async {
      final s = serviceFor();
      expect(await s.prepare(s.begin(approval()), () async => null), isNull);
    });

    test('the picked bytes are written to <tmp>/restore_candidate.sqlite before checking', () async {
      final s = serviceFor();
      var reads = 0;
      final candidate = await s.prepare(
        s.begin(approval()),
        () async => PickedBackup(
          name: 'backup.sqlite',
          readBytes: () async {
            reads++;
            return goodBackup.readAsBytes();
          },
        ),
      );
      expect(reads, 1);
      expect(candidate!.file.readAsBytesSync(), goodBackup.readAsBytesSync());
    });

    test('readPickedBytes reads the picked file, falling back to its cached path', () async {
      final bytes = goodBackup.readAsBytesSync();
      expect(await readPickedBytes(_FakePlatformFile(goodBackup)), bytes);
      expect(
        await readPickedBytes(_FakePlatformFile(goodBackup, failRead: true)),
        bytes,
        reason: 'falls back to File(path)',
      );
      await expectLater(
        readPickedBytes(_FakePlatformFile(goodBackup, failRead: true, noPath: true)),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('a stalled read times out naming the stage and removes the candidate', () async {
      final s = serviceFor(stageTimeout: const Duration(milliseconds: 200));
      final never = Completer<Uint8List>();
      await expectLater(
        s.prepare(s.begin(approval()), () async => PickedBackup(name: 'x', readBytes: () => never.future)),
        throwsA(
          isA<BackupIntegrityException>()
              .having((e) => e.reason, 'reason', contains(AppStrings.restoreStageReading)),
        ),
      );
      expect(
        File('${temp.path}${Platform.pathSeparator}${RestoreService.candidateName}').existsSync(),
        isFalse,
      );
      expect(await _productNames(live), ['Live product']);
    });

    test('a database that will not close stops the restore before any file is touched', () async {
      final hanging = _HangingCloseDb();
      addTearDown(hanging.reallyClose);
      // The service reopens on failure, which replaces `live`; close the
      // connection from setUp too so Windows releases the file.
      final original = live;
      addTearDown(original.close);
      final s = serviceFor(liveDb: () => hanging, closeTimeout: const Duration(milliseconds: 200));
      final session = s.begin(approval());
      final candidate = await prepare(s, session, goodBackup);
      final liveBytes = File(livePath).readAsBytesSync();

      await expectLater(
        s.restore(session, candidate!),
        throwsA(
          isA<BackupIntegrityException>()
              .having((e) => e.reason, 'reason', contains(AppStrings.restoreStageClosing)),
        ),
      );
      expect(File(livePath).readAsBytesSync(), liveBytes, reason: 'live file untouched');
      expect(Directory(inDocs('pre_restore')).existsSync(), isFalse, reason: 'no safety copy made');
      expect(reopenCount, 1, reason: 'the app is given a working database again');
    });

    test('a swap that stalls times out naming the stage', () async {
      final s = RestoreService(
        databasePath: livePath,
        workDir: () async => temp,
        snapshotDir: () async => Directory(inDocs('pre_restore')),
        clock: clock,
        liveDb: () => live,
        // Long enough for the checks to pass under a busy test run; the
        // reopen below never finishes, so the swap phase must time out.
        stageTimeout: const Duration(seconds: 2),
        reopen: () => Completer<AppDatabase>().future, // never opens
      );
      final session = s.begin(approval());
      final candidate = await prepare(s, session, goodBackup);
      await expectLater(
        s.restore(session, candidate!),
        throwsA(
          isA<BackupIntegrityException>()
              .having((e) => e.reason, 'reason', contains(AppStrings.restoreStageReopening)),
        ),
      );
    });

    test('beforeSwap runs after the final check and before the database is closed', () async {
      final s = serviceFor();
      final session = s.begin(approval());
      final candidate = await prepare(s, session, goodBackup);
      final before = live;
      bool? openDuringHook;
      await s.restore(session, candidate!, beforeSwap: () async => openDuringHook = !before.isClosed);
      expect(openDuringHook, isTrue);
      expect(before.isClosed, isTrue);
    });

    test('the safety copy is a byte copy of the closed live file, not VACUUM INTO', () async {
      final s = serviceFor();
      final session = s.begin(approval());
      final candidate = await prepare(s, session, goodBackup);
      await s.restore(session, candidate!);
      final snap = Directory(inDocs('pre_restore'))
          .listSync()
          .whereType<File>()
          .singleWhere((f) => f.path.endsWith('.sqlite'));
      final probe = await probeSqliteFile(snap);
      expect(probe.integrityOk, isTrue);
      expect(probe.productCount, 1);
    });

    group('rejects bad files and leaves live data untouched', () {
      Future<void> expectRejected(File bad, String reasonPart) async {
        final s = serviceFor();
        await expectLater(
          prepare(s, s.begin(approval()), bad),
          throwsA(isA<BackupIntegrityException>().having((e) => e.reason, 'reason', contains(reasonPart))),
        );
        expect(await _productNames(live), ['Live product']);
        expect(File('${temp.path}${Platform.pathSeparator}${RestoreService.candidateName}').existsSync(), isFalse);
      }

      test('random bytes', () async {
        final f = File(inDocs('random.sqlite'))
          ..writeAsBytesSync(List<int>.generate(8192, (i) => (i * 7919) % 256));
        await expectRejected(f, 'not a Hardware POS backup');
      });

      test('a truncated file', () async {
        final bytes = goodBackup.readAsBytesSync();
        final f = File(inDocs('truncated.sqlite'))..writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
        // Either "not a backup" or a failed integrity check, depending on
        // where the cut lands; both must be rejected.
        await expectRejected(f, '');
      });

      test('a newer schema version', () async {
        final f = await copyOf(goodBackup, 'newer.sqlite');
        await _rawEdit(f, ['PRAGMA user_version = ${AppDatabase.currentSchemaVersion + 1}']);
        await expectRejected(f, 'newer version');
      });

      test('a missing table', () async {
        final f = await copyOf(goodBackup, 'missing.sqlite');
        await _rawEdit(f, ['DROP TABLE app_settings']);
        await expectRejected(f, 'app_settings');
      });

      test('no Owner profile', () async {
        final f = await copyOf(goodBackup, 'no_owner.sqlite');
        await _rawEdit(f, [
          "DELETE FROM shop_users WHERE role = 'staff'",
          "UPDATE shop_users SET role = 'staff'",
        ]);
        await expectRejected(f, 'Owner');
      });

      test('broken foreign keys', () async {
        final f = await copyOf(goodBackup, 'broken.sqlite');
        await _rawEdit(f, [
          'INSERT INTO payments (sale_id, amount, method, payment_date, recorded_by, is_bulk_settlement) '
              "VALUES (999, 10, 'cash', 0, 1, 0)",
        ]);
        await expectRejected(f, 'broken links');
      });
    });

    test('restore swaps in the backup, removes -wal/-shm, keeps a snapshot and reopens', () async {
      // Leave uncheckpointed data in the live WAL.
      await live.settingsDao.put('shop_name', 'Live shop');
      expect(File('$livePath-wal').existsSync(), isTrue);

      final s = serviceFor();
      final session = s.begin(approval());
      final candidate = await prepare(s, session, goodBackup);
      final before = live;
      final reopened = await s.restore(session, candidate!);

      expect(before.isClosed, isTrue, reason: 'the live database was closed first');
      expect(reopenCount, 1);
      expect(identical(reopened, live), isTrue);
      expect(await _productNames(reopened), ['From backup']);
      expect(await reopened.settingsDao.get('shop_name'), isNull, reason: 'old WAL was not replayed');
      expect(File('$livePath.incoming').existsSync(), isFalse);
      expect(candidate.file.existsSync(), isFalse);

      final snapshots = Directory(inDocs('pre_restore')).listSync().whereType<File>().toList();
      expect(snapshots, hasLength(1));
      final snap = _openFileDb(snapshots.single.path);
      addTearDown(snap.close);
      expect(await _productNames(snap), ['Live product']);
      expect(await snap.settingsDao.get('shop_name'), 'Live shop');

      // A session cannot be used twice.
      await expectLater(s.restore(session, candidate), throwsA(isA<UnauthorizedPinException>()));
    });

    test('closing an already closed database is a no-op (guards provider onDispose)', () async {
      final s = serviceFor();
      final session = s.begin(approval());
      final before = live;
      await s.restore(session, (await prepare(s, session, goodBackup))!);
      await before.close(); // second close, as appDatabaseProvider.onDispose would do
      await before.close();
      expect(before.isClosed, isTrue);
    });

    test('keeps only the newest 3 pre-restore snapshots', () async {
      for (var i = 0; i < 5; i++) {
        clock.advance(const Duration(minutes: 1));
        final s = serviceFor();
        final session = s.begin(approval());
        await s.restore(session, (await prepare(s, session, goodBackup))!);
      }
      final names = Directory(inDocs('pre_restore')).listSync().map((e) => e.uri.pathSegments.last).toList()
        ..sort();
      expect(names, hasLength(3));
      expect(names.last, 'pre_restore_${EatTime.fileStamp(clock.now())}.sqlite');
    });

    test('a failed reopen puts the snapshot back and reports the failure', () async {
      final s = serviceFor();
      final session = s.begin(approval());
      final candidate = await prepare(s, session, goodBackup);
      failNextReopen = true;

      await expectLater(
        s.restore(session, candidate!),
        throwsA(isA<BackupIntegrityException>().having((e) => e.reason, 'reason', contains('put back'))),
      );
      expect(reopenCount, 2, reason: 'one failed attempt, one reopen of the snapshot');
      expect(await _productNames(live), ['Live product']);
      expect(live.isClosed, isFalse, reason: 'the snapshot database is open and usable');
    });
  });

  test('openAppDatabase uses a background connection that closes promptly and reopens', () async {
    final path = inDocs('app.sqlite');
    final db = openAppDatabase(path);
    await _seed(db, 'Cement');
    final tempStore = await db.customSelect('PRAGMA temp_store').getSingle();
    expect(tempStore.data.values.first, 2, reason: 'temp_store = MEMORY');
    final journal = await db.customSelect('PRAGMA journal_mode').getSingle();
    expect(journal.data.values.first, 'wal');

    final sw = Stopwatch()..start();
    await db.close().timeout(const Duration(seconds: 5));
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));

    final again = openAppDatabase(path);
    addTearDown(again.close);
    expect(await _productNames(again), ['Cement']);
  });

  group('RestoreService with the app database (close first, reopen after the swap)', () {
    late String livePath;
    late File goodBackup;
    late Uint8List goodBytes;
    late AppDatabase current; // what appDatabaseProvider holds
    late List<String> events;
    final opened = <AppDatabase>[];

    OwnerApproval approval() => fakeOwnerApproval(OwnerAction.restoreBackup, now: clock.now());

    AppDatabase open() {
      final db = openAppDatabase(livePath);
      opened.add(db);
      return db;
    }

    /// Mirrors restoreServiceProvider: reopen = invalidate + read.
    RestoreService serviceFor({Duration closeTimeout = const Duration(seconds: 5)}) => RestoreService(
      databasePath: livePath,
      workDir: () async => temp,
      snapshotDir: () async => Directory(inDocs('pre_restore')),
      clock: clock,
      liveDb: () => current,
      closeTimeout: closeTimeout,
      reopen: () async {
        final swapped = File(livePath).existsSync() &&
            _sameBytes(File(livePath).readAsBytesSync(), goodBytes);
        events.add(
          'reopen: old closed ${current.isClosed}, file swapped $swapped, '
          'wal ${File('$livePath-wal').existsSync()}, shm ${File('$livePath-shm').existsSync()}',
        );
        current = open();
        await current.customSelect('SELECT 1').get();
        return current;
      },
    );

    Future<RestoreCandidate> prepareGood(RestoreService s, RestoreSession session) async =>
        (await s.prepare(session, () async => PickedBackup(name: 'b.sqlite', readBytes: goodBackup.readAsBytes)))!;

    setUp(() async {
      events = [];
      final source = openAppDatabase(inDocs('source.sqlite'));
      await _seed(source, 'From backup');
      goodBackup = await (await backupFor(source).createBackupFile()).copy(inDocs('good_backup.sqlite'));
      goodBytes = goodBackup.readAsBytesSync();
      await source.close();

      livePath = inDocs('live.sqlite');
      current = open();
      await _seed(current, 'Live product');
    });

    tearDown(() async {
      for (final db in opened) {
        await db.close();
      }
      opened.clear();
    });

    test('closes before reopening: the database is reopened only after the file swap', () async {
      final s = serviceFor();
      final session = s.begin(approval());
      final candidate = await prepareGood(s, session);
      final old = current;

      final restored = await s.restore(
        session,
        candidate,
        beforeSwap: () async => events.add('beforeSwap: old open ${!old.isClosed}'),
      );

      expect(events, [
        'beforeSwap: old open true',
        'reopen: old closed true, file swapped true, wal false, shm false',
      ]);
      expect(await _productNames(restored), ['From backup']);
    });

    test('a stream left paused by Riverpod does not block the close', () async {
      // An unmounted screen's StreamProvider keeps its drift subscription,
      // paused. Drift's own close() waited for it forever.
      final sub = current.select(current.products).watch().listen((_) {});
      addTearDown(sub.cancel);
      await pumpEventQueue();
      sub.pause();

      final s = serviceFor();
      final session = s.begin(approval());
      final candidate = await prepareGood(s, session);
      final restored = await s.restore(session, candidate).timeout(const Duration(seconds: 8));
      expect(await _productNames(restored), ['From backup']);
    });

    test('pending WAL frames are checkpointed into the main file before closing', () async {
      // A connection whose close never finishes, so only the explicit
      // checkpoint can have moved the WAL frames into the main file.
      final hanging = _HangingFileDb(livePath);
      addTearDown(hanging.reallyClose);
      await hanging.settingsDao.put('shop_name', 'Written just before restore');
      expect(File('$livePath-wal').lengthSync(), greaterThan(0));
      current = hanging;

      final s = serviceFor(closeTimeout: const Duration(milliseconds: 300));
      final session = s.begin(approval());
      final candidate = await prepareGood(s, session);
      await expectLater(
        s.restore(session, candidate),
        throwsA(isA<BackupIntegrityException>().having((e) => e.reason, 'reason', contains(AppStrings.restoreStageClosing))),
      );

      // The main file alone, without any WAL, already holds the write.
      final mainOnly = File(inDocs('main_only.sqlite'));
      File(livePath).copySync(mainOnly.path);
      final check = openAppDatabase(mainOnly.path);
      addTearDown(check.close);
      expect(await check.settingsDao.get('shop_name'), 'Written just before restore');
    });

    test('a close that times out leaves the live file untouched and reopens it', () async {
      final hanging = _HangingFileDb(livePath);
      addTearDown(hanging.reallyClose);
      current = hanging;
      final s = serviceFor(closeTimeout: const Duration(milliseconds: 300));
      final session = s.begin(approval());
      final candidate = await prepareGood(s, session);

      await expectLater(s.restore(session, candidate), throwsA(isA<BackupIntegrityException>()));
      expect(events.single, startsWith('reopen: old closed false, file swapped false'));
      expect(await _productNames(current), ['Live product'], reason: 'nothing was swapped');
      expect(Directory(inDocs('pre_restore')).existsSync(), isFalse);
    });
  });

  group('Backup section (widget)', () {
    late _ScriptedBackupService service;

    Future<void> pumpSection(WidgetTester tester, {DateTime? lastBackup}) async {
      service = _ScriptedBackupService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            backupServiceProvider.overrideWithValue(service),
            lastBackupProvider.overrideWith((ref) => Stream.value(lastBackup)),
            clockProvider.overrideWithValue(testClock()),
            sessionProvider.overrideWith(SessionNotifier.new),
            shareServiceProvider.overrideWithValue(_Share()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: const Scaffold(body: SingleChildScrollView(child: BackupSection())),
          ),
        ),
      );
      await tester.pump();
    }

    Finder saveButton() => find.byKey(const ValueKey('backup-save'));

    testWidgets('Save to device sits next to Share backup and is at least 48 dp', (tester) async {
      await pumpSection(tester);
      expect(find.text(AppStrings.backupSaveToDevice), findsOneWidget);
      expect(find.text(AppStrings.backupExport), findsOneWidget);
      for (final key in ['backup-save', 'backup-export']) {
        final size = tester.getSize(find.byKey(ValueKey(key)));
        expect(size.height, greaterThanOrEqualTo(48), reason: key);
        expect(size.width, greaterThanOrEqualTo(48), reason: key);
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    });

    testWidgets('a successful save shows the saved message', (tester) async {
      await pumpSection(tester);
      service.nextResult = Uri.file('/storage/emulated/0/Download/backup.sqlite');
      await tester.tap(saveButton());
      await tester.pump();
      await tester.pump();
      expect(service.saveCalls, 1);
      expect(find.text(AppStrings.backupSaved), findsOneWidget);
    });

    testWidgets('a cancelled save shows no message', (tester) async {
      await pumpSection(tester);
      service.nextResult = null;
      await tester.tap(saveButton());
      await tester.pump();
      await tester.pump();
      expect(service.saveCalls, 1);
      expect(find.text(AppStrings.backupSaved), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a failed save shows the error message', (tester) async {
      await pumpSection(tester);
      service.nextError = const BackupIntegrityException('the backup could not be written');
      await tester.tap(saveButton());
      await tester.pump();
      await tester.pump();
      expect(find.text(AppStrings.backupInvalid('the backup could not be written')), findsOneWidget);
    });

    testWidgets('both buttons are disabled while a save is running', (tester) async {
      await pumpSection(tester);
      service.hold = true;
      await tester.tap(saveButton());
      await tester.pump();
      FilledButton button(String key) => tester.widget<FilledButton>(find.byKey(ValueKey(key)));
      expect(button('backup-save').onPressed, isNull);
      expect(button('backup-export').onPressed, isNull);
      service.release();
      await tester.pump();
      await tester.pump();
      expect(button('backup-save').onPressed, isNotNull);
    });
  });
}

/// Backup service whose "Save to device" result is scripted by the test.
class _ScriptedBackupService extends BackupService {
  _ScriptedBackupService()
    : super(
        db: () => throw UnimplementedError(),
        tempDir: () async => Directory.systemTemp,
        clock: testClock(),
        share: _Share(),
      );

  Uri? nextResult;
  Object? nextError;
  bool hold = false;
  int saveCalls = 0;
  Completer<void>? _gate;

  void release() => _gate?.complete();

  @override
  Future<Uri?> saveBackupToDevice() async {
    saveCalls++;
    if (hold) {
      _gate = Completer<void>();
      await _gate!.future;
    }
    final error = nextError;
    if (error != null) throw error;
    return nextResult;
  }
}