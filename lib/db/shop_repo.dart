import 'package:shared_preferences/shared_preferences.dart';

import '../models/shop_models.dart';
import '../services/audit.dart';
import '../services/perm.dart';
import '../services/session.dart';
import '../sync/device_tag.dart';
import '../utils/fmt.dart';
import 'gym_db.dart';
import 'fifo_engine.dart';

GymDb get _db => GymDb.instance;

/// Counter ki ek muddat ka khulasa.
class ShopStats {
  final double total; // kul farokht (discount ke baad)
  final double paid; // naqad wasool
  final double credit; // members ke udhaar mein gaya
  final double cost; // bikne wale maal ki khareed qeemat (returns ke baad)
  final int count; // sirf bill (returns nahi)
  final double returns; // wapas hue maal ki raqam (musbat); total isay ghata kar hai
  final int returnCount;
  final List<(String, double, double)> best; // (naam, qty, raqam)

  const ShopStats({
    required this.total,
    required this.paid,
    required this.credit,
    required this.cost,
    required this.count,
    required this.best,
    this.returns = 0,
    this.returnCount = 0,
  });

  /// Return se pehle ki farokht.
  double get gross => total + returns;

  double get grossProfit => total - cost;
}

/// Counter / shop: products, stock (harkat se hisaab — sync mein kabhi ghalat nahi), sale, udhaar, expiry.
class ShopRepo {
  ShopRepo._();

  static const categories = <String>[
    'Supplements',
    'Drinks & Shakes',
    'Snacks',
    'Accessories',
    'Apparel',
    'Services',
    'Combos',
    'Other',
  ];

  // ---------------- products + stock ----------------

  /// product_id => units (purchase + adjust - sale + void).
  static Future<Map<String, double>> stockMap() async {
    final r = await _db.rows('SELECT product_id, SUM(qty) AS q FROM stock_moves WHERE deleted = 0 GROUP BY product_id');
    return {for (final row in r) mStr(row, 'product_id'): mDbl(row, 'q')};
  }

  static Future<List<Product>> products({bool activeOnly = false}) async {
    final r = await _db.rows(
      'SELECT * FROM products WHERE deleted = 0 ${activeOnly ? 'AND active = 1' : ''} ORDER BY category, name COLLATE NOCASE',
    );
    final stock = await stockMap();
    final base = [for (final row in r) Product.fromMap(row, stock: stock[mStr(row, 'id')] ?? 0)];
    final byId = {for (final p in base) p.id: p};
    // Combo: jitne poore combo bana sakein (sab se kam wala hissa).
    return [
      for (final p in base)
        if (p.isCombo) p.withStock(comboStock(p, byId)) else p,
    ];
  }

  static double comboStock(Product combo, Map<String, Product> byId) {
    if (combo.parts.isEmpty) return 0;
    double? best;
    for (final part in combo.parts) {
      final s = byId[part.productId]?.stock ?? 0;
      final can = part.qty <= 0 ? 0.0 : (s / part.qty).floorToDouble();
      if (best == null || can < best) best = can;
    }
    return best ?? 0;
  }

  static Future<Product?> byBarcode(String code) async {
    final t = code.trim();
    if (t.isEmpty) return null;
    final all = await products(activeOnly: true);
    for (final p in all) {
      if (p.barcode.isNotEmpty && p.barcode.toLowerCase() == t.toLowerCase()) return p;
    }
    return null;
  }

  static Future<String> create(Product p) => _db.insert('products', p.toMap());
  static Future<void> save(Product p) => _db.update('products', p.id, p.toMap());
  static Future<void> delete(String id) async {
    Perm.require(Perm.canAdjustStock, 'delete product');
    final r = await _db.byId('products', id);
    await _db.softDelete('products', id);
    await Audit.log('product_delete', entity: 'products', entityId: id, summary: r == null ? id : mStr(r, 'name'));
  }

