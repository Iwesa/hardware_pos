# Requirements Document: Hardware POS (Offline Inventory & Point of Sale)

## Introduction

An offline-first Android app for one construction hardware shop in Kenya. It runs on a single device for one Owner and one Staff member, with fewer than 200 active SKUs. It tracks decimal stock, sells for cash, M-Pesa, split tender or credit, holds goods for customers ("Buy Now, Collect Later"), tracks customer debt, and produces daily and monthly reports. Data never leaves the device except through user-initiated file sharing.

Governing constraints come from `.kiro/steering/product.md`, `tech.md`, `structure.md` and `coding-standards.md`. Nothing here may contradict them.

## Glossary

| Term | Meaning |
|---|---|
| **KES** | Kenyan Shilling. Stored as whole-shilling `int`. Never `double`. |
| **StockQty** | Value object wrapping a scaled `int` (thousandths). `1.000 = 1000`, so `2.5 kg = 2500`. |
| **available_stock** | `current_stock - reserved_stock`. Derived, never stored. |
| **Ledger** | The append-only `StockMovement` table. |
| **Owner / Staff** | The two local profiles. Each has its own PIN. |
| **Session user** | The profile that is currently signed in. Its id becomes `recorded_by`. |
| **Owner approval** | A single-use, short-lived token issued after the Owner PIN is verified. Required by gated actions. |
| **Open sale** | A non-cancelled `Sale` with `balance > 0` (status `credit` or `partial`). |
| **Bulk settlement** | A lump-sum debt payment allocated FIFO across a customer's open sales. Its `Payment` rows have `is_bulk_settlement = 1`. |
| **Tender** | One payment line: method (`cash` or `mpesa`), amount, optional M-Pesa code. |
| **EAT** | East Africa Time, UTC+3, no daylight saving. All "day" and "month" boundaries use EAT. |
| **EARS** | Easy Approach to Requirements Syntax (WHEN / IF / WHILE / WHERE ... THE system SHALL ...). |

## Assumptions and decisions to confirm

These fill gaps in the brief. Each is reflected in the criteria below. Reject or change any before implementation starts.

| # | Assumption | Where |
|---|---|---|
| A1 | `Sale.reservation_id` (nullable, unique when set) is added to link a converted sale to its reservation. It is the only schema addition to the steering data model besides the supporting `shop_users` and `app_settings` tables. | R12 |
| A2 | Sale cancellation refunds every payment. It inserts negative `Payment` rows (a refund is a `Payment` with `amount < 0`). Store credit is out of scope. | R15 |
| A3 | Refunding a reservation deposit is a separate Owner-PIN-gated action on a `cancelled` or `expired` reservation. Cancel and expire never move money. | R13 |
| A4 | Biometric unlock only resumes the session after an idle lock. A cold start always needs profile selection plus PIN, because biometrics cannot tell the two profiles apart. | R1 |
| A5 | Backup export and restore screens are visible to the Owner session only. A backup contains PIN hashes, and a 4 to 6 digit PIN falls quickly to offline guessing. | R19, R20 |
| A6 | Units `pcs` and `pair` accept whole quantities only. `kg`, `bag`, `m` and `litre` accept up to 3 decimal places. | R5 |
| A7 | Staff may create products (including initial prices). Only editing the prices of an existing product needs Owner approval. | R4 |
| A8 | A POS line price that differs from `Product.selling_price` counts as a price change and needs Owner approval. | R7 |
| A9 | A lump-sum debt payment uses one tender. To split cash and M-Pesa, record two settlements. | R14 |
| A10 | Partial returns are out of scope. Returns happen only through full sale cancellation. | R15 |
| A11 | `Customer.phone` is required and stored as `+254XXXXXXXXX`. | R10 |
| A12 | "Today's takings" means net cash flow (payments minus refunds) dated today, split by method. "Sales today" means the value of non-cancelled sales dated today. The dashboard shows both. | R16 |

---

## Requirement 1: App lock and profiles

**User story:** As the shop owner, I want the app locked behind a biometric or PIN check and separate Owner and Staff profiles, so that only authorized people operate the till.

### Acceptance criteria

