# Design Document: Hardware POS

Requirement IDs (R1 to R21) refer to `requirements.md`.

## 1. Overview

A single-process Flutter app. All state lives in one SQLite database (Drift, WAL). Riverpod exposes repositories and streams. There is no network code.

```mermaid
flowchart TD
    UI[features/* screens and widgets] --> P[Riverpod providers<br/>Notifier / AsyncNotifier / StreamProvider]
    P -->|writes only| R[data/repositories]
    P -->|reads, streams| D[data/database/daos]
    R --> D
    R --> DB[(AppDatabase<br/>Drift + SQLite WAL)]
    D --> DB
    P --> S[data/services<br/>BackupService, RestoreService,<br/>ReportExporter, ReceiptBuilder]
    S --> DB
    S --> FS[(App-private files<br/>share_plus / file_picker)]
    A[features/auth<br/>local_auth gateway] --> P
```

Layer rules:
- Widgets read providers. They never touch DAOs for writes (R21.3).
- Repositories own transaction boundaries. A repository write opens exactly one `db.transaction`, and helpers called inside it never open another.
- DAOs hold small, focused queries and take no business decisions.
- Domain exceptions (`core/errors`) are thrown by repositories and mapped to messages in the UI layer.

### Key decisions

| Decision | Choice | Reason |
|---|---|---|
| Stock guard | Conditional `UPDATE ... WHERE current_stock - reserved_stock >= ?`, check affected rows | Atomic in SQLite, no read-then-write gap. `CHECK` constraints are the backstop. |
| Owner gate | Repositories take an `OwnerApproval` token | A UI that forgets the dialog cannot compile a call that skips it, and tests can pass fake approvals. |
| Refunds | Negative `Payment` rows | Cash-flow reports stay a plain `SUM(amount)` by `payment_date`, and the history stays append-only. |
| Deposit on conversion | Re-link existing `Payment` rows by setting `sale_id` | No new row, so deposit cash is counted once. `amount_paid` still equals the sum of the sale's payments. |
| Dates | Stored as Drift default unix seconds (UTC). Bucketed in EAT with `+10800` | EAT has no DST, so a fixed offset is exact and index-friendly. |
| Rounding | Half-up to whole KES, per line, in integer arithmetic | Reproducible between Dart and SQL. |
| PIN storage | Iterated HMAC-SHA256 with per-user random salt (`crypto` only) | Approved package set. Lockout is the main brute-force defense. |
| Riverpod 3 retry | `ProviderScope(retry: (_, __) => null)` | Riverpod 3 retries failed providers by default. Domain errors must not be retried. |
| Partial indexes and triggers | Created with `customStatement` in `onCreate` | Drift annotations cannot express partial indexes. Tests assert they exist. |

## 2. Core utilities (`lib/core`)

### 2.1 `StockQty` (`core/utils/stock_qty.dart`)

```dart
final class StockQty implements Comparable<StockQty> {
  const StockQty.fromThousandths(this.thousandths);
  static const zero = StockQty.fromThousandths(0);
  static const unit = StockQty.fromThousandths(1000);

  final int thousandths;

  /// Integer-only parse. Accepts `^\d{1,7}(\.\d{1,3})?$`; returns null otherwise.
  static StockQty? tryParse(String input) {
    final m = RegExp(r'^(\d{1,7})(?:\.(\d{1,3}))?$').firstMatch(input.trim());
    if (m == null) return null;
    final whole = int.parse(m.group(1)!);
    final frac = (m.group(2) ?? '').padRight(3, '0');
    return StockQty.fromThousandths(whole * 1000 + int.parse(frac));
  }

  /// "0.25", "2.5", "10". Trailing zeros removed.
  String format() { /* whole = t ~/ 1000, frac = t % 1000 padded to 3, trim zeros */ }

  /// Line total in whole KES, half-up. Valid for non-negative operands only.
  int priceFor(int unitPriceKes) => (thousandths * unitPriceKes + 500) ~/ 1000;

  StockQty operator +(StockQty o) => StockQty.fromThousandths(thousandths + o.thousandths);
  StockQty operator -(StockQty o) => StockQty.fromThousandths(thousandths - o.thousandths);
  StockQty operator -() => StockQty.fromThousandths(-thousandths);
  bool operator <(StockQty o) => thousandths < o.thousandths;
  bool operator >(StockQty o) => thousandths > o.thousandths;
  bool operator <=(StockQty o) => thousandths <= o.thousandths;
  bool operator >=(StockQty o) => thousandths >= o.thousandths;
  bool get isZero => thousandths == 0;
  bool get isWhole => thousandths % 1000 == 0;
  // == / hashCode / compareTo on thousandths
}
```

`StockQtyConverter extends TypeConverter<StockQty, int>` in `data/database/converters/stock_qty_converter.dart` maps `int <-> StockQty`.

Reference vectors (used by tests): `0.25 -> 250`, `2.5 -> 2500`, `10.0 -> 10000`, `0.25 bag x 750 = 188`, `2.5 kg x 180 = 450`, `0.2505 -> null`, `-1 -> null`, `"" -> null`.

`UnitOfMeasure.allowsFraction` is `false` for `pcs` and `pair`, `true` otherwise (A6).

### 2.2 Other utilities

| File | Contents |
|---|---|
| `core/utils/kes.dart` | `formatKes(int)` using `NumberFormat('#,##0')` with a `KES ` prefix. `parseKes(String)` accepts digits and commas only. |
| `core/utils/eat_clock.dart` | `abstract class Clock { DateTime now(); }`, `SystemClock`, and `EatTime` helpers: `toEat(DateTime) => utc.add(3h)` (for formatting), `startOfEatDay(DateTime) => DateTime.utc(y,m,d) - 3h`, `startOfEatMonth`, `endExclusive`. Tests inject a `FixedClock`. |
| `core/utils/mpesa_code.dart` | `normalize(raw) => raw.trim().toUpperCase()`. `validate(normalized, {required bool manualOverride})` throws `InvalidMpesaCodeException`. Regex `^[A-Z0-9]{10}$`. Override allows 1 to 30 chars. |
| `core/utils/pin_hasher.dart` | `hash(pin) -> 'v1$20000$<saltB64>$<hashB64>'` (16-byte `Random.secure` salt, iterated HMAC-SHA256), `verify(pin, stored)` with constant-time compare. |
| `core/utils/sale_status.dart` | `SaleStatusCalculator.fromAmounts(total, paid)`: `paid == 0 -> credit`, `paid == total -> completed`, else `partial`. Throws if `paid > total`. |
| `core/utils/csv_writer.dart` | RFC 4180 quoting and formula-injection neutralizing (R17.6). |
| `core/errors/domain_exceptions.dart` | Sealed `DomainException` with: `InsufficientStockException(productId, requested, available)`, `DuplicateMpesaCodeException(code, usedBy)`, `InvalidMpesaCodeException`, `UnauthorizedPinException(reason)`, `CustomerRequiredException`, `OverpaymentException(outstanding, attempted)`, `InvalidStateTransitionException(from, to)`, `ValidationException(field, message)`, `NotFoundException`, `BackupIntegrityException(reason)`. |
| `core/constants/` | `app_strings.dart` (all UI text), `units.dart`, `roles.dart`, `validation.dart` (regexes), `lock_timeouts.dart`. |
| `core/theme/` | `app_theme.dart` with `lightHighContrast` and `darkHighContrast` (Material 3, `ColorScheme.fromSeed` with high-contrast overrides), `status_colors.dart` (completed, partial, credit, cancelled, low stock), `minimumSize: Size(48, 48)` on buttons. |

## 3. Database (`lib/data/database`)

### 3.1 Setup

```dart
@DriftDatabase(
  tables: [ShopUsers, AppSettings, Products, StockMovements, Customers,
           Sales, SaleItems, Reservations, ReservationItems, Payments],
  daos: [ProductDao, MovementDao, CustomerDao, SaleDao, ReservationDao, PaymentDao,
         DashboardDao, ReportDao, AuthDao, SettingsDao],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);               // tests: AppDatabase(NativeDatabase.memory())
  static const currentSchemaVersion = 1;
  @override int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final sql in SchemaSql.indexesAndTriggers) { await customStatement(sql); }
    },
    onUpgrade: (m, from, to) async { /* none yet; each future step is explicit and tested */ },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');   // cannot run inside a transaction
    },
  );
}
```