  /// Maal aaya (purchase). [cost] fi unit; product ki khareed qeemat bhi isi par.
  static Future<void> stockIn({
    required String productId,
    required double qty,
    double cost = 0,
    String? expiry,
    String supplier = '',
    String? supplierId,
    double? paid,
    String method = 'Cash',
    String note = '',
    DateTime? date,
  }) async {
    Perm.require(Perm.canAdjustStock, 'purchase');
    if (productId.trim().isEmpty) throw ArgumentError('Choose a product');
    if (!qty.isFinite || qty <= 0) throw ArgumentError('Quantity must be a positive number');
    if (!cost.isFinite || cost < 0) throw ArgumentError('Unit cost cannot be negative');
    final total = qty * cost;
    if (!total.isFinite) throw ArgumentError('Purchase amount is too large');
    if (paid != null && (!paid.isFinite || paid < 0 || paid > total + 0.0001)) {
      throw ArgumentError('Paid amount must be between 0 and the purchase total');
    }
    final paidNow = paid ?? total;
    if (total - paidNow > 0.5 && (supplierId == null || supplierId.isEmpty)) {
      throw ArgumentError('Choose the supplier for a purchase on credit');
    }
    await _db.atomic((tx) async {
      final product = await tx.rows('SELECT id, active FROM products WHERE id = ? AND deleted = 0', [productId]);
      if (product.isEmpty) throw ArgumentError('Product not found');
      if ((product.first['active'] as num? ?? 1).toInt() == 0) throw ArgumentError('This product is inactive');
      await tx.insert('stock_moves', {
        'product_id': productId,
        'qty': qty,
        'kind': 'purchase',
        'ref_id': null,
        'date': Fmt.ymd(date ?? Fmt.today()),
        'cost': cost,
        'expiry': (expiry == null || expiry.isEmpty) ? null : expiry,
        'supplier': supplier,
        'supplier_id': supplierId,
        'paid': paidNow,
        'method': method,
        'note': note,
      });
      if (cost > 0) await tx.update('products', productId, {'cost': cost});
    });
    final pr = await _db.byId('products', productId);
    await Audit.log('stock_in', entity: 'products', entityId: productId,
        summary: '${pr == null ? productId : mStr(pr, 'name')} +${_q(qty)}${supplier.isEmpty ? '' : ' · $supplier'}'
            '${total - paidNow > 0.5 ? ' · credit ${Fmt.money(total - paidNow)}' : ''}',
        amount: total);
  }

  static String _q(double q) => q == q.roundToDouble() ? q.toStringAsFixed(0) : q.toStringAsFixed(2);

  /// Stock theek karna: [qty] + ya - (toot gaya, expire, ginti ka farq).
  static Future<void> adjust({required String productId, required double qty, String note = ''}) async {
    Perm.require(Perm.canAdjustStock, 'adjust stock');
    await _db.insert('stock_moves', {
        'product_id': productId,
        'qty': qty,
        'kind': 'adjust',
        'ref_id': null,
        'date': Fmt.todayYmd(),
        'cost': 0, // invoice qeemat nahi — FIFO isay "uncosted" ginta hai
        'expiry': null,
        'supplier': '',
        'note': note,
      });
    final pr = await _db.byId('products', productId);
    await Audit.log('stock_adjust', entity: 'products', entityId: productId,
        summary: '${pr == null ? productId : mStr(pr, 'name')} ${qty >= 0 ? '+' : ''}${_q(qty)}${note.isEmpty ? '' : ' · $note'}');
  }

  static Future<List<StockMove>> movesFor(String productId, {int limit = 200}) async {
    final r = await _db.rows(
      'SELECT * FROM stock_moves WHERE product_id = ? AND deleted = 0 ORDER BY date DESC, created_at DESC LIMIT $limit',
      [productId],
    );
    return r.map(StockMove.fromMap).toList();
  }

  /// Khareed (purchase return ghata kar). Return ki qty manfi hai, is liye SUM(qty * cost) khud ghata deta hai.
  static Future<double> purchaseTotal(String fromYmd, String toYmd) => _db.sum(
        "SELECT COALESCE(SUM(qty * cost), 0) FROM stock_moves WHERE deleted = 0 AND kind IN ('purchase', 'purchase_return') "
        'AND date >= ? AND date <= ?',
        [fromYmd, toYmd],
      );

