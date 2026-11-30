import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../services/audit.dart';
import '../services/perm.dart';
import '../services/session.dart';
import '../sync/device_tag.dart';
import '../utils/fmt.dart';
import 'gym_db.dart';
import 'shop_repo.dart';
import 'user_repository.dart';

GymDb get _db => GymDb.instance;

/// Members ki list query mein photo (bhari) nahi — sirf `has_photo`.
const String memberCols = 'm.id, m.code, m.name, m.phone, m.cnic, m.gender, m.dob, m.address, m.emergency_name, '
    'm.emergency_phone, m.blood_group, m.joined_on, m.trainer_id, m.timing, m.goal, m.height_cm, m.notes, m.status, '
    'm.created_at, CASE WHEN m.photo IS NOT NULL AND length(m.photo) > 0 THEN 1 ELSE 0 END AS has_photo';

const String _liveMs = "ms.member_id = m.id AND ms.deleted = 0 AND ms.status != 'cancelled'";
/// Sirf muddat wali memberships (akeli admission fee ki entry ki koi muddat nahi hoti).
const String _periodMs = "$_liveMs AND ms.kind != 'admission'";

class MemberRepo {
  MemberRepo._();

  static String _summarySql(String where) => 'SELECT $memberCols, '
      '(SELECT ms.end_date FROM memberships ms WHERE $_periodMs ORDER BY ms.end_date DESC LIMIT 1) AS end_date, '
      '(SELECT ms.plan_name FROM memberships ms WHERE $_periodMs ORDER BY ms.end_date DESC LIMIT 1) AS plan_name, '
      '((SELECT COALESCE(SUM(ms.total), 0) FROM memberships ms WHERE $_liveMs) - '
      '(SELECT COALESCE(SUM(p.amount), 0) FROM payments p WHERE p.member_id = m.id AND p.deleted = 0) + '
      // Counter ka udhaar (bill - jo us waqt diya) bhi member ke baqaye mein.
      "(SELECT COALESCE(SUM(s.total - s.paid), 0) FROM sales s WHERE s.member_id = m.id AND s.deleted = 0 AND s.status != 'void')) AS dues, "
      '(SELECT MAX(a.date) FROM attendance a WHERE a.member_id = m.id AND a.deleted = 0) AS last_visit '
      'FROM members m WHERE m.deleted = 0 $where';

  static Future<List<MemberSummary>> summaries() async {
    final r = await _db.rows('${_summarySql('')} ORDER BY m.name COLLATE NOCASE');
    return r.map(MemberSummary.fromMap).toList();
  }

  static Future<MemberSummary?> summary(String id) async {
    final r = await _db.rows(_summarySql('AND m.id = ?'), [id]);
    return r.isEmpty ? null : MemberSummary.fromMap(r.first);
  }

  /// Code (poora ya number), naam ya phone se dhoondo — check-in / scanner ke liye.
  static Future<List<MemberSummary>> search(String text, {int limit = 30}) async {
    final t = text.trim();
    if (t.isEmpty) return [];
    final like = '%$t%';
    final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
    // "12" likha => GM-0012 bhi mile (code ka number hissa).
    final codeTail = digits.isEmpty ? t : (digits.length < 4 ? digits.padLeft(4, '0') : digits);
    final r = await _db.rows(
      '${_summarySql('AND (m.code = ? COLLATE NOCASE OR m.code LIKE ? OR m.name LIKE ? OR m.phone LIKE ? OR m.cnic LIKE ?)')} '
      'ORDER BY CASE WHEN m.code = ? COLLATE NOCASE THEN 0 ELSE 1 END, m.name COLLATE NOCASE LIMIT $limit',
      [t, '%-$codeTail', like, digits.isEmpty ? like : '%$digits%', like, t],
    );
    return r.map(MemberSummary.fromMap).toList();
  }

  static Future<Member?> get(String id) async {
    final r = await _db.byId('members', id);
    return r == null ? null : Member.fromMap(r);
  }

  /// Base64 JPEG (ya null).
  static Future<String?> photo(String id) async {
    final r = await _db.rows('SELECT photo FROM members WHERE id = ?', [id]);
    if (r.isEmpty) return null;
    final v = r.first['photo'];
    return (v == null || '$v'.isEmpty) ? null : '$v';
  }

  static Future<void> setPhoto(String id, String? base64Jpeg) =>
      _db.update('members', id, {'photo': base64Jpeg ?? ''});

  /// Agla member code: GM-0001, GM-0002 ...
  static Future<String> nextCode() async {
    final prefix = GymSettings.memberPrefix;
    final r = await _db.rows('SELECT code FROM members WHERE code LIKE ?', ['$prefix-%']);
    var maxN = 0;
    for (final row in r) {
      final c = mStr(row, 'code');
      final n = int.tryParse(c.substring(c.lastIndexOf('-') + 1)) ?? 0;
      if (n > maxN) maxN = n;
    }
    return '$prefix-${(maxN + 1).toString().padLeft(4, '0')}';
  }