Production executor (`app_database.dart`):

```dart
AppDatabase openAppDatabase(String dbPath) => AppDatabase(driftDatabase(
  name: 'hardware_pos',
  native: DriftNativeOptions(
    databasePath: () async => dbPath,                       // known path for backup and restore
    setup: (raw) {
      raw.execute('PRAGMA journal_mode = WAL');
      raw.execute('PRAGMA synchronous = FULL');
      raw.execute('PRAGMA busy_timeout = 5000');
    },
  ),
));
```

`foreign_keys` is enabled in `beforeOpen` so in-memory test databases get it too.

Dates use Drift's default integer (unix seconds) storage. `storeDateTimeAsText` stays off, because the EAT bucketing in SQL relies on integer seconds.

### 3.2 Enums

```dart
enum Role { owner, staff }
enum UnitOfMeasure { pcs, kg, bag, m, litre, pair }
enum MovementType { sale, restock, adjustment, saleReturn, reservationHold, reservationRelease }
```

`MovementType` persists as snake_case strings (`sale`, `restock`, `adjustment`, `return`, `reservation_hold`, `reservation_release`) through a small `TypeConverter<MovementType, String>`, because `return` is a Dart keyword (the member is `saleReturn`). Domain enums live in `core/constants/domain_enums.dart`. `SaleStatus { completed, partial, credit, cancelled }`, `ReservationStatus { active, collected, cancelled, expired }` and `PaymentMethod { cash, mpesa }` use `textEnum`. Each text column also gets a table-level `CHECK (col IN (...))`.

### 3.3 Tables

Drift pluralizes table names (`products`, `stock_movements`, ...) and snake-cases columns. Every table below declares `customConstraints` for table-level checks and `references(..., onDelete: KeyAction.restrict)` for foreign keys.

```dart
class ShopUsers extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get role => textEnum<Role>().unique()();            // one Owner, one Staff
  TextColumn get displayName => text().withLength(min: 1, max: 40)();
  TextColumn get pinHash => text()();
  IntColumn get failedAttempts => integer()();                   // consecutive failures
  IntColumn get lockoutLevel => integer()();                     // 0 = none, drives 30s * 2^n, cap 15 min
  DateTimeColumn get lockedUntil => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  @override List<String> get customConstraints => [
    "CHECK (role IN ('owner','staff'))",
    'CHECK (failed_attempts >= 0 AND lockout_level >= 0)',
  ];
}

class AppSettings extends Table {                                 // key/value
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override Set<Column> get primaryKey => {key};
}
// keys: shop_name, shop_phone, lock_timeout_seconds, biometric_enabled,
//       last_backup_at, reservation_grace_days, setup_complete

class Products extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  TextColumn get category => text().nullable()();
  TextColumn get unit => textEnum<UnitOfMeasure>()();
  IntColumn get costPrice => integer()();
  IntColumn get sellingPrice => integer()();
  IntColumn get currentStock => integer().map(const StockQtyConverter())();
  IntColumn get reservedStock => integer().map(const StockQtyConverter())();
  IntColumn get minStockLevel => integer().map(const StockQtyConverter())();
  TextColumn get notes => text().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  @override List<String> get customConstraints => [
    "CHECK (unit IN ('pcs','kg','bag','m','litre','pair'))",
    'CHECK (cost_price >= 0)',
    'CHECK (selling_price > 0)',
    'CHECK (current_stock >= 0)',
    'CHECK (reserved_stock >= 0)',
    'CHECK (reserved_stock <= current_stock)',
    'CHECK (min_stock_level >= 0)',
  ];
}

class StockMovements extends Table {                              // append-only
  IntColumn get id => integer().autoIncrement()();
  IntColumn get productId => integer().references(Products, #id, onDelete: KeyAction.restrict)();
  TextColumn get movementType => text().map(const MovementTypeConverter())();
  IntColumn get quantityDelta => integer().map(const StockQtyConverter())();
  IntColumn get referenceId => integer().nullable()();            // sale id (sale, return) or reservation id (hold, release)
  TextColumn get reason => text().nullable()();
  IntColumn get recordedBy => integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  DateTimeColumn get createdAt => dateTime()();
  @override List<String> get customConstraints => [
    "CHECK (movement_type IN ('sale','restock','adjustment','return','reservation_hold','reservation_release'))",
    'CHECK (quantity_delta <> 0)',
    "CHECK (movement_type NOT IN ('restock','return','reservation_hold') OR quantity_delta > 0)",
    "CHECK (movement_type NOT IN ('sale','reservation_release') OR quantity_delta < 0)",
    "CHECK (movement_type <> 'adjustment' OR (reason IS NOT NULL AND length(trim(reason)) > 0))",
  ];
}

class Customers extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  TextColumn get phone => text()();                               // +254XXXXXXXXX
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

class Reservations extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get customerId => integer().references(Customers, #id, onDelete: KeyAction.restrict)(); // NOT NULL
  DateTimeColumn get reservationDate => dateTime()();
  DateTimeColumn get expectedCollectionDate => dateTime().nullable()();
  TextColumn get status => textEnum<ReservationStatus>()();
  IntColumn get depositAmount => integer()();                     // net of refunds
  IntColumn get recordedBy => integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  TextColumn get notes => text().nullable()();
  @override List<String> get customConstraints => [
    "CHECK (status IN ('active','collected','cancelled','expired'))",
    'CHECK (deposit_amount >= 0)',
  ];
}

class ReservationItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get reservationId => integer().references(Reservations, #id, onDelete: KeyAction.restrict)();
  IntColumn get productId => integer().references(Products, #id, onDelete: KeyAction.restrict)();
  IntColumn get quantity => integer().map(const StockQtyConverter())();
  IntColumn get agreedUnitPrice => integer()();
  @override List<String> get customConstraints => [
    'CHECK (quantity > 0)', 'CHECK (agreed_unit_price >= 0)',
    'UNIQUE (reservation_id, product_id)',
  ];
}

class Sales extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get saleNumber => text().unique()();                 // S-YYYYMMDD-NNNN
  IntColumn get customerId => integer().nullable().references(Customers, #id, onDelete: KeyAction.restrict)();
  IntColumn get reservationId => integer().nullable().references(Reservations, #id, onDelete: KeyAction.restrict)(); // A1
  DateTimeColumn get saleDate => dateTime()();
  TextColumn get status => textEnum<SaleStatus>()();
  IntColumn get totalAmount => integer()();
  IntColumn get amountPaid => integer()();
  IntColumn get balance => integer()();
  IntColumn get recordedBy => integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  @override List<String> get customConstraints => [
    "CHECK (status IN ('completed','partial','credit','cancelled'))",
    'CHECK (total_amount > 0)',
    'CHECK (amount_paid >= 0 AND amount_paid <= total_amount)',
    'CHECK (balance = total_amount - amount_paid)',
    "CHECK ((status = 'completed' AND balance = 0)"
    " OR (status = 'partial' AND amount_paid > 0 AND balance > 0)"
    " OR (status = 'credit' AND amount_paid = 0)"
    " OR status = 'cancelled')",
    "CHECK (balance = 0 OR customer_id IS NOT NULL OR status = 'cancelled')",   // credit needs a customer
  ];
}

class SaleItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get saleId => integer().references(Sales, #id, onDelete: KeyAction.restrict)();
  IntColumn get productId => integer().references(Products, #id, onDelete: KeyAction.restrict)();
  IntColumn get quantity => integer().map(const StockQtyConverter())();
  IntColumn get unitPrice => integer()();
  IntColumn get unitCostPrice => integer()();                     // snapshot of Product.cost_price
  IntColumn get lineTotal => integer()();
  @override List<String> get customConstraints => [
    'CHECK (quantity > 0)', 'CHECK (unit_price >= 0)', 'CHECK (unit_cost_price >= 0)',
    'CHECK (line_total >= 0)',
    'UNIQUE (sale_id, product_id)',
  ];
}

class Payments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get saleId => integer().nullable().references(Sales, #id, onDelete: KeyAction.restrict)();
  IntColumn get reservationId => integer().nullable().references(Reservations, #id, onDelete: KeyAction.restrict)();
  IntColumn get amount => integer()();                            // negative = refund
  TextColumn get method => textEnum<PaymentMethod>()();
  TextColumn get mpesaCode => text().nullable()();
  BoolColumn get isBulkSettlement => boolean().withDefault(const Constant(false))();
  DateTimeColumn get paymentDate => dateTime()();
  IntColumn get recordedBy => integer().references(ShopUsers, #id, onDelete: KeyAction.restrict)();
  TextColumn get notes => text().nullable()();
  @override List<String> get customConstraints => [
    'CHECK (sale_id IS NOT NULL OR reservation_id IS NOT NULL)',
    "CHECK (method IN ('cash','mpesa'))",
    'CHECK (amount <> 0)',
    "CHECK ((method = 'cash' AND mpesa_code IS NULL)"
    " OR (method = 'mpesa' AND (mpesa_code IS NOT NULL OR amount < 0)))",
    'CHECK (mpesa_code IS NULL OR (mpesa_code = upper(trim(mpesa_code)) AND length(mpesa_code) BETWEEN 1 AND 30))',
    'CHECK (is_bulk_settlement = 0 OR (amount > 0 AND sale_id IS NOT NULL))',
  ];
}
```

