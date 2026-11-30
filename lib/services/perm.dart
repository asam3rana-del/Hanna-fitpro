import '../utils/fmt.dart';
import 'session.dart';

/// Staff ki ijazatein (ek jagah). Roles: admin (owner), manager, reception.
///
///  * Reception: members, check-in, fees lena, counter sale. Delete / refund / report / kharche NAHI.
///  * Manager: upar sab + refund, kharche, stock, plans; delete / void sirf AAJ ki entry ka.
///  * Owner (admin): sab kuch, purani entries bhi; staff, cloud, license, audit log.
///
/// Screens button chhupati hain; GymDb/GymTx write gates bhi normal app write paths rokte hain.
class Perm {
  Perm._();

  static bool get isOwner => Session.isAdmin;
  static bool get canManage => Session.canManage;

  static bool _todayOrOwner(String ymd) => Session.isAdmin || (Session.isManager && ymd == Fmt.ymd(Fmt.today()));

  /// Fee / payment mitana: owner hamesha, manager sirf aaj ki.
  static bool canDeletePayment(String paidOn) => _todayOrOwner(paidOn);

  /// Counter ka bill void: owner hamesha, manager sirf aaj ka.
  static bool canVoidSale(String date) => _todayOrOwner(date);

  static bool get canRefund => canManage;
  static bool get canDeleteMember => canManage;
  static bool get canCancelMembership => canManage;
  static bool get canExpenses => canManage;
  static bool get canAdjustStock => canManage;
  static bool get canReports => canManage;
  static bool get canSeeAudit => Session.isAdmin;

  /// Central write gate used by GymDb and GymTx. UI visibility is not a security boundary.
  /// This protects normal application code paths; it is not a substitute for server-side
  /// authorization against a modified/rooted client.
  static void authorizeWrite(String table, String operation, Map<String, Object?> values) {
    final insert = operation == 'insert';

    // Audit is append-only for every role, including the owner.
    if (table == 'audit_log') {
      if (insert) return;
      throw const PermissionDenied('modify audit history');
    }
    if (!Session.isLoggedIn) throw const PermissionDenied('login required');
    if (table == 'opening_balances' || table == 'member_migration_batches') {
      if (Session.isAdmin && insert) return;
      throw PermissionDenied('$table is owner-only and append-only');
    }
    if (Session.isAdmin) return;

    if (Session.isManager) {
      if (table == 'users' || table == 'settings') {
        throw PermissionDenied('manage $table');
      }
      return;
    }

    // Reception: day-to-day front desk work only.
    const receptionInsert = <String>{
      'members', 'memberships', 'payments', 'attendance', 'measurements',
      'enquiries', 'member_notes', 'sales', 'sale_items', 'stock_moves',
    };
    const receptionUpdate = <String>{
      'members', 'attendance', 'measurements', 'enquiries', 'member_notes',
    };

    if (insert && receptionInsert.contains(table)) {
      if (table == 'payments' && (values['kind'] ?? 'payment') != 'payment') {
        throw const PermissionDenied('issue a refund');
      }
      if (table == 'sales' && values['kind'] != null && values['kind'] != 'sale') {
        throw const PermissionDenied('create a sale return');
      }
      if (table == 'stock_moves' && values['kind'] != 'sale') {
        throw const PermissionDenied('purchase or adjust stock');
      }
      return;
    }

    if (!insert && receptionUpdate.contains(table)) {
      if (values['deleted'] == 1 || values['deleted'] == true) {
        throw PermissionDenied('delete $table');
      }
      return;
    }

    throw PermissionDenied('$operation $table');
  }

  static void require(bool ok, [String what = '']) {
    if (!ok) throw PermissionDenied(what);
  }
}

class PermissionDenied implements Exception {
  final String what;
  const PermissionDenied([this.what = '']);

  @override
  String toString() => 'Permission denied${what.isEmpty ? '' : ': $what'} (ask the owner)';
}