  static Future<bool> codeTaken(String code, {String? exceptId}) async {
    final n = await _db.count(
      'SELECT COUNT(*) FROM members WHERE deleted = 0 AND code = ? COLLATE NOCASE AND id != ?',
      [code.trim(), exceptId ?? ''],
    );
    return n > 0;
  }

  static Future<String> create(Member m, {String? photo}) async {
    final map = m.toMap();
    if (photo != null) map['photo'] = photo;
    return _db.insert('members', map);
  }

  static Future<void> save(Member m) => _db.update('members', m.id, m.toMap());

  /// Member + us ki saari memberships / payments / attendance / measurements (soft delete).
  static Future<void> delete(String id) async {
    Perm.require(Perm.canDeleteMember, 'delete member');
    final m = await get(id);
    final opening = await _db.sum(
      "SELECT COALESCE(SUM(amount), 0) FROM opening_balances WHERE entity_type = 'customer' AND entity_id = ? AND deleted = 0",
      [id],
    );
    if (opening.abs() > 0.01) throw ArgumentError('Settle or transfer the opening customer balance before deleting this member');
    for (final t in ['memberships', 'payments', 'attendance', 'measurements', 'member_notes']) {
      final r = await _db.rows('SELECT id FROM $t WHERE member_id = ? AND deleted = 0', [id]);
      for (final row in r) {
        await _db.softDelete(t, mStr(row, 'id'));
      }
    }
    await _db.softDelete('members', id);
    await Audit.log('member_delete', entity: 'members', entityId: id, summary: m == null ? id : '${m.code} ${m.name}');
  }
}

class PlanRepo {
  PlanRepo._();

  static Future<List<Plan>> all({bool activeOnly = false}) async {
    final r = await _db.rows(
      'SELECT * FROM plans WHERE deleted = 0 ${activeOnly ? 'AND active = 1' : ''} '
      'ORDER BY sort, duration_unit, duration_value, name COLLATE NOCASE',
    );
    return r.map(Plan.fromMap).toList();
  }

  static Future<String> create(Plan p) => _db.insert('plans', p.toMap());
  static Future<void> save(Plan p) async {
    final old = await _db.byId('plans', p.id);
    await _db.update('plans', p.id, p.toMap());
    final oldPrice = old == null ? p.price : mDbl(old, 'price');
    if ((oldPrice - p.price).abs() > 0.009) {
      await Audit.log('plan_price', entity: 'plans', entityId: p.id, summary: '${p.name}: ${Fmt.money(oldPrice)} → ${Fmt.money(p.price)}', amount: p.price);
    }
  }
  static Future<void> delete(String id) => _db.softDelete('plans', id);

  /// Ek hi naam + qisam + muddat ke do plan (do devices ne alag alag default plan banaye aur sync ho gaye):
  /// sab se aakhir mein badla hua rakho, baqi chhupa do. Purani memberships par asar nahi (un mein plan ka naam mehfooz hai).
  static Future<int> removeDuplicates() async {
    final rows = await _db.rows(
        'SELECT id, name, kind, duration_value, duration_unit, updated_at FROM plans WHERE deleted = 0 '
        'ORDER BY updated_at DESC, id DESC');
    final seen = <String>{};
    var removed = 0;
    for (final r in rows) {
      final key = '${mStr(r, 'name').trim().toLowerCase()}|${mStr(r, 'kind')}|${mStr(r, 'duration_value')}|${mStr(r, 'duration_unit')}';
      if (seen.add(key)) continue;
      try {
        await _db.softDelete('plans', mStr(r, 'id'));
        removed++;
      } catch (_) {
        // Reception ke paas plan mitane ki ijazat nahi — owner/manager device par saaf ho jayenge.
      }
    }
    return removed;
  }

  /// Pehli dafa: aam Pakistani gym packages (baad mein badal sakte hain).
  /// IDs pakki hain, taake do devices par setup hone se bhi sync ke baad plan double na hon.
  static Future<void> seedDefaults() async {
    if (await _db.count('SELECT COUNT(*) FROM plans') > 0) return;
    final defaults = <Plan>[
      const Plan(id: 'default-plan-monthly', name: 'Monthly', durationValue: 1, durationUnit: 'month', price: 3000, sort: 1),
      const Plan(id: 'default-plan-quarterly', name: 'Quarterly (3 Months)', durationValue: 3, durationUnit: 'month', price: 8000, sort: 2),
      const Plan(id: 'default-plan-half-year', name: 'Half Year (6 Months)', durationValue: 6, durationUnit: 'month', price: 15000, sort: 3),
      const Plan(id: 'default-plan-yearly', name: 'Yearly', durationValue: 1, durationUnit: 'year', price: 28000, sort: 4),
      const Plan(
          id: 'default-plan-pt-monthly', name: 'Personal Training (Monthly)', kind: 'pt', durationValue: 1, durationUnit: 'month', price: 10000, sort: 5),
      const Plan(id: 'default-plan-day-pass', name: 'Day Pass', durationValue: 1, durationUnit: 'day', price: 300, sort: 6),
    ];
    for (final p in defaults) {
      await create(p);
    }
  }
}

class MembershipRepo {
  MembershipRepo._();