The `CHECK (balance = 0 OR customer_id IS NOT NULL OR ...)` and `CHECK (sale_id IS NOT NULL OR reservation_id IS NOT NULL)` are the database backstops for R8.8 and the `Payment` constraint in `structure.md`. The `reservations.customer_id` column is `NOT NULL` for R11.1.

### 3.4 Indexes, partial indexes and triggers (`SchemaSql.indexesAndTriggers`)

```sql
-- Reporting and lookup indexes
CREATE INDEX idx_sales_sale_date          ON sales(sale_date);
CREATE INDEX idx_sales_customer_id        ON sales(customer_id);
CREATE INDEX idx_sales_open_fifo          ON sales(customer_id, sale_date, id) WHERE status IN ('credit','partial');
CREATE UNIQUE INDEX ux_sales_reservation  ON sales(reservation_id) WHERE reservation_id IS NOT NULL;
CREATE INDEX idx_sale_items_sale          ON sale_items(sale_id);
CREATE INDEX idx_sale_items_product       ON sale_items(product_id);
CREATE INDEX idx_payments_payment_date    ON payments(payment_date);
CREATE INDEX idx_payments_sale            ON payments(sale_id);
CREATE INDEX idx_payments_reservation     ON payments(reservation_id);
CREATE INDEX idx_payments_mpesa_code      ON payments(mpesa_code) WHERE mpesa_code IS NOT NULL;   -- lookup incl. bulk rows
CREATE UNIQUE INDEX ux_payments_mpesa_code ON payments(mpesa_code)
  WHERE mpesa_code IS NOT NULL AND is_bulk_settlement = 0;                                         -- R9.7
CREATE INDEX idx_movements_product_time   ON stock_movements(product_id, created_at DESC);
CREATE INDEX idx_reservations_status_due  ON reservations(status, expected_collection_date);
CREATE INDEX idx_reservations_customer    ON reservations(customer_id);
CREATE INDEX idx_reservation_items_res    ON reservation_items(reservation_id);
CREATE INDEX idx_customers_name           ON customers(name COLLATE NOCASE);
CREATE INDEX idx_customers_phone          ON customers(phone);
CREATE INDEX idx_products_active_name     ON products(is_active, name COLLATE NOCASE);
CREATE UNIQUE INDEX ux_products_name_active ON products(name COLLATE NOCASE) WHERE is_active = 1;

-- Append-only ledger (R6.4)
CREATE TRIGGER trg_movements_no_update BEFORE UPDATE ON stock_movements
BEGIN SELECT RAISE(ABORT, 'stock_movements is append-only'); END;
CREATE TRIGGER trg_movements_no_delete BEFORE DELETE ON stock_movements
BEGIN SELECT RAISE(ABORT, 'stock_movements is append-only'); END;

-- Payments are immutable except for linking a deposit to its sale (R12.3)
CREATE TRIGGER trg_payments_no_delete BEFORE DELETE ON payments
BEGIN SELECT RAISE(ABORT, 'payments are immutable'); END;
CREATE TRIGGER trg_payments_immutable BEFORE UPDATE ON payments
WHEN NOT (OLD.sale_id IS NULL AND NEW.sale_id IS NOT NULL
      AND NEW.id IS OLD.id AND NEW.reservation_id IS OLD.reservation_id AND NEW.amount IS OLD.amount
      AND NEW.method IS OLD.method AND NEW.mpesa_code IS OLD.mpesa_code
      AND NEW.is_bulk_settlement IS OLD.is_bulk_settlement
      AND NEW.payment_date IS OLD.payment_date AND NEW.recorded_by IS OLD.recorded_by
      AND NEW.notes IS OLD.notes)
BEGIN SELECT RAISE(ABORT, 'payments are immutable'); END;
```

Stock-movement sign rules in the `CHECK` constraints match R6. `adjustment` may be positive or negative.

### 3.5 DAOs (`data/database/daos`)

| DAO | Responsibility |
|---|---|
| `ProductDao` | Search, get by id, `guardedDecreaseAvailable`, `guardedIncreaseReserved`, `releaseReserved`, `applyCurrentDelta`, low-stock watch. All stock mutations are conditional `UPDATE` statements returning affected rows. |
| `MovementDao` | `insert`, paged history by product, `ledgerMismatches()`. No update or delete methods exist. |
| `CustomerDao` | CRUD (no delete), search, `watchWithBalances`, `openSalesFifo(customerId)`. |
| `SaleDao` | Insert sale and items, `nextSaleNumber(day)`, update amounts and status, fetch with items and payments. |
| `ReservationDao` | Insert reservation and items, fetch, update status and deposit, `overdueActive(cutoff)`. |
| `PaymentDao` | Insert, `findByMpesaCode(code)`, `paymentsForSale`, `depositsForReservation`, `linkDepositsToSale`. |
| `DashboardDao` | Streams from section 7. |
| `ReportDao` | Daily and monthly aggregate queries from section 7. |
| `AuthDao` / `SettingsDao` | Users and key/value settings. |

`guardedDecreaseAvailable(productId, qty)`:

```sql
UPDATE products SET current_stock = current_stock - ?1
WHERE id = ?2 AND is_active = 1 AND current_stock - reserved_stock >= ?1;
```

Zero rows affected means `InsufficientStockException`, after re-reading the product for the message.

## 4. State machines

### 4.1 Sale

```mermaid
stateDiagram-v2
    [*] --> completed: checkout, balance = 0
    [*] --> partial: checkout, 0 < paid < total
    [*] --> credit: checkout, paid = 0 (customer required)
    credit --> partial: payment < balance
    credit --> completed: payment = balance
    partial --> partial: payment < balance
    partial --> completed: payment = balance
    completed --> cancelled: cancelSale (Owner PIN, refunds, stock return)
    partial --> cancelled: cancelSale (Owner PIN)
    credit --> cancelled: cancelSale (Owner PIN)
    cancelled --> [*]
```

`completed` can never revert. `cancelled` is terminal. Payments only move a sale forward.

### 4.2 Reservation

```mermaid
stateDiagram-v2
    [*] --> active: createReservation (hold stock, optional deposit)
    active --> active: recordDeposit
    active --> collected: convertToSale (one transaction)
    active --> cancelled: cancelReservation (release hold)
    active --> expired: expireOverdue (release hold)
    cancelled --> cancelled: refundDeposit (Owner PIN)
    expired --> expired: refundDeposit (Owner PIN)
    collected --> [*]
    cancelled --> [*]
    expired --> [*]
```

`refundDeposit` is a money action on a terminal state, not a state change.

### 4.3 Reservation conversion flow

```mermaid
flowchart LR
    R[Reservation active<br/>deposit D, total T] --> C{convert}
    C --> S[Sale: total T<br/>amount_paid = D + pickup]
    C --> L[Existing deposit Payments<br/>set sale_id, no new row]
    C --> M1[reservation_release<br/>reserved -q]
    C --> M2[sale movement<br/>current -q]
    C --> P[Pickup Payment, if any]
    C --> K[Reservation = collected]
```