1. WHEN the app is launched for the first time, THE system SHALL show a setup flow that collects the shop name, shop phone, a new Owner PIN and a new Staff PIN, and SHALL block access to every other screen until setup completes.
2. THE system SHALL accept a PIN only if it is 4 to 6 digits.
3. THE system SHALL store each PIN as a salted, iterated HMAC-SHA256 hash and SHALL NOT store or log any PIN in plain text.
4. WHEN the app cold-starts after setup, THE system SHALL show a profile picker (Owner or Staff) followed by a PIN entry for that profile.
5. WHEN the correct PIN is entered, THE system SHALL create a session for that profile and SHALL use its user id as `recorded_by` for every write made in that session.
6. IF a wrong PIN is entered 5 times in a row for a profile, THEN THE system SHALL lock that profile for 30 seconds, doubling the lock time on each further failed streak up to 15 minutes, and SHALL show the remaining time.
7. IF a profile is locked out, THEN THE system SHALL reject PIN verification for it without checking the PIN.
8. WHEN the app has been in the background or idle longer than the lock timeout (default 60 seconds, configurable by the Owner to 30 s, 1 min, 5 min or Immediately), THE system SHALL show the lock screen and keep the session user.
9. WHERE the device has enrolled biometrics and the Owner has enabled biometric unlock, THE system SHALL offer a biometric prompt on the lock screen and SHALL resume the existing session on success.
10. IF biometric authentication fails, is cancelled, or is unavailable, THEN THE system SHALL fall back to PIN entry for the session user.
11. WHEN the Owner changes the Staff PIN, THE system SHALL require the Owner PIN and SHALL NOT require the old Staff PIN.
12. WHEN a user changes their own PIN, THE system SHALL require the current PIN first and SHALL reset the failed-attempt counter on success.
13. WHEN the Owner signs out or the Staff user signs out, THE system SHALL clear the session and any unused Owner approval.

## Requirement 2: Owner PIN gate

**User story:** As the shop owner, I want sensitive actions to need my PIN even when Staff is using the device, so that prices, stock and money cannot be changed without me.

### Acceptance criteria

1. THE system SHALL require verified Owner PIN approval before: changing `cost_price` or `selling_price` of an existing product; recording a negative stock adjustment; selling at a price different from `selling_price`; cancelling a sale; refunding a reservation deposit; restoring a database backup.
2. WHEN a gated action is started, THE system SHALL show an Owner PIN dialog, even when the session user is the Owner.
3. WHEN the Owner PIN is correct, THE system SHALL issue an approval bound to that single action type, valid for 60 seconds and usable once.
4. IF the PIN is wrong, THEN THE system SHALL raise `UnauthorizedPinException`, make no change to any data, and count the failure toward Owner lockout (R1.6).
5. IF the Owner profile is locked out, THEN THE system SHALL reject the gated action and show the remaining lock time.
6. IF a repository method that needs approval is called with a missing, expired, already-used or wrong-action approval, THEN THE repository SHALL throw `UnauthorizedPinException` before writing anything.
7. WHEN the PIN dialog is cancelled, THE system SHALL abort the action with no side effects.
8. THE system SHALL NOT let Staff PIN entry satisfy an Owner-gated action.

## Requirement 3: Audit tagging

**User story:** As the shop owner, I want every transaction to name who recorded it, so that I can trace mistakes.

### Acceptance criteria

1. THE system SHALL store `recorded_by` (a `shop_users.id`) on every `Sale`, `Reservation`, `Payment` and `StockMovement` row.
2. THE system SHALL derive `recorded_by` from the session user and SHALL NOT let the UI supply an arbitrary value.
3. IF a repository write is called with a `recorded_by` that does not exist, THEN THE system SHALL reject it through the foreign key.
4. WHEN a sale, reservation, payment or movement is displayed in detail, THE system SHALL show the recording user's display name and the EAT timestamp.

## Requirement 4: Product catalog

**User story:** As staff, I want to maintain the product list, so that I can find and sell items quickly.

### Acceptance criteria

