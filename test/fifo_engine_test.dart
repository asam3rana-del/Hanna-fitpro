import 'package:flutter_test/flutter_test.dart';
import 'package:hanna_fitness/db/fifo_engine.dart';

void main() {
  test('consumes oldest purchase cost first across layers', () {
    final fifo = FifoInventory.fromMovements([
      {'id': 'p1', 'date': '2026-01-01', 'created_at': 1, 'qty': 5, 'kind': 'purchase', 'cost': 100},
      {'id': 'p2', 'date': '2026-02-01', 'created_at': 2, 'qty': 4, 'kind': 'purchase', 'cost': 150},
      {'id': 's1', 'date': '2026-02-02', 'created_at': 3, 'qty': -6, 'kind': 'sale', 'cost': 0},
    ]);
    expect(fifo.availableQty, closeTo(3, 0.000001));
    final result = fifo.consume(2);
    expect(result.cost, closeTo(300, 0.000001));
    expect(result.uncostedQty, 0);
    expect(fifo.availableQty, closeTo(1, 0.000001));
  });

  test('unpriced adjustment is reported as uncosted instead of inventing COGS', () {
    final fifo = FifoInventory.fromMovements([
      {'id': 'a1', 'date': '2026-01-01', 'created_at': 1, 'qty': 3, 'kind': 'adjust', 'cost': 0},
    ]);
    final result = fifo.consume(2);
    expect(result.cost, 0);
    expect(result.uncostedQty, 2);
  });

  test('negative opening movement consumes future receipts before stock is available', () {
    final fifo = FifoInventory.fromMovements([
      {'id': 's0', 'date': '2026-01-01', 'created_at': 1, 'qty': -4, 'kind': 'sale', 'cost': 0},
      {'id': 'p1', 'date': '2026-01-02', 'created_at': 2, 'qty': 7, 'kind': 'purchase', 'cost': 50},
    ]);
    expect(fifo.availableQty, closeTo(3, 0.000001));
    final result = fifo.consume(3);
    expect(result.cost, closeTo(150, 0.000001));
  });
}
