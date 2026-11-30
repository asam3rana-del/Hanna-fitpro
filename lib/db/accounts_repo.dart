import '../services/audit.dart';
import '../services/perm.dart';
import '../services/session.dart';
import '../utils/fmt.dart';
import 'gym_db.dart';
import 'supplier_repo.dart';

GymDb get _db => GymDb.instance;

/// Validate dates before SQL: report queries compare ISO date strings lexically.
void _requireYmd(String value, String field) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw ArgumentError('$field must use YYYY-MM-DD format');
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null || parsed.year.toString().padLeft(4, '0') != value.substring(0, 4) ||
      parsed.month.toString().padLeft(2, '0') != value.substring(5, 7) ||
      parsed.day.toString().padLeft(2, '0') != value.substring(8, 10)) {
    throw ArgumentError('$field must be a valid calendar date');
  }
}

/// Kisi bhi muddat (ek din / mahina / saal) ka poora hisaab — Daily Summary aur Profit & Loss dono isi se.
class AccountSummary {
  final String from;
  final String to;

  // Fees
  final double feesReceived; // aayi (musbat payments)
  final double feeRefunds; // wapas di (musbat)
  final double feesBilled; // is muddat mein shuru hui memberships ki fees (accrual)

  // Counter
  final double salesGross; // bill (return se pehle)
  final double salesReturns; // sale return (musbat)
  final double cogs; // bike maal ki khareed (return ke baad)
  final double counterCash; // counter par naqad (return ka wapas diya ghata kar)
  final int bills;
  final int returnBills;

  // Kharche / khareed / owner
  final double expenses;
  final Map<String, double> expensesByCategory;
  final double purchases; // khareed (return se pehle)
  final double purchaseReturns; // supplier ko wapas (musbat)
  final double purchasePaid; // khareed par usi waqt diya (return par wapas mila ghata kar)
  final double supplierPaid; // baad mein supplier ko payment
  final double capitalIn; // owner ne daala (opening + capital)
  final double drawings; // owner ne nikaala

  /// Tareeqe ke hisaab se paisa aaya / gaya (Cash, JazzCash…). Khareed naqad maani gayi hai.
  final Map<String, double> cashIn;
  final Map<String, double> cashOut;

  // Gym
  final int checkins;
  final int newMembers;
  final int renewals;

  const AccountSummary({
    required this.from,
    required this.to,
    this.feesReceived = 0,
    this.feeRefunds = 0,
    this.feesBilled = 0,
    this.salesGross = 0,
    this.salesReturns = 0,
    this.cogs = 0,
    this.counterCash = 0,
    this.bills = 0,
    this.returnBills = 0,
    this.expenses = 0,
    this.expensesByCategory = const {},
    this.purchases = 0,
    this.purchaseReturns = 0,
    this.purchasePaid = 0,
    this.supplierPaid = 0,
    this.capitalIn = 0,
    this.drawings = 0,
    this.cashIn = const {},
    this.cashOut = const {},
    this.checkins = 0,
    this.newMembers = 0,
    this.renewals = 0,
  });

  double get feesNet => feesReceived - feeRefunds;
  double get salesNet => salesGross - salesReturns;
  double get counterProfit => salesNet - cogs;
  double get counterCredit => salesNet - counterCash; // udhaar mein gaya (manfi = purana udhaar wasool / return)
  double get purchasesNet => purchases - purchaseReturns;

  /// Is muddat mein supplier ka udhaar kitna barha (manfi = ghata).
  double get supplierCreditChange => purchasesNet - purchasePaid - supplierPaid;

  /// Naqad (cash basis) munafa — dashboard / reports / din ka hisaab: fees jo aayin + counter munafa - kharche.
  double get profit => feesNet + counterProfit - expenses;

  /// Accrual munafa — Profit & Loss / Balance Sheet: fees jo bani (wasool hon ya na hon) + counter munafa - kharche.
  double get profitAccrual => feesBilled + counterProfit - expenses;

  double get totalIn => cashIn.values.fold(0.0, (a, b) => a + b);
  double get totalOut => cashOut.values.fold(0.0, (a, b) => a + b);
  double get netCash => totalIn - totalOut;