1. THE system SHALL store per product: `name`, optional `category`, `unit` (one of `pcs`, `kg`, `bag`, `m`, `litre`, `pair`), `cost_price` (int KES), `selling_price` (int KES), `current_stock`, `reserved_stock`, `min_stock_level`, `notes`, `is_active`.
2. THE system SHALL require a non-empty trimmed `name` of at most 80 characters, a `cost_price >= 0` and a `selling_price > 0`.
3. IF an active product with the same name (case-insensitive) exists, THEN THE system SHALL reject creating or renaming another active product to that name.
4. WHEN a product is created with opening stock greater than zero, THE system SHALL record the opening stock as a `restock` movement with reason "Opening stock" in the same transaction.
5. WHEN `cost_price` or `selling_price` of an existing product is changed, THE system SHALL require Owner approval (R2).
6. WHEN only non-price fields are changed (name, category, unit, min level, notes), THE system SHALL NOT require Owner approval, except that changing `unit` on a product with any ledger rows SHALL be rejected.
7. WHEN a product is deactivated, THE system SHALL keep the row and its history, hide it from POS and reservation pickers, and keep it visible in reports and inventory (filterable).
8. IF a product has `reserved_stock > 0`, THEN THE system SHALL reject deactivating it.
9. THE system SHALL NOT hard-delete products.
10. WHEN the user searches the catalog, THE system SHALL filter by name or category with a case-insensitive substring match and show results while typing.
11. THE system SHALL flag a product as low stock WHEN `available_stock <= min_stock_level`.

## Requirement 5: Scaled quantities and availability

**User story:** As staff, I want to sell 0.25 bag or 2.5 kg exactly, so that stock never drifts from rounding.

### Acceptance criteria

1. THE system SHALL represent every stock quantity as `StockQty`, wrapping an `int` of thousandths, and SHALL NOT use `double` for money or quantity anywhere.
2. THE system SHALL persist quantity columns through a Drift `TypeConverter<StockQty, int>`.
3. WHEN the user enters a quantity string, THE system SHALL parse it with integer arithmetic only, accept at most 3 decimal places, and reject negative, empty, non-numeric or over-precise input (for example `0.2505`).
4. THE system SHALL parse `0.25` as 250, `2.5` as 2500, `10.0` as 10000 and format them back as `0.25`, `2.5` and `10`.
5. WHERE the unit is `pcs` or `pair`, THE system SHALL reject fractional quantities (A6).
6. THE system SHALL compute a line total as `round_half_up(quantity_thousandths * unit_price / 1000)` in whole KES. For example, 0.25 bag at KES 750 gives KES 188, and 2.5 kg at KES 180 gives KES 450.
7. THE system SHALL compute `available_stock = current_stock - reserved_stock` and SHALL display it wherever stock is shown for selling or holding.
8. THE database SHALL enforce `current_stock >= 0`, `reserved_stock >= 0` and `reserved_stock <= current_stock` with `CHECK` constraints.
9. IF a sale or hold requests more than `available_stock`, THEN THE system SHALL throw `InsufficientStockException` naming the product, the requested quantity and the available quantity, and SHALL write nothing.

## Requirement 6: Append-only stock ledger and adjustments

**User story:** As the shop owner, I want every stock change recorded permanently, so that I can explain any quantity.

### Acceptance criteria

1. THE system SHALL change `current_stock` or `reserved_stock` only together with inserting a matching `StockMovement` row in the same transaction.
2. THE system SHALL use these movement types: `sale`, `restock`, `adjustment`, `return` (change `current_stock`) and `reservation_hold`, `reservation_release` (change `reserved_stock`).
3. THE system SHALL store `quantity_delta` as a signed `StockQty`, never zero.
4. THE database SHALL reject any `UPDATE` or `DELETE` on `stock_movements` through triggers.
5. FOR EVERY product, THE system SHALL keep `current_stock` equal to the sum of deltas of `sale`, `restock`, `adjustment` and `return` rows, and `reserved_stock` equal to the sum of deltas of `reservation_hold` and `reservation_release` rows. A `verifyLedger()` check SHALL report any product that violates this.
6. WHEN the user records a restock, THE system SHALL require a quantity greater than zero and SHALL add it to `current_stock`.
7. WHEN the user records an adjustment, THE system SHALL require a non-empty reason of at most 200 characters.
8. WHEN an adjustment has a negative delta, THE system SHALL require Owner approval (R2).
9. IF an adjustment would make `current_stock` lower than `reserved_stock`, THEN THE system SHALL reject it with `InsufficientStockException`.
10. WHEN a product's movement history is opened, THE system SHALL list movements newest first with type, signed quantity, reason, user and EAT time, and SHALL page results 50 at a time.

