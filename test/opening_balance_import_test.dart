import 'package:flutter_test/flutter_test.dart';
import 'package:hanna_fitness/db/opening_balance_repo.dart';

void main() {
  group('OpeningBalanceLine validation', () {
    test('accepts positive cash/bank opening', () {
      const line = OpeningBalanceLine(lineKey: 'cash-main', entityType: 'cash', amount: 12500, method: 'Cash');
      expect(line.validate(), isNull);
    });

    test('rejects negative cash opening', () {
      const line = OpeningBalanceLine(lineKey: 'cash-main', entityType: 'cash', amount: -10, method: 'Cash');
      expect(line.validate(), isNotNull);
    });

    test('accepts signed customer and supplier opening balances', () {
      const debtor = OpeningBalanceLine(lineKey: 'member-1', entityType: 'customer', entityId: 'm1', amount: 800);
      const advance = OpeningBalanceLine(lineKey: 'supplier-1', entityType: 'supplier', entityId: 's1', amount: -300);
      expect(debtor.validate(), isNull);
      expect(advance.validate(), isNull);
    });

    test('requires a positive stock quantity and non-negative cost', () {
      const good = OpeningBalanceLine(lineKey: 'item-1', entityType: 'stock', entityId: 'p1', qty: 4, unitCost: 20);
      const bad = OpeningBalanceLine(lineKey: 'item-2', entityType: 'stock', entityId: 'p2', qty: 0, unitCost: -1);
      expect(good.validate(), isNull);
      expect(bad.validate(), isNotNull);
    });

    test('rejects non-finite values and blank line keys', () {
      const bad = OpeningBalanceLine(lineKey: '', entityType: 'cash', amount: double.nan, method: 'Cash');
      expect(bad.validate(), isNotNull);
    });
  });
}