  static Future<List<Membership>> forMember(String memberId) async {
    final r = await _db.rows(
      'SELECT * FROM memberships WHERE member_id = ? AND deleted = 0 ORDER BY end_date DESC, created_at DESC',
      [memberId],
    );
    return r.map(Membership.fromMap).toList();
  }

  static Future<Membership?> get(String id) async {
    final r = await _db.byId('memberships', id);
    return r == null ? null : Membership.fromMap(r);
  }

  /// Nayi / renew membership. Wapas: membership id.
  static Future<String> create({
    required String memberId,
    Plan? plan,
    required String planName,
    required String kind,
    String? trainerId,
    required DateTime start,
    required DateTime end,
    required double price,
    double admissionFee = 0,
    double discount = 0,
    String note = '',
  }) {
    if (memberId.trim().isEmpty) throw ArgumentError('Choose a member');
    for (final entry in {'price': price, 'admission fee': admissionFee, 'discount': discount}.entries) {
      if (!entry.value.isFinite || entry.value < 0) throw ArgumentError('${entry.key} must be a valid non-negative amount');
    }
    if (discount > price + admissionFee + 0.0001) throw ArgumentError('Discount cannot exceed the membership amount');
    final startDate = Fmt.parseYmd(Fmt.ymd(start));
    final endDate = Fmt.parseYmd(Fmt.ymd(end));
    if (startDate == null || endDate == null || endDate.isBefore(startDate)) {
      throw ArgumentError('Membership end date must be on or after its start date');
    }
    final total = price + admissionFee - discount;
    return _db.atomic((tx) async {
      final member = await tx.rows('SELECT id FROM members WHERE id = ? AND deleted = 0', [memberId]);
      if (member.isEmpty) throw ArgumentError('Member not found');
      return tx.insert('memberships', {
      'member_id': memberId,
      'plan_id': plan?.id,
      'plan_name': planName,
      'kind': kind,
      'trainer_id': trainerId,
      'start_date': Fmt.ymd(start),
      'end_date': Fmt.ymd(end),
      'price': price,
      'admission_fee': admissionFee,
      'discount': discount,
      'total': total,
      'frozen_days': 0,
      'note': note,
      'status': 'active',
      });
    });
  }

  /// Sirf admission fee (mahana fee ke baghair). Member ka bill banta hai, muddat nahi chalti.
  static Future<String> chargeAdmission({
    required String memberId,
    required double amount,
    double discount = 0,
    DateTime? date,
    String note = '',
  }) {
    if (!amount.isFinite || amount <= 0) throw ArgumentError('Enter the admission fee');
    final d = date ?? Fmt.today();
    return create(
      memberId: memberId,
      planName: 'Admission fee',
      kind: 'admission',
      start: d,
      end: d,
      price: 0,
      admissionFee: amount,
      discount: discount,
      note: note,
    );
  }

  /// Kya is member ki admission fee pehle lag chuki hai (aur cancel nahi hui)?
  static Future<bool> admissionCharged(String memberId) async =>
      await _db.count(
        "SELECT COUNT(*) FROM memberships WHERE member_id = ? AND deleted = 0 AND status != 'cancelled' AND admission_fee > 0",
        [memberId],
      ) >
      0;

  /// Freeze / extend: aakhri tareekh [days] aage (member chhutti par tha, ya bonus din).
  static Future<void> extend(Membership m, int days, {String reason = ''}) async {
    final end = Fmt.parseYmd(m.endDate) ?? Fmt.today();
    final newEnd = end.add(Duration(days: days));
    final note = [m.note, if (reason.trim().isNotEmpty) 'Extended $days d: ${reason.trim()}']
        .where((e) => e.trim().isNotEmpty)
        .join(' | ');
    await _db.update('memberships', m.id, {
      'end_date': Fmt.ymd(newEnd),
      'frozen_days': m.frozenDays + days,
      'note': note,
    });
  }

  /// Cancel: bill (total) hisaab se nikal jata hai; payments wahi rehti hain.
  static Future<void> cancel(String id) async {
    Perm.require(Perm.canCancelMembership, 'cancel membership');
    final m = await get(id);
    await _db.update('memberships', id, {'status': 'cancelled'});
    await Audit.log('membership_cancel', entity: 'memberships', entityId: id,
        summary: m == null ? id : '${m.planName} ${m.startDate}→${m.endDate}', amount: m?.total ?? 0);
  }

  static Future<void> delete(String id) async {
    Perm.require(Perm.canCancelMembership, 'delete membership');
    final m = await get(id);
    await _db.softDelete('memberships', id);
    await Audit.log('membership_delete', entity: 'memberships', entityId: id,
        summary: m == null ? id : '${m.planName} ${m.startDate}→${m.endDate}', amount: m?.total ?? 0);
  }
}

class PaymentRepo {
  PaymentRepo._();

  static const _join = 'SELECT p.*, m.name AS member_name, m.code AS member_code FROM payments p '
      'LEFT JOIN members m ON m.id = p.member_id WHERE p.deleted = 0';

  /// Har device ka apna silsila: R-7F3A-0001 (do devices ke number kabhi nahi takrate).
  static Future<String> nextReceiptNo() async {
    final prefs = await SharedPreferences.getInstance();
    final n = (prefs.getInt('receipt_seq') ?? 0) + 1;
    await prefs.setInt('receipt_seq', n);
    return 'R-${DeviceTag.current}-${n.toString().padLeft(4, '0')}';
  }