  static Future<AccountSummary> load(String from, String to) async {
    _requireYmd(from, 'Start date');
    _requireYmd(to, 'End date');
    if (from.compareTo(to) > 0) throw ArgumentError('Start date cannot be after end date');
    final args = [from, to];
    Future<Map<String, double>> grouped(String sql) async {
      final out = <String, double>{};
      for (final r in await _db.rows(sql, args)) {
        final k = mStr(r, 'k').isEmpty ? 'Cash' : mStr(r, 'k');
        out[k] = (out[k] ?? 0) + mDbl(r, 'v');
      }
      return out;
    }

    void addAll(Map<String, double> into, Map<String, double> from, [double sign = 1]) {
      from.forEach((k, v) => into[k] = (into[k] ?? 0) + v * sign);
    }

    final pay = await _db.rows(
      'SELECT COALESCE(SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END), 0) AS inn, '
      'COALESCE(SUM(CASE WHEN amount < 0 THEN -amount ELSE 0 END), 0) AS outt '
      'FROM payments WHERE deleted = 0 AND paid_on >= ? AND paid_on <= ?',
      args,
    );
    const liveSale = "s.deleted = 0 AND s.status != 'void' AND s.date >= ? AND s.date <= ?";
    final sale = await _db.rows(
      "SELECT COALESCE(SUM(CASE WHEN s.kind = 'return' THEN 0 ELSE s.total END), 0) AS g, "
      "COALESCE(SUM(CASE WHEN s.kind = 'return' THEN -s.total ELSE 0 END), 0) AS r, "
      'COALESCE(SUM(s.paid), 0) AS p, '
      "COALESCE(SUM(CASE WHEN s.kind = 'return' THEN 0 ELSE 1 END), 0) AS c, "
      "COALESCE(SUM(CASE WHEN s.kind = 'return' THEN 1 ELSE 0 END), 0) AS rc FROM sales s WHERE $liveSale",
      args,
    );
    final cogs = await _db.sum(
        'SELECT COALESCE(SUM(si.cost), 0) FROM sale_items si JOIN sales s ON s.id = si.sale_id WHERE si.deleted = 0 AND $liveSale',
        args);
    final purch = await _db.rows(
      "SELECT COALESCE(SUM(CASE WHEN kind = 'purchase' THEN qty * cost ELSE 0 END), 0) AS p, "
      "COALESCE(SUM(CASE WHEN kind = 'purchase_return' THEN -qty * cost ELSE 0 END), 0) AS r "
      "FROM stock_moves WHERE deleted = 0 AND kind IN ('purchase', 'purchase_return') AND date >= ? AND date <= ?",
      args,
    );
    final cb = await _db.rows(
      "SELECT COALESCE(SUM(CASE WHEN kind != 'drawing' THEN amount ELSE 0 END), 0) AS i, "
      "COALESCE(SUM(CASE WHEN kind = 'drawing' THEN amount ELSE 0 END), 0) AS o "
      'FROM cash_book WHERE deleted = 0 AND date >= ? AND date <= ?',
      args,
    );

    final cashIn = <String, double>{};
    final cashOut = <String, double>{};
    addAll(cashIn, await grouped('SELECT method AS k, SUM(amount) AS v FROM payments WHERE deleted = 0 AND amount > 0 AND paid_on >= ? AND paid_on <= ? GROUP BY method'));
    addAll(cashOut, await grouped('SELECT method AS k, SUM(-amount) AS v FROM payments WHERE deleted = 0 AND amount < 0 AND paid_on >= ? AND paid_on <= ? GROUP BY method'));
    addAll(cashIn, await grouped("SELECT method AS k, SUM(paid) AS v FROM sales WHERE deleted = 0 AND status != 'void' AND paid > 0 AND date >= ? AND date <= ? GROUP BY method"));
    addAll(cashOut, await grouped("SELECT method AS k, SUM(-paid) AS v FROM sales WHERE deleted = 0 AND status != 'void' AND paid < 0 AND date >= ? AND date <= ? GROUP BY method"));
    addAll(cashOut, await grouped('SELECT method AS k, SUM(amount) AS v FROM expenses WHERE deleted = 0 AND date >= ? AND date <= ? GROUP BY method'));
    addAll(cashIn, await grouped("SELECT method AS k, SUM(amount) AS v FROM cash_book WHERE deleted = 0 AND kind != 'drawing' AND date >= ? AND date <= ? GROUP BY method"));
    addAll(cashOut, await grouped("SELECT method AS k, SUM(amount) AS v FROM cash_book WHERE deleted = 0 AND kind = 'drawing' AND date >= ? AND date <= ? GROUP BY method"));
    final pRow = purch.first;
    // Khareed: jo usi waqt diya (purani khareed = poori naqad); return par supplier ne jo lautaya.
    const movePaid = 'COALESCE(paid, qty * cost)';
    const moveWhere = "deleted = 0 AND kind IN ('purchase', 'purchase_return') AND date >= ? AND date <= ?";
    addAll(cashOut, await grouped("SELECT COALESCE(NULLIF(method, ''), 'Cash') AS k, SUM($movePaid) AS v FROM stock_moves WHERE $moveWhere AND $movePaid > 0 GROUP BY k"));
    addAll(cashIn, await grouped("SELECT COALESCE(NULLIF(method, ''), 'Cash') AS k, SUM(-$movePaid) AS v FROM stock_moves WHERE $moveWhere AND $movePaid < 0 GROUP BY k"));
    addAll(cashOut, await grouped('SELECT method AS k, SUM(amount) AS v FROM supplier_payments WHERE deleted = 0 AND amount > 0 AND date >= ? AND date <= ? GROUP BY method'));
    addAll(cashIn, await grouped('SELECT method AS k, SUM(-amount) AS v FROM supplier_payments WHERE deleted = 0 AND amount < 0 AND date >= ? AND date <= ? GROUP BY method'));
    final purchasePaid = await _db.sum('SELECT COALESCE(SUM($movePaid), 0) FROM stock_moves WHERE $moveWhere', args);
    final supplierPaid = await _db.sum('SELECT COALESCE(SUM(amount), 0) FROM supplier_payments WHERE deleted = 0 AND date >= ? AND date <= ?', args);
    cashIn.removeWhere((_, v) => v.abs() < 0.009);
    cashOut.removeWhere((_, v) => v.abs() < 0.009);

    final byCat = <String, double>{};
    for (final r in await _db.rows(
        'SELECT category AS k, SUM(amount) AS v FROM expenses WHERE deleted = 0 AND date >= ? AND date <= ? GROUP BY category ORDER BY v DESC',
        args)) {
      byCat[mStr(r, 'k').isEmpty ? 'Other' : mStr(r, 'k')] = mDbl(r, 'v');
    }

    final s = sale.first;
    return AccountSummary(
      from: from,
      to: to,
      feesReceived: mDbl(pay.first, 'inn'),
      feeRefunds: mDbl(pay.first, 'outt'),
      feesBilled: await _db.sum(
          "SELECT COALESCE(SUM(total), 0) FROM memberships WHERE deleted = 0 AND status != 'cancelled' AND start_date >= ? AND start_date <= ?",
          args),
      salesGross: mDbl(s, 'g'),
      salesReturns: mDbl(s, 'r'),
      cogs: cogs,
      counterCash: mDbl(s, 'p'),
      bills: mInt(s, 'c'),
      returnBills: mInt(s, 'rc'),
      expenses: byCat.values.fold(0.0, (a, b) => a + b),
      expensesByCategory: byCat,
      purchases: mDbl(pRow, 'p'),
      purchaseReturns: mDbl(pRow, 'r'),
      purchasePaid: purchasePaid,
      supplierPaid: supplierPaid,
      capitalIn: mDbl(cb.first, 'i'),
      drawings: mDbl(cb.first, 'o'),
      cashIn: cashIn,
      cashOut: cashOut,
      checkins: await _db.count('SELECT COUNT(*) FROM attendance WHERE deleted = 0 AND date >= ? AND date <= ?', args),
      newMembers: await _db.count('SELECT COUNT(*) FROM members WHERE deleted = 0 AND joined_on >= ? AND joined_on <= ?', args),
      renewals: await _db.count(
          "SELECT COUNT(*) FROM memberships WHERE deleted = 0 AND status != 'cancelled' AND kind != 'admission' AND start_date >= ? AND start_date <= ?", args),
    );
  }