  /// Sirf purchase return ki raqam (musbat).
  static Future<double> purchaseReturnTotal(String fromYmd, String toYmd) => _db.sum(
        "SELECT COALESCE(SUM(-qty * cost), 0) FROM stock_moves WHERE deleted = 0 AND kind = 'purchase_return' "
        'AND date >= ? AND date <= ?',
        [fromYmd, toYmd],
      );

  /// Supplier ko maal wapas: stock kam, khareed kam (supplier se paisa wapas / adjust). [cost] fi unit.
  static Future<void> purchaseReturn({
    required String productId,
    required double qty,
    required double cost,
    String supplier = '',
    String? supplierId,
    double? refund, // supplier ne naqad kitna lautaya (baqi us ke udhaar se katta hai); null = poora
    String method = 'Cash',
    String note = '',
    DateTime? date,
  }) async {
    Perm.require(Perm.canAdjustStock, 'purchase return');
    final value = qty * cost;
    final back = refund == null ? value : refund.clamp(0, value < 0 ? 0 : value).toDouble();
    if (value - back > 0.5 && (supplierId == null || supplierId.isEmpty)) {
      throw ArgumentError('Choose the supplier (to reduce what you owe)');
    }
    if (qty <= 0) throw ArgumentError('Quantity must be more than 0');
    await _db.atomic((tx) async {
      final stock = await tx.sum('SELECT COALESCE(SUM(qty), 0) FROM stock_moves WHERE product_id = ? AND deleted = 0', [productId]);
      if (qty > stock + 0.0001) throw ArgumentError('Only ${_q(stock)} in stock');
      await tx.insert('stock_moves', {
      'product_id': productId,
      'qty': -qty,
      'kind': 'purchase_return',
      'ref_id': null,
      'date': Fmt.ymd(date ?? Fmt.today()),
      'cost': cost,
      'expiry': null,
      'supplier': supplier,
      'supplier_id': supplierId,
      'paid': -back, // manfi = paisa wapas aaya
      'method': method,
      'note': note,
      });
    });
    final pr = await _db.byId('products', productId);
    await Audit.log('purchase_return', entity: 'products', entityId: productId,
        summary: '${pr == null ? productId : mStr(pr, 'name')} −${_q(qty)}${supplier.isEmpty ? '' : ' · $supplier'}${note.isEmpty ? '' : ' · $note'}',
        amount: qty * cost);
  }

  static Future<List<StockMove>> purchasesBetween(String fromYmd, String toYmd) async {
    final r = await _db.rows(
      "SELECT sm.*, p.name AS product_name FROM stock_moves sm LEFT JOIN products p ON p.id = sm.product_id "
      "WHERE sm.deleted = 0 AND sm.kind IN ('purchase', 'purchase_return') AND sm.date >= ? AND sm.date <= ? ORDER BY sm.date DESC, sm.created_at DESC",
      [fromYmd, toYmd],
    );
    return r.map(StockMove.fromMap).toList();
  }

  /// Jo maal [days] din mein expire hoga (ya ho chuka) aur abhi stock mein hai.
  static Future<List<ExpiryLot>> expiring({int days = 60}) async {
    final prods = await products();
    final r = await _db.rows(
      "SELECT * FROM stock_moves WHERE deleted = 0 AND kind = 'purchase' AND expiry IS NOT NULL AND expiry != ''",
    );
    final byProduct = <String, List<StockMove>>{};
    for (final row in r) {
      final m = StockMove.fromMap(row);
      byProduct.putIfAbsent(m.productId, () => []).add(m);
    }
    // Saari purchases chahiye (bina expiry wali bhi) taake FIFO sahi bane.
    final all = await _db.rows("SELECT * FROM stock_moves WHERE deleted = 0 AND kind = 'purchase'");
    final allBy = <String, List<StockMove>>{};
    for (final row in all) {
      final m = StockMove.fromMap(row);
      allBy.putIfAbsent(m.productId, () => []).add(m);
    }
    final limit = Fmt.ymd(Fmt.today().add(Duration(days: days)));
    final out = <ExpiryLot>[];
    for (final p in prods) {
      if (!p.tracksStock || p.stock <= 0.0001 || !byProduct.containsKey(p.id)) continue;
      for (final (exp, qty) in remainingLots(p.stock, allBy[p.id] ?? const [])) {
        if (exp.compareTo(limit) <= 0) out.add(ExpiryLot(p, exp, qty));
      }
    }
    out.sort((a, b) => a.expiry.compareTo(b.expiry));
    return out;
  }

