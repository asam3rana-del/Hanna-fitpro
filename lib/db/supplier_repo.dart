import '../services/audit.dart';
import '../services/perm.dart';
import '../services/session.dart';
import '../utils/fmt.dart';
import 'gym_db.dart';

GymDb get _db => GymDb.instance;

/// Supplier ka udhaar (payable) — har khareed par: (qty x qeemat) - jo us waqt diya. Purchase return par ulta.
/// Purani khareed (paid khali) poori naqad maani jati hai. Supplier ko baad mein di payment udhaar ghatati hai.
const String movePayableSql = 'COALESCE(qty * cost - COALESCE(paid, qty * cost), 0)';

class Supplier {
  final String id;
  final String name;
  final String phone;
  final String note;
  final bool active;

  /// Hum ne dena hai (manfi = supplier ke paas hamara advance).
  final double balance;

  const Supplier({required this.id, required this.name, this.phone = '', this.note = '', this.active = true, this.balance = 0});

  factory Supplier.fromMap(Map<String, Object?> m) => Supplier(
        id: mStr(m, 'id'),
        name: mStr(m, 'name'),
        phone: mStr(m, 'phone'),
        note: mStr(m, 'note'),
        active: mInt(m, 'active') != 0,
        balance: mDbl(m, 'bal'),
      );

  Map<String, Object?> toMap() => {'name': name.trim(), 'phone': phone.trim(), 'note': note.trim(), 'active': active ? 1 : 0};
}

/// Supplier khate ki ek line.
class SupplierEntry {
  final String date;
  final String kind; // purchase / purchase_return / payment
  final String text;
  final double bill; // maal ki raqam (return par manfi)
  final double paid; // diya (return par manfi = wapas mila)
  final String method;
  final int createdAt;
  double balance = 0; // is line ke baad udhaar

  SupplierEntry({
    required this.date,
    required this.kind,
    required this.text,
    required this.bill,
    required this.paid,
    this.method = 'Cash',
    this.createdAt = 0,
  });

  double get change => bill - paid;
}

class SupplierRepo {
  SupplierRepo._();

  /// Har supplier aur us ka udhaar (is tareekh tak; [asOf] khali = aaj tak sab).
  static Future<List<Supplier>> all({bool activeOnly = false, String asOf = '9999-12-31'}) async {
    final r = await _db.rows(
      'SELECT s.*, '
      "(SELECT COALESCE(SUM($movePayableSql), 0) FROM stock_moves WHERE supplier_id = s.id AND deleted = 0 "
      "AND kind IN ('purchase', 'purchase_return') AND date <= ?) - "
      '(SELECT COALESCE(SUM(amount), 0) FROM supplier_payments WHERE supplier_id = s.id AND deleted = 0 AND date <= ?) + '
      "(SELECT COALESCE(SUM(amount), 0) FROM opening_balances ob WHERE ob.entity_type = 'supplier' AND ob.entity_id = s.id AND ob.deleted = 0 AND ob.date <= ?) AS bal "
      'FROM suppliers s WHERE s.deleted = 0 ${activeOnly ? 'AND s.active = 1' : ''} ORDER BY s.name COLLATE NOCASE',
      [asOf, asOf, asOf],
    );
    return r.map(Supplier.fromMap).toList();
  }

  static Future<Supplier?> get(String id) async {
    for (final s in await all()) {
      if (s.id == id) return s;
    }
    return null;
  }

  static Future<String> create(Supplier s) async {
    Perm.require(Perm.canAdjustStock, 'suppliers');
    if (s.name.trim().isEmpty) throw ArgumentError('Enter the supplier name');
    return _db.insert('suppliers', s.toMap());
  }

  static Future<void> save(Supplier s) async {
    Perm.require(Perm.canAdjustStock, 'suppliers');
    await _db.update('suppliers', s.id, s.toMap());
  }

  static Future<void> delete(Supplier s) async {
    Perm.require(Perm.isOwner, 'delete supplier');
    if (s.balance.abs() > 0.5) throw ArgumentError('Settle the balance first (${Fmt.money(s.balance)})');
    await _db.softDelete('suppliers', s.id);
    await Audit.log('supplier_delete', entity: 'suppliers', entityId: s.id, summary: s.name);
  }

  /// Supplier ko paisa diya (udhaar kam). [amount] manfi = supplier ne hamein lautaya.
  static Future<void> pay(Supplier s, {required double amount, required String method, String note = '', DateTime? date}) async {
    Perm.require(Perm.canManage, 'pay supplier');
    if (!amount.isFinite || amount.abs() < 0.01) throw ArgumentError('Enter a valid non-zero amount');
    if (method.trim().isEmpty) throw ArgumentError('Choose a payment method');
    final id = await _db.atomic((tx) async {
      final supplier = await tx.rows('SELECT id FROM suppliers WHERE id = ? AND deleted = 0', [s.id]);
      if (supplier.isEmpty) throw ArgumentError('Supplier not found');
      return tx.insert('supplier_payments', {
      'supplier_id': s.id,
      'date': Fmt.ymd(date ?? Fmt.today()),
      'amount': amount,
      'method': method,
      'note': note,
      'by_user': Session.displayName.isEmpty ? (Session.username ?? '') : Session.displayName,
      });
    });
    await Audit.log('supplier_payment', entity: 'supplier_payments', entityId: id,
        summary: '${s.name} · $method${note.isEmpty ? '' : ' · $note'}', amount: amount);
  }

