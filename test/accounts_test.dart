import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_fitness/db/accounts_repo.dart';
import 'package:hanna_fitness/db/shop_repo.dart';
import 'package:hanna_fitness/db/supplier_repo.dart';
import 'package:hanna_fitness/models/shop_models.dart';

void main() {
  test('report date validation rejects malformed and reversed ranges before database access', () async {
    await expectLater(AccountSummary.load('2026-02-30', '2026-03-01'), throwsArgumentError);
    await expectLater(AccountSummary.load('2026-03-02', '2026-03-01'), throwsArgumentError);
    await expectLater(AccountSummary.load('2026/03/01', '2026-03-01'), throwsArgumentError);
    await expectLater(BalanceSheet.load('not-a-date'), throwsArgumentError);
  });

  test('balance sheet marks stock valuation incomplete when positive stock lacks cost history', () {
    final b = BalanceSheet(
      asOf: '2026-11-30', cashByMethod: const {}, stockValue: 0,
      uncostedStockQty: 12, receivables: 0, debtors: 0, advances: 0,
      creditors: 0, capital: 0, drawings: 0, profitToDate: 0,
      purchasesNet: 0, cogs: 0,
    );
    expect(b.stockValuationComplete, isFalse);
    expect(b.isBalanced, isFalse);
  });

  test('opening customer/supplier balances contribute balancing opening equity', () {
    final b = BalanceSheet(
      asOf: '2026-11-30', cashByMethod: const {}, stockValue: 0,
      receivables: 100, debtors: 1, advances: 0, creditors: 0,
      supplierPayable: 40, suppliersOwed: 1, capital: 0, drawings: 0,
      profitToDate: 0, purchasesNet: 0, cogs: 0, openingLedgerEquity: 60,
    );
    expect(b.totalAssets, 100);
    expect(b.totalLiabilities, 40);
    expect(b.totalEquity, 60);
    expect(b.difference.abs() < 0.01, isTrue);
  });

  test('balance sheet is verified when arithmetic and stock valuation are complete', () {
    final b = BalanceSheet(
      asOf: '2026-11-30', cashByMethod: const {'Cash': 100}, stockValue: 0,
      receivables: 0, debtors: 0, advances: 0, creditors: 0,
      capital: 100, drawings: 0, profitToDate: 0, purchasesNet: 0, cogs: 0,
    );
    expect(b.difference.abs() < 0.01, isTrue);
    expect(b.isBalanced, isTrue);
  });
  test('summary maths: returns, refunds, profit (cash and accrual)', () {
    const s = AccountSummary(
      from: '2026-11-29',
      to: '2026-11-29',
      feesReceived: 10000,
      feeRefunds: 1000,
      feesBilled: 12000,
      salesGross: 5000,
      salesReturns: 500,
      cogs: 3000,
      counterCash: 4000,
      expenses: 2000,
      purchases: 6000,
      purchaseReturns: 1000,
      cashIn: {'Cash': 14000},
      cashOut: {'Cash': 8000},
    );
    expect(s.feesNet, 9000);
    expect(s.salesNet, 4500);
    expect(s.counterProfit, 1500);
    expect(s.counterCredit, 500);
    expect(s.purchasesNet, 5000);
    expect(s.profit, 9000 + 1500 - 2000);
    expect(s.profitAccrual, 12000 + 1500 - 2000);
    expect(s.netCash, 6000);
    expect(s.shareText('Gym'), contains('Munafa'));
  });

  test('balance sheet always balances (assets - liabilities = equity)', () {
    // Ek chhota sa gym: owner ne 50,000 daale, 20,000 ka maal liya (12,000 ka bika, cost 8,000),
    // fees 30,000 bani jis mein 25,000 aayi, kharche 10,000, ek member ka 1,000 advance.
    const capital = 50000.0, purchases = 20000.0, sales = 12000.0, cogs = 8000.0;
    const billed = 30000.0, feesIn = 25000.0, expenses = 10000.0;
    const cash = capital + feesIn + sales - expenses - purchases; // counter sab naqad
    const stock = purchases - cogs - 500; // 500 ka maal toot gaya
    final b = BalanceSheet(
      asOf: '2026-11-29',
      cashByMethod: const {'Cash': cash},
      stockValue: stock,
      receivables: billed - feesIn + 1000, // 6,000 baqaya
      debtors: 3,
      advances: 1000,
      creditors: 1,
      capital: capital,
      drawings: 0,
      profitToDate: billed + (sales - cogs) - expenses,
      purchasesNet: purchases,
      cogs: cogs,
    );
    expect(b.stockAdjustment, -500);
    expect(b.difference.abs() < 0.01, isTrue);
    expect(b.netWorth, b.totalEquity);
  });

  test('shop stats gross adds back returns', () {
    const st = ShopStats(total: 900, paid: 900, credit: 0, cost: 600, count: 3, best: [], returns: 100, returnCount: 1);
    expect(st.gross, 1000);
    expect(st.grossProfit, 300);
  });

  test('sale model knows a return bill', () {
    final r = Sale.fromMap({'id': 'x', 'date': '2026-11-29', 'total': -500, 'paid': -500, 'kind': 'return', 'ref_id': 's1'});
    expect(r.isReturn, isTrue);
    expect(r.refId, 's1');
    expect(Sale.fromMap({'id': 'y', 'date': '2026-11-29'}).isReturn, isFalse);
  });

  test('supplier credit keeps the balance sheet balanced', () {
    // 20,000 ka maal udhaar par, sirf 5,000 diye; baad mein 3,000 aur diye.
    const capital = 50000.0, purchases = 20000.0, paidAtPurchase = 5000.0, paidLater = 3000.0;
    const cash = capital - paidAtPurchase - paidLater;
    final b = BalanceSheet(
      asOf: '2026-11-29',
      cashByMethod: const {'Cash': cash},
      stockValue: purchases,
      receivables: 0,
      debtors: 0,
      advances: 0,
      creditors: 0,
      supplierPayable: purchases - paidAtPurchase - paidLater,
      suppliersOwed: 1,
      capital: capital,
      drawings: 0,
      profitToDate: 0,
      purchasesNet: purchases,
      cogs: 0,
    );
    expect(b.supplierPayable, 12000);
    expect(b.difference.abs() < 0.01, isTrue);
  });

  test('supplier khata line change', () {
    final buy = SupplierEntry(date: '2026-11-01', kind: 'purchase', text: 'Whey', bill: 20000, paid: 5000);
    final ret = SupplierEntry(date: '2026-11-02', kind: 'purchase_return', text: 'Whey', bill: -4000, paid: 0);
    final pay = SupplierEntry(date: '2026-11-03', kind: 'payment', text: '', bill: 0, paid: 3000);
    expect(buy.change + ret.change + pay.change, 8000);
    expect(movePayableSql, contains('COALESCE(paid'));
  });

  test('summary tracks supplier credit change', () {
    const s = AccountSummary(from: 'a', to: 'b', purchases: 20000, purchaseReturns: 4000, purchasePaid: 5000, supplierPaid: 3000);
    expect(s.supplierCreditChange, 8000);
  });
}
