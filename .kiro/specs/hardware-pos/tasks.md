# Implementation Plan: Hardware POS

Work top to bottom. Each phase is a vertical slice (schema, repository, providers, UI) and ends with a **gate**: the repository tests for that slice must pass on `NativeDatabase.memory()` before the next phase starts. Test tasks are mandatory, not optional.

Conventions for every task:
- Obey `.kiro/steering/*`: approved packages only, `build_runner` for Drift only, no Riverpod codegen, all UI strings in `lib/core/constants/app_strings.dart`, `int` KES, `StockQty` for quantities.
- Run `dart run build_runner build` after any Drift table or DAO change.
- Run `flutter analyze` with no new warnings before ticking a task.
- `_Requirements_` lists the requirement IDs the task satisfies. Design section numbers are in `design.md`.

---

## Phase 1: Core utilities and Drift schema

- [x] 1.1 Project hygiene and dependencies
  - Confirm `pubspec.yaml` has only approved packages. Check whether `material_ui` is imported anywhere. Result: it is the Flutter team's Material package. In Flutter 3.50 `package:flutter/material.dart` is deprecated in favor of `package:material_ui/material_ui.dart`, so it is kept as the Material 3 UI dependency.
  - Add `test` helpers only through `flutter_test` (already present).
  - Create `lib/app.dart` and a `ProviderScope(retry: (_, __) => null)` in `main.dart`.
  - _Requirements: R21.1, R21.12_

- [x] 1.2 Android configuration
  - Add `USE_BIOMETRIC` permission and `android:allowBackup="false"` to the main manifest. Confirm the main manifest has no `INTERNET` permission.
  - Change `MainActivity.kt` to extend `FlutterFragmentActivity`.
  - _Requirements: R21.1, R21.10, R1.9_

- [x] 1.3 Constants, strings and errors
  - Create `core/constants/app_strings.dart`, `units.dart`, `roles.dart`, `validation.dart`, `lock_timeouts.dart`.
  - Create `core/errors/domain_exceptions.dart` (sealed `DomainException` and the types in design 2.2).
  - _Requirements: R21.7, R21.9_

- [x] 1.4 `StockQty`, KES and EAT utilities
  - Implement `StockQty` (design 2.1), `UnitOfMeasure.allowsFraction`, `kes.dart`, `eat_clock.dart` (`Clock`, `SystemClock`, `FixedClock`, EAT helpers).
  - _Requirements: R5.1 to R5.6, R21.4, R21.8_

- [x] 1.5 Mpesa, PIN, status and CSV utilities
  - Implement `MpesaCode`, `PinHasher`, `SaleStatusCalculator`, `CsvWriter`.
  - _Requirements: R1.3, R8.7, R9.1 to R9.3, R17.6_

- [x] 1.6 Drift tables, converters and database class
  - Create `StockQtyConverter`, `MovementTypeConverter`, all tables in design 3.3 under `data/database/tables/`, `AppDatabase` with WAL setup (`openAppDatabase`) and `beforeOpen` `foreign_keys = ON`.
  - Create `SchemaSql.indexesAndTriggers` (design 3.4) and run it in `onCreate`.
  - Create empty DAO classes registered in `@DriftDatabase`, then generate code.
  - _Requirements: R3.1, R5.2, R5.8, R6.2 to R6.4, R9.7, R21.2_

- [x] 1.7 Test harness
  - Create `test/helpers/test_db.dart` (in-memory db, `FixedClock`, seeded Owner and Staff, factories for products, customers and tenders, `FakeOwnerApproval`).
  - _Requirements: R21.11_

- [x] 1.8 Unit tests: utilities and schema
  - `test/core/stock_qty_test.dart`: parse `0.25`, `2.5`, `10.0`; reject `0.2505`, `-1`, empty, `abc`; format round-trip; `priceFor` vectors (188 and 450); no `double` in the type.
  - `test/core/mpesa_code_test.dart`, `pin_hasher_test.dart`, `eat_clock_test.dart` (23:59 and 00:00 EAT), `csv_writer_test.dart`, `sale_status_test.dart`.
  - `test/data/database/schema_test.dart`: each `CHECK` rejects a bad row (negative stock, reserved over current, `balance` mismatch, credit without customer, payment with neither `sale_id` nor `reservation_id`, cash with a code); triggers block `UPDATE` and `DELETE` on `stock_movements` and `payments`, but allow linking `sale_id`; partial unique index rejects repeated non-bulk code and allows repeated bulk code.
  - _Requirements: R5.3 to R5.6, R5.8, R6.4, R9.1 to R9.3, R9.7, R9.9_