## 5. Authentication and Owner approval (`features/auth`, `AuthRepository`)

```dart
enum OwnerAction { changePrice, negativeAdjustment, priceOverride /* reservation hold prices only since Phase 9 */, cancelSale, refundDeposit, restoreBackup, resetStaffPin, regenerateRecoveryCode, addExpenseCategory, editExpense, voidExpense }

final class OwnerApproval {
  OwnerApproval._(this.action, this.ownerId, this.expiresAt);
  final OwnerAction action; final int ownerId; final DateTime expiresAt;
  bool _used = false;
  /// Throws UnauthorizedPinException(expired | wrongAction | alreadyUsed).
  void consume(OwnerAction expected, DateTime now) { ... }
}
```

`AuthRepository`:
- `Future<bool> isSetupComplete()`, `completeSetup({shopName, shopPhone, ownerPin, staffPin})`: one transaction inserting both `shop_users` rows and settings.
- `Future<ShopUser> signIn(Role role, String pin)`:
  1. Load user. If `lockedUntil > now`, throw `UnauthorizedPinException(lockedOut, remaining)`.
  2. Verify hash. On failure: `failedAttempts + 1`. At 5, set `lockoutLevel + 1`, `lockedUntil = now + min(30s * 2^(level-1), 15min)`, reset `failedAttempts` to 0. Throw `wrongPin`. (Each of these steps writes in one transaction.)
  3. On success: reset `failedAttempts`, keep `lockoutLevel` for 24 hours then reset to 0, and return the user.
- `Future<OwnerApproval> verifyOwnerPin(String pin, OwnerAction action)`: same lockout logic against the Owner row, then returns an approval with TTL 60 s.
- `changeOwnPin`, `resetStaffPin(newPin, approval)`.

`BiometricGateway` (interface in `features/auth`) wraps `local_auth`: `isAvailable()`, `authenticate()`. A fake implements it in tests. Biometric success only calls `SessionNotifier.unlock()`.

`SessionNotifier` (`Notifier<SessionState>`) holds `ShopUser? user`, `bool locked`, `DateTime lastActive`. An `AppLifecycleListener` records the background time. On resume, `locked = (now - backgroundAt) >= timeout`.

## 6. Repositories: exact transaction sequences

Common helpers (called only inside an open transaction, never opening their own):

- `_applyTenders(tx, tenders, {saleId, reservationId, isBulk, now, userId})`: for each tender, normalize and validate the M-Pesa code, check duplicates (section 6.8), insert the `Payment`.
- `_insertMovement(productId, type, delta, referenceId, reason, now, userId)`.
- `_recomputeSale(saleId)`: sum payments, set `amount_paid`, `balance`, `status` through `SaleStatusCalculator`.

All methods take the session user id as `recordedBy` and an injected `Clock`. `now = clock.now()` is read once at the top and reused for every row in the transaction.

### 6.1 `InventoryRepository`

**`createProduct(NewProduct p, {required int recordedBy})`**
1. Validate fields (R4.2) and fraction rule for opening stock (R5.5).
2. `db.transaction`:
   1. Check no active product has the same name (case-insensitive). The unique index is the backstop.
   2. Insert product with `current_stock = opening`, `reserved_stock = 0`.
   3. If `opening > 0`, insert a `restock` movement (`delta = +opening`, reason `Opening stock`, reference null).

**`updateProductDetails(id, ...)`** (no price fields)
1. Reject `unit` change if any movement exists for the product.
2. Reject `isActive = false` if `reserved_stock > 0`.
3. Update row inside a transaction.

**`updateProductPrices(id, {cost, selling}, {required OwnerApproval approval, required int recordedBy})`**
1. `approval.consume(OwnerAction.changePrice, now)`. Validate `cost >= 0`, `selling > 0`.
2. Update the two columns. Historical `SaleItem.unit_cost_price` rows are untouched.

**`recordRestock(productId, StockQty qty, {reason, recordedBy})`**
1. Require `qty > 0` and fraction rule.
2. `db.transaction`: `UPDATE products SET current_stock = current_stock + qty`; insert `restock` movement (`+qty`).

**`recordAdjustment(productId, StockQty delta, {required String reason, OwnerApproval? approval, recordedBy})`**
1. Require non-empty reason, `delta != 0`, fraction rule.
2. If `delta < 0`: require `approval` and `consume(negativeAdjustment)`.
3. `db.transaction`:
   1. `UPDATE products SET current_stock = current_stock + delta WHERE id = ? AND current_stock + delta >= reserved_stock`. Zero rows throws `InsufficientStockException`.
   2. Insert `adjustment` movement (`delta`, reason).

**`verifyLedger()`**: read-only, returns products whose stored stock differs from the sum of movement deltas by type group.

### 6.2 `SalesRepository.checkout(CheckoutRequest r)`

`CheckoutRequest { customerId?, lines[{productId, qty, unitPrice?}], tenders[{method, amount, mpesaCode?, mpesaOverride}], notes?, recordedBy, priceApproval? }`

Pre-transaction (no DB access beyond reads that are repeated inside):
1. `lines` not empty. Reject a repeated `productId` with `ValidationException` (the cart keeps one line per product, matching `UNIQUE(sale_id, product_id)`). Every `qty > 0`. Sort lines by ascending `productId`.

`db.transaction`:
1. `now = clock.now()`.
2. Load each product. Throw `NotFoundException` if missing or inactive.
3. For each line, `price = line.unitPrice ?? product.sellingPrice` (must be > 0). Since Phase 9 a different price needs no approval; it is stored with `original_unit_price = product.sellingPrice` and audited (section 13.7).
4. `lineTotal = qty.priceFor(price)`. `total = sum(lineTotal)`. `total > 0` or throw `ValidationException`.
5. Validate tenders: each `amount > 0`. `sum(tenders) <= total` else `OverpaymentException`. Compute `paid = sum`, `balance = total - paid`.
6. If `balance > 0`: `customerId` must be non-null and exist, else `CustomerRequiredException`.
7. For each M-Pesa tender: normalize and validate (R9.1 to R9.4). Reject duplicates inside the request and against `payments` (section 6.8).
8. `status = SaleStatusCalculator.fromAmounts(total, paid)`.
9. `saleNumber = nextSaleNumber(eatDay(now))`: `SaleDao.nextSaleNumber` selects the latest number for the day (`ORDER BY length(sale_number) DESC, sale_number DESC LIMIT 1`, because string order puts `10000` before `9999`), parses the suffix with `saleNumber.split('-').last`, and adds 1. The result is zero-padded to 4 digits and grows past 9999.
10. Insert `Sale` (`amount_paid = paid`, `balance`, `recorded_by`, `sale_date = now`).
11. For each line, in ascending `productId` order (stable lock order):
    1. Insert `SaleItem` (`unit_cost_price = product.costPrice`).
    2. `guardedDecreaseAvailable(productId, qty)`. Zero rows throws `InsufficientStockException(requested = summed qty, available = current available)`.
    3. Insert `sale` movement (`-qty`, `reference_id = saleId`).
12. Insert one `Payment` per tender through `_applyTenders` (`sale_id = saleId`, `is_bulk_settlement = false`).
13. Return `SaleReceiptData` (sale, items, payments), built from rows already in the transaction.

Any exception rolls back everything (R8.10). A `SqliteException` for `ux_payments_mpesa_code` is translated to `DuplicateMpesaCodeException`.

**`recordSalePayment(saleId, Tender t, recordedBy)`** (R8.12)
1. `db.transaction`: load sale. Status must be `credit` or `partial`, else `InvalidStateTransitionException`.
2. `0 < t.amount <= sale.balance` else `OverpaymentException`.
3. `_applyTenders` (non-bulk), then `_recomputeSale`.

**`cancelSale(saleId, {required String reason, required OwnerApproval approval, recordedBy})`**
1. Reason 1 to 200 characters. `approval.consume(cancelSale, now)`.
2. `db.transaction`:
   1. Load sale. If `cancelled`, throw `InvalidStateTransitionException`.
   2. For each `SaleItem` in product-id order: `UPDATE products SET current_stock = current_stock + qty`; insert `return` movement (`+qty`, `reference_id = saleId`, reason `Sale cancelled: <reason>`).
   3. For each existing positive payment of the sale (including re-linked deposits and bulk allocations): insert a negative `Payment` (`sale_id`, `amount = -x`, same method, `mpesa_code = null`, `is_bulk_settlement = false`, `payment_date = now`, notes `Refund of payment #id`).
   4. `UPDATE sales SET status = 'cancelled', notes = notes || reason`. Amounts remain as history.

