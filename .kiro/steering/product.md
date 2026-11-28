---
inclusion: always
---

# Product: Construction Hardware Inventory & Sales App

Offline-first mobile application for a single construction hardware shop in Kenya.

## Target Users & Scale
- **Users**: Shop Owner + 1 Staff Member (2 local profiles protected by PIN).
- **Catalog size**: Fewer than 200 active SKUs.
- **Connectivity**: 100% offline on a single Android device — zero cloud or server dependency.

## Core Capabilities
- **Inventory Management**: Track hardware items with decimal units of measure (`pcs`, `kg`, `bag`, `m`, `litre`, `pair`), low-stock thresholds, and an append-only stock movement ledger.
- **Point of Sale (POS)**: Multi-item cart supporting full, partial, and credit ("pay later") checkouts, plus split payments (Cash + M-Pesa on a single sale).
- **Manual M-Pesa Verification**: Capture and validate 10-character M-Pesa confirmation codes with duplicate detection and a manual override toggle for bank-to-M-Pesa transfers.
- **Reservations ("Buy Now, Collect Later")**: Hold stock for named customers with locked unit prices and optional deposits, then convert holds into sales upon pickup without double-counting deposits.
- **Customer & Credit Tracking**: Store basic customer profiles (`name`, `phone`, `notes`), enforce customer selection on credit/reservations, and apply lump-sum payments against open credit sales oldest-first (FIFO).
- **Role-Based Guardrails**: Tag every transaction with `recorded_by`; require Owner PIN for price changes, negative stock adjustments, sale cancellations, and backup restores.
- **Reporting & Safe Backups**: Daily and monthly cashflow/margin summaries, digital receipt sharing, and single-file database backup/restore.

## Explicit Out-of-Scope
- No remote backend, cloud sync, or automated M-Pesa Daraja API integration.
- No barcode scanning or thermal receipt printing (digital PDF/text sharing only).