- [x] 1.9 **Gate 1**: `dart run build_runner build`, `flutter analyze`, `flutter test test/core test/data/database` all pass.

---

## Phase 2: Authentication and inventory

- [x] 2.1 `AuthDao`, `SettingsDao`, `AuthRepository`
  - Implement setup, `signIn`, lockout schedule, `verifyOwnerPin`, `OwnerApproval` (single use, 60 s TTL, action-bound), `changeOwnPin`, `resetStaffPin`.
  - _Requirements: R1.1 to R1.7, R1.11, R1.12, R2.1 to R2.6, R2.8_

- [x] 2.2 `auth_repository_test.dart`
  - Setup creates two users and hashes (no plain PIN in the db). Wrong PIN increments counter. Fifth failure locks 30 s, next streak 60 s, cap 15 min. Locked profile rejects even the correct PIN. Approval expires after 60 s, works once, fails for another action. Staff PIN cannot yield an approval.
  - _Requirements: R1.6, R1.7, R2.3 to R2.6, R2.8_

- [x] 2.3 Inventory DAOs and `InventoryRepository`
  - `ProductDao` (guarded stock updates), `MovementDao`, then `createProduct`, `updateProductDetails`, `updateProductPrices`, `recordRestock`, `recordAdjustment`, `verifyLedger` (design 6.1).
  - _Requirements: R3.1, R4.1 to R4.9, R5.7 to R5.9, R6.1 to R6.9_

- [x] 2.4 `inventory_repository_test.dart` (mandatory test T1)
  - Quantities `0.25`, `2.5`, `10.0` stored and summed exactly; `available_stock = current - reserved`.
  - Opening stock writes a `restock` movement; price edit throws `UnauthorizedPinException` without approval and succeeds with one; negative adjustment needs approval; adjustment below `reserved_stock` throws `InsufficientStockException`; `pcs` rejects `1.5`; deactivate with reserved stock rejected; unit change with history rejected; duplicate active name rejected.
  - `verifyLedger()` returns empty after a mixed sequence; direct `UPDATE`/`DELETE` on `stock_movements` fails.
  - _Requirements: R4, R5, R6, R2.6_

- [x] 2.5 Auth providers, lock flow and screens
  - `sessionProvider` (`Notifier`), lifecycle-based idle lock, `BiometricGateway` over `local_auth` (fall back to PIN), setup screen, profile picker, PIN pad using `NumericKeypad`, `OwnerPinDialog`, settings for lock timeout and biometric toggle.
  - go_router with redirects (design 9.2).
  - _Requirements: R1, R2.2, R2.7, R3.2_

- [x] 2.6 Inventory providers and screens
  - Product list with search and low-stock chip, product form (price fields prompt `OwnerPinDialog` on edit), restock and adjustment sheets (reason required, negative delta prompts the dialog), movement history with paging.
  - _Requirements: R4, R6.6 to R6.10_

- [x] 2.7 Theme and shared widgets
  - High-contrast light and dark Material 3 themes with 48 dp minimums. `NumericKeypad`, `StatusBadge`, `ConfirmationDialog`, `QtyField`, `KesText`.
  - Widget tests: keypad decimal point only for fractional units; tap targets at least 48 dp.
  - _Requirements: R21.6_

- [x] 2.8 **Gate 2**: `flutter analyze` and `flutter test` pass, including tests 1.8, 2.2, 2.4. Manual check: first-run setup, sign in as each role, create a product, a restock, and a gated price edit.

---

## Phase 3: POS and split payments

- [x] 3.1 Sales DAOs and `SalesRepository`
  - `SaleDao`, `PaymentDao`, shared helpers `_applyTenders`, `_insertMovement`, `_recomputeSale`, M-Pesa duplicate check (design 6.8), `SqliteException` to `DuplicateMpesaCodeException` translation.
  - `checkout`, `recordSalePayment`, `cancelSale` (design 6.2).
  - _Requirements: R3, R8, R9, R15_