  /// WhatsApp / share ke liye.
  String shareText(String gymName, {bool accrual = false}) {
    final b = StringBuffer()
      ..writeln('*$gymName*')
      ..writeln(from == to ? 'Hisaab: ${Fmt.date(from)}' : 'Hisaab: ${Fmt.date(from)} – ${Fmt.date(to)}')
      ..writeln('')
      ..writeln('Fees aayi: ${Fmt.money(feesReceived)}');
    if (feeRefunds > 0) b.writeln('Fees wapas: -${Fmt.money(feeRefunds)}');
    b.writeln('Counter sale: ${Fmt.money(salesGross)} ($bills bill)');
    if (salesReturns > 0) b.writeln('Sale return: -${Fmt.money(salesReturns)}');
    b
      ..writeln('Counter munafa: ${Fmt.money(counterProfit)}')
      ..writeln('Kharche: -${Fmt.money(expenses)}');
    if (purchases > 0) b.writeln('Khareed: ${Fmt.money(purchases)}');
    if (purchaseReturns > 0) b.writeln('Purchase return: -${Fmt.money(purchaseReturns)}');
    if (supplierPaid.abs() > 0.5) b.writeln('Supplier ko payment: ${Fmt.money(supplierPaid)}');
    if (supplierCreditChange.abs() > 0.5) b.writeln('Supplier udhaar ${supplierCreditChange > 0 ? 'barha' : 'ghata'}: ${Fmt.money(supplierCreditChange.abs())}');
    b
      ..writeln('')
      ..writeln('*Munafa: ${Fmt.money(accrual ? profitAccrual : profit)}*')
      ..writeln('')
      ..writeln('Paisa aaya:');
    cashIn.forEach((k, v) => b.writeln('  $k: ${Fmt.money(v)}'));
    b.writeln('Paisa gaya:');
    cashOut.forEach((k, v) => b.writeln('  $k: ${Fmt.money(v)}'));
    b.writeln('*Baqi (net): ${Fmt.money(netCash)}*');
    return b.toString();
  }
}