  // ---------------- sale ----------------

  static Future<String> nextReceipt() async {
    final prefs = await SharedPreferences.getInstance();
    final n = (prefs.getInt('sale_seq') ?? 0) + 1;
    await prefs.setInt('sale_seq', n);
    return 'S-${DeviceTag.current}-${n.toString().padLeft(4, '0')}';
  }

  /// Bill save: sale + items + stock harkat ek saath. Member ho to kam diya hua hissa us ke baqaye mein.
  static Future<Sale> checkout({
    required List<CartLine> lines,
    required Map<String, Product> byId,
    String? memberId,
    String customerName = '',
    double discount = 0,
    required double paid,
    String method = 'Cash',
    String note = '',
  }) async {
    if (lines.isEmpty) throw ArgumentError('Add at least one item to the bill');
    if (!discount.isFinite || discount < 0) throw ArgumentError('Discount cannot be negative');
    if (!paid.isFinite || paid < 0) throw ArgumentError('Paid amount cannot be negative');
    for (final line in lines) {
      if (!line.qty.isFinite || line.qty <= 0) throw ArgumentError('Item quantity must be positive');
      if (!line.price.isFinite || line.price < 0) throw ArgumentError('Item price cannot be negative');
      if (!line.total.isFinite) throw ArgumentError('Invalid item total');
      if (line.serving && !line.product.hasServing) throw ArgumentError('Serving is not configured for ${line.product.name}');
      if (line.product.isCombo && line.product.parts.isEmpty) throw ArgumentError('Combo ${line.product.name} has no components');
    }
    final subtotal = lines.fold<double>(0, (a, l) => a + l.total);
    if (!subtotal.isFinite || discount > subtotal + 0.0001) throw ArgumentError('Discount cannot exceed the bill subtotal');
    final total = (subtotal - discount).clamp(0, double.infinity).toDouble();
    if (paid > total + 0.0001) throw ArgumentError('Paid amount cannot exceed the bill total');
    // Walk-in (bina member) par udhaar nahi: poori raqam.
    final paidNow = memberId == null ? total : paid;
    final saleId = GymDb.newId();
    final today = Fmt.todayYmd();
    final receipt = await nextReceipt();
    final rows = <(String, Map<String, Object?>)>[
      (
        'sales',
        {
          'id': saleId,
          'member_id': memberId,
          'customer_name': customerName,
          'date': today,
          'subtotal': subtotal,
          'discount': discount,
          'total': total,
          'paid': paidNow,
          'method': method,
          'receipt_no': receipt,
          'note': note,
          'by_user': Session.displayName.isEmpty ? (Session.username ?? '') : Session.displayName,
          'status': 'done',
        }
      ),
    ];
    for (final l in lines) {
      rows.add((
        'sale_items',
        {
          'sale_id': saleId,
          'product_id': l.product.id,
          'name': l.serving ? '${l.product.name} (${l.product.servingName})' : l.product.name,
          'qty': l.qty,
          'unit': l.unitLabel,
          'price': l.price,
          'cost': 0.0,
          'uncosted_qty': 0.0,
          'total': l.total,
        }
      ));
      if (l.product.tracksStock) {
        rows.add(('stock_moves', _move(l.product.id, -l.stockUnits, 'sale', saleId, today)));
      } else if (l.product.isCombo) {
        for (final part in l.product.parts) {
          rows.add(('stock_moves', _move(part.productId, -(part.qty * l.qty), 'sale', saleId, today)));
        }
      }
    }
    // Stock availability is checked inside the SAME SQLite transaction as the bill.
    // Aggregate repeated cart lines / combo components to prevent overselling.
    final requiredStock = <String, double>{};
    for (final line in lines) {
      if (line.product.tracksStock) {
        requiredStock.update(line.product.id, (v) => v + line.stockUnits, ifAbsent: () => line.stockUnits);
      } else if (line.product.isCombo) {
        for (final part in line.product.parts) {
          final q = part.qty * line.qty;
          requiredStock.update(part.productId, (v) => v + q, ifAbsent: () => q);
        }
      }
    }
    await _db.atomic((tx) async {
      for (final entry in requiredStock.entries) {
        final product = await tx.rows('SELECT id, active FROM products WHERE id = ? AND deleted = 0', [entry.key]);
        if (product.isEmpty) throw ArgumentError('A product in this bill no longer exists');
        if ((product.first['active'] as num? ?? 1).toInt() == 0) throw ArgumentError('A product in this bill is inactive');
        final available = await tx.sum(
          'SELECT COALESCE(SUM(qty), 0) FROM stock_moves WHERE product_id = ? AND deleted = 0',
          [entry.key],
        );
        if (entry.value > available + 0.0001) {
          final name = byId[entry.key]?.name ?? entry.key;
          throw ArgumentError('Insufficient stock for $name. Available: ${_q(available)}');
        }
      }
      // Rebuild each product's remaining purchase layers from the stock ledger,
      // then consume them in cart order. Sale item COGS is persisted as a snapshot.
      final fifoByProduct = <String, FifoInventory>{};
      for (final productId in requiredStock.keys) {
        final productRows = await tx.rows('SELECT cost FROM products WHERE id = ? AND deleted = 0', [productId]);
        final fallbackCost = productRows.isEmpty ? 0.0 : mDbl(productRows.first, 'cost');
        final moves = await tx.rows(
          'SELECT id, qty, kind, date, cost, created_at FROM stock_moves WHERE product_id = ? AND deleted = 0 ORDER BY date, created_at, id',
          [productId],
        );
        fifoByProduct[productId] = FifoInventory.fromMovements(moves, fallbackAdjustmentCost: fallbackCost);
      }
      var saleLineIndex = 0;
      for (final (table, values) in rows) {
        if (table != 'sale_items') continue;
        final line = lines[saleLineIndex++];
        var lineCost = 0.0;
        var uncostedQty = 0.0;
        if (line.product.tracksStock) {
          final result = fifoByProduct[line.product.id]!.consume(line.stockUnits);
          lineCost += result.cost;
          uncostedQty += result.uncostedQty;
        } else if (line.product.isCombo) {
          for (final part in line.product.parts) {
            final inventory = fifoByProduct[part.productId];
            if (inventory != null) {
              final result = inventory.consume(part.qty * line.qty);
              lineCost += result.cost;
              uncostedQty += result.uncostedQty;
            }
          }
        }
        values['cost'] = lineCost;
        values['uncosted_qty'] = uncostedQty;
      }
      for (final (table, values) in rows) {
        await tx.insert(table, values);
      }
    });
    final s = await sale(saleId);
    await Audit.log('sale', entity: 'sales', entityId: saleId,
        summary: '${s!.receiptNo} · ${lines.length} item(s)${s.total - s.paid > 0.5 ? ' · credit ${Fmt.money(s.total - s.paid)}' : ''}',
        amount: s.total);
    return s;
  }