- [x] 3.2 `sales_repository_test.dart` (mandatory tests T2 and T3)
  - **T2**: three-line cart with decimal quantities (for example 2.5 kg x 180, 0.25 bag x 750, 10 pcs x 25 = total 888) paid by Cash 500 plus M-Pesa 388; asserts total, `amount_paid`, `completed`, stock decrements, one `sale` movement per product with `reference_id = saleId`, two `Payment` rows, `recorded_by`, `sale_number` format and daily sequence.
  - Partial sale (needs customer), credit sale (needs customer), credit with no customer throws `CustomerRequiredException` and writes nothing.
  - `unit_cost_price` snapshot unchanged after a later `updateProductPrices`.
  - Insufficient stock on the second line rolls back the first line, sale row and payments.
  - Price override needs approval.
  - **T3**: duplicate code rejected across sales, within one request, with override on; code normalized from ` ab12cd34ef ` to `AB12CD34EF`; 9-character code rejected without override and accepted with it; `recordSalePayment` rejects an amount above balance.
  - `cancelSale`: needs approval; stock returned with `return` movements; negative refund payments inserted; sale excluded from receivables; double cancel rejected.
  - _Requirements: R8, R9, R15, R2_

- [x] 3.3 POS providers and screens
  - `CartNotifier` (immutable `CartState`, merge lines, price override flow with `OwnerPinDialog`, availability check). POS screen with product picker, cart, checkout screen with tender rows, `MpesaCodeField` (uppercase, override toggle), change-due display, customer picker (required when balance would be above zero).
  - _Requirements: R7, R8.3 to R8.8, R9_

- [x] 3.4 Receipts and sale detail
  - `ReceiptBuilder` text and PDF, receipt preview screen, share with `share_plus`, sale detail with cancel action (reason and `OwnerPinDialog`), pay-balance action.
  - Unit test: receipt text contains sale number, lines, each payment with code, balance due, and a CANCELLED marker when cancelled.
  - _Requirements: R8.11, R8.12, R15, R18.1 to R18.3_

- [x] 3.5 **Gate 3**: `flutter analyze`, `flutter test` (all earlier tests plus 3.2 and 3.4) pass. Manual check: split-payment sale, credit sale, duplicate code error message.

---

## Phase 4: Reservations and customer FIFO credit

- [x] 4.1 Customer DAO and `CustomerRepository`
  - Create and update (phone normalization to `+254...`), `findByPhone`, `watchWithBalances`, `openSalesFifo`, `settleDebt` (design 6.4).
  - _Requirements: R10, R14_

- [x] 4.2 `customer_repository_test.dart` (mandatory tests T5 and T3 bulk half)
  - **T5**: sales A=1,000 (oldest), B=500, C=2,000. Pay 1,200: A `completed`, B `partial` balance 300, C untouched; allocation rows have `is_bulk_settlement = 1`. Pay 3,500: all `completed`. Pay 3,501: `OverpaymentException(3500, 3501)` and zero rows written. Customer with no open sales: rejected.
  - Order is by `sale_date` then `id`, even when ids are not in date order. Cancelled sales are skipped. Cash settlement works without a code.
  - **T3 (bulk)**: one M-Pesa code is stored on several allocation rows without index violation; the same code a second time is rejected; a code already used by a non-bulk payment is rejected.
  - Phone normalization and validation cases (`0712345678`, `+254712345678`, `254112345678`, bad input).
  - _Requirements: R10, R14, R9.9_

- [x] 4.3 Reservation DAO and `ReservationRepository`
  - `createReservation`, `recordDeposit`, `convertToSale`, `cancelReservation`, `expireOverdue`, `refundDeposit` (design 6.3). Add `Sale.reservation_id` link and unique index (already in schema).
  - _Requirements: R11, R12, R13, R2_

