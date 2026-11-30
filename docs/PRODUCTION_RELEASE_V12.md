# Hanna FitPro v12 — Production qualification and release checklist

## Changes in v12

- Restore is cancelled if the pre-restore SQLite snapshot cannot be created and verified.
- The selected backup is copied to a staging file on the same volume as the live database and validated again before replacement.
- The current database is renamed to a rollback file before the staged backup is installed.
- The rollback file is retained until the restored database opens, runs its schema migration, reloads settings, resets sync markers and writes the restore audit event.
- If installation or initialization fails, the old database is restored before the app resumes.
- Firestore role rules have an Emulator-based automated security matrix for unauthenticated, unapproved, reception, manager and owner devices.
- The application build number is incremented from 10 to 11.

## Automated qualification

Run from the repository root in an environment with Flutter 3.47.x, Node.js 20 and Java 21:

```bash
bash tools/production_preflight.sh
```

The script runs locked dependency resolution, `flutter analyze`, the full Dart test directory, and Firestore Emulator rules tests. GitHub Actions also runs the full Flutter analysis/test gate before platform builds.

## Required platform builds

Use the existing **Build** GitHub Actions workflow. Do not publish an update merely because the workflow produced artifacts.

- Android: inspect and install the signed release APK on a physical test phone. Verify app ID `com.hannasolutions.fitness`, upgrade over the prior version, login, camera/photo permission, local database migration, backup and restore.
- Windows: install the generated installer on a clean Windows 10/11 x64 machine. Verify first launch, single-instance behavior, SQLite persistence, printer/device integrations used by the gym, and in-place upgrade without losing AppData.
- iOS: the workflow artifact is unsigned; it is not an App Store/TestFlight release. Signing and Apple-device tests remain a separate release task.

## Mandatory manual smoke tests

Use a disposable copy of the database, never the live gym database:

1. Create a verified backup and confirm it passes the app's backup check.
2. Attempt restore with a deliberately invalid file; confirm the current data remains unchanged.
3. Simulate an unavailable/unwritable auto-backup directory; confirm restore is refused before closing/replacing the database.
4. Restore a valid backup; confirm members, memberships, payments, sales, stock, expenses, settings and audit data are present.
5. Restore a backup from the immediately previous app schema; confirm migration succeeds and balances reconcile.
6. Force a failed staged copy/open in a test environment; confirm rollback restores the pre-restore database.
7. Run Firestore rules tests and verify reception cannot read financial collections or write settings/opening balances; manager cannot create opening balances; owner can.
8. Test offline entry, reconnect, sync on two devices, duplicate retry and conflicting edits.
9. Compare daily cash, payment-method totals, stock quantity/value, customer balances, supplier balances, Profit & Loss and Balance Sheet against independently prepared expected figures.
10. Export a final backup and restore it on a second test installation.

## Release blockers

Do not move the live gym to this build until all are true:

- `flutter analyze` and `flutter test test` pass on the exact release commit.
- Firestore Emulator rules tests pass.
- Android and Windows release artifacts build successfully and are installed/tested on real devices.
- Backup/restore and rollback smoke tests pass.
- Accounting totals reconcile against a signed-off test dataset.
- A verified pre-cutover backup exists outside the device being upgraded.
- Owner, Manager and Reception permissions are tested on separate approved devices.

## Operational deployment sequence

1. Freeze writes on the old system and export its final data.
2. Take two independent backups and verify both by restoring to a disposable installation.
3. Import into a clean v12 test database; inspect all CSV error reports and migration batch IDs.
4. Reconcile member count, active memberships, receipts, customer receivables, supplier payables, cash/bank, physical stock and FIFO cost layers.
5. Obtain owner approval of the reconciliation report.
6. Install v12 on the owner device first; approve each additional device in Firebase Console with the correct Gym Code and device role.
7. Sync one device at a time and verify the sync watermark before enabling the next device.
8. Keep the old system read-only until at least one complete operating cycle has been reconciled.
9. Retain the verified pre-cutover backup and rollback instructions; never manually delete accounting rows to repair a migration.

## Verification status for this source package

The source changes and test workflows are included. This editing environment does not have Flutter or Dart installed, so Flutter analysis, Dart tests, Android/Windows builds, emulator execution and real-device smoke tests have **not** been executed here. A ZIP integrity check is not a substitute for those release gates.
