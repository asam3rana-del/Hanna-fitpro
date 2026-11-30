# Accounting Integrity Fixes v3

This patch builds on the previously supplied security-role project. It adds validation at repository boundaries so invalid values cannot be written merely by bypassing a screen-level form.

## Changes

### `lib/db/gym_repo.dart`
- Membership creation rejects missing member IDs, non-finite or negative price/admission/discount values, discounts greater than the charge, and end dates before start dates.
- Membership creation checks that the member still exists inside the same SQLite transaction as the insert.
- Payment creation rejects non-finite/non-positive amounts and blank payment methods.
- Payment creation checks the member and verifies that an optional membership belongs to that member inside the same SQLite transaction as the payment insert.
- Refund creation rejects non-finite/non-positive amounts and blank refund methods before the existing atomic remaining-refundable-balance check.
- Expense create/update reject blank categories, non-finite/non-positive amounts, invalid dates, and blank payment methods.

### `lib/db/accounts_repo.dart`
- Cash-book entries now reject NaN/infinite/non-positive amounts, invalid entry kinds, and blank payment methods.

### `lib/db/supplier_repo.dart`
- Supplier payment/refund entries reject NaN/infinite/near-zero amounts and blank payment methods.
- Supplier existence is rechecked inside the same SQLite transaction as the supplier-payment insert.

## Accounting behavior preserved

- Refunds remain separate negative payment rows and retain the existing atomic cap against the original payment.
- Supplier refunds remain representable as negative supplier-payment amounts.
- Existing cash/accrual summary formulas, stock movements, and balance-sheet formulas are not silently redefined in this patch.
- No database schema migration is required.

## Verification status

- Source changes were reviewed for the relevant transaction boundaries and validation paths.
- Existing `test/accounts_test.dart` and related project tests are retained.
- Flutter/Dart SDK was not available in the patching environment; `flutter analyze` and `flutter test` have **not** been run. Run them before deploying.
- This patch is not a substitute for reconciling a copy of real gym data against receipts, bank/cash balances, stock counts, and supplier statements.

## Commands to run

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```
