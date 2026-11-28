---
inclusion: always
---

# Project Structure & Data Architecture

## Directory Layout
```text
lib/
├── main.dart
├── app.dart
├── core/
│   ├── constants/        # Units, role names, UI strings, validation regexes
│   ├── errors/           # Typed domain exceptions (InsufficientStock, DuplicateMpesa, UnauthorizedPin)
│   ├── theme/            # Material 3 light/dark themes & status colors
│   └── utils/            # Currency/quantity formatters, PIN hashing, date helpers
├── data/
│   ├── database/
│   │   ├── app_database.dart
│   │   ├── converters/   # Scaled quantity TypeConverters
│   │   ├── tables/       # Drift table definitions
│   │   └── daos/         # Focused query/mutation DAOs
│   ├── repositories/     # Transaction boundaries & business orchestration
│   └── services/         # Backup/restore (VACUUM INTO) & PDF/CSV exporters
├── features/
│   ├── auth/             # App lock & Owner/Staff PIN verification
│   ├── dashboard/        # Today's takings, receivables, low stock, active holds
│   ├── inventory/        # Product catalog, stock adjustments, movement history
│   ├── pos/              # Cart, split payment checkout, receipt preview
│   ├── reservations/     # Hold creation, deposit entry, conversion to sale
│   ├── customers/        # Customer directory, credit balances, FIFO debt settlement
│   ├── reports/          # Daily/monthly sales, Cash vs M-Pesa breakdown, exports
│   └── settings/         # Shop profile, PIN management, backup/restore
└── shared/
    └── widgets/          # Numeric keypad, status badges, confirmation dialogs
test/
├── data/repositories/    # In-memory Drift unit tests for all financial & stock flows
```

## Core Data Model Rules
- **`Product`**: `id`, `name`, `category` (nullable), `unit`, `cost_price` (int KES), `selling_price` (int KES), `current_stock` (scaled int), `reserved_stock` (scaled int), `min_stock_level` (scaled int), `notes`, `is_active`.
  - **Derived Rule**: `available_stock = current_stock - reserved_stock`.
- **`StockMovement`** *(append-only ledger)*: `id`, `product_id`, `movement_type` (`sale | restock | adjustment | return | reservation_hold | reservation_release`), `quantity_delta` (signed scaled int), `reference_id` (nullable), `reason` (nullable), `recorded_by`, `created_at`.
- **`Customer`**: `id`, `name`, `phone`, `notes`, `created_at`.
- **`Sale`**: `id`, `sale_number`, `customer_id` (nullable), `sale_date`, `status` (`completed | partial | credit | cancelled`), `total_amount` (int), `amount_paid` (int), `balance` (int), `recorded_by`, `notes`, `created_at`.
- **`SaleItem`**: `id`, `sale_id`, `product_id`, `quantity` (scaled int), `unit_price` (int), `unit_cost_price` (int snapshot at time of sale), `line_total` (int).
- **`Reservation`**: `id`, `customer_id` (required), `reservation_date`, `expected_collection_date` (nullable), `status` (`active | collected | cancelled | expired`), `deposit_amount` (int), `recorded_by`, `notes`.
- **`ReservationItem`**: `id`, `reservation_id`, `product_id`, `quantity` (scaled int), `agreed_unit_price` (int).
- **`Payment`**: `id`, `sale_id` (nullable), `reservation_id` (nullable), `amount` (int), `method` (`cash | mpesa`), `mpesa_code` (nullable), `is_bulk_settlement` (bool), `payment_date`, `recorded_by`, `notes`.
  - **Constraint**: At least one of `sale_id` or `reservation_id` must be non-null.

## Repository & Transaction Rules
- UI widgets and Riverpod providers must NEVER call Drift DAOs directly for writes; all mutations go through Repositories.
- Every multi-table operation (POS checkout, reservation creation, reservation-to-sale conversion, sale cancellation, FIFO credit payment) MUST execute inside a single `db.transaction(() async { ... })` block.
- Never update `Product.current_stock` or `Product.reserved_stock` without inserting a matching `StockMovement` row in the same transaction.