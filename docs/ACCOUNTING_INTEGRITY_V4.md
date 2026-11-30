# Hanna FitPro – Accounting Integrity v4

## Changes in this batch

1. `AccountSummary.load(from, to)` validates both dates as real `YYYY-MM-DD` calendar dates and rejects reversed ranges before SQL executes.
2. `BalanceSheet.load(asOf)` validates its report date before querying.
3. Historical stock valuation no longer silently falls back to mutable `products.cost` when no purchase-cost record exists by the report date.
4. Positive stock without a dated purchase-cost record is exposed as `BalanceSheet.uncostedStockQty`.
5. `BalanceSheet.stockValuationComplete` and `BalanceSheet.isBalanced` expose whether the report's arithmetic and stock-cost coverage are both verified.
6. Balance Sheet UI displays a warning for uncosted stock and no longer labels the sheet fully balanced when that warning exists.
7. Regression tests cover invalid/reversed dates and incomplete stock valuation.

## Important accounting limitation – FIFO

This batch does **not** claim to implement FIFO. In the existing source, checkout stores `sale_items.cost` using `CartLine.costWith(...)`, which reads the product's current `cost`; stock movement rows do not preserve a purchase-lot allocation. Recalculating old COGS as FIFO without a migration and a verified layer-allocation/backfill could rewrite historical profit incorrectly. A separate schema/data migration is required to store cost-layer consumption for each sale and return. Until that migration is implemented and tested, the existing COGS is historical recorded cost, not guaranteed FIFO.

## Validation status

The source and test files were updated, but Flutter/Dart SDK is not installed in this execution environment. Therefore `flutter analyze` and `flutter test` have **not** been run. Do not deploy this batch as production-certified until those commands and Firebase/multi-device integration tests pass on a Flutter development machine.
