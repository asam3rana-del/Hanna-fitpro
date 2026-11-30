# Hanna FitPro v8 — Owner-approved Opening Balance Import

## Included
- New `opening_balances` ledger table (schema v9), synced only to owner/manager devices.
- Owner-only import permission in local write authorization and Firestore rules.
- Atomic import API with batch ID idempotency, per-line keys, date/reference validation and audit trail.
- Cash/bank opening balances post to the existing cash book.
- Customer/member opening balances feed Balance Sheet receivables/advances.
- Supplier opening balances feed Supplier balances and supplier ledger.
- Verified stock opening quantities create FIFO opening layers; zero-cost quantity remains uncosted.
- Reception devices do not sync the opening-balance schedule.

## Import API
Use `OpeningBalanceRepo.validate(cutoverDate: ..., lines: ...)` for preview. Resolve every validation error, verify a database backup and owner approval, then call `OpeningBalanceRepo.commit(batchId: ..., cutoverDate: ..., lines: ...)`.

Line conventions:
- `cash`: positive amount only; `method` is Cash/Bank/JazzCash etc.
- `customer`: positive = customer owes gym; negative = customer advance. `entityId` is member ID.
- `supplier`: positive = gym owes supplier; negative = supplier advance. `entityId` is supplier ID.
- `stock`: positive quantity and verified unit cost. Cost 0 is allowed but remains uncosted. `entityId` is product ID.

The batch ID must be unique and 8–100 characters. Re-importing the same batch is rejected. Every line key must be unique within the batch. The import runs in one SQLite transaction; a failed line rolls back the complete batch.

## Important limits
- This is an import API, not a CSV/UI wizard. A dedicated UI and CSV mapping screen remain future work.
- Customer opening balances are applied to member dues and Balance Sheet debtor/advance calculations; they are not synthetic membership invoices or payment receipts.
- Supplier opening balances feed the supplier ledger and Balance Sheet. Customer/supplier opening net position is shown separately as Opening Ledger Equity so the Balance Sheet remains double-entry balanced.
- Opening stock is a FIFO layer, not a purchase expense; it is excluded from period purchases.
- Historical cut-over must be chosen so opening balances do not overlap already-entered historical transactions.
- Take and verify a backup first. Reconcile imported schedules to bank statements, customer/supplier statements and physical stock counts.
- Flutter analyze, automated tests, Firestore emulator tests, sync and restore tests must be run before production use.