### 6.3 `ReservationRepository`

**`createReservation(NewReservation r)`**
`NewReservation { customerId, lines[{productId, qty, agreedUnitPrice?}], expectedCollectionDate?, deposit: Tender?, notes?, recordedBy, priceApproval? }`
1. `customerId` non-null else `CustomerRequiredException`. Lines not empty and valid. `expectedCollectionDate >= startOfEatDay(now)` if given.
2. `db.transaction`:
   1. Load customer and products (active only).
   2. Price override rule as in checkout step 3. `agreedUnitPrice = line.agreedUnitPrice ?? selling_price`.
   3. `total = sum(qty.priceFor(agreedUnitPrice))`. If `deposit != null`: `0 < deposit.amount <= total` else `OverpaymentException`.
   4. Insert `Reservation` (`status = active`, `deposit_amount = deposit?.amount ?? 0`).
   5. For each line in product-id order: insert `ReservationItem`; `guardedIncreaseReserved`; insert `reservation_hold` movement (`+qty`, `reference_id = reservationId`).
   6. If a deposit exists: `_applyTenders` with `reservation_id = id`, `sale_id = null`.

   `guardedIncreaseReserved`: `UPDATE products SET reserved_stock = reserved_stock + ?1 WHERE id = ?2 AND is_active = 1 AND current_stock - reserved_stock >= ?1`.

**`recordDeposit(reservationId, Tender t, recordedBy)`**
1. `db.transaction`: reservation must be `active`.
2. `deposit_amount + t.amount <= total` else `OverpaymentException`.
3. `_applyTenders` (reservation-linked), then `UPDATE reservations SET deposit_amount = deposit_amount + t.amount`.

**`convertToSale(reservationId, {List<Tender> pickupTenders, recordedBy})`**
1. `db.transaction`:
   1. `now = clock.now()`. Load reservation. If `status != active`, throw `InvalidStateTransitionException(status, collected)`.
   2. Load items and products (inactive products are allowed here, since the stock is already held).
   3. `total = sum(item.quantity.priceFor(item.agreedUnitPrice))`.
   4. `deposit = reservation.depositAmount`. Assert it equals `SUM(amount)` of payments with this `reservation_id` and `sale_id IS NULL`, else throw `StateError` (integrity violation).
   5. Validate `pickupTenders` (amounts > 0). `deposit + sum(pickup) <= total` else `OverpaymentException`.
   6. `paid = deposit + sum(pickup)`, `balance = total - paid`, `status = SaleStatusCalculator.fromAmounts(total, paid)`. Customer is the reservation's customer, so credit and partial are valid.
   7. Insert `Sale` (`reservation_id`, `customer_id`, `sale_number`, `sale_date = now`, `amount_paid = paid`).
   8. For each item in product-id order:
      1. Insert `SaleItem` (`unit_price = agreedUnitPrice`, `unit_cost_price = product.costPrice` at this moment).
      2. `UPDATE products SET reserved_stock = reserved_stock - q, current_stock = current_stock - q WHERE id = ? AND reserved_stock >= q AND current_stock >= q`. This is one statement, so `CHECK (reserved_stock <= current_stock)` sees the final values. Zero rows throws `StateError`.
      3. Insert `reservation_release` movement (`-q`, `reference_id = reservationId`).
      4. Insert `sale` movement (`-q`, `reference_id = saleId`).
   9. `UPDATE payments SET sale_id = :saleId WHERE reservation_id = :id AND sale_id IS NULL`. No insert. The immutability trigger allows exactly this change.
   10. `_applyTenders(pickupTenders, saleId, isBulk: false)`.
   11. `UPDATE reservations SET status = 'collected'` (`deposit_amount` unchanged as history).
   12. Assert `SUM(payments.amount WHERE sale_id = :saleId) = amount_paid`.

Worked example (R12.11): total 5,000, deposit 2,000, pickup 1,000 cash gives `amount_paid = 3000`, `balance = 2000`, `partial`, payments = {deposit (re-linked), pickup} = 2 rows.

**`cancelReservation(id, {recordedBy})`** and **`expireOverdue()`** share `_releaseHold(id, newStatus)`:
1. `db.transaction`: status must be `active`, else `InvalidStateTransitionException`.
2. For each item in product-id order: `UPDATE products SET reserved_stock = reserved_stock - q WHERE id = ? AND reserved_stock >= q`. Insert `reservation_release` movement (`-q`, `reference_id = id`).
3. Set `status = newStatus`.

`expireOverdue()`: `cutoff = startOfEatDay(now) - graceDays`. Select active reservations with `expected_collection_date < cutoff`. Run `_releaseHold(id, expired)` for each (each in its own transaction, so one failure does not block the rest). Returns the count.

Expiry is triggered on app launch (first frame), on every app resume, and when the Holds screen opens. A hold with `expected_collection_date = NULL` is never selected. Expired holds record the release movements under the hold's own `recorded_by`, because expiry can run before anyone signs in.

**`refundDeposit(reservationId, {required OwnerApproval approval, recordedBy})`**
1. `approval.verify(refundDeposit, now)`.
2. `db.transaction`: status must be `cancelled` or `expired` (else `InvalidStateTransitionException`) and `deposit_amount > 0`.
3. For each positive payment with this `reservation_id` and `sale_id IS NULL`: insert a negative `Payment` (same method, `mpesa_code = null`, `payment_date = now`). Set `deposit_amount = 0`.
4. After the transaction commits, `approval.consume(refundDeposit, now)`. A failed refund does not spend the approval.

### 6.4 `CustomerRepository`

**`createCustomer` / `updateCustomer`**: validate name and phone (R10.2), normalize phone to `+254...`. `findByPhone` supports the duplicate warning in the UI.

**`settleDebt(customerId, Tender tender, {recordedBy})`** (FIFO)
1. `db.transaction`:
   1. `now = clock.now()`. Customer must exist. `tender.amount > 0`.
   2. `open = SELECT * FROM sales WHERE customer_id = ? AND status IN ('credit','partial') ORDER BY sale_date ASC, id ASC` (served by `idx_sales_open_fifo`).
   3. `outstanding = sum(open.balance)`. If `tender.amount > outstanding` (including an empty list), throw `OverpaymentException(outstanding, tender.amount)`.
   4. If method is `mpesa`: normalize and validate the code. Query `payments` for the code with no `is_bulk_settlement` filter. Any hit throws `DuplicateMpesaCodeException`.
   5. `remaining = tender.amount`. For each sale in order while `remaining > 0`:
      1. `alloc = min(remaining, sale.balance)`.
      2. Insert `Payment(sale_id, amount = alloc, method, mpesa_code, is_bulk_settlement = true, payment_date = now)`.
      3. `UPDATE sales SET amount_paid = amount_paid + alloc, balance = balance - alloc, status = <recomputed>`.
      4. `remaining -= alloc`.
   6. Return `SettlementResult(allocations: [(saleId, saleNumber, alloc, newStatus)])`.

Worked example (R14.8): A=1,000, B=500, C=2,000, pay 1,200 gives A +1,000 `completed`, B +200 `partial` (balance 300), C untouched. Pay 3,501 gives `OverpaymentException(3500, 3501)`. Pay 3,500 completes all.

### 6.5 Read-side repositories

`ReportRepository` and `DashboardRepository` are read-only wrappers over `ReportDao` and `DashboardDao`. They exist so exporters and providers depend on a stable interface.

### 6.6 Domain error to message mapping (UI layer)