- [x] 4.4 `reservation_repository_test.dart` (mandatory test T4)
  - Hold of 5 bags: `reserved_stock +5`, `available_stock -5`, `reservation_hold` movement, `current_stock` unchanged. Hold beyond available throws `InsufficientStockException` with no rows written. No customer throws `CustomerRequiredException`.
  - Deposit of 2,000 creates one `Payment` with `reservation_id`, `sale_id` null, dated today (appears in that day's cash flow). Deposit above total rejected. Duplicate M-Pesa deposit code rejected.
  - Conversion (total 5,000, deposit 2,000, pickup 1,000 cash): `amount_paid = 3000`, `balance = 2000`, `partial`, exactly 2 payments, deposit row now has `sale_id`, `reserved_stock` and `current_stock` both down by the held quantity, `available_stock` unchanged, one `reservation_release` and one `sale` movement per product, reservation `collected`, `unit_price = agreed_unit_price` even after the selling price changed, `unit_cost_price` is the cost at conversion.
  - Conversion with deposit equal to total and no pickup gives `completed` and zero new payments. Pickup that exceeds total rejected. Second conversion, or converting a cancelled or expired hold, throws `InvalidStateTransitionException`. A forced failure mid-conversion leaves everything unchanged.
  - Cancel and expire release stock; `expireOverdue` only touches reservations past the cutoff and with a date. Refund needs approval, creates negative payments, zeroes `deposit_amount`, and is rejected on `active` or `collected`.
  - Cancelling a sale that came from a reservation leaves the reservation `collected` and refunds the deposit and pickup.
  - _Requirements: R11, R12, R13, R15.5, R5.7_

- [x] 4.5 Customer and reservation providers and screens
  - Customer list (debt filter), profile with open sales and payments, "Settle debt" screen (single tender, live FIFO preview, allocation summary on success). Reservation list, create screen (customer required, locked prices, optional deposit, expected date), detail screen (add deposit, convert with pickup tenders, cancel, refund via `OwnerPinDialog`). Run `expireOverdue()` on start, resume and list open.
  - Hold slip PDF and text.
  - _Requirements: R10, R11, R12, R13, R14.9, R18.4_

- [x] 4.6 **Gate 4**: `flutter analyze`, `flutter test` (all earlier tests plus 4.2 and 4.4) pass. Manual check: hold, deposit, convert; settle debt across two sales; overpayment message.

---

## Phase 5: Dashboard, reports and VACUUM INTO backup

- [x] 5.1 Dashboard and report DAOs
  - `DashboardDao` streams and `ReportDao` queries from design 7. `todayRangeProvider` with midnight rollover and resume listener.
  - _Requirements: R16, R17.1 to R17.4_

- [x] 5.2 `report_repository_test.dart`
  - Takings split by method includes deposits (on the day received), bulk settlements and refunds (negative, on refund day). Margin uses `unit_cost_price` snapshot, so a later cost change does not move it. Cancelled sales excluded from sales value, margin and receivables. EAT boundary: a payment at 21:00 UTC on day D falls on EAT day D+1. Monthly per-day grouping totals equal the monthly total. Stream emits after a new sale commits (test with `expectLater` on `watch()`).
  - Low-stock count uses `available_stock <= min_stock_level`.
  - _Requirements: R16, R17_

- [x] 5.3 Dashboard screen
  - Tiles for takings (Cash, M-Pesa, total), sales today, outstanding credit, low stock, active reservations, tap-through filters, Owner-only margin tile and backup reminder.
  - _Requirements: R16, R19.7_

- [x] 5.4 Reports screens and exporters
  - Day and month pickers, summary and per-day table, empty state. `ReportExporter` CSV and PDF, share through `share_plus`. Reports route Owner-only.
  - Unit tests: CSV quoting of commas and quotes, formula neutralization, integer KES in CSV, PDF generation returns non-empty bytes.
  - _Requirements: R17.5 to R17.9_

- [x] 5.5 `BackupService`
  - `createBackup` with `VACUUM INTO ?` outside a transaction, read-only integrity check, share, cleanup, `last_backup_at` (design 8.1).
  - _Requirements: R19_

- [x] 5.6 `RestoreService`
  - Owner approval, copy to app-private temp, candidate validation, snapshot, close and swap, delete `-wal` and `-shm`, reopen, rollback on failure, forced sign-out (design 8.2). Settings screens (Owner only) with confirmation summary.
  - _Requirements: R20, R2.1, R2.6_

- [x] 5.7 `backup_service_test.dart`
  - Use a file database in a temp directory. Backup file opens, passes `integrity_check`, contains the same sale and stock rows, and no `-wal` file is needed. Partial file deleted on failure. Restore rejects: random bytes, truncated file, newer `user_version`, missing tables, zero owners. Restore without a valid approval throws before touching the picker. Restore of a good file replaces data; a forced reopen failure restores the snapshot.
  - _Requirements: R19, R20_

- [x] 5.8 **Gate 5**: `flutter analyze`, `flutter test` pass, including 5.2, 5.4 and 5.7.

---

## Phase 6: Hardening and acceptance

- [x] 6.1 Offline and layering audit
  - Search `lib/` for `http`, `dio`, `firebase`, `supabase`, `hive`, `provider:`, `bloc`, `riverpod_generator`, `sqlcipher`. Search for `double` used with money or quantity. Search widgets and providers for DAO write calls. Confirm the release manifest merge has no `INTERNET` permission (`flutter build apk --release`, then inspect the merged manifest).
  - _Requirements: R21.1, R21.3, R21.4, R21.12_

- [x] 6.2 Performance check
  - Seed 200 products and 20,000 sales in a debug-only test. Measure POS open, add-to-cart and a 10-line checkout against R21.5, and check query plans use the indexes in design 3.4 (`EXPLAIN QUERY PLAN` in a test for the FIFO, daily report and M-Pesa lookup queries).
  - _Requirements: R21.5_

- [x] 6.3 Accessibility and privacy pass
  - Verify 48 dp targets and text scale 1.3 on cart, checkout and PIN screens. Confirm no PIN, M-Pesa code or phone number appears in logs (`debugPrint` audit).
  - _Requirements: R21.6, R21.10_

- [x] 6.4 End-to-end acceptance on a device
  - Walk the flows: setup, sale with Cash + M-Pesa split, credit sale, FIFO settlement, hold with deposit then conversion, sale cancellation, backup, wipe app data, restore on the fresh install, confirm totals match.
  - _Requirements: all_

- [x] 6.5 **Final gate**: `flutter analyze`, full `flutter test`, and the five mandatory test groups (T1 to T5) pass.

## Phase 7: Expense tracking (schema v2)

- [x] 7.1 Schema v2: `expense_categories` and `expenses`
  - `schemaVersion` 2. `onCreate` and `onUpgrade` (from 1) create both tables, `idx_expenses_date_status`, `ux_expense_categories_name` (NOCASE), `trg_expenses_no_delete`, and seed Transport, Food, Electricity, Transaction Cost, Other. Restore accepts `user_version` 1 or 2 and checks the tables required for that version.
- [x] 7.2 `ExpenseDao` and `ExpenseRepository`
  - Categories (trimmed, case-insensitive unique, Owner PIN). Log (amount > 0, cash or M-Pesa, not after today in EAT, note required for Other). Edit and void with single-use Owner approvals spent after commit. Expenses are voided, never deleted.
- [x] 7.3 Dashboard and reports
  - Net cash and net M-Pesa after today's active expenses; today's expenses tile (both roles); net profit tile (Owner only, as margin). Reports, CSV and PDF: total expenses, net money after expenses, net profit, per-day expense column and an itemised expenses section.
- [x] 7.4 `/expenses` screen and form
  - Today / This week / This month, category chips, show voided; log form with Owner-PIN `+ Add category`; tap an active expense to edit or void with the Owner PIN.
- [x] 7.5 Tests
  - `expense_repository_test.dart` (incl. v1 to v2 migration and v1 restore validation), expense cases in `report_repository_test.dart` and `report_exporter_test.dart`, `expenses_flow_test.dart`, 1.3x text and 48 dp check in `accessibility_test.dart`, static audits in `architecture_test.dart`.
- [x] 7.6 Manual check on a device: log a cash and an M-Pesa expense, see net cash and net profit drop; edit and void with the Owner PIN; restore a v1 backup and confirm the default categories appear.

## Phase 8: Daily, weekly and monthly sales and expenses reports
- [x] 8.1 Period calculation
  - `ReportRange.of(ReportPeriodType.day | week | month, anchor)` with EAT boundaries (21:00 UTC midnight). Week is Monday 00:00 EAT to Sunday 23:59:59.999 EAT; month is the 1st to the last day. Previous / next anchors and `isLatest(now)` to block future periods. Labels `Tue, 8 Dec 2026`, `7 Dec – 13 Dec 2026`, `December 2026`.
- [x] 8.2 `ReportDao` and `ReportRepository`
  - `report(type, anchor)` returns `PeriodReport` with `grossMargin`, `totalExpenses` (active only) and `netProfit`, `expensesByCategory` ordered by `totalAmount DESC, categoryName ASC`, and zero-filled `dayRows` for every day of the period.
- [x] 8.3 `ReportsScreen`
  - Owner only. Daily / Weekly / Monthly selector, Previous / Next stepper (Next disabled on the current period), headline cards with a highlighted loss, expenses by category with an empty state, and a day-by-day table for Weekly and Monthly. 48 dp controls; strings in `app_strings.dart`.
- [x] 8.4 `ReportExporter.toPdf`
  - Shop header and exact EAT span, headline block with sales and cash-flow totals, expenses by category, day-by-day table (Weekly and Monthly), itemised sales and active expenses, paginated with a page footer.
- [x] 8.5 Tests
  - `test/core/report_period_test.dart` (week and month boundaries, stepping, `isLatest`), Phase 8 group in `report_repository_test.dart` (math excluding voided expenses and cancelled sales, category grouping, day rows summing to week and month totals), PDF tests for all three modes in `report_exporter_test.dart`, stepping flow in `dashboard_reports_flow_test.dart`, 1.3x text on 360 dp in `accessibility_test.dart`.
- [x] 8.6 **Gate 8**: `dart run build_runner build`, `flutter analyze`, `flutter test`, `flutter build apk --release`.
- [x] 8.7 Manual check on a device: switch Daily / Weekly / Monthly, step back and confirm Next stops at the current period, log an expense and see net profit drop (and turn red when negative), export and open the PDF for each mode.

## Phase 9: PIN recovery, restore PIN preservation, Items Sold and PIN-free price adjustments (schema v3)
- [x] 9.1 Schema v3
  - `schemaVersion` 3. `onUpgrade` from 1 and 2 adds `app_settings.owner_recovery_code_hash` and `owner_recovery_code_salt`, adds `sale_items.original_unit_price` backfilled to `unit_price`, and creates `audit_log`. `RestoreService.validate` accepts `user_version` 1, 2 or 3 and checks the v3 columns when the version is 3 (design 13.1).
- [x] 9.2 Owner Recovery Code
  - `RecoveryCodeGenerator` (`XXXX-XXXX-XXXX`, unambiguous alphabet), salted PBKDF2 hash through `PinHasher.hashSecret`. Two-step first-run setup with a "saved" confirmation; "Set up PIN recovery" prompt in Owner Settings for upgraded shops (design 13.2).
- [x] 9.3 Settings > Security & PINs
  - Owner: Change Owner PIN, Reset Staff PIN (clears the Staff lockout), Regenerate Recovery Code (Owner PIN, shown once). Staff: Change Staff PIN (design 13.4).
- [x] 9.4 Forgotten Owner PIN
  - 48 dp **Forgot Owner PIN?** on the Owner PIN screen. The code check shares the Owner lockout counter and cooldown; success sets the new PIN, clears the lockout and rotates the code (design 13.3).
- [x] 9.5 Keep this phone's PINs on restore
  - `restore(..., preserveCurrentPins = true)` captures PIN hashes, the biometric setting and the recovery hash before closing, then updates the restored rows in place by role after reopening. Restore dialog switch, on by default, with help text (design 13.5).
- [x] 9.6 Items Sold tab
  - Receipts | Items Sold selector, product-name search, Today / This Week / This Month / All chips on EAT boundaries, newest first, cancelled sales excluded, Price adjusted tag, tap opens the receipt (design 13.6).
- [x] 9.7 PIN-free checkout price adjustments
  - No Owner PIN for cart prices; positive integers only. `original_unit_price` on every line, one `audit_log` row per adjusted line, Price adjusted (Was KES X) in the cart, receipt text and PDF, Items Sold, and Owner Reports (screen, CSV, PDF) (design 13.7).
- [x] 9.8 Tests
  - `test/core/recovery_code_test.dart`, `test/core/sold_items_period_test.dart`, `test/data/repositories/auth_recovery_test.dart`, `test/data/repositories/sold_items_test.dart`, the price-adjustment group in `sales_repository_test.dart`, `cart_notifier_test.dart`, `test/data/database/migration_v3_test.dart` (v1 and v2 to v3), `test/data/services/restore_preserve_pins_test.dart`, widget and 1.3x text / 48 dp checks in `test/features/phase9_flow_test.dart`, the updated setup flow in `app_flow_test.dart` and cart flow in `accessibility_test.dart`.
- [x] 9.9 **Gate 9**: `dart run build_runner build`, `flutter analyze`, `flutter test`, `flutter build apk --release`.
- [x] 9.10 Manual check on a device: a fresh install shows the Recovery Code and requires confirming it was saved; upgrade an existing v2 install and generate a code from the Settings prompt; reset a forgotten Owner PIN with the code and confirm the old code no longer works; restore a backup from another phone with the switch on (this phone's PINs still work) and off (the backup's PINs work); sell at an adjusted price as Staff without a PIN and find the tag in the cart, receipt PDF, Items Sold and the Owner report.
