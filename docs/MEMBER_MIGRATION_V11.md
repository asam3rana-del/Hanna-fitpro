# Hanna FitPro v11 — Member Migration Engine

## What this release adds

- Owner-only **Members → Import members / history** screen.
- One UTF-8 CSV format with four record types: `plan`, `member`, `membership`, and `payment`.
- Member profile fields: code, name, phone, CNIC, gender, date of birth, address, emergency contact, blood group, timing, goal, height, join date, status and notes.
- Plan creation or matching by plan name.
- Historical membership records with start/end dates, plan, price, admission fee, discount and status.
- Historical fee payments with paid date, amount, method, receipt number, note and optional link to a membership using `membership_ref`.
- Preview, validation errors, copyable CSV error report, Owner confirmation and atomic SQLite commit.
- Duplicate batch protection stored in `member_migration_batches`; the batch table syncs to Firestore and is owner-only/append-only in rules.
- Duplicate member codes and receipt numbers are checked again inside the transaction where applicable.

## CSV workflow

1. Sign in as Owner.
2. Open **Members → Import members / history**.
3. Copy the CSV template, paste it into Excel, and save as **CSV UTF-8**.
4. Use one row per record. `record_type` must be `plan`, `member`, `membership`, or `payment`.
5. For a membership row, put the member code in `code`; optionally set `record_ref` to a unique value.
6. For a payment linked to an imported membership, set `membership_ref` to that membership row's `record_ref`.
7. Choose a unique batch ID, select the file, validate, inspect the preview and errors, then confirm import.
8. Import on one Owner device only and wait for cloud sync to finish before opening another device.

## Important limits

This migration imports member profile fields, plans, memberships and fee payments. It does **not** import member photos, attendance, measurements, biometric IDs, trainer links, workout/diet records, enquiries or historical refunds. Those require separate migration mapping and testing.

The importer does not create opening cash/bank balances or customer opening-balance ledger rows; use the separate Opening Balance Import for those after the member records exist. Do not import the same payment history through another workflow.

Take and verify a full backup before importing. Test with a small copy of the database first. The batch is atomic and there is no in-app rollback screen in v11. If an import is wrong, stop syncing and restore the verified pre-import backup rather than deleting rows manually.

## Verification

CSV parser regression tests are included in `test/member_migration_csv_test.dart`. Flutter/Dart analysis and test execution must be run in a Flutter SDK environment before production deployment.