## Requirement 7: POS cart

**User story:** As staff, I want to build a multi-item cart quickly, so that customers are served fast.

### Acceptance criteria

1. WHEN the user taps an active product, THE system SHALL add it to the cart with quantity 1 (or the smallest sellable step for fractional units) and merge it into the existing line if the product and price match.
2. THE system SHALL let the user set a line quantity with a numeric keypad that supports a decimal point only for units that allow fractions.
3. THE system SHALL show, for each line, the unit price, quantity, line total (R5.6) and the product's `available_stock`.
4. IF the cart quantity of a product (summed over lines) exceeds its `available_stock`, THEN THE system SHALL show an inline error and SHALL disable checkout.
5. WHEN the user edits a line price to a value other than `selling_price`, THE system SHALL require Owner approval (R2) before accepting it, and SHALL revert the price if approval fails (A8).
6. THE system SHALL compute the cart total as the sum of line totals.
7. WHEN the cart is empty, THE system SHALL disable checkout.
8. THE system SHALL keep the cart in memory while the app is locked and clear it on sign-out.

## Requirement 8: Checkout, split payments and sale status

**User story:** As staff, I want to take cash, M-Pesa, both, or leave a balance on credit, so that I can close any real sale.

### Acceptance criteria

1. WHEN checkout is confirmed, THE system SHALL, in one transaction: create the `Sale` and `SaleItem` rows, decrease `current_stock`, insert one `sale` movement per product, and insert one `Payment` row per tender.
2. WHEN a `SaleItem` is created, THE system SHALL snapshot the product's current `cost_price` into `unit_cost_price`, so later cost changes do not alter historical margin.
3. THE system SHALL accept zero or more tenders per sale. Each tender SHALL have an amount greater than zero.
4. WHEN a cash tender exceeds the amount still due, THE POS SHALL show the change due, and THE system SHALL persist only the applied amount.
5. IF the total of tenders exceeds the sale total on a non-cash tender, THEN THE system SHALL throw `OverpaymentException`.
6. THE system SHALL set `amount_paid` to the sum of tenders and `balance = total_amount - amount_paid`.
7. THE system SHALL set `status` to `completed` WHEN `balance == 0`, `partial` WHEN `0 < amount_paid < total_amount`, and `credit` WHEN `amount_paid == 0`.
8. IF `balance > 0` and no customer is selected, THEN THE system SHALL throw `CustomerRequiredException` and write nothing.
9. THE system SHALL generate `sale_number` as `S-YYYYMMDD-NNNN` (EAT date, daily sequence from 0001), unique across the table.
10. IF any step of checkout fails, THEN THE system SHALL roll back the entire transaction, leaving stock, sales and payments unchanged.
11. WHEN checkout succeeds, THE system SHALL show the receipt preview with share actions (R18) and clear the cart.
12. THE system SHALL permit recording a later payment on an open sale (R9.7 rules for codes apply). WHEN it does, THE system SHALL insert a non-bulk `Payment`, update `amount_paid`, `balance` and `status`, and SHALL reject an amount above `balance`.

## Requirement 9: M-Pesa code validation

**User story:** As the shop owner, I want every M-Pesa code captured once and checked, so that a code cannot be reused to fake a payment.

### Acceptance criteria

1. WHEN an M-Pesa tender is entered, THE system SHALL normalize the code with `.trim().toUpperCase()` before validation and before persistence.
2. THE system SHALL validate the normalized code against `^[A-Z0-9]{10}$`.
3. WHERE the user has switched on the manual override for that tender (for bank-to-M-Pesa or paybill transfers), THE system SHALL skip the regex but still require a non-empty normalized code of at most 30 characters.
4. IF the code is invalid and the override is off, THEN THE system SHALL throw `InvalidMpesaCodeException` and write nothing.
5. IF a non-bulk `Payment` with the same normalized code already exists, THEN THE system SHALL throw `DuplicateMpesaCodeException` showing which sale or reservation used it, and write nothing. This applies even when the override is on.
6. IF two tenders in one request carry the same code, THEN THE system SHALL throw `DuplicateMpesaCodeException`.
7. THE database SHALL enforce uniqueness with a partial unique index on `payments(mpesa_code) WHERE mpesa_code IS NOT NULL AND is_bulk_settlement = 0`.
8. IF an insert violates that index despite the check, THEN THE system SHALL translate the constraint error to `DuplicateMpesaCodeException`.
9. WHERE `is_bulk_settlement = 1`, THE system SHALL allow the same code on several rows of the same settlement, but SHALL reject a code that already exists on any payment outside that settlement.
10. THE system SHALL require `mpesa_code` for every positive `mpesa` payment and SHALL reject any `cash` payment that carries one. Refund rows (negative amount) have no code.