  static Map<String, Object?> _move(String productId, double qty, String kind, String ref, String date, {double cost = 0}) => {
        'product_id': productId,
        'qty': qty,
        'kind': kind,
        'ref_id': ref,
        'date': date,
        'cost': cost,
        'expiry': null,
        'supplier': '',
        'note': '',
      };

  static const _join = 'SELECT s.*, m.name AS member_name, m.code AS member_code, m.phone AS member_phone '
      'FROM sales s LEFT JOIN members m ON m.id = s.member_id WHERE s.deleted = 0';

  static Future<Sale?> sale(String id) async {
    final r = await _db.rows('$_join AND s.id = ?', [id]);
    return r.isEmpty ? null : Sale.fromMap(r.first);
  }

  static Future<List<SaleItem>> items(String saleId) async {
    final r = await _db.rows('SELECT * FROM sale_items WHERE sale_id = ? AND deleted = 0 ORDER BY created_at', [saleId]);
    return r.map(SaleItem.fromMap).toList();
  }

  static Future<List<Sale>> salesBetween(String fromYmd, String toYmd) async {
    final r = await _db.rows('$_join AND s.date >= ? AND s.date <= ? ORDER BY s.date DESC, s.created_at DESC', [fromYmd, toYmd]);
    return r.map(Sale.fromMap).toList();
  }

