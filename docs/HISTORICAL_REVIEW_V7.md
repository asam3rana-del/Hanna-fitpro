# Hanna FitPro v7 — Historical Accounting Review

## What changed

This release extends the existing read-only Accounting Reconciliation report with review candidates for:

- Reused sale receipt numbers with matching date, total and sale/return kind.
- Reused member payment receipt numbers with matching member, date, amount and payment kind.
- Supplier payments with matching supplier, date, amount and payment method.
- More than one opening cash-book entry for the same method.

These are heuristics, not confirmed duplicate transactions. The report never deletes, merges, reverses, or edits records. A repeated amount can be a legitimate split payment; a reused receipt number can be a printing/re-entry convention. Verify source receipts, bank statements and cash records first.

## Historical migration policy

No historical balances, payments, purchases, sale costs, FIFO layers, or opening entries are automatically rewritten in v7. The current schema does not contain enough provenance to safely infer every legacy opening balance or reconstruct every historic purchase-to-sale allocation. Automatic balancing entries or guessed opening balances would risk corrupting real books.

Before a historical migration, export and verify a backup, select a documented cut-over date, record signed opening balances per cash/bank method, members and suppliers, count physical stock, and record stock quantity plus verified unit cost by item. Reconcile those signed schedules to source receipts/statements and obtain owner approval. Keep the original database backup unchanged.

## What remains unverified

- The app still needs a dedicated, owner-approved opening-balance import workflow with per-account audit trail and idempotency key.
- Historical FIFO reconstruction requires reliable dated purchase/return/adjustment records and a policy for pre-system stock.
- Duplicate candidates require human verification; this release does not perform duplicate recovery.
- Flutter analyze, unit tests, Firebase emulator tests, multi-device sync, backup/restore and real-data reconciliation must pass before production use.

## Safety

The reconciliation report is read-only. Do not treat a clean report as accounting certification or as a substitute for invoice, bank and physical stock reconciliation.
