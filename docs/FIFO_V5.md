# Hanna FitPro — FIFO Inventory Engine v5

## What changed

- Added `lib/db/fifo_engine.dart`, which replays the stock movement ledger in date / creation order and consumes oldest available layers first.
- Checkout now calculates each sale line's COGS from FIFO layers inside the same SQLite transaction as the sale and stock movement inserts.
- Combo sales consume FIFO layers for each component and roll component costs into the combo sale line.
- Sale item rows store `uncosted_qty` so quantities sourced from adjustments without invoice cost are visible rather than silently treated as fully costed.
- Sale returns restore stock at the original sale line's unit cost for tracked products. Voiding a sale restores layers using the recorded line cost when available, otherwise the product's current cost fallback.
- Database schema upgraded to v8; existing sale history is preserved.
- Added unit tests for multi-layer FIFO, uncosted adjustments, and historical negative stock deficits.

## Important accounting limitations

1. Existing historical sale-item `cost` values are not automatically rewritten. The database does not contain reliable historical purchase-lot allocations for every old sale, so rewriting them would fabricate historical COGS.
2. Positive manual stock adjustments have no invoice cost. The engine estimates using current product cost if available and records the quantity in `sale_items.uncosted_qty` for review.
3. Legacy void/return movements that were created with zero cost cannot always be reconstructed exactly. New return/void operations preserve more cost detail, but combo component restoration may use current component cost as a fallback.
4. The uncosted quantity query is exposed as `ShopRepo.uncostedSalesQty(fromYmd, toYmd)`; a report screen still needs to display it.
5. This is a local SQLite FIFO calculation. Cross-device concurrent sales still depend on the existing sync conflict model; true server-authoritative stock reservation requires a trusted backend transaction.

## Validation status

- Source and migration changes applied.
- FIFO regression tests added in `test/fifo_engine_test.dart`.
- Flutter SDK was not available in the build environment, so `flutter analyze` and `flutter test` have not been executed. Run both before production deployment.