  static Future<List<Sale>> salesForMember(String memberId) async {
    final r = await _db.rows('$_join AND s.member_id = ? ORDER BY s.date DESC, s.created_at DESC', [memberId]);
    return r.map(Sale.fromMap).toList();
  }

  /// Bill cancel: stock wapas, udhaar khatam (sale `void`).
  static Future<void> voidSale(Sale s) async {
    if (s.isVoid) return;
    Perm.require(Perm.canVoidSale(s.date), 'void sale');
    if (!s.isReturn && await _db.count("SELECT COUNT(*) FROM sales WHERE ref_id = ? AND kind = 'return' AND deleted = 0 AND status != 'void'", [s.id]) > 0) {
      throw ArgumentError('This bill has returns — cancel the returns first');
    }
    final moves = await _db.rows(
      "SELECT * FROM stock_moves WHERE ref_id = ? AND kind IN ('sale', 'return') AND deleted = 0",
      [s.id],
    );
    final saleItems = await items(s.id);
    final productMap = {for (final p in await products()) p.id: p};
    final costByProduct = <String, (double, double)>{}; // total cost, base stock units
    for (final item in saleItems) {
      final product = productMap[item.productId];
      var baseQty = item.qty;
      if (product != null && item.unit == product.servingName && product.servingsPerUnit > 0) {
        baseQty = item.qty / product.servingsPerUnit;
      }
      if (baseQty > 0) {
        final prior = costByProduct[item.productId] ?? (0.0, 0.0);
        costByProduct[item.productId] = (prior.$1 + item.cost, prior.$2 + baseQty);
      }
    }
    double restoreCost(Map<String, Object?> move) {
      final recorded = mDbl(move, 'cost');
      if (recorded > 0) return recorded;
      final productId = mStr(move, 'product_id');
      final totals = costByProduct[productId];
      if (totals != null && totals.$2 > 0) return totals.$1 / totals.$2;
      return productMap[productId]?.cost ?? 0;
    }
    final rows = <(String, Map<String, Object?>)>[
      for (final m in moves)
        ('stock_moves', _move(mStr(m, 'product_id'), -mDbl(m, 'qty'), 'void', s.id,
            Fmt.todayYmd(), cost: restoreCost(m))),
    ];
    if (rows.isNotEmpty) await _db.insertAll(rows);
    await _db.update('sales', s.id, {'status': 'void'});
    await Audit.log('sale_void', entity: 'sales', entityId: s.id, summary: '${s.receiptNo} · ${s.date}', amount: s.total);
  }

  /// Har bill-line ka ab tak wapas hua qty (item id -> qty, musbat).
  static Future<Map<String, double>> returnedQty(String saleId) async {
    final r = await _db.rows(
      'SELECT si.ref_id AS k, COALESCE(SUM(-si.qty), 0) AS q FROM sale_items si JOIN sales s ON s.id = si.sale_id '
      "WHERE s.ref_id = ? AND s.kind = 'return' AND s.deleted = 0 AND s.status != 'void' AND si.deleted = 0 GROUP BY si.ref_id",
      [saleId],
    );
    return {for (final row in r) mStr(row, 'k'): mDbl(row, 'q')};
  }

