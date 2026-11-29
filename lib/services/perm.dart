import '../utils/fmt.dart';
import 'session.dart';

/// Staff ki ijazatein (ek jagah). Roles: admin (owner), manager, reception.
///
///  * Reception: members, check-in, fees lena, counter sale. Delete / refund / report / kharche NAHI.
///  * Manager: upar sab + refund, kharche, stock, plans; delete / void sirf AAJ ki entry ka.
///  * Owner (admin): sab kuch, purani entries bhi; staff, cloud, license, audit log.
///
/// Screens button chhupati hain; repos bhi [require] se dobara rokte hain (koi raasta bach na jaye).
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