  /// Khata: purani se nayi, har line ke baad udhaar.
  static Future<List<SupplierEntry>> ledger(String supplierId) async {
    final out = <SupplierEntry>[];
    for (final m in await _db.rows(
      'SELECT sm.*, p.name AS product_name FROM stock_moves sm LEFT JOIN products p ON p.id = sm.product_id '
      "WHERE sm.supplier_id = ? AND sm.deleted = 0 AND sm.kind IN ('purchase', 'purchase_return')",
      [supplierId],
    )) {
      final qty = mDbl(m, 'qty');
      final bill = qty * mDbl(m, 'cost');
      final paid = m['paid'] == null ? bill : mDbl(m, 'paid');
      out.add(SupplierEntry(
        date: mStr(m, 'date'),
        kind: mStr(m, 'kind'),
        text: '${mStr(m, 'product_name')} ${qty < 0 ? '−' : '+'}${Fmt.decimal(qty.abs())} × ${Fmt.money(mDbl(m, 'cost'))}',
        bill: bill,
        paid: paid,
        method: mStr(m, 'method').isEmpty ? 'Cash' : mStr(m, 'method'),
        createdAt: mInt(m, 'created_at'),
      ));
    }
    for (final p in await _db.rows('SELECT * FROM supplier_payments WHERE supplier_id = ? AND deleted = 0', [supplierId])) {
      out.add(SupplierEntry(
        date: mStr(p, 'date'),
        kind: 'payment',
        text: mStr(p, 'note'),
        bill: 0,
        paid: mDbl(p, 'amount'),
        method: mStr(p, 'method').isEmpty ? 'Cash' : mStr(p, 'method'),
        createdAt: mInt(p, 'created_at'),
      ));
    }
    for (final o in await _db.rows(
      "SELECT * FROM opening_balances WHERE entity_type = 'supplier' AND entity_id = ? AND deleted = 0",
      [supplierId],
    )) {
      out.add(SupplierEntry(
        date: mStr(o, 'date'),
        kind: 'opening',
        text: mStr(o, 'note').isEmpty ? 'Opening balance' : mStr(o, 'note'),
        bill: mDbl(o, 'amount'),
        paid: 0,
        method: 'Opening',
        createdAt: mInt(o, 'created_at'),
      ));
    }
    out.sort((a, b) {
      final c = a.date.compareTo(b.date);
      return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
    });
    var bal = 0.0;
    for (final e in out) {
      bal += e.change;
      e.balance = bal;
    }
    return out;
  }

  /// Sab suppliers ka kul (is tareekh tak): (hum ne dena, hamara advance, kitne suppliers ka dena).
  static Future<(double, double, int)> totals({String asOf = '9999-12-31'}) async {
    var owe = 0.0, adv = 0.0;
    var n = 0;
    for (final s in await all(asOf: asOf)) {
      if (s.balance > 0.5) {
        owe += s.balance;
        n++;
      } else if (s.balance < -0.5) {
        adv += -s.balance;
      }
    }
    // Bina supplier ke udhaar (nahi hona chahiye — app rokti hai — magar purane / sync ke data ke liye).
    final orphan = await _db.sum(
      "SELECT COALESCE(SUM($movePayableSql), 0) FROM stock_moves WHERE (supplier_id IS NULL OR supplier_id = '' "
      'OR supplier_id NOT IN (SELECT id FROM suppliers WHERE deleted = 0)) AND deleted = 0 '
      "AND kind IN ('purchase', 'purchase_return') AND date <= ?",
      [asOf],
    );
    final orphanPay = await _db.sum(
      'SELECT COALESCE(SUM(amount), 0) FROM supplier_payments WHERE deleted = 0 AND date <= ? '
      'AND supplier_id NOT IN (SELECT id FROM suppliers WHERE deleted = 0)',
      [asOf],
    );
    final orphanOpening = await _db.sum(
      "SELECT COALESCE(SUM(amount), 0) FROM opening_balances WHERE entity_type = 'supplier' AND deleted = 0 AND date <= ? AND (entity_id IS NULL OR entity_id = '' OR entity_id NOT IN (SELECT id FROM suppliers WHERE deleted = 0))",
      [asOf],
    );
    final o = orphan - orphanPay + orphanOpening;
    if (o > 0.5) owe += o;
    if (o < -0.5) adv += -o;
    return (owe, adv, n);
  }
}