/// Balance Sheet (kisi tareekh tak): kya hai (assets), kis ka dena hai (liabilities), owner ka kitna (equity).
///
/// Assets - Liabilities = Equity hamesha barabar: equity = capital + munafa (accrual) + stock ki adjustment
/// (kharab / ginti ka farq / qeemat badalna — khareed aur bike maal ke hisaab se stock ki asal maliyat ka farq).
class BalanceSheet {
  final String asOf;
  final Map<String, double> cashByMethod; // Cash, JazzCash, Bank…
  final double stockValue; // value of stock with a recorded historical purchase cost
  final double uncostedStockQty; // positive stock with no purchase-cost record by asOf
  final double receivables; // members ka baqaya (fees + counter udhaar)
  final int debtors;
  final double advances; // members ne pehle diya (hamara dena)
  final int creditors;
  final double supplierPayable; // suppliers ka dena
  final int suppliersOwed;
  final double supplierAdvance; // suppliers ke paas hamara advance
  final double capital; // opening + owner ne daala
  final double drawings; // owner ne nikaala
  final double profitToDate; // shuru se is tareekh tak (accrual)
  final double purchasesNet; // shuru se
  final double cogs; // shuru se
  final double openingLedgerEquity; // balancing equity for imported customer/supplier cut-over ledgers

  const BalanceSheet({
    required this.asOf,
    required this.cashByMethod,
    required this.stockValue,
    this.uncostedStockQty = 0,
    required this.receivables,
    required this.debtors,
    required this.advances,
    required this.creditors,
    this.supplierPayable = 0,
    this.suppliersOwed = 0,
    this.supplierAdvance = 0,
    required this.capital,
    required this.drawings,
    required this.profitToDate,
    required this.purchasesNet,
    required this.cogs,
    this.openingLedgerEquity = 0,
  });