  /// Sale return: [qtyByItem] (asal bill ki line id -> kitna wapas). Naya "return" bill banta hai (manfi raqam /
  /// qty) — asal bill wesa hi rehta hai, hisaab (farokht, munafa, udhaar) khud theek ho jata hai.
  ///  * [refund] = customer ko naqad wapas (baqi member ke udhaar se katta hai).
  ///  * [restock] = maal theek hai, wapas stock mein (false = kharab: stock nahi, cost nuksan mein hi rehti hai).
  static Future<Sale> returnSale(
    Sale s,
    Map<String, double> qtyByItem, {
    required double refund,
    String method = 'Cash',
    String reason = '',
    bool restock = true,
  }) async {
    Perm.require(Perm.canRefund, 'sale return');
    if (s.isVoid || s.isReturn) throw ArgumentError('This bill cannot be returned');
    final items = await ShopRepo.items(s.id);
    final done = await returnedQty(s.id);
    final byId = {for (final p in await products()) p.id: p};
    final factor = s.subtotal > 0.009 ? s.total / s.subtotal : 1.0; // bill ka discount barabar baanto
    final retId = GymDb.newId();
    final today = Fmt.todayYmd();
    final rows = <(String, Map<String, Object?>)>[];
    var value = 0.0;
    for (final it in items) {
      final q = qtyByItem[it.id] ?? 0;
      if (q <= 0) continue;
      final left = it.qty - (done[it.id] ?? 0);
      if (q > left + 0.0001) throw ArgumentError('${it.name}: only ${_q(left)} can be returned');
      final lineValue = q * it.price * factor;
      final unitCost = it.qty > 0 ? it.cost / it.qty : 0.0;
      value += lineValue;
      rows.add((
        'sale_items',
        {
          'sale_id': retId,
          'product_id': it.productId,
          'name': it.name,
          'qty': -q,
          'unit': it.unit,
          'price': it.price,
          'cost': restock ? -(unitCost * q) : 0,
          'total': -lineValue,
          'ref_id': it.id,
        }
      ));
      final p = byId[it.productId];
      if (restock && p != null) {
        if (p.tracksStock) {
          final serving = it.unit != 'pc' && it.unit == p.servingName && p.servingsPerUnit > 0;
          rows.add(('stock_moves', _move(p.id, serving ? q / p.servingsPerUnit : q, 'return', retId, today, cost: serving ? unitCost * p.servingsPerUnit : unitCost)));
        } else if (p.isCombo) {
          for (final part in p.parts) {
            rows.add(('stock_moves', _move(part.productId, part.qty * q, 'return', retId, today)));
          }
        }
      }
    }
    if (value <= 0) throw ArgumentError('Choose what is being returned');
    // Walk-in: hamesha poora paisa wapas. Member: zyada se zyada return ki raqam.
    final cash = s.memberId == null ? value : refund.clamp(0, value).toDouble();
    final receipt = await nextReceipt();
    rows.insert(0, (
      'sales',
      {
        'id': retId,
        'member_id': s.memberId,
        'customer_name': s.customerName,
        'date': today,
        'subtotal': -value,
        'discount': 0,
        'total': -value,
        'paid': -cash,
        'method': method,
        'receipt_no': receipt,
        'note': reason.isEmpty ? 'Return of ${s.receiptNo}' : 'Return of ${s.receiptNo}: $reason',
        'by_user': Session.displayName.isEmpty ? (Session.username ?? '') : Session.displayName,
        'status': 'done',
        'kind': 'return',
        'ref_id': s.id,
      }
    ));
    // Dobara jaancho aur likho EK transaction mein (do device / double tap se zyada return nahi).
    await _db.atomic((tx) async {
      final now = await tx.rows(
        'SELECT si.ref_id AS k, COALESCE(SUM(-si.qty), 0) AS q FROM sale_items si JOIN sales s ON s.id = si.sale_id '
        "WHERE s.ref_id = ? AND s.kind = 'return' AND s.deleted = 0 AND s.status != 'void' AND si.deleted = 0 GROUP BY si.ref_id",
        [s.id],
      );
      final already = {for (final r in now) mStr(r, 'k'): mDbl(r, 'q')};
      for (final it in items) {
        final q = qtyByItem[it.id] ?? 0;
        if (q > 0 && q > it.qty - (already[it.id] ?? 0) + 0.0001) throw ArgumentError('${it.name}: already returned');
      }
      for (final (table, values) in rows) {
        await tx.insert(table, values);
      }
    });
    final r = await sale(retId);
    await Audit.log('sale_return', entity: 'sales', entityId: retId,
        summary: '${s.receiptNo} → ${r!.receiptNo}${restock ? '' : ' (damaged)'}${reason.isEmpty ? '' : ' · $reason'}', amount: value);
    return r;
  }