## Requirement 10: Customers

**User story:** As staff, I want customer profiles with their debt, so that I can sell on credit and chase balances.

### Acceptance criteria

1. THE system SHALL store `name`, `phone`, `notes` and `created_at` per customer.
2. THE system SHALL require a trimmed name of 1 to 80 characters and a Kenyan phone number matching `^(?:\+?254|0)[17]\d{8}$`, stored as `+254XXXXXXXXX` (A11).
3. IF another customer already has the same normalized phone, THEN THE system SHALL show a warning and let the user continue.
4. THE system SHALL compute each customer's outstanding receivable as the sum of `balance` over their open sales.
5. WHEN the customer list is shown, THE system SHALL order by outstanding balance (highest first) when the "With debt" filter is on, and otherwise by name.
6. WHEN a customer profile is opened, THE system SHALL list open sales oldest first, show total outstanding, list recent payments, and offer the debt settlement action (R14).
7. THE system SHALL NOT delete customers.

## Requirement 11: Reservations and deposits

**User story:** As staff, I want to hold goods for a named customer at today's price with an optional deposit, so that they can collect later without the price or stock changing.

### Acceptance criteria

1. IF a reservation is created without a customer, THEN THE system SHALL throw `CustomerRequiredException` and write nothing.
2. WHEN a reservation is created, THE system SHALL, in one transaction: insert the `Reservation` (status `active`) and its `ReservationItem` rows with `agreed_unit_price` locked from the price in force; increase each product's `reserved_stock`; insert one `reservation_hold` movement per product; and insert a deposit `Payment` if a deposit was given.
3. IF any product's requested quantity exceeds its `available_stock`, THEN THE system SHALL throw `InsufficientStockException` and write nothing.
4. WHEN a line price differs from `selling_price`, THE system SHALL require Owner approval (A8).
5. THE system SHALL store `expected_collection_date` as optional, and SHALL reject a date earlier than today (EAT).
6. WHEN a deposit is recorded, THE system SHALL insert a `Payment` with `reservation_id` set, `sale_id` null, `is_bulk_settlement = 0`, and `payment_date` equal to the day received, so that the daily Cash and M-Pesa report includes it that day.
7. THE system SHALL apply the M-Pesa rules of R9 to deposits.
8. THE system SHALL keep `Reservation.deposit_amount` equal to the net of its deposit payments (sum of positive deposits minus refunds).
9. IF total deposits would exceed the reservation total (sum of `agreed_unit_price` times quantity), THEN THE system SHALL throw `OverpaymentException`.
10. WHILE a reservation is `active`, THE system SHALL let the user record additional deposits.
11. THE system SHALL NOT allow editing the items of an existing reservation. The user cancels and recreates it instead.
12. WHILE a product has held stock, THE system SHALL show it as reserved and exclude it from `available_stock`.

## Requirement 12: Reservation conversion to sale

**User story:** As staff, I want one tap to turn a hold into a sale when the customer collects, with the deposit counted exactly once.

### Acceptance criteria

