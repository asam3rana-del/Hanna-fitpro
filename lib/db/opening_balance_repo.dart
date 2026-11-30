import '../services/perm.dart';
import '../services/session.dart';
import 'gym_db.dart';

/// A single, owner-approved cut-over balance line.
///
/// Signed conventions:
/// - cash: positive opening cash/bank only
/// - customer: positive = customer owes the gym; negative = customer advance
/// - supplier: positive = gym owes supplier; negative = supplier advance
/// - stock: positive quantity with verified unit cost (zero cost is permitted but remains uncosted)
class OpeningBalanceLine {
  final String lineKey;
  final String entityType;
  final String entityId;
  final double amount;
  final double qty;
  final double unitCost;
  final String method;
  final String note;

  const OpeningBalanceLine({
    required this.lineKey,
    required this.entityType,
    this.entityId = '',
    this.amount = 0,
    this.qty = 0,
    this.unitCost = 0,
    this.method = 'Cash',
    this.note = '',
  });

  String? validate() {
    if (lineKey.trim().isEmpty) return 'Every line needs a unique line key';
    if (!const {'cash', 'customer', 'supplier', 'stock'}.contains(entityType)) return 'Unsupported opening balance type';
    if (!amount.isFinite || !qty.isFinite || !unitCost.isFinite) return 'Amounts and quantities must be finite numbers';
    if (entityType == 'cash') {
      if (amount <= 0) return 'Cash/bank opening balance must be greater than zero';
      if (method.trim().isEmpty) return 'Select a cash/bank method';
    } else if (entityType == 'customer' || entityType == 'supplier') {
      if (entityId.trim().isEmpty) return 'Select the related customer/member or supplier';
      if (amount.abs() < 0.01) return 'Ledger opening balance cannot be zero';
    } else {
      if (entityId.trim().isEmpty) return 'Select a stock product';
      if (qty <= 0) return 'Opening stock quantity must be greater than zero';
      if (unitCost < 0) return 'Opening stock unit cost cannot be negative';
      if (!(qty * unitCost).isFinite) return 'Opening stock value is too large';
    }
    return null;
  }
}

class OpeningBalanceImportResult {
  final String batchId;
  final int importedLines;
  final double cashTotal;
  final double stockValue;
  const OpeningBalanceImportResult({required this.batchId, required this.importedLines, required this.cashTotal, required this.stockValue});
}

class OpeningBalanceRepo {
  OpeningBalanceRepo._();
  static final GymDb _db = GymDb.instance;