| Exception | User message (from `app_strings.dart`) |
|---|---|
| `InsufficientStockException` | "Only {available} {unit} of {product} available. You asked for {requested}." |
| `DuplicateMpesaCodeException` | "M-Pesa code {code} was already used on {usedBy}." |
| `InvalidMpesaCodeException` | "M-Pesa code must be 10 letters or digits. Use manual entry for bank transfers." |
| `UnauthorizedPinException` | "Incorrect Owner PIN." / "Locked. Try again in {mm:ss}." / "Approval expired. Try again." |
| `CustomerRequiredException` | "Select a customer for credit sales and holds." |
| `OverpaymentException` | "Amount is more than the KES {outstanding} owed." |
| `InvalidStateTransitionException` | "This {sale/reservation} is already {status}." |
| `BackupIntegrityException` | "This file is not a valid backup: {reason}." |

### 6.7 Time handling

`now` comes from the injected `Clock`. All "day" filters take `[startOfEatDay, startOfEatDay + 24h)` as `DateTime` bounds. Months use `[startOfEatMonth, startOfNextEatMonth)`.

### 6.8 M-Pesa duplicate check (shared)

```text
checkCodeUnused(code, {allowSameSettlementCode = false}):
  row = SELECT id, sale_id, reservation_id, is_bulk_settlement FROM payments WHERE mpesa_code = :code LIMIT 1
  if row exists -> DuplicateMpesaCodeException(code, usedBy: 'sale S-... | reservation R-...')
```

It runs before the insert. Because the partial unique index covers non-bulk rows only, this check is what rejects a non-bulk code that was previously used in a bulk settlement, and a bulk code that already exists anywhere (R9.9). Rows of the same settlement are inserted after one check, so they do not conflict with each other.

## 7. Read queries (streams and reports)

All use `customSelect(..., readsFrom: {...}).watch()` so Drift re-emits on table changes. `:from` and `:to` are EAT day bounds.

```sql
-- Takings today by method (net of refunds) (R16.1, R16.4)
SELECT method, COALESCE(SUM(amount), 0) AS net
FROM payments WHERE payment_date >= :from AND payment_date < :to GROUP BY method;

-- Sales value today
SELECT COALESCE(SUM(total_amount), 0) FROM sales
WHERE status <> 'cancelled' AND sale_date >= :from AND sale_date < :to;

-- Outstanding customer credit
SELECT COALESCE(SUM(balance), 0) FROM sales WHERE status IN ('credit','partial');

-- Low-stock count
SELECT COUNT(*) FROM products WHERE is_active = 1 AND current_stock - reserved_stock <= min_stock_level;

-- Active reservations
SELECT COUNT(*) FROM reservations WHERE status = 'active';

-- Daily/monthly sales and margin, per EAT day (R17.3)
SELECT date(s.sale_date + 10800, 'unixepoch') AS day,
       COUNT(DISTINCT s.id)                                  AS sales_count,
       SUM(si.line_total)                                    AS revenue,
       SUM((si.quantity * si.unit_cost_price + 500) / 1000)  AS cogs
FROM sales s JOIN sale_items si ON si.sale_id = s.id
WHERE s.status <> 'cancelled' AND s.sale_date >= :from AND s.sale_date < :to
GROUP BY day ORDER BY day;

-- Cash flow per EAT day and method (R17.4)
SELECT date(payment_date + 10800, 'unixepoch') AS day, method, SUM(amount) AS net
FROM payments WHERE payment_date >= :from AND payment_date < :to GROUP BY day, method;

-- Credit given in period
SELECT COALESCE(SUM(balance), 0) FROM sales
WHERE status IN ('credit','partial') AND sale_date >= :from AND sale_date < :to;
```

`readsFrom` lists every table in the query. Quantities in aggregate queries are read as raw ints (thousandths), because the type converter is bypassed in `customSelect`. This is intentional, and the integer arithmetic matches `StockQty.priceFor`.

The "today" range is produced by a `todayRangeProvider` (`Notifier`) that schedules a `Timer` for the next EAT midnight and listens to app resume, then publishes new bounds. The dashboard stream providers `watch` it (R16.3).

## 8. Services (`lib/data/services`)

### 8.1 `BackupService`

```text
createBackup():
  1. Ensure not inside a transaction.
  2. name = hardware_pos_backup_<yyyyMMdd_HHmmss EAT>.sqlite
     tmpPath = <getTemporaryDirectory()>/backups/<name>; delete if it exists.
  3. await db.customStatement('VACUUM INTO ?', [tmpPath]);       // consistent snapshot, WAL checkpointed into one file
  4. Open tmpPath read-only via NativeDatabase(File(tmpPath)); run PRAGMA integrity_check -> must be 'ok'. Close.
  5. On any failure: delete tmpPath, rethrow as BackupIntegrityException.
  6. Share with SharePlus.instance.share(ShareParams(files: [XFile(tmpPath)])).
  7. Delete tmpPath after the share call returns. Write settings.last_backup_at = now.
cleanupStaleBackups(): on launch delete files in <tmp>/backups older than 1 day.
```

### 8.2 `RestoreService`

```text
restore(OwnerApproval approval):
  1. approval.consume(restoreBackup, now).
  2. picked = FilePicker (any file). Copy bytes to <tmp>/restore_candidate.sqlite (app-private).
  3. validate(candidate):
       open with NativeDatabase(File(candidate))
       PRAGMA integrity_check == 'ok'
       PRAGMA foreign_key_check returns 0 rows
       PRAGMA user_version in [1, AppDatabase.currentSchemaVersion]  (newer -> reject, "update the app")
       sqlite_master has all required tables
       SELECT COUNT(*) FROM shop_users WHERE role='owner' == 1
       read summary: newest sale_date, product count (shown in confirm dialog, R20.9)
  4. Show confirm dialog. Cancel -> delete candidate, stop.
  5. snapshot = VACUUM INTO <docs>/pre_restore/pre_restore_<ts>.sqlite; keep newest 3.
  6. await db.close().
  7. Copy candidate to '<dbPath>.incoming' in the same directory, then File.rename over dbPath (atomic on one filesystem). Delete '<dbPath>-wal' and '<dbPath>-shm'.
  8. Reopen via ref.invalidate(appDatabaseProvider); migrations run in onUpgrade if needed. Run PRAGMA integrity_check.
  9. On failure at 8: close, copy snapshot back over dbPath, reopen, throw BackupIntegrityException.
  10. Clear session and force sign-in.
```

Step 3 uses `NativeDatabase` from `package:drift/native.dart`, so no extra package is needed.

Implementation notes (Phase 5):
- **Probe without migrations.** `probeSqliteFile` runs every check with the raw SQLite handle inside `NativeDatabase.setup` (with `PRAGMA query_only = 1`), then aborts the open on purpose. Drift closes the handle and never writes `user_version` or runs `onUpgrade` on the candidate. Backups are verified the same way.
- **Approval and the file picker.** `RestoreService.begin(approval)` spends the Owner approval and returns a single-use `RestoreSession`, so the 60 s TTL only covers the PIN dialog. `prepare(session, picker)` and `restore(session, candidate)` require that session.
- **Double close.** `AppDatabase.close()` is idempotent (it caches the first close future), so `appDatabaseProvider`'s `onDispose` after `ref.invalidate` does not close the database twice.
- **`-wal` and `-shm`.** They are deleted right after the rename in both the restore and the rollback path, so an old WAL is never replayed into the new file.
- **Backup folder and cleanup.** `createBackupFile` creates `<tmp>/backups` recursively before `VACUUM INTO ?`. `cleanupStaleBackups` (run on launch) deletes files older than 1 day in `<tmp>/backups`, plus `receipt_*.pdf`, `hold_*.pdf` and `restore_candidate*` in `<tmp>`.
- **Period credit metric.** Reports show "Unpaid credit from this period's sales": `SUM(balance)` of credit and partial sales dated in the period, as of now.

### 8.3 Exporters and receipts

- `ReceiptBuilder`: `buildText(SaleReceiptData)` and `buildPdf(SaleReceiptData)` (`pdf` package, 80 mm-wide page). Also `buildHoldSlip(...)`. Output is written to a temp file and shared with `SharePlus.instance.share`. The `printing` package is used only for `Printing.sharePdf` or PDF preview. No thermal printing.
- `ReportExporter`: `toCsv(PeriodReport)` through `CsvWriter`, and `toPdf(PeriodReport, shopName:)`. Money is written as integer KES in CSV (no thousand separators), formatted in PDF.

### 8.4 Daily, weekly and monthly reports (Phase 8)