  static Future<Payment> create({
    required String memberId,
    String? membershipId,
    required double amount,
    required String method,
    DateTime? date,
    String note = '',
  }) async {
    if (memberId.trim().isEmpty) throw ArgumentError('Choose a member');
    if (!amount.isFinite || amount <= 0) throw ArgumentError('Payment must be a positive valid amount');
    if (method.trim().isEmpty) throw ArgumentError('Choose a payment method');
    final receipt = await nextReceiptNo();
    final paidOn = Fmt.ymd(date ?? Fmt.today());
    final id = await _db.atomic((tx) async {
      final member = await tx.rows('SELECT id FROM members WHERE id = ? AND deleted = 0', [memberId]);
      if (member.isEmpty) throw ArgumentError('Member not found');
      if (membershipId != null) {
        final membership = await tx.rows('SELECT member_id FROM memberships WHERE id = ? AND deleted = 0', [membershipId]);
        if (membership.isEmpty || mStr(membership.first, 'member_id') != memberId) {
          throw ArgumentError('Membership does not belong to this member');
        }
      }
      return tx.insert('payments', {
      'member_id': memberId,
      'membership_id': membershipId,
      'amount': amount,
      'method': method,
      'paid_on': paidOn,
      'receipt_no': receipt,
      'note': note,
      'received_by': Session.displayName.isEmpty ? (Session.username ?? '') : Session.displayName,
      'kind': 'payment',
      });
    });
    final p = await get(id);
    await Audit.log('payment', entity: 'payments', entityId: id, summary: '${p!.receiptNo} · ${p.memberCode} ${p.memberName} · $method', amount: amount);
    return p;
  }

  /// Is payment mein se ab tak kitna wapas ho chuka.
  static Future<double> refundedFor(String paymentId) async {
    final v = await _db.sum("SELECT COALESCE(SUM(-amount), 0) FROM payments WHERE ref_id = ? AND kind = 'refund' AND deleted = 0",
        [paymentId]);
    return v;
  }

  /// Refund: alag entry (manfi raqam), asal payment wesi hi rehti hai — hisaab aur audit saaf.
  /// [adjustFee] = membership ki fees bhi utni kam (member par baqaya na charhe, maslan ghalat charge / chhor gaya).
  static Future<Payment> refund(
    Payment p, {
    required double amount,
    required String method,
    String reason = '',
    bool adjustFee = true,
  }) async {
    Perm.require(Perm.canRefund, 'refund');
    if (p.isRefund) throw ArgumentError('Cannot refund a refund');
    if (!amount.isFinite || amount <= 0) throw ArgumentError('Refund must be a positive valid amount');
    if (method.trim().isEmpty) throw ArgumentError('Choose a refund method');
    final receipt = await nextReceiptNo();
    final msId = p.membershipId;
    // Jaanch + entry + fee kam: sab ek transaction mein (do dafa dabane se double refund nahi).
    final id = await _db.atomic((tx) async {
      final done = await tx.sum(
          "SELECT COALESCE(SUM(-amount), 0) FROM payments WHERE ref_id = ? AND kind = 'refund' AND deleted = 0", [p.id]);
      final left = p.amount - done;
      if (amount <= 0 || amount > left + 0.009) {
        throw ArgumentError('Refund must be between 1 and ${left.toStringAsFixed(0)}');
      }
      final rid = await tx.insert('payments', {
      'member_id': p.memberId,
      'membership_id': p.membershipId,
      'amount': -amount,
      'method': method,
      'paid_on': Fmt.todayYmd(),
      'receipt_no': receipt,
      'note': reason.isEmpty ? 'Refund of ${p.receiptNo}' : 'Refund of ${p.receiptNo}: $reason',
      'received_by': Session.displayName.isEmpty ? (Session.username ?? '') : Session.displayName,
      'kind': 'refund',
      'ref_id': p.id,
      });
      if (adjustFee && msId != null) {
        final ms = await tx.rows('SELECT total FROM memberships WHERE id = ? AND deleted = 0', [msId]);
        if (ms.isNotEmpty) {
          await tx.update('memberships', msId, {'total': (mDbl(ms.first, 'total') - amount).clamp(0, double.infinity).toDouble()});
        }
      }
      return rid;
    });
    final r = await get(id);
    await Audit.log('refund', entity: 'payments', entityId: id,
        summary: '${p.receiptNo} · ${p.memberCode} ${p.memberName}${reason.isEmpty ? '' : ' · $reason'}', amount: amount);
    return r!;
  }

  static Future<Payment?> get(String id) async {
    final r = await _db.rows('$_join AND p.id = ?', [id]);
    return r.isEmpty ? null : Payment.fromMap(r.first);
  }

  static Future<List<Payment>> forMember(String memberId) async {
    final r = await _db.rows('$_join AND p.member_id = ? ORDER BY p.paid_on DESC, p.created_at DESC', [memberId]);
    return r.map(Payment.fromMap).toList();
  }