  /// Preview/validation only. This does not write any records.
  static Future<List<String>> validate({required String cutoverDate, required List<OpeningBalanceLine> lines}) async {
    Perm.require(Perm.isOwner, 'preview opening balances');
    final errors = <String>[];
    if (!_validYmd(cutoverDate)) errors.add('Cut-over date must use YYYY-MM-DD and be a real date');
    if (lines.isEmpty) errors.add('Add at least one opening balance line');
    final keys = <String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final error = line.validate();
      if (error != null) errors.add('Line ${i + 1}: $error');
      if (!keys.add(line.lineKey.trim())) errors.add('Line ${i + 1}: duplicate line key ${line.lineKey}');
      if (line.entityType == 'customer' && line.entityId.isNotEmpty) {
        final rows = await _db.rows('SELECT id FROM members WHERE id = ? AND deleted = 0', [line.entityId]);
        if (rows.isEmpty) errors.add('Line ${i + 1}: member/customer was not found');
      }
      if (line.entityType == 'supplier' && line.entityId.isNotEmpty) {
        final rows = await _db.rows('SELECT id FROM suppliers WHERE id = ? AND deleted = 0', [line.entityId]);
        if (rows.isEmpty) errors.add('Line ${i + 1}: supplier was not found');
      }
      if (line.entityType == 'stock' && line.entityId.isNotEmpty) {
        final rows = await _db.rows("SELECT id FROM products WHERE id = ? AND deleted = 0 AND kind = 'item'", [line.entityId]);
        if (rows.isEmpty) errors.add('Line ${i + 1}: stock item was not found or is not an inventory item');
      }
    }
    return errors;
  }

  /// Commit a whole import atomically. Reusing a batch ID is rejected, never silently duplicated.
  /// Take and verify a backup before calling this method.
  static Future<OpeningBalanceImportResult> commit({
    required String batchId,
    required String cutoverDate,
    required List<OpeningBalanceLine> lines,
    String batchNote = '',
  }) async {
    Perm.require(Perm.isOwner, 'import opening balances');
    final normalizedBatch = batchId.trim();
    if (normalizedBatch.length < 8 || normalizedBatch.length > 100) {
      throw ArgumentError('Batch ID must be 8–100 characters');
    }
    final errors = await validate(cutoverDate: cutoverDate, lines: lines);
    if (errors.isNotEmpty) throw ArgumentError(errors.join('\n'));

    var cashTotal = 0.0;
    var stockValue = 0.0;
    for (final line in lines) {
      if (line.entityType == 'cash') cashTotal += line.amount;
      if (line.entityType == 'stock') stockValue += line.qty * line.unitCost;
    }
    await _db.atomic((tx) async {
      final existing = await tx.rows('SELECT id FROM opening_balances WHERE batch_id = ? AND deleted = 0 LIMIT 1', [normalizedBatch]);
      if (existing.isNotEmpty) throw StateError('This opening-balance batch was already imported');

      for (final line in lines) {
        // Re-check foreign references inside the write transaction to avoid a validation/commit race.
        if (line.entityType == 'customer') {
          final found = await tx.rows('SELECT id FROM members WHERE id = ? AND deleted = 0', [line.entityId]);
          if (found.isEmpty) throw StateError('Member/customer disappeared during import: ${line.entityId}');
        } else if (line.entityType == 'supplier') {
          final found = await tx.rows('SELECT id FROM suppliers WHERE id = ? AND deleted = 0', [line.entityId]);
          if (found.isEmpty) throw StateError('Supplier disappeared during import: ${line.entityId}');
        } else if (line.entityType == 'stock') {
          final found = await tx.rows("SELECT id FROM products WHERE id = ? AND deleted = 0 AND kind = 'item'", [line.entityId]);
          if (found.isEmpty) throw StateError('Stock item disappeared during import: ${line.entityId}');
        }
        final entryId = GymDb.newId();
        final detail = line.note.trim().isEmpty ? batchNote.trim() : line.note.trim();
        await tx.insert('opening_balances', {
          'id': entryId,
          'batch_id': normalizedBatch,
          'line_key': line.lineKey.trim(),
          'entity_type': line.entityType,
          'entity_id': line.entityId.isEmpty ? null : line.entityId,
          'date': cutoverDate,
          'amount': line.entityType == 'stock' ? line.qty * line.unitCost : line.amount,
          'qty': line.qty,
          'unit_cost': line.unitCost,
          'method': line.method.trim(),
          'note': detail,
        });

        if (line.entityType == 'cash') {
          await tx.insert('cash_book', {
            'date': cutoverDate,
            'kind': 'opening',
            'amount': line.amount,
            'method': line.method.trim(),
            'note': 'Opening import $normalizedBatch · ${line.lineKey}${detail.isEmpty ? '' : ' · $detail'}',
            'by_user': Session.displayName.isEmpty ? (Session.username ?? '') : Session.displayName,
          });
        } else if (line.entityType == 'stock') {
          await tx.insert('stock_moves', {
            'product_id': line.entityId,
            'qty': line.qty,
            'kind': 'opening',
            'ref_id': entryId,
            'date': cutoverDate,
            'cost': line.unitCost,
            'expiry': null,
            'supplier': '',
            'supplier_id': null,
            'paid': 0,
            'method': 'Opening',
            'note': 'Opening import $normalizedBatch · ${line.lineKey}${detail.isEmpty ? '' : ' · $detail'}',
          });
        }
      }
      await tx.insert('audit_log', {
        'at': GymDb.nowMs(),
        'user': Session.displayName.isNotEmpty ? Session.displayName : (Session.username ?? ''),
        'role': Session.role,
        'action': 'opening_balance_import',
        'entity': 'opening_balances',
        'entity_id': normalizedBatch,
        'summary': '${lines.length} lines · cut-over $cutoverDate${batchNote.isEmpty ? '' : ' · $batchNote'}',
        'amount': cashTotal + stockValue,
      });
    });
    return OpeningBalanceImportResult(batchId: normalizedBatch, importedLines: lines.length, cashTotal: cashTotal, stockValue: stockValue);
  }

  /// App mein cut-over se PEHLE ke records (warning ke liye, rokta nahi).
  /// Opening balance purane system ka hisaab hai — jo pehle se app mein darj hai use dobara na ginein.
  static Future<int> entriesBefore(String cutoverDate) async {
    const checks = <(String, String)>[
      ('memberships', 'start_date'), ('payments', 'paid_on'), ('sales', 'date'), ('expenses', 'date'),
      ('cash_book', 'date'), ('supplier_payments', 'date'), ('stock_moves', 'date'),
    ];
    var n = 0;
    for (final (table, col) in checks) {
      n += await _db.count('SELECT COUNT(*) FROM $table WHERE deleted = 0 AND $col < ?', [cutoverDate]);
    }
    return n;
  }

  static Future<List<Map<String, Object?>>> batches() {
    Perm.require(Perm.isOwner, 'view opening balance imports');
    return _db.rows(
    'SELECT batch_id, MIN(date) AS cutover_date, COUNT(*) AS lines, '
    "SUM(CASE WHEN entity_type = 'cash' THEN amount ELSE 0 END) AS cash_total, "
    "SUM(CASE WHEN entity_type = 'stock' THEN amount ELSE 0 END) AS stock_value "
    'FROM opening_balances WHERE deleted = 0 GROUP BY batch_id ORDER BY cutover_date DESC',
  );
  }

  static bool _validYmd(String value) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (match == null) return false;
    final y = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);
    final d = int.parse(match.group(3)!);
    final date = DateTime.utc(y, m, d);
    return date.year == y && date.month == m && date.day == d;
  }
}
