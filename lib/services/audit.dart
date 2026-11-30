import '../db/gym_db.dart';
import '../sync/device_tag.dart';
import 'session.dart';

/// Audit log: kaun (user + role + device), kab, kya kiya — payment, refund, delete, sale void, stock
/// adjust, login. Har device par likha jata hai aur sync se owner ke har device tak jata hai.
/// Sirf naya likha jata hai (koi screen isay badal / mita nahi sakti). Kabhi asal kaam nahi rokta.
class Audit {
  Audit._();

  static const actions = <String, (String, String)>{
    'payment': ('Fee received', 'فیس وصول'),
    'payment_delete': ('Payment deleted', 'ادائیگی مٹائی'),
    'refund': ('Refund given', 'رقم واپس'),
    'sale': ('Counter sale', 'کاؤنٹر فروخت'),
    'sale_void': ('Sale cancelled', 'فروخت منسوخ'),
    'sale_return': ('Sale return', 'سیل ریٹرن'),
    'purchase_return': ('Purchase return', 'پرچیز ریٹرن'),
    'cash_entry': ('Cash book entry', 'کیش بک اندراج'),
    'opening_balance_import': ('Opening balances imported', 'ابتدائی بیلنس درآمد کیا'),
    'member_migration_import': ('Members and history imported', 'ممبرز اور ہسٹری درآمد کی'),
    'supplier_payment': ('Supplier paid', 'سپلائر کو ادائیگی'),
    'supplier_delete': ('Supplier deleted', 'سپلائر مٹایا'),
    'cash_entry_delete': ('Cash book entry deleted', 'کیش بک اندراج مٹایا'),
    'stock_adjust': ('Stock adjusted', 'اسٹاک درست کیا'),
    'stock_in': ('Stock received', 'مال آیا'),
    'product_delete': ('Product deleted', 'پروڈکٹ مٹائی'),
    'member_delete': ('Member deleted', 'ممبر مٹایا'),
    'membership_cancel': ('Membership cancelled', 'ممبرشپ منسوخ'),
    'membership_delete': ('Membership deleted', 'ممبرشپ مٹائی'),
    'expense': ('Expense added', 'خرچ شامل'),
    'expense_delete': ('Expense deleted', 'خرچ مٹایا'),
    'plan_price': ('Plan price changed', 'پلان کی قیمت بدلی'),
    'login': ('Logged in', 'لاگ ان'),
    'restore': ('Backup restored', 'بیک اپ بحال'),
    'device_remove': ('Device removed from sync', 'ڈیوائس سنک سے ہٹائی'),
  };

  /// Risky kaam (laal dikhte hain).
  static const risky = {
    'payment_delete',
    'refund',
    'sale_void',
    'sale_return',
    'purchase_return',
    'cash_entry_delete',
    'opening_balance_import',
    'member_migration_import',
    'supplier_delete',
    'stock_adjust',
    'product_delete',
    'member_delete',
    'membership_cancel',
    'membership_delete',
    'expense_delete',
    'plan_price',
    'restore',
    'device_remove',
  };

  static Future<void> log(String action, {String entity = '', String entityId = '', String summary = '', double amount = 0}) async {
    try {
      await GymDb.instance.insert('audit_log', {
        'at': GymDb.nowMs(),
        'user': Session.displayName.isNotEmpty ? Session.displayName : (Session.username ?? ''),
        'role': Session.role,
        'device': DeviceTag.current,
        'action': action,
        'entity': entity,
        'entity_id': entityId,
        'summary': summary,
        'amount': amount,
      });
    } catch (_) {}
  }
}

class AuditEntry {
  final String id;
  final int at;
  final String user;
  final String role;
  final String device;
  final String action;
  final String entity;
  final String entityId;
  final String summary;
  final double amount;

  const AuditEntry({
    required this.id,
    required this.at,
    this.user = '',
    this.role = '',
    this.device = '',
    required this.action,
    this.entity = '',
    this.entityId = '',
    this.summary = '',
    this.amount = 0,
  });

  bool get risky => Audit.risky.contains(action);

  factory AuditEntry.fromMap(Map<String, Object?> m) {
    String s(String k) => m[k]?.toString() ?? '';
    final at = m['at'];
    final amt = m['amount'];
    return AuditEntry(
      id: s('id'),
      at: at is num ? at.toInt() : 0,
      user: s('user'),
      role: s('role'),
      device: s('device'),
      action: s('action'),
      entity: s('entity'),
      entityId: s('entity_id'),
      summary: s('summary'),
      amount: amt is num ? amt.toDouble() : 0,
    );
  }
}

class AuditRepo {
  AuditRepo._();

  /// [fromMs]..[toMs] ke beech, naya pehle. [riskyOnly] = sirf delete / refund / void waghera.
  static Future<List<AuditEntry>> between(int fromMs, int toMs, {bool riskyOnly = false, String user = ''}) async {
    final where = StringBuffer('deleted = 0 AND at >= ? AND at < ?');
    final args = <Object?>[fromMs, toMs];
    if (riskyOnly) {
      where.write(' AND action IN (${List.filled(Audit.risky.length, '?').join(',')})');
      args.addAll(Audit.risky);
    }
    if (user.isNotEmpty) {
      where.write(' AND user = ?');
      args.add(user);
    }
    final r = await GymDb.instance.rows('SELECT * FROM audit_log WHERE $where ORDER BY at DESC LIMIT 1000', args);
    return r.map(AuditEntry.fromMap).toList();
  }

  static Future<List<String>> users() async {
    final r = await GymDb.instance
        .rows("SELECT DISTINCT user FROM audit_log WHERE deleted = 0 AND user IS NOT NULL AND user != '' ORDER BY user");
    return r.map((e) => e['user'].toString()).toList();
  }
}
