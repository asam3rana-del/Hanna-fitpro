# Hanna FitPro v6 — Accounting Reconciliation

This version adds a **read-only accounting audit** for records through a selected date.
It does not auto-edit transactions or create balancing entries.

## Checks included

- Sale items whose parent sale is missing or deleted (all-history check; original date cannot be determined)
- Stock movements whose product is missing or deleted
- Supplier payments without an active supplier
- Member payments without an active member
- Sale totals/payment amounts inconsistent with sale vs return direction
- Purchase and purchase-return quantity/cost/payment anomalies
- Negative product stock as of the selected date
- Sale lines with FIFO uncosted quantity
- Positive stock with no reliable historical cost
- Balance Sheet difference (assets less liabilities less equity)

## Where to find it

Accounts → Accounting Reconciliation (Owner / Manager).
Choose an as-of date to run the checks. The report is read-only.

## Important limitations

- A flagged record is a review item, not an automatic proof of fraud or a prescribed correction.
- Historical data may contain legacy conventions; review each record against invoices/receipts before changing it.
- Customer and supplier balances still depend on the source transaction history and correct member/supplier links.
- This report does not implement a server-authoritative multi-device ledger or repair old FIFO allocations.
- Do not treat a clean local report as production certification until Flutter tests, Firebase sync tests, backup/restore tests and real-data reconciliation have passed.

## Validation status

The package includes unit tests for reconciliation report status. Flutter SDK was not available in the preparation environment, so `flutter analyze` and `flutter test` were not executed here.