  static Future<List<Payment>> between(String fromYmd, String toYmd) async {
    final r = await _db.rows(
      '$_join AND p.paid_on >= ? AND p.paid_on <= ? ORDER BY p.paid_on DESC, p.created_at DESC',
      [fromYmd, toYmd],
    );
    return r.map(Payment.fromMap).toList();
  }

  static Future<double> total(String fromYmd, String toYmd) =>
      _db.sum('SELECT COALESCE(SUM(amount), 0) FROM payments WHERE deleted = 0 AND paid_on >= ? AND paid_on <= ?',
          [fromYmd, toYmd]);

  static Future<void> delete(String id) async {
    final p = await get(id);
    if (p == null) return;
    Perm.require(Perm.canDeletePayment(p.paidOn), 'delete payment');
    await _db.softDelete('payments', id);
    await Audit.log('payment_delete', entity: 'payments', entityId: id,
        summary: '${p.receiptNo} · ${p.memberCode} ${p.memberName} · ${p.paidOn}', amount: p.amount);
  }

  /// Member ka kul baqaya (bill - payments).
  static Future<double> duesOf(String memberId) async {
    final billed = await _db.sum(
      "SELECT COALESCE(SUM(total), 0) FROM memberships WHERE member_id = ? AND deleted = 0 AND status != 'cancelled'",
      [memberId],
    );
    final paid = await _db.sum('SELECT COALESCE(SUM(amount), 0) FROM payments WHERE member_id = ? AND deleted = 0',
        [memberId]);
    final shopCredit = await _db.sum(
      "SELECT COALESCE(SUM(total - paid), 0) FROM sales WHERE member_id = ? AND deleted = 0 AND status != 'void'",
      [memberId],
    );
    final opening = await _db.sum(
      "SELECT COALESCE(SUM(amount), 0) FROM opening_balances WHERE entity_type = 'customer' AND entity_id = ? AND deleted = 0",
      [memberId],
    );
    return billed + shopCredit - paid + opening;
  }
}

class AttendanceRepo {
  AttendanceRepo._();

  static const _join = 'SELECT a.*, m.name AS member_name, m.code AS member_code, '
      'CASE WHEN m.photo IS NOT NULL AND length(m.photo) > 0 THEN 1 ELSE 0 END AS has_photo '
      'FROM attendance a LEFT JOIN members m ON m.id = a.member_id WHERE a.deleted = 0';

  static Future<Attendance?> todayFor(String memberId) async {
    final r = await _db.rows('$_join AND a.member_id = ? AND a.date = ? ORDER BY a.check_in DESC LIMIT 1',
        [memberId, Fmt.todayYmd()]);
    return r.isEmpty ? null : Attendance.fromMap(r.first);
  }

  /// Aaj pehli dafa = check-in. Andar hai = check-out. Wapas: true => check-in hua, false => check-out.
  static Future<bool> toggle(String memberId) async {
    final t = await todayFor(memberId);
    if (t != null && t.checkOut == null) {
      await _db.update('attendance', t.id, {'check_out': GymDb.nowMs()});
      return false;
    }
    await _db.insert('attendance', {
      'member_id': memberId,
      'date': Fmt.todayYmd(),
      'check_in': GymDb.nowMs(),
      'check_out': null,
      'by_user': Session.username ?? '',
    });
    return true;
  }

  static Future<List<Attendance>> onDate(String ymd) async {
    final r = await _db.rows('$_join AND a.date = ? ORDER BY a.check_in DESC', [ymd]);
    return r.map(Attendance.fromMap).toList();
  }

  static Future<List<Attendance>> forMember(String memberId, {int limit = 120}) async {
    final r = await _db.rows('$_join AND a.member_id = ? ORDER BY a.date DESC, a.check_in DESC LIMIT $limit', [memberId]);
    return r.map(Attendance.fromMap).toList();
  }

  static Future<int> countOn(String ymd) =>
      _db.count('SELECT COUNT(DISTINCT member_id) FROM attendance WHERE deleted = 0 AND date = ?', [ymd]);

  static Future<void> delete(String id) => _db.softDelete('attendance', id);
}

class TrainerRepo {
  TrainerRepo._();

  static Future<List<Trainer>> all({bool activeOnly = false}) async {
    final r = await _db.rows(
      'SELECT t.*, (SELECT COUNT(*) FROM members m WHERE m.trainer_id = t.id AND m.deleted = 0) AS member_count '
      'FROM trainers t WHERE t.deleted = 0 ${activeOnly ? 'AND t.active = 1' : ''} ORDER BY t.name COLLATE NOCASE',
    );
    return r.map(Trainer.fromMap).toList();
  }

  static Future<String> create(Trainer t) => _db.insert('trainers', t.toMap());
  static Future<void> save(Trainer t) => _db.update('trainers', t.id, t.toMap());
  static Future<void> delete(String id) => _db.softDelete('trainers', id);

  /// Is mahine trainer ke PT memberships ka kul (commission ke liye).
  static Future<double> ptRevenue(String trainerId, String fromYmd, String toYmd) => _db.sum(
        "SELECT COALESCE(SUM(total), 0) FROM memberships WHERE deleted = 0 AND status != 'cancelled' "
        'AND trainer_id = ? AND start_date >= ? AND start_date <= ?',
        [trainerId, fromYmd, toYmd],
      );
}

