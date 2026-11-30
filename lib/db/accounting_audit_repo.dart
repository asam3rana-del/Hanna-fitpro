import 'accounts_repo.dart';
import 'gym_db.dart';

/// Read-only reconciliation checks. This report never edits financial records.
class AccountingFinding {
  final String code;
  final String title;
  final String detail;
  final int count;
  final double amount;
  final bool blocking;

  const AccountingFinding({
    required this.code,
    required this.title,
    required this.detail,
    required this.count,
    this.amount = 0,
    this.blocking = false,
  });

  bool get hasIssue => count > 0 || amount.abs() >= 0.01;
}

class AccountingAuditReport {
  final String asOf;
  final BalanceSheet balanceSheet;
  final List<AccountingFinding> findings;

  const AccountingAuditReport({required this.asOf, required this.balanceSheet, required this.findings});

  List<AccountingFinding> get issues => findings.where((f) => f.hasIssue).toList(growable: false);
  bool get isClean => issues.isEmpty && balanceSheet.isBalanced;
  int get blockingCount => issues.where((f) => f.blocking).length;
}

class AccountingAuditRepo {
  AccountingAuditRepo._();
  static final _db = GymDb.instance;

  static Future<AccountingAuditReport> load(String asOf) async {
    // BalanceSheet.load validates YYYY-MM-DD and provides the authoritative as-of totals.
    final sheet = await BalanceSheet.load(asOf);
    final findings = <AccountingFinding>[];

    Future<void> addCount(String code, String title, String detail, String sql, List<Object?> args,
        {bool blocking = false}) async {
      final rows = await _db.rows(sql, args);
      final count = rows.isEmpty ? 0 : ((rows.first['n'] as num?) ?? 0).toInt();
      final amount = rows.isEmpty ? 0.0 : ((rows.first['v'] as num?) ?? 0).toDouble();
      findings.add(AccountingFinding(code: code, title: title, detail: detail, count: count,
          amount: amount, blocking: blocking));
    }

    await addCount('orphan_sale_items', 'Sale items without a sale (all history)',
        'All orphaned sale lines are listed because their original sale date is unavailable.',
        'SELECT COUNT(*) AS n, COALESCE(SUM(total),0) AS v FROM sale_items i '
        'LEFT JOIN sales s ON s.id=i.sale_id WHERE i.deleted=0 AND (s.id IS NULL OR s.deleted=1)', const []);
    await addCount('orphan_stock', 'Stock movements without a product',
        'These movements cannot be assigned to a product stock ledger.',
        'SELECT COUNT(*) AS n, COALESCE(SUM(qty),0) AS v FROM stock_moves sm '
        'LEFT JOIN products p ON p.id=sm.product_id WHERE sm.deleted=0 AND sm.date<=? AND (p.id IS NULL OR p.deleted=1)', [asOf], blocking: true);
    await addCount('orphan_supplier_payments', 'Supplier payments without an active supplier',
        'Review the supplier link before relying on payable balances.',
        'SELECT COUNT(*) AS n, COALESCE(SUM(sp.amount),0) AS v FROM supplier_payments sp '
        'LEFT JOIN suppliers s ON s.id=sp.supplier_id WHERE sp.deleted=0 AND sp.date<=? AND (s.id IS NULL OR s.deleted=1)', [asOf], blocking: true);
    await addCount('orphan_member_payments', 'Member payments without a member',
        'These receipts are not attached to a member account.',
        'SELECT COUNT(*) AS n, COALESCE(SUM(p.amount),0) AS v FROM payments p '
        'LEFT JOIN members m ON m.id=p.member_id WHERE p.deleted=0 AND p.paid_on<=? AND (m.id IS NULL OR m.deleted=1)', [asOf], blocking: true);
    await addCount('payment_membership_mismatch', 'Payments linked to another member’s membership',
        'The payment member_id and membership member_id should match.',
        'SELECT COUNT(*) AS n, COALESCE(SUM(p.amount),0) AS v FROM payments p '
        'JOIN memberships ms ON ms.id=p.membership_id WHERE p.deleted=0 AND p.paid_on<=? '
        'AND ms.deleted=0 AND p.member_id!=ms.member_id', [asOf], blocking: true);
    await addCount('orphan_memberships', 'Memberships without an active member',
        'These billed membership records cannot be included in a valid member account.',
        'SELECT COUNT(*) AS n, COALESCE(SUM(ms.total),0) AS v FROM memberships ms '
        'LEFT JOIN members m ON m.id=ms.member_id WHERE ms.deleted=0 AND ms.start_date<=? '
        "AND ms.status!='cancelled' AND (m.id IS NULL OR m.deleted=1)", [asOf], blocking: true);
    await addCount('bad_sale_amounts', 'Sales with inconsistent totals or payments',
        'Normal sales must have non-negative totals and paid amounts between zero and total; returns must be non-positive.',
        "SELECT COUNT(*) AS n, COALESCE(SUM(ABS(total)+ABS(paid)),0) AS v FROM sales WHERE deleted=0 AND date<=? AND status!='void' AND "
        "((kind='return' AND (total>0 OR paid>0 OR paid<total)) OR (COALESCE(kind,'sale')!='return' AND (total<0 OR paid<0 OR paid>total+0.01)))", [asOf], blocking: true);
    await addCount('bad_purchase_amounts', 'Purchases with inconsistent paid amounts',
        'Check purchase quantity, unit cost and amount paid; purchase returns are expected to be negative stock movements.',
        "SELECT COUNT(*) AS n, COALESCE(SUM(ABS(qty*cost)+ABS(COALESCE(paid,qty*cost))),0) AS v FROM stock_moves "
        "WHERE deleted=0 AND date<=? AND ((kind='purchase' AND (qty<=0 OR cost<0 OR COALESCE(paid,qty*cost)<0 OR COALESCE(paid,qty*cost)>qty*cost+0.01)) "
        "OR (kind='purchase_return' AND (qty>=0 OR cost<0 OR COALESCE(paid,qty*cost)>0.01 OR -COALESCE(paid,qty*cost)>-qty*cost+0.01)))", [asOf], blocking: true);
    await addCount('negative_stock', 'Products with negative stock',
        'Negative quantity indicates missing, duplicated or out-of-order stock movements.',
        'SELECT COUNT(*) AS n, COALESCE(SUM(q),0) AS v FROM (SELECT p.id, SUM(sm.qty) AS q FROM products p '
        'JOIN stock_moves sm ON sm.product_id=p.id AND sm.deleted=0 AND sm.date<=? '
        "WHERE p.deleted=0 AND p.kind='item' GROUP BY p.id HAVING SUM(sm.qty)<-0.0001)", [asOf], blocking: true);
    await addCount('uncosted_sale_lines', 'Sales containing uncosted FIFO quantity',
        'Historical cost is incomplete for these sale lines; do not treat gross profit as fully verified.',
        'SELECT COUNT(*) AS n, COALESCE(SUM(i.uncosted_qty),0) AS v FROM sale_items i JOIN sales s ON s.id=i.sale_id '
        "WHERE i.deleted=0 AND s.deleted=0 AND s.status!='void' AND s.date<=? AND i.uncosted_qty>0.0001", [asOf], blocking: true);

    // Duplicate detection is intentionally a review-only heuristic. Similar transactions can be legitimate.
    await addCount('duplicate_sale_receipts', 'Possible duplicate sale receipt numbers',
        'Same non-empty receipt number, date, total and sale/return direction appears more than once. Verify the paper/POS receipts before changing anything.',
        "SELECT COUNT(*) AS n, COALESCE(SUM(c-1),0) AS v FROM (SELECT COUNT(*) AS c FROM sales WHERE deleted=0 AND status!='void' AND date<=? AND COALESCE(TRIM(receipt_no),'')!='' GROUP BY receipt_no,date,total,kind HAVING COUNT(*)>1)", [asOf]);
    await addCount('duplicate_member_receipts', 'Possible duplicate member payment receipts',
        'Same receipt number, member, date and amount appears more than once. This is a review candidate, not proof of a duplicate.',
        "SELECT COUNT(*) AS n, COALESCE(SUM(c-1),0) AS v FROM (SELECT COUNT(*) AS c FROM payments WHERE deleted=0 AND paid_on<=? AND COALESCE(TRIM(receipt_no),'')!='' GROUP BY receipt_no,member_id,paid_on,amount,kind HAVING COUNT(*)>1)", [asOf]);
    await addCount('duplicate_supplier_payments', 'Possible duplicate supplier payments',
        'Identical supplier, date, amount and method occur more than once. Confirm against cash/bank evidence; repeated same-day payments may be valid.',
        "SELECT COUNT(*) AS n, COALESCE(SUM(c-1),0) AS v FROM (SELECT COUNT(*) AS c FROM supplier_payments WHERE deleted=0 AND date<=? GROUP BY supplier_id,date,amount,COALESCE(method,'') HAVING COUNT(*)>1)", [asOf]);
    await addCount('duplicate_opening_entries', 'Multiple opening cash entries for one method',
        'More than one active opening entry exists for the same cash/bank method. Check whether these are corrections or accidental duplicate openings.',
        "SELECT COUNT(*) AS n, COALESCE(SUM(c-1),0) AS v FROM (SELECT COUNT(*) AS c FROM cash_book WHERE deleted=0 AND kind='opening' AND date<=? GROUP BY COALESCE(NULLIF(method,''),'Cash') HAVING COUNT(*)>1)", [asOf]);

    final negativeCash = sheet.cashByMethod.entries.where((e) => e.value < -0.01).toList();
    findings.add(AccountingFinding(
      code: 'negative_cash', title: 'Negative cash or bank balance',
      detail: 'A negative method balance usually means an opening balance or cash movement is missing or assigned to the wrong method.',
      count: negativeCash.length,
      amount: negativeCash.fold<double>(0, (sum, e) => sum + e.value.abs()), blocking: true));
    findings.add(AccountingFinding(
      code: 'uncosted_stock', title: 'Current stock with no reliable cost',
      detail: 'Quantity is shown, but no defensible historical unit cost is available.',
      count: sheet.uncostedStockQty > 0.0001 ? 1 : 0, amount: sheet.uncostedStockQty, blocking: true));
    findings.add(AccountingFinding(
      code: 'balance_difference', title: 'Balance Sheet does not reconcile',
      detail: 'Assets minus liabilities must equal owner equity. Investigate source ledgers; do not post a plug adjustment.',
      count: sheet.difference.abs() >= 0.01 ? 1 : 0, amount: sheet.difference, blocking: true));

    return AccountingAuditReport(asOf: asOf, balanceSheet: sheet, findings: findings);
  }
}