  double get cash => cashByMethod.values.fold(0.0, (a, b) => a + b);
  double get totalAssets => cash + stockValue + receivables + supplierAdvance;
  bool get stockValuationComplete => uncostedStockQty <= 0.0001;
  bool get isBalanced => difference.abs() < 0.01 && stockValuationComplete;
  double get totalLiabilities => advances + supplierPayable;
  double get netWorth => totalAssets - totalLiabilities;

  /// Stock ki asal maliyat - kitabi maliyat (khareed - bika). Manfi = nuksan (toot, expire, chori), musbat = faida.
  double get stockAdjustment => stockValue - (purchasesNet - cogs);
  double get ownerCapital => capital - drawings;
  double get totalEquity => ownerCapital + profitToDate + stockAdjustment + openingLedgerEquity;

  /// Hisaab ki jaanch: Assets - Liabilities aur Equity ka farq (0 hona chahiye).
  double get difference => netWorth - totalEquity;

  static Future<BalanceSheet> load(String asOf) async {
    _requireYmd(asOf, 'Balance Sheet date');
    const start = '0000-01-01';
    final all = await AccountSummary.load(start, asOf);
    // Cash / bank: shuru se aaj tak har tareeqe ka baqi.
    final byMethod = <String, double>{};
    all.cashIn.forEach((k, v) => byMethod[k] = (byMethod[k] ?? 0) + v);
    all.cashOut.forEach((k, v) => byMethod[k] = (byMethod[k] ?? 0) - v);
    byMethod.removeWhere((_, v) => v.abs() < 0.009);

    // Historical valuation uses only a purchase cost recorded on/before [asOf].
    // Do not fall back to mutable products.cost: it can silently rewrite old Balance Sheets.
    // This remains latest-known purchase cost, NOT FIFO; stock without a cost record is reported separately.
    final stockRows = await _db.rows(
      'SELECT p.id, '
      '(SELECT x.cost FROM stock_moves x WHERE x.product_id = p.id AND x.deleted = 0 '
      "AND (x.kind = 'opening' OR (x.kind = 'purchase' AND x.cost > 0)) AND x.date <= ? ORDER BY x.date DESC, x.created_at DESC LIMIT 1) AS cost, "
      'COALESCE(SUM(sm.qty), 0) AS q FROM products p '
      'LEFT JOIN stock_moves sm ON sm.product_id = p.id AND sm.deleted = 0 AND sm.date <= ? '
      "WHERE p.deleted = 0 AND p.kind = 'item' GROUP BY p.id",
      [asOf, asOf],
    );
    var stock = 0.0;
    var uncostedStockQty = 0.0;
    for (final r in stockRows) {
      final q = mDbl(r, 'q');
      if (q <= 0) continue;
      if (r['cost'] == null || mDbl(r, 'cost') <= 0) {
        uncostedStockQty += q;
      } else {
        stock += q * mDbl(r, 'cost');
      }
    }

    // Har member ka baqaya is tareekh tak: fees (shuru ho chuki) + counter udhaar - payments.
    final dues = await _db.rows(
      'SELECT m.id, '
      "(SELECT COALESCE(SUM(total), 0) FROM memberships WHERE member_id = m.id AND deleted = 0 AND status != 'cancelled' AND start_date <= ?) + "
      "(SELECT COALESCE(SUM(total - paid), 0) FROM sales WHERE member_id = m.id AND deleted = 0 AND status != 'void' AND date <= ?) - "
      '(SELECT COALESCE(SUM(amount), 0) FROM payments WHERE member_id = m.id AND deleted = 0 AND paid_on <= ?) + '
      "(SELECT COALESCE(SUM(amount), 0) FROM opening_balances ob WHERE ob.entity_type = 'customer' AND ob.entity_id = m.id AND ob.deleted = 0 AND ob.date <= ?) AS d "
      'FROM members m',
      [asOf, asOf, asOf, asOf],
    );
    var recv = 0.0, adv = 0.0;
    var debtors = 0, creditors = 0;
    for (final r in dues) {
      final d = mDbl(r, 'd');
      if (d > 0.5) {
        recv += d;
        debtors++;
      } else if (d < -0.5) {
        adv += -d;
        creditors++;
      }
    }

    final (owe, supAdv, owedCount) = await SupplierRepo.totals(asOf: asOf);
    final openingLedgerEquity = await _db.sum(
      "SELECT COALESCE(SUM(CASE WHEN entity_type = 'customer' THEN amount WHEN entity_type = 'supplier' THEN -amount ELSE 0 END), 0) FROM opening_balances WHERE deleted = 0 AND date <= ?",
      [asOf],
    );
    return BalanceSheet(
      asOf: asOf,
      supplierPayable: owe,
      suppliersOwed: owedCount,
      supplierAdvance: supAdv,
      cashByMethod: byMethod,
      stockValue: stock,
      uncostedStockQty: uncostedStockQty,
      receivables: recv,
      debtors: debtors,
      advances: adv,
      creditors: creditors,
      capital: all.capitalIn,
      drawings: all.drawings,
      profitToDate: all.profitAccrual,
      purchasesNet: all.purchasesNet,
      cogs: all.cogs,
      openingLedgerEquity: openingLedgerEquity,
    );
  }
}

