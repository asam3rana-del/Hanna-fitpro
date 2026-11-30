import 'package:flutter_test/flutter_test.dart';
import 'package:hanna_fitness/db/accounts_repo.dart';
import 'package:hanna_fitness/db/accounting_audit_repo.dart';

void main() {
  BalanceSheet sheet({double difference = 0, double uncosted = 0}) => BalanceSheet(
    asOf: '2026-11-30', cashByMethod: const {'Cash': 100}, stockValue: 0,
    uncostedStockQty: uncosted, receivables: 0, debtors: 0, advances: 0,
    creditors: 0, capital: 100 - difference, drawings: 0, profitToDate: 0,
    purchasesNet: 0, cogs: 0,
  );

  test('audit report is clean only when there are no findings and balance sheet is balanced', () {
    final report = AccountingAuditReport(asOf: '2026-11-30', balanceSheet: sheet(), findings: const []);
    expect(report.isClean, isTrue);
    expect(report.blockingCount, 0);
  });

  test('blocking reconciliation findings prevent a clean status', () {
    const finding = AccountingFinding(code: 'negative_stock', title: 'Negative stock',
      detail: 'Review stock ledger', count: 2, amount: -3, blocking: true);
    final report = AccountingAuditReport(asOf: '2026-11-30', balanceSheet: sheet(), findings: const [finding]);
    expect(report.isClean, isFalse);
    expect(report.issues, hasLength(1));
    expect(report.blockingCount, 1);
  });

  test('uncosted stock and balance difference remain visible as blocking findings', () {
    final uncosted = AccountingFinding(code: 'uncosted_stock', title: 'Uncosted',
      detail: 'Cost unavailable', count: 1, amount: 4, blocking: true);
    final difference = AccountingFinding(code: 'balance_difference', title: 'Difference',
      detail: 'Reconcile ledgers', count: 1, amount: 20, blocking: true);
    final report = AccountingAuditReport(asOf: '2026-11-30', balanceSheet: sheet(uncosted: 4),
      findings: [uncosted, difference]);
    expect(report.isClean, isFalse);
    expect(report.blockingCount, 2);
  });

  test('duplicate candidates are review findings, not automatic blocking errors', () {
    const candidate = AccountingFinding(
      code: 'duplicate_member_receipts',
      title: 'Possible duplicate member payment receipts',
      detail: 'Verify source receipts before changing records.',
      count: 1,
      amount: 1,
      blocking: false,
    );
    final report = AccountingAuditReport(
      asOf: '2026-11-30',
      balanceSheet: sheet(),
      findings: const [candidate],
    );
    expect(report.issues, hasLength(1));
    expect(report.blockingCount, 0);
    expect(report.isClean, isFalse);
  });



}
