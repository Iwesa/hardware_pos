---
inclusion: always
---

# Coding Standards & Financial Guardrails

## Numeric & Currency Precision
- **Never use `double` for money or stock quantities.**
- Store all Kenyan Shilling (KES) monetary values as `int` (whole shillings).
- Store all stock quantities as scaled `int` thousandths (`1.0 unit = 1000`, so `2.5 kg` is stored as `2500`). Wrap scaled quantities in a domain value object (`StockQty`) with a Drift `TypeConverter` so raw integers are never confused with display quantities.

## Domain & Accounting Guardrails
- **Credit & Hold Customer Rule**: Throw a domain validation error if `balance > 0` on a `Sale` or if a `Reservation` is created with `customerId == null`.
- **M-Pesa Code Normalization**: Always apply `.trim().toUpperCase()` before validation or persistence. Validate against `^[A-Z0-9]{10}$` unless the user explicitly toggles the manual override flag (e.g., bank-to-M-Pesa paybill transfers). Enforce uniqueness via a partial unique index (`WHERE mpesa_code IS NOT NULL AND is_bulk_settlement = 0`).
- **Reservation Conversion Rule**: When converting an `active` reservation to a `Sale`, carry over `deposit_amount` into `Sale.amount_paid` without creating duplicate `Payment` rows for the original deposit, decrement `Product.reserved_stock`, and decrement `Product.current_stock` with corresponding `StockMovement` entries.
- **Owner PIN Gate**: Require verified Owner PIN authorization before executing price updates, negative stock adjustments, sale cancellations, or database restores.

## Dart & Flutter Conventions
- Prefer `final` and `const` constructors everywhere.
- Use immutable state classes for Riverpod notifiers (`copyWith` or sealed state classes).
- Keep functions focused and use early returns for validation guards.
- Centralize all user-facing strings and labels in `lib/core/constants/app_strings.dart`.

## Mandatory Automated Tests
Every repository handling money or stock MUST have unit tests running against `NativeDatabase.memory()` covering:
1. Scaled decimal quantity arithmetic (`0.25`, `2.5`, `10.0`) and `available_stock` accuracy.
2. Multi-item split-payment checkout (Cash + M-Pesa) and `StockMovement` creation.
3. Duplicate M-Pesa code rejection vs. allowed bulk-settlement allocation.
4. Reservation hold, deposit recording, and conversion to `Sale` without double-counting deposits.
5. FIFO lump-sum credit settlement across multiple open customer sales.