/// Cash book: opening balance, owner ne paisa daala (capital), owner ne nikaala (drawing).
/// Yeh kharcha / aamdani NAHI — sirf owner ka hisaab (Balance Sheet mein capital).
class CashEntry {
  final String id;
  final String date;
  final String kind; // opening / capital / drawing
  final double amount;
  final String method;
  final String note;
  final String byUser;

  const CashEntry({
    required this.id,
    required this.date,
    required this.kind,
    required this.amount,
    this.method = 'Cash',
    this.note = '',
    this.byUser = '',
  });

  factory CashEntry.fromMap(Map<String, Object?> m) => CashEntry(
        id: mStr(m, 'id'),
        date: mStr(m, 'date'),
        kind: mStr(m, 'kind'),
        amount: mDbl(m, 'amount'),
        method: mStr(m, 'method').isEmpty ? 'Cash' : mStr(m, 'method'),
        note: mStr(m, 'note'),
        byUser: mStr(m, 'by_user'),
      );
}

class CashBookRepo {
  CashBookRepo._();

  static const kinds = ['opening', 'capital', 'drawing'];

  static Future<List<CashEntry>> all() async {
    final r = await _db.rows('SELECT * FROM cash_book WHERE deleted = 0 ORDER BY date DESC, created_at DESC LIMIT 500');
    return r.map(CashEntry.fromMap).toList();
  }

  static Future<void> add({required String kind, required double amount, required String method, String note = '', DateTime? date}) async {
    Perm.require(Perm.isOwner, 'cash book');
    if (!kinds.contains(kind)) throw ArgumentError('Choose a valid cash book entry type');
    if (!amount.isFinite || amount <= 0) throw ArgumentError('Enter a positive valid amount');
    if (method.trim().isEmpty) throw ArgumentError('Choose a payment method');
    final id = await _db.insert('cash_book', {
      'date': Fmt.ymd(date ?? Fmt.today()),
      'kind': kind,
      'amount': amount,
      'method': method,
      'note': note,
      'by_user': Session.displayName.isEmpty ? (Session.username ?? '') : Session.displayName,
    });
    await Audit.log('cash_entry', entity: 'cash_book', entityId: id, summary: '$kind · $method${note.isEmpty ? '' : ' · $note'}', amount: amount);
  }

  static Future<void> delete(CashEntry e) async {
    Perm.require(Perm.isOwner, 'cash book');
    if (e.note.startsWith('Opening import ')) {
      throw ArgumentError('Imported opening cash is append-only; use a separately documented correction entry');
    }
    await _db.softDelete('cash_book', e.id);
    await Audit.log('cash_entry_delete', entity: 'cash_book', entityId: e.id, summary: '${e.kind} · ${e.date}', amount: e.amount);
  }
}