1. WHEN the user converts an `active` reservation, THE system SHALL execute one transaction that: creates the `Sale` for the reservation's customer using the locked `agreed_unit_price` values; creates `SaleItem` rows with `unit_cost_price` snapshotted at conversion time; decrements `reserved_stock` and `current_stock` of each product; inserts a `reservation_release` movement (negative `reserved_stock`) and a `sale` movement (negative `current_stock`) per product; links the existing deposit `Payment` rows to the new sale; inserts any pickup `Payment`; and sets the reservation to `collected`.
2. THE system SHALL carry `deposit_amount` into `Sale.amount_paid`.
3. THE system SHALL NOT insert a new `Payment` row for the original deposit. It SHALL only set `sale_id` on the existing deposit rows, leaving amount, method, code and date unchanged.
4. WHEN pickup payment is given, THE system SHALL insert it as a normal payment with `sale_id` set, and `amount_paid` SHALL equal deposit plus pickup.
5. THE system SHALL set the sale status by R8.7. A prior deposit equal to the total with no pickup payment gives `completed`.
6. IF deposit plus pickup exceeds the total, THEN THE system SHALL throw `OverpaymentException`.
7. IF balance remains, THEN THE system SHALL create the sale as `partial` (or `credit` if nothing has been paid) under the reservation's customer.
8. THE conversion SHALL leave each product's `available_stock` unchanged, because current and reserved stock fall by the same quantity.
9. IF the reservation is `collected`, `cancelled` or `expired`, THEN THE system SHALL throw `InvalidStateTransitionException`.
10. THE system SHALL store the new sale's `reservation_id` and SHALL make a second conversion of the same reservation impossible (unique index plus status check).
11. FOR a reservation with a total of KES 5,000, a deposit of KES 2,000 and a pickup payment of KES 1,000 cash, THE resulting sale SHALL have `amount_paid = 3000`, `balance = 2000`, status `partial`, and exactly two `Payment` rows (the original deposit and the pickup).
12. IF any step fails, THEN THE system SHALL roll back and leave the reservation `active` with stock and payments unchanged.

## Requirement 13: Cancel, expire and refund holds

**User story:** As staff, I want to release held stock when a customer drops or misses a hold, and as owner I want control over returning deposits.

### Acceptance criteria

1. WHEN the user cancels an `active` reservation, THE system SHALL, in one transaction, decrease `reserved_stock` per product, insert `reservation_release` movements, and set status `cancelled`.
2. WHEN the app starts, resumes, or opens the Reservations screen, THE system SHALL expire every `active` reservation whose `expected_collection_date` is before today (EAT), by the same steps with status `expired`.
3. THE system SHALL NOT expire a reservation that has no `expected_collection_date`.
4. WHEN a reservation is cancelled or expired with a deposit, THE system SHALL keep the deposit payments unchanged and SHALL show "Deposit held: KES X, refund available".
5. WHEN the Owner chooses to refund the deposit of a `cancelled` or `expired` reservation, THE system SHALL require Owner approval, insert one negative `Payment` per original deposit payment (same method, no code, `payment_date` now), and set `deposit_amount` to 0.
6. IF the reservation is `active` or `collected`, THEN refunding a deposit SHALL throw `InvalidStateTransitionException`.
7. IF a reservation is not `active`, THEN cancelling or expiring it SHALL throw `InvalidStateTransitionException`.
8. WHEN holds are released, THE system SHALL add the quantity back to `available_stock`.

## Requirement 14: FIFO credit settlement

**User story:** As staff, I want to take a lump sum from a customer and have it clear their oldest debts first.

### Acceptance criteria

1. WHEN the user submits a customer debt payment with one tender, THE system SHALL, in one transaction, allocate the amount across the customer's open sales ordered by `sale_date` ascending, then `id` ascending.
2. FOR EACH allocation, THE system SHALL insert a `Payment` with `sale_id`, the allocated amount, the tender method, the tender code, and `is_bulk_settlement = 1`, and SHALL update that sale's `amount_paid`, `balance` and `status` (R8.7).
3. THE system SHALL allocate to a sale the lesser of the remaining amount and the sale's balance, so only the last touched sale may remain `partial`.
4. IF the amount exceeds the customer's total outstanding balance, THEN THE system SHALL throw `OverpaymentException` stating the outstanding total, and write nothing. THE system SHALL NOT create customer credit.
5. IF the customer has no open sales, THEN THE system SHALL throw `OverpaymentException` with an outstanding total of 0.
6. WHERE the tender is `mpesa`, THE system SHALL normalize and validate the code (R9) and SHALL reject a code that already appears on any payment.
7. THE system SHALL attach the same M-Pesa code to every allocation row of the settlement and SHALL NOT trigger the uniqueness index for them.
8. FOR a customer with open sales A (balance 1,000, oldest), B (500) and C (2,000), a payment of 1,200 SHALL produce: A paid 1,000 and `completed`; B paid 200, balance 300, `partial`; C unchanged. A payment of 3,501 SHALL be rejected, and a payment of 3,500 SHALL settle all three.
9. WHEN the settlement succeeds, THE system SHALL show an allocation summary listing each sale and the amount applied.
10. THE system SHALL ignore cancelled sales and reservations in the allocation.