- **Periods.** `ReportRange.of(ReportPeriodType, anchor)` in `core/utils/report_period.dart` returns the half-open EAT range `[from, to)`. Day: 00:00 EAT (21:00 UTC the day before) to the next 00:00 EAT. Week: Monday 00:00 EAT to the next Monday 00:00 EAT, so Sunday 23:59:59.999 EAT is the last included instant. Month: the 1st 00:00 EAT to the next 1st. `previousAnchor` and `nextAnchor` are noon EAT on the adjacent period's edge day; `isLatest(now)` is true for the period containing now and disables **Next**.
- **Repository.** `ReportRepository.report(type, anchor)` (plus `dailyReport`, `weeklyReport`, `monthlyReport`) returns one `PeriodReport`. Headline figures are integer KES: `grossMargin` (revenue minus snapshotted cost of non-cancelled sales), `totalExpenses` (active expenses only) and `netProfit = grossMargin - totalExpenses`. Existing sales and cash-flow totals are unchanged.
- **Expenses by category.** `ReportDao.expensesByCategory` returns `{categoryId, categoryName, count, totalAmount}` for active expenses in the range, `ORDER BY total DESC, name ASC`.
- **Day rows.** `PeriodReport.dayRows` has one `DaySummary` (`date`, `netSales`, `grossMargin`, `expenses`, `netProfit`) for every EAT day in the range, zero-filled, so the rows sum exactly to the period totals.
- **UI.** `/reports` stays Owner only. `ReportsScreen` shows a Daily / Weekly / Monthly `SegmentedButton`, a Previous / label / Next stepper (labels `Tue, 8 Dec 2026`, `7 Dec – 13 Dec 2026`, `December 2026`), headline cards for Gross margin, Total active expenses and Net profit (error colours and a "Loss" tag when negative), the category breakdown with an empty state, and the day-by-day table for Weekly and Monthly. All controls are at least 48 dp.
- **PDF.** A4 `MultiPage`: shop name, report title and exact EAT span, a headline block plus sales and cash-flow totals, expenses by category, the day-by-day table (Weekly and Monthly), then itemised sales and active expenses. Tables continue across pages with a "Page x of y" footer.

## 9. Presentation

### 9.1 Providers (`flutter_riverpod`, no codegen)

| Provider | Type |
|---|---|
| `appDatabaseProvider` | `Provider<AppDatabase>`, `ref.onDispose(db.close)` |
| `clockProvider` | `Provider<Clock>` |
| `*RepositoryProvider` | `Provider` each |
| `sessionProvider` | `NotifierProvider<SessionNotifier, SessionState>` |
| `cartProvider` | `NotifierProvider<CartNotifier, CartState>` (immutable, `copyWith`) |
| `productListProvider(query)` | `StreamProvider.family` |
| `dashboardTilesProvider` | `StreamProvider` per tile |
| `customerListProvider`, `reservationListProvider` | `StreamProvider` |
| `reportProvider(range)` | `AsyncNotifierProvider.family` |
| `todayRangeProvider` | `NotifierProvider` |

Legacy providers (`StateProvider`, `StateNotifierProvider`) are not used.

### 9.2 Routing (`go_router`)

`app.dart` builds `GoRouter` with a `redirect` that sends users to `/setup` when setup is incomplete, to `/lock` when `session.locked` or no user is signed in, and otherwise lets the route through. A `refreshListenable` bridges `sessionProvider` changes. Owner-only routes (`/reports`, `/settings/backup`) redirect Staff to `/dashboard`.

Routes: `/setup`, `/lock`, `/dashboard`, `/pos`, `/pos/cart`, `/pos/checkout`, `/sales`, `/sales/:id` (receipt and sale detail), `/inventory`, `/inventory/:id`, `/inventory/:id/movements`, `/reservations`, `/reservations/new`, `/reservations/:id`, `/customers`, `/customers/:id`, `/customers/:id/settle`, `/reports`, `/settings`, `/settings/backup`.

### 9.3 Shared widgets (`shared/widgets`)

`NumericKeypad` (48 dp keys, optional decimal), `StatusBadge`, `ConfirmationDialog`, `OwnerPinDialog` (returns `OwnerApproval?`), `MpesaCodeField` (uppercases as typed, override toggle), `KesText`, `QtyField`.

### 9.4 UI rules

- Minimum 48 dp touch targets via theme (`materialTapTargetSize`, `minimumSize`).
- Text scale up to 1.3 must not overflow cart and checkout rows.
- Every error comes from the table in 6.6, shown as a `SnackBar` or inline field error.

## 10. Platform configuration

- `android/app/src/main/AndroidManifest.xml`: add `<uses-permission android:name="android.permission.USE_BIOMETRIC"/>`, set `android:allowBackup="false"`. No `INTERNET` permission in the main manifest (the debug and profile manifests may keep theirs for tooling).
- `MainActivity.kt` extends `FlutterFragmentActivity` (required by `local_auth`).
- `pubspec.yaml`: the file lists `material_ui`. It is kept: Flutter 3.50 deprecates `package:flutter/material.dart` in favor of `package:material_ui/material_ui.dart`, so it is the Material 3 dependency, not an extra library. Everything else in `dependencies` already matches the approved set.

## 11. Testing strategy

Harness (`test/helpers/test_db.dart`): `AppDatabase(NativeDatabase.memory())`, a `FixedClock`, seeded Owner and Staff users, factory helpers for products, customers and tenders, and `FakeOwnerApproval.forAction(...)`. The harness also asserts that the partial index and the triggers exist.

| File | Must cover |
|---|---|
| `test/core/stock_qty_test.dart` | Parsing, formatting and `priceFor` reference vectors (section 2.1). |
| `test/core/mpesa_code_test.dart`, `pin_hasher_test.dart`, `eat_clock_test.dart`, `csv_writer_test.dart` | Normalization, regex and override. Salt uniqueness and verify. EAT day edges (23:59 and 00:00). Formula neutralization. |
| `test/data/database/schema_test.dart` | Each `CHECK` and trigger rejects a violating row. Partial unique index allows repeated bulk codes and rejects repeated non-bulk codes. |
| `test/data/repositories/auth_repository_test.dart` | PIN setup, lockout schedule, approval expiry, single use, wrong action. |
| `test/data/repositories/inventory_repository_test.dart` | **T1**: quantities `0.25`, `2.5`, `10.0`, `available_stock` with reservations; opening stock movement; price change needs approval; negative adjustment needs approval and cannot go below reserved; ledger sums match (`verifyLedger`); update and delete on movements fail. |
| `test/data/repositories/sales_repository_test.dart` | **T2**: 3-line checkout with cash and M-Pesa tenders, stock decrements, `sale` movements, `unit_cost_price` snapshot survives a later cost change, statuses `completed`, `partial`, `credit`. **T3**: duplicate code rejected (same request, across sales, with override on), lowercase and padded input normalized, invalid regex rejected. Insufficient stock rolls back everything. Credit without customer rejected. Sale cancellation restores stock and refunds, and needs approval. |
| `test/data/repositories/reservation_repository_test.dart` | **T4**: hold increments `reserved_stock` and lowers `available_stock`. Deposit recorded dated today. Conversion example (R12.11) gives 2 payments and `amount_paid = 3000`. Full-deposit conversion gives `completed` with no new payment. Release plus sale movements, `available_stock` unchanged. Second conversion rejected. Cancel and expire release stock. Refund needs approval and zeroes `deposit_amount`. Failed conversion rolls back. |
| `test/data/repositories/customer_repository_test.dart` | **T5**: FIFO example (R14.8), exact settlement, overpayment by 1 rejected with no rows written, bulk code shared across rows, bulk code rejected if already used, cancelled sales skipped. **T3** (bulk half): bulk allocation with a repeated code is allowed. |
| `test/data/repositories/report_repository_test.dart` | Daily and monthly cash flow includes deposits and refunds by payment date. Margin uses snapshotted cost. Cancelled sales excluded. EAT day boundary. |
| `test/data/services/backup_service_test.dart` | `VACUUM INTO` output opens and passes integrity check. Corrupt file, newer schema and missing tables are rejected. Restore swaps data and rolls back on failure (file-based database in a temp directory). |
| `test/features/...` | Widget tests for `OwnerPinDialog`, `MpesaCodeField`, cart keypad decimal rules, and 48 dp targets. |