  /// Quantity sold from stock movements that had no reliable FIFO cost layer.
  static Future<double> uncostedSalesQty(String fromYmd, String toYmd) => _db.sum(
        'SELECT COALESCE(SUM(si.uncosted_qty), 0) FROM sale_items si JOIN sales s ON s.id = si.sale_id '
        "WHERE si.deleted = 0 AND s.deleted = 0 AND s.status != 'void' AND s.date >= ? AND s.date <= ?",
        [fromYmd, toYmd],
      );

  static Future<ShopStats> stats(String fromYmd, String toYmd) async {
    const live = "s.deleted = 0 AND s.status != 'void' AND s.date >= ? AND s.date <= ?";
    final sums = await _db.rows(
      "SELECT COALESCE(SUM(s.total), 0) AS t, COALESCE(SUM(s.paid), 0) AS p, "
      "COALESCE(SUM(CASE WHEN s.kind = 'return' THEN 0 ELSE 1 END), 0) AS c, "
      "COALESCE(SUM(CASE WHEN s.kind = 'return' THEN -s.total ELSE 0 END), 0) AS r, "
      "COALESCE(SUM(CASE WHEN s.kind = 'return' THEN 1 ELSE 0 END), 0) AS rc FROM sales s WHERE $live",
      [fromYmd, toYmd],
    );
    final cost = await _db.sum(
      'SELECT COALESCE(SUM(si.cost), 0) FROM sale_items si JOIN sales s ON s.id = si.sale_id WHERE si.deleted = 0 AND $live',
      [fromYmd, toYmd],
    );
    final best = await _db.rows(
      'SELECT si.name AS n, SUM(si.qty) AS q, SUM(si.total) AS t FROM sale_items si JOIN sales s ON s.id = si.sale_id '
      'WHERE si.deleted = 0 AND $live GROUP BY si.product_id, si.name ORDER BY t DESC LIMIT 10',
      [fromYmd, toYmd],
    );
    final row = sums.isEmpty ? <String, Object?>{} : sums.first;
    final total = mDbl(row, 't');
    final paid = mDbl(row, 'p');
    return ShopStats(
      total: total,
      paid: paid,
      credit: (total - paid) > 0 ? total - paid : 0,
      cost: cost,
      count: mInt(row, 'c'),
      returns: mDbl(row, 'r'),
      returnCount: mInt(row, 'rc'),
      best: [for (final b in best) (mStr(b, 'n'), mDbl(b, 'q'), mDbl(b, 't'))],
    );
  }

  /// Counter ka naqad tareeqe ke hisaab se (din ka hisaab / day close).
  static Future<Map<String, double>> cashByMethod(String fromYmd, String toYmd) async {
    final r = await _db.rows(
      "SELECT method AS k, SUM(paid) AS v FROM sales WHERE deleted = 0 AND status != 'void' AND date >= ? AND date <= ? GROUP BY method",
      [fromYmd, toYmd],
    );
    return {for (final row in r) (mStr(row, 'k').isEmpty ? 'Cash' : mStr(row, 'k')): mDbl(row, 'v')};
  }

  /// Naqad wasooli (dashboard / reports): counter par us din jo paisa aaya.
  static Future<double> cashBetween(String fromYmd, String toYmd) => _db.sum(
        "SELECT COALESCE(SUM(paid), 0) FROM sales WHERE deleted = 0 AND status != 'void' AND date >= ? AND date <= ?",
        [fromYmd, toYmd],
      );
}