## Requirement 15: Sale cancellation

**User story:** As the owner, I want to void a wrong sale and put the goods and money back, with my approval.

### Acceptance criteria

1. WHEN the user cancels a sale, THE system SHALL require Owner approval (R2) and a reason of 1 to 200 characters.
2. IF the sale is already `cancelled`, THEN THE system SHALL throw `InvalidStateTransitionException`.
3. WHEN a sale is cancelled, THE system SHALL, in one transaction: add each item's quantity back to `current_stock` with a `return` movement; insert one negative `Payment` per positive payment of the sale (same method, no code, `payment_date` now, note referencing the original payment); and set status `cancelled`.
4. THE system SHALL keep the sale's totals and payments as history and SHALL exclude `cancelled` sales from sales totals, margins, open balances and FIFO allocation.
5. WHEN a sale that came from a reservation is cancelled, THE system SHALL leave the reservation `collected`.
6. THE system SHALL reflect refunds in cash flow on the day of cancellation, not the original sale day.

## Requirement 16: Dashboard

**User story:** As the owner, I want a live summary the moment I open the app.

### Acceptance criteria

1. THE dashboard SHALL show, from reactive Drift streams that update without manual refresh: today's takings split into Cash and M-Pesa plus total (A12); sales value today; total outstanding customer credit; low-stock product count; and active reservation count.
2. WHEN a sale, payment, stock change or reservation is committed, THE dashboard SHALL update within 1 second.
3. WHEN the EAT date changes while the app is open, THE dashboard SHALL recompute "today" without restart.
4. THE dashboard SHALL count refunds as negative takings on the day they are paid out.
5. WHEN the user taps a tile, THE system SHALL open the matching filtered list (low stock products, active reservations, customers with debt).
6. THE dashboard SHALL show the Owner-only margin tile only to the Owner session.

## Requirement 17: Reports and exports

**User story:** As the owner, I want daily and monthly cash and margin reports I can export.

### Acceptance criteria

1. WHEN the user picks a day, THE system SHALL show: cash flow by method (payments minus refunds dated that EAT day); sales count and value; cost of goods; gross margin; credit given that day; and a list of sales.
2. WHEN the user picks a month, THE system SHALL show the same figures with a per-day breakdown.
3. THE system SHALL compute revenue as the sum of `line_total` and cost of goods as the sum of `round_half_up(quantity * unit_cost_price / 1000)` over non-cancelled sales by `sale_date`, so margin uses the snapshotted cost.
4. THE system SHALL compute cash flow from `Payment.payment_date`, so deposits, bulk settlements and refunds appear on the day money moved.
5. THE system SHALL export any report as PDF and as CSV and open the share sheet through `share_plus`.
6. THE CSV export SHALL be UTF-8, RFC 4180 quoted, and SHALL neutralize text cells that start with `=`, `+`, `-` or `@` by prefixing a single quote.
7. THE system SHALL show money as `KES #,##0` and dates in EAT.
8. THE system SHALL show a clear empty state for a period with no data.
9. THE report screens SHALL be available to the Owner only (margin data), and Staff SHALL see only the dashboard.

## Requirement 18: Receipts

**User story:** As staff, I want to send a customer a receipt from the phone.

### Acceptance criteria

1. WHEN a sale completes, or when the user opens any sale, THE system SHALL render a receipt with shop name and phone, sale number, EAT date and time, served-by name, customer (if any), item lines (quantity, unit, unit price, line total), total, each payment with method and M-Pesa code, amount paid and balance due.
2. THE system SHALL offer share as plain text and as PDF through `share_plus`.
3. WHEN the sale is `cancelled`, THE receipt SHALL carry a visible "CANCELLED" marker.
4. WHEN a reservation is created or a deposit is recorded, THE system SHALL offer a hold slip showing items, locked prices, deposit paid and balance expected.
5. THE system SHALL NOT print to thermal printers.

## Requirement 19: Backup

**User story:** As the owner, I want a safe single-file backup I can keep off the phone.

### Acceptance criteria