class ExpenseRepo {
  ExpenseRepo._();

  static const categories = <String>[
    'Rent',
    'Electricity',
    'Gas / Water',
    'Salaries',
    'Trainer Commission',
    'Equipment',
    'Maintenance',
    'Cleaning',
    'Marketing',
    'Internet / Phone',
    'Supplements',
    'Other',
  ];

  static Future<List<Expense>> between(String fromYmd, String toYmd) async {
    final r = await _db.rows(
      'SELECT * FROM expenses WHERE deleted = 0 AND date >= ? AND date <= ? ORDER BY date DESC, created_at DESC',
      [fromYmd, toYmd],
    );
    return r.map(Expense.fromMap).toList();
  }

  static Future<double> total(String fromYmd, String toYmd) => _db.sum(
      'SELECT COALESCE(SUM(amount), 0) FROM expenses WHERE deleted = 0 AND date >= ? AND date <= ?',
      [fromYmd, toYmd]);

  static void _validate(Expense e) {
    if (e.category.trim().isEmpty) throw ArgumentError('Choose an expense category');
    if (!e.amount.isFinite || e.amount <= 0) throw ArgumentError('Expense must be a positive valid amount');
    if (e.date.trim().isEmpty || Fmt.parseYmd(e.date) == null) throw ArgumentError('Enter a valid expense date');
    if (e.method.trim().isEmpty) throw ArgumentError('Choose a payment method');
  }

  static Future<String> create(Expense e) async {
    Perm.require(Perm.canExpenses, 'expenses');
    _validate(e);
    final id = await _db.insert('expenses', e.toMap());
    await Audit.log('expense', entity: 'expenses', entityId: id, summary: '${e.category}${e.note.isEmpty ? '' : ' · ${e.note}'}', amount: e.amount);
    return id;
  }

  static Future<void> save(Expense e) {
    Perm.require(Perm.canExpenses, 'expenses');
    _validate(e);
    return _db.update('expenses', e.id, e.toMap());
  }

  static Future<void> delete(String id) async {
    Perm.require(Perm.canExpenses, 'expenses');
    final r = await _db.byId('expenses', id);
    await _db.softDelete('expenses', id);
    await Audit.log('expense_delete', entity: 'expenses', entityId: id,
        summary: r == null ? id : '${mStr(r, 'category')} · ${mStr(r, 'date')}', amount: r == null ? 0 : mDbl(r, 'amount'));
  }
}

class MeasurementRepo {
  MeasurementRepo._();

  static Future<List<Measurement>> forMember(String memberId) async {
    final r = await _db.rows(
        'SELECT * FROM measurements WHERE member_id = ? AND deleted = 0 ORDER BY date DESC, created_at DESC', [memberId]);
    return r.map(Measurement.fromMap).toList();
  }

  static Future<String> create(Measurement m) => _db.insert('measurements', m.toMap());
  static Future<void> delete(String id) => _db.softDelete('measurements', id);
}

/// Dashboard ke numbers.
class DashboardStats {
  final int totalMembers;
  final int active;
  final int expiring;
  final int expired;
  final int todayCheckins;
  final double todayCollection;
  final double monthCollection;
  final double monthExpenses;
  final double totalDues;
  final int newThisMonth;
  final List<MemberSummary> expiringList;
  final List<MemberSummary> duesList;
  final List<Attendance> todayVisits;
  final double shopToday; // counter par aaj naqad
  final double shopMonth; // counter par is mahine naqad
  final double stockPurchasesMonth;
  final double shopProfitMonth; // counter: farokht - bike maal ki khareed
  final int lowStock;
  final int expiringStock;
  final List<MemberSummary> birthdaysToday;
  final int absent;
  final int followUps;

  const DashboardStats({
    required this.totalMembers,
    required this.active,
    required this.expiring,
    required this.expired,
    required this.todayCheckins,
    required this.todayCollection,
    required this.monthCollection,
    required this.monthExpenses,
    required this.totalDues,
    required this.newThisMonth,
    required this.expiringList,
    required this.duesList,
    required this.todayVisits,
    this.shopToday = 0,
    this.shopMonth = 0,
    this.stockPurchasesMonth = 0,
    this.shopProfitMonth = 0,
    this.lowStock = 0,
    this.expiringStock = 0,
    this.birthdaysToday = const [],
    this.absent = 0,
    this.followUps = 0,
  });

  /// Aaj ka kul naqad (fees + counter).
  double get todayCash => todayCollection + shopToday;

  /// Is mahine ka naqad munafa: fees + counter - kharche - maal ki khareed.
  /// Asal munafa (Reports wala hi formula): fees + counter ka munafa - kharche.
  double get monthProfit => monthCollection + shopProfitMonth - monthExpenses;