## 12. Requirement traceability

| Requirement | Design sections |
|---|---|
| R1, R2, R3 | 5, 6.1, 9.2 |
| R4, R5, R6 | 2.1, 3.3, 3.4, 6.1 |
| R7, R8 | 6.2, 9.3 |
| R9 | 2.2, 3.4, 6.8 |
| R10 | 6.4 |
| R11, R12, R13 | 4.2, 4.3, 6.3 |
| R14 | 6.4 |
| R15 | 4.1, 6.2 |
| R16, R17 | 7 |
| R18 | 8.3 |
| R19, R20 | 8.1, 8.2, 13.5 |
| R21 | 1, 3.1, 9, 10, 11 |
| Phase 9 (PIN recovery, restore PINs, Items Sold, price adjustments) | 13 |

## 13. Phase 9: PIN recovery, restore PIN preservation, Items Sold and PIN-free price adjustments (schema v3)

### 13.1 Schema v3 and migration
- `AppDatabase.currentSchemaVersion = 3`. `onUpgrade` runs every step after `from`: `from < 2` creates the expense tables (Phase 7), then `from < 3` runs `SchemaSql.v3UpgradeStatements` and creates `audit_log`. Drift runs the whole upgrade in one transaction, so a failure leaves the old file unchanged.
- `app_settings` gains nullable `owner_recovery_code_hash` and `owner_recovery_code_salt` (TEXT). Only the row with key `owner_recovery_code` fills them (`SettingsDao.recoveryCode`, `putRecoveryCode`, `clearRecoveryCode`, `watchHasRecoveryCode`). The hash uses the `PinHasher` format `v1$<iterations>$<salt>$<hash>`; the salt column repeats the embedded salt.
- `sale_items.original_unit_price INTEGER NOT NULL` holds the catalog `selling_price` at checkout. The upgrade adds it with `DEFAULT 0` and then runs `UPDATE sale_items SET original_unit_price = unit_price`, so historical lines are never flagged as adjusted. Converted reservations write the agreed hold price into both columns.
- `audit_log(id, action, entity_type, entity_id, details, recorded_by -> shop_users, created_at)`. Today it only holds `action = 'price_adjusted'`, `entity_type = 'sale_item'`.
- Restore validation (`RestoreService.validate`) accepts `user_version` in `SchemaSql.supportedBackupVersions = [1, 2, 3]`. Required tables depend on the version (`audit_log` only for 3). For version 3 it also checks the columns in `SchemaSql.v3Columns` through `ProbeResult.columns` (`PRAGMA table_info`). v1 and v2 backups are upgraded by `onUpgrade` when the restored file is reopened.

### 13.2 Owner Recovery Code
- `RecoveryCodeGenerator` (`core/utils/recovery_code.dart`) draws 12 characters from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` with `Random.secure()` and shows them as `XXXX-XXXX-XXXX`. `normalize` upper-cases and strips dashes and spaces before hashing or checking.
- Hashing uses `PinHasher.hashSecret` (the same salted PBKDF2-HMAC-SHA256 as PINs, without the 4 to 6 digit check). Only the hash and salt are stored; the code is shown once.
- First-run setup has two steps: shop details and PINs, then the code with an "I have saved this code" checkbox. **Finish setup** stays disabled until it is ticked, and `completeSetup(..., recoveryCode:)` stores the hash in the same transaction as the profiles.
- An upgraded shop has no code. Owner Settings shows a "Set up PIN recovery" card with **Generate Recovery Code** until one exists.
- `AuthRepository.regenerateRecoveryCode(approval)` needs `OwnerAction.regenerateRecoveryCode` (Owner PIN dialog), replaces the stored hash and returns the new code. The previous code stops working.

### 13.3 Forgotten Owner PIN
- **Forgot Owner PIN?** (48 dp `TextButton`) appears on the Owner PIN screen only and opens `ForgotOwnerPinScreen` (code, new PIN, confirm).
- `AuthRepository.resetOwnerPinWithRecoveryCode(code, newPin)` validates the new PIN first, then runs the shared lockout engine (`_verifyCredential`) against the Owner row with the code as the credential. A wrong code is a failed attempt (`UnauthorizedReason.wrongRecoveryCode`); five in a row lock the Owner profile with the same escalating durations; a locked profile rejects even the correct code. Wrong PINs and wrong codes share the counter.
- On success, in one transaction: the new Owner PIN hash, `failed_attempts = 0`, `lockout_level = 0`, `locked_until = null`, and a fresh code replacing the used one. The screen shows the fresh code once, behind the same "saved" checkbox, then returns to PIN entry.

### 13.4 Security & PINs (Settings)
- Owner: **Change Owner PIN** (current PIN), **Reset Staff PIN** (Owner PIN dialog, clears the Staff lockout), **Regenerate Recovery Code** (Owner PIN dialog, code shown once).
- Staff: **Change Staff PIN** (current PIN). Staff never sees the recovery or reset items.

### 13.5 Keeping this phone's PINs on restore
- `RestoreService.restore(session, candidate, {beforeSwap, preserveCurrentPins = true})`. Before the WAL checkpoint and close, `_CurrentCredentials.read` captures each role's `pin_hash` (the salt is inside it), the `biometric_enabled` setting, and the recovery hash and salt.
- After the swap, the reopen (with migrations) and `integrity_check`, `applyTo` updates the restored `shop_users` rows **in place by role** (`pin_hash`, `failed_attempts = 0`). `shop_users.id` and every `recorded_by` foreign key in the backup stay valid even when the ids differ from this phone. It also writes the biometric setting and this phone's recovery hash and salt, or clears the backup's code if this phone had none. A failure here rolls back like any other post-swap failure.
- `RestoreConfirmDialog` adds the switch **Keep this phone's current Owner & Staff PINs** (on by default) with help text saying that turning it off uses the PINs inside the backup file. Cancel resolves to null.

### 13.6 Items Sold history
- `SalesListScreen` has a `SegmentedButton` with **Receipts** and **Items Sold** (48 dp segments).
- `SaleDao.soldItemsSql` joins `sale_items`, `sales` and `products`, left-joins `customers`, keeps `s.status <> 'cancelled'`, and applies optional `sale_date` bounds, an optional `LIKE` on the product name (`%`, `_` and `\` escaped) and an optional "adjusted only" filter, `ORDER BY s.created_at DESC, si.id DESC`. Values are bound, never interpolated. Rows map to `SoldItem` (product, unit, quantity, sold and catalog prices, line total, sale number and id, sale time, customer name).
- Filters: a product-name search field and **Today**, **This Week**, **This Month**, **All** chips (`SoldItemsPeriod`), using the EAT boundaries of `ReportRange` (21:00 UTC midnight, Monday weeks). The screen resolves the period against the clock on each build, and `soldItemsProvider` (`autoDispose.family`) is keyed by the resolved bounds, so "Today" moves to the new day after midnight.
- Each row shows the product, `qty unit x KES price`, line total, sale number, EAT time, customer if any, and **Price adjusted (Was KES X)** when `unit_price != original_unit_price`. Tapping opens `/sales/:id`.

### 13.7 PIN-free checkout price adjustments
- Checkout no longer uses `OwnerAction.priceOverride`. `CartNotifier.setPrice(productId, price)` accepts any positive whole-shilling price without approval; zero and negative prices raise `ValidationException`. `CartLine.originalUnitPrice` keeps the catalog price from when the product was added. `CheckoutRequest` no longer has `priceApproval`.
- `SalesRepository.checkout` stores `original_unit_price = product.sellingPrice` on every line. For each line whose price differs it inserts an `audit_log` row (`price_adjusted`, `sale_item`, item id, `S-... | product | KES was -> KES now`, `recorded_by`) in the same transaction, so a failed checkout rolls it back.
- The **Price adjusted (Was KES X)** tag appears in the cart, the receipt text and PDF, the Items Sold tab, and the Owner Reports: a tag on the sale in the daily sales list, plus a "Price adjustments" section for every period, also in the CSV and PDF exports. `PeriodReport.priceAdjustments` lists the adjusted lines of non-cancelled sales in the period.
- Reservation hold prices are unchanged: a different agreed hold price still needs the Owner PIN when the hold is created.