1. WHEN the Owner starts a backup, THE system SHALL run `VACUUM INTO` a temporary file outside any open transaction, producing a consistent, WAL-checkpointed single file.
2. THE system SHALL NOT copy the raw `.sqlite`, `-wal` or `-shm` files.
3. WHEN the backup file is created, THE system SHALL open it read-only, run `PRAGMA integrity_check`, and only then open the share sheet.
4. THE system SHALL name the file `hardware_pos_backup_YYYYMMDD_HHmmss.sqlite` (EAT).
5. IF `VACUUM INTO` or verification fails, THEN THE system SHALL delete the partial file and show an error.
6. THE system SHALL delete temporary backup files after sharing and at next launch for files older than 1 day.
7. THE system SHALL record the last successful backup time in settings and show a reminder on the dashboard (Owner) WHEN the last backup is more than 7 days old or missing.

## Requirement 20: Restore

**User story:** As the owner, I want to restore a backup on a new phone without risking my live data.

### Acceptance criteria

1. WHEN the Owner starts a restore, THE system SHALL require Owner approval (R2) before the file picker opens.
2. THE system SHALL copy the chosen file into app-private temporary storage and validate that copy, and SHALL NOT open the picked location directly.
3. THE system SHALL reject the file with `BackupIntegrityException` unless: `PRAGMA integrity_check` returns `ok`; `PRAGMA foreign_key_check` returns no rows; `user_version` is between 1 and the app's schema version; all required tables exist; and exactly one Owner profile exists.
4. IF the file's schema version is newer than the app's, THEN THE system SHALL refuse it with a message to update the app.
5. IF validation fails, THEN THE system SHALL leave the live database untouched.
6. WHEN validation passes, THE system SHALL create a pre-restore snapshot with `VACUUM INTO` (keeping the latest 3), close the live database, replace the database file, delete the old `-wal` and `-shm` files, and reopen the database so migrations run.
7. IF reopening or the post-restore integrity check fails, THEN THE system SHALL restore the pre-restore snapshot and report the failure.
8. WHEN restore succeeds, THE system SHALL sign everyone out and require PIN login against the restored profiles.
9. THE system SHALL show a final confirmation naming the backup file's newest sale date and product count before replacing data.

## Requirement 21: Non-functional

### Acceptance criteria

1. **Offline.** THE release build SHALL NOT declare the `INTERNET` permission, SHALL NOT depend on any HTTP, Firebase or Supabase package, and SHALL work in airplane mode.
2. **Integrity.** THE system SHALL run SQLite in WAL mode with `foreign_keys = ON` and `synchronous = FULL`, and SHALL run every multi-table write inside one `db.transaction`.
3. **Layering.** UI widgets and Riverpod providers SHALL NOT call DAOs for writes. All mutations go through repositories.
4. **Money and quantity types.** THE system SHALL store KES as `int` and quantities as `StockQty`.
5. **Performance.** WITH 200 products and 20,000 sales, THE system SHALL open the POS screen in under 500 ms, add a cart line in under 100 ms, and complete a 10-line checkout in under 300 ms on a mid-range Android phone.
6. **Ergonomics.** THE system SHALL use Material 3 with high-contrast light and dark themes (following the system setting), and every tappable control SHALL be at least 48 dp.
7. **Strings.** THE system SHALL keep all user-facing strings in `lib/core/constants/app_strings.dart`.
8. **Time.** THE system SHALL format and bucket all dates in EAT regardless of device time zone.
9. **Errors.** THE system SHALL show typed domain exceptions as specific, plain-language messages, and SHALL NOT show stack traces to the user.
10. **Privacy.** THE system SHALL set `android:allowBackup="false"` and SHALL NOT log PINs, M-Pesa codes or customer phone numbers.
11. **Tests.** EACH repository that handles money or stock SHALL have unit tests on `NativeDatabase.memory()` covering: (1) scaled arithmetic (`0.25`, `2.5`, `10.0`) and `available_stock`; (2) multi-item split-payment checkout with `StockMovement` creation; (3) duplicate M-Pesa rejection versus allowed bulk settlement; (4) reservation hold, deposit, and conversion without double-counting; (5) FIFO lump-sum settlement over several sales.
12. **Tooling.** `build_runner` SHALL be used only for Drift. `riverpod_generator`, `riverpod_annotation`, SQLCipher, Hive, Provider and Bloc SHALL NOT be added.