  static Future<DashboardStats> load() async {
    final today = Fmt.today();
    final todayYmd = Fmt.ymd(today);
    final monthStart = Fmt.ymd(DateTime.utc(today.year, today.month, 1));
    final monthEnd = Fmt.ymd(DateTime.utc(today.year, today.month + 1, 0));
    final rd = GymSettings.reminderDays;

    final all = await MemberRepo.summaries();
    var active = 0, expiring = 0, expired = 0, newThisMonth = 0;
    var dues = 0.0;
    final expList = <MemberSummary>[];
    final duesList = <MemberSummary>[];
    for (final s in all) {
      final st = s.stateFor(rd);
      if (st == MemberState.active) active++;
      if (st == MemberState.expiring) {
        active++;
        expiring++;
        expList.add(s);
      }
      if (st == MemberState.expired) expired++;
      if (s.dues > 0.5) {
        dues += s.dues;
        duesList.add(s);
      }
      final j = s.member.joinedOn ?? '';
      if (j.compareTo(monthStart) >= 0 && j.compareTo(monthEnd) <= 0) newThisMonth++;
    }
    expList.sort((a, b) => a.daysLeft.compareTo(b.daysLeft));
    duesList.sort((a, b) => b.dues.compareTo(a.dues));

    final visits = await AttendanceRepo.onDate(todayYmd);
    final live = all.where((e) => e.member.status != 'inactive').toList();
    final birthdays = live.where((e) => e.birthdayIn(today) == 0).toList();
    final absent = live.where((e) => e.isAbsent(today, GymSettings.absentDays, rd)).length;
    final products = await ShopRepo.products(activeOnly: true);
    final low = products.where((p) => p.tracksStock && p.isLow).length;
    final exp = (await ShopRepo.expiring(days: 30)).map((e) => e.product.id).toSet().length;
    final visitors = visits.map((e) => e.memberId).toSet().length;

    return DashboardStats(
      totalMembers: all.where((e) => e.member.status != 'inactive').length,
      active: active,
      expiring: expiring,
      expired: expired,
      todayCheckins: visitors,
      todayCollection: await PaymentRepo.total(todayYmd, todayYmd),
      monthCollection: await PaymentRepo.total(monthStart, monthEnd),
      monthExpenses: await ExpenseRepo.total(monthStart, monthEnd),
      totalDues: dues,
      newThisMonth: newThisMonth,
      expiringList: expList,
      duesList: duesList,
      todayVisits: visits,
      shopToday: await ShopRepo.cashBetween(todayYmd, todayYmd),
      shopMonth: await ShopRepo.cashBetween(monthStart, monthEnd),
      stockPurchasesMonth: await ShopRepo.purchaseTotal(monthStart, monthEnd),
      shopProfitMonth: (await ShopRepo.stats(monthStart, monthEnd)).grossProfit,
      lowStock: low,
      expiringStock: exp,
      birthdaysToday: birthdays,
      absent: absent,
      followUps: await EnquiryRepo.dueCount(),
    );
  }
}

/// Mahine ki report.
class MonthReport {
  final DateTime month;
  final double revenue;
  final double expenses;
  final int newMembers;
  final int renewals;
  final int visits;
  final int uniqueVisitors;
  final Map<String, double> byMethod;
  final Map<String, double> byCategory;
  final Map<String, double> byPlan;
  final ShopStats shop;
  final double stockPurchases;
  final int enquiries;
  final int enquiriesJoined;

  /// Pichhle 6 mahine (purana pehle): (mahina, aamdani, kharcha).
  final List<(DateTime, double, double)> trend;

  const MonthReport({
    required this.month,
    required this.revenue,
    required this.expenses,
    required this.newMembers,
    required this.renewals,
    required this.visits,
    required this.uniqueVisitors,
    required this.byMethod,
    required this.byCategory,
    required this.byPlan,
    required this.trend,
    required this.shop,
    required this.stockPurchases,
    this.enquiries = 0,
    this.enquiriesJoined = 0,
  });

  /// Galle ka (naqad) hisaab: fees + counter ka naqad - kharche - counter ke maal ki khareed.
  double get cashIn => revenue + shop.paid;
  double get cashOut => expenses + stockPurchases;
  double get cashNet => cashIn - cashOut;

  /// Asal munafa: fees (refund ke baad) + counter ka munafa (farokht - bike maal ki khareed) - kharche.
  /// Stock ki khareed yahan kharcha NAHI (wo maal abhi shelf par hai, bikne par cost mein aata hai).
  double get profit => revenue + shop.grossProfit - expenses;

  static Future<MonthReport> load(DateTime month) =>
      loadRange(DateTime.utc(month.year, month.month, 1), DateTime.utc(month.year, month.month + 1, 0));

