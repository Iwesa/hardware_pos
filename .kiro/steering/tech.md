---
inclusion: always
---

# Technology Stack & Tooling

## Core Stack
- **Framework**: Flutter (latest stable)
- **Language**: Dart 3
- **Local Database**: Drift (`drift`, `drift_flutter`, `drift_dev`) using SQLite in WAL mode
- **State Management**: Standard `flutter_riverpod` (`NotifierProvider`, `AsyncNotifierProvider`, `StreamProvider`)
- **Navigation**: `go_router`
- **UI System**: Material 3 with high-contrast light/dark themes and minimum `48dp` touch targets for shop-floor ergonomics

## Approved Packages
- `drift`, `drift_flutter`, `drift_dev`, `build_runner` (database codegen only; run `dart run build_runner build`)
- `material_ui` (Material 3 widgets; `package:flutter/material.dart` is deprecated as of Flutter 3.47, import `package:material_ui/material_ui.dart`)
- `flutter_riverpod`
- `go_router`
- `intl` (KES currency formatting `#,##0` and EAT date formatting)
- `local_auth` & `crypto` (biometric app lock + salted PIN hashing for Owner/Staff roles)
- `path_provider`, `share_plus`, `file_picker` (database backup export/import)
- `pdf`, `printing` (digital receipts and PDF/CSV reports)

## Architectural Constraints & Bans
- **Do NOT use `riverpod_annotation` or `riverpod_generator`**: Reserve `build_runner` exclusively for Drift to keep code generation fast and prevent conflicting generated files.
- **Do NOT use SQLCipher**: Rely on OS-level device encryption plus `local_auth` PIN lock so owners are never locked out of backups when migrating phones.
- **Do NOT copy raw `.sqlite` files for backups**: Always execute SQLite `VACUUM INTO` to produce a consistent WAL-checkpointed snapshot, and run `PRAGMA integrity_check` before restoring.
- **Do NOT add networking/cloud packages**: No `http`, `dio`, Firebase, or Supabase clients.
- **Do NOT use Hive, Provider, or Bloc**.