  /// Kisi bhi muddat ki report (din / hafta / mahina / apni tareekhein). Rujhan hamesha 6 mahine ka ([to] wale mahine tak).
  static Future<MonthReport> loadRange(DateTime fromDate, DateTime toDate) async {
    final month = DateTime.utc(toDate.year, toDate.month, 1);
    final from = Fmt.ymd(fromDate);
    final to = Fmt.ymd(toDate);

    Future<Map<String, double>> grouped(String sql) async {
      final r = await _db.rows(sql, [from, to]);
      final out = <String, double>{};
      for (final row in r) {
        final k = mStr(row, 'k').isEmpty ? 'Other' : mStr(row, 'k');
        out[k] = (out[k] ?? 0) + mDbl(row, 'v');
      }
      return out;
    }

    final (enq, enqJoined) = await EnquiryRepo.monthStats(from, to);
    final trend = <(DateTime, double, double)>[];
    for (var i = 5; i >= 0; i--) {
      final m = Fmt.addMonths(DateTime.utc(month.year, month.month, 1), -i);
      final f = Fmt.ymd(m);
      final t = Fmt.ymd(DateTime.utc(m.year, m.month + 1, 0));
      trend.add((
        m,
        await PaymentRepo.total(f, t) + await ShopRepo.cashBetween(f, t),
        await ExpenseRepo.total(f, t) + await ShopRepo.purchaseTotal(f, t),
      ));
    }

    return MonthReport(
      month: DateTime.utc(month.year, month.month, 1),
      revenue: await PaymentRepo.total(from, to),
      expenses: await ExpenseRepo.total(from, to),
      newMembers: await _db.count(
          'SELECT COUNT(*) FROM members WHERE deleted = 0 AND joined_on >= ? AND joined_on <= ?', [from, to]),
      renewals: await _db.count(
          "SELECT COUNT(*) FROM memberships WHERE deleted = 0 AND status != 'cancelled' AND kind != 'admission' AND start_date >= ? AND start_date <= ?",
          [from, to]),
      visits: await _db.count('SELECT COUNT(*) FROM attendance WHERE deleted = 0 AND date >= ? AND date <= ?', [from, to]),
      uniqueVisitors: await _db.count(
          'SELECT COUNT(DISTINCT member_id) FROM attendance WHERE deleted = 0 AND date >= ? AND date <= ?', [from, to]),
      byMethod: await grouped(
          'SELECT method AS k, SUM(amount) AS v FROM payments WHERE deleted = 0 AND paid_on >= ? AND paid_on <= ? GROUP BY method'),
      byCategory: await grouped(
          'SELECT category AS k, SUM(amount) AS v FROM expenses WHERE deleted = 0 AND date >= ? AND date <= ? GROUP BY category'),
      byPlan: await grouped("SELECT plan_name AS k, SUM(total) AS v FROM memberships WHERE deleted = 0 "
          "AND status != 'cancelled' AND start_date >= ? AND start_date <= ? GROUP BY plan_name"),
      trend: trend,
      shop: await ShopRepo.stats(from, to),
      stockPurchases: await ShopRepo.purchaseTotal(from, to),
      enquiries: enq,
      enquiriesJoined: enqJoined,
    );
  }
}

class EnquiryRepo {
  EnquiryRepo._();

  static const sources = <String>['walk-in', 'phone', 'facebook', 'instagram', 'whatsapp', 'referral', 'banner', 'other'];

  static Future<List<Enquiry>> all() async {
    final r = await _db.rows('SELECT * FROM enquiries WHERE deleted = 0 ORDER BY created_at DESC');
    return r.map(Enquiry.fromMap).toList();
  }

  /// Aaj ya pehle ki follow-up wali khuli enquiries.
  static Future<int> dueCount() => _db.count(
        "SELECT COUNT(*) FROM enquiries WHERE deleted = 0 AND status IN ('new', 'contacted') "
        "AND follow_up IS NOT NULL AND follow_up != '' AND follow_up <= ?",
        [Fmt.todayYmd()],
      );

  static Future<String> create(Enquiry e) => _db.insert('enquiries', e.toMap());
  static Future<void> save(Enquiry e) => _db.update('enquiries', e.id, e.toMap());
  static Future<void> delete(String id) => _db.softDelete('enquiries', id);
  static Future<void> setStatus(String id, String status) => _db.update('enquiries', id, {'status': status});
  static Future<void> markJoined(String id, String memberId) =>
      _db.update('enquiries', id, {'status': 'joined', 'member_id': memberId});

  /// Is mahine kitni enquiries aayin aur kitni member baneen (conversion).
  static Future<(int, int)> monthStats(String fromYmd, String toYmd) async {
    final r = await _db.rows(
      "SELECT COUNT(*) AS c, SUM(CASE WHEN status = 'joined' THEN 1 ELSE 0 END) AS j FROM enquiries "
      "WHERE deleted = 0 AND date(created_at / 1000, 'unixepoch', 'localtime') BETWEEN ? AND ?",
      [fromYmd, toYmd],
    );
    if (r.isEmpty) return (0, 0);
    return (mInt(r.first, 'c'), mInt(r.first, 'j'));
  }
}

class NoteRepo {
  NoteRepo._();

  static Future<List<MemberNote>> forMember(String memberId) async {
    final r = await _db.rows(
        'SELECT * FROM member_notes WHERE member_id = ? AND deleted = 0 ORDER BY date DESC, created_at DESC', [memberId]);
    return r.map(MemberNote.fromMap).toList();
  }

  static Future<String> create(MemberNote n) => _db.insert('member_notes', n.toMap());
  static Future<void> save(MemberNote n) => _db.update('member_notes', n.id, n.toMap());
  static Future<void> delete(String id) => _db.softDelete('member_notes', id);
}
