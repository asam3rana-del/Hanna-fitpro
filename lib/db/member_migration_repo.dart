import '../services/perm.dart';
import '../services/session.dart';
import '../utils/member_migration_csv.dart';
import 'gym_db.dart';

class MemberMigrationResult {
  final String batchId;
  final int members;
  final int plans;
  final int memberships;
  final int payments;
  const MemberMigrationResult({required this.batchId, required this.members, required this.plans, required this.memberships, required this.payments});
}

class MemberMigrationRepo {
  MemberMigrationRepo._();
  static final GymDb _db = GymDb.instance;

  static bool _date(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final d = DateTime.tryParse(value);
    return d != null && d.toIso8601String().substring(0, 10) == value;
  }

  static double? _number(String raw, {double fallback = 0}) {
    if (raw.trim().isEmpty) return fallback;
    final n = double.tryParse(raw.replaceAll(',', ''));
    return n != null && n.isFinite ? n : null;
  }

  static Future<List<String>> validate({required String batchId, required List<MemberMigrationRow> rows}) async {
    Perm.require(Perm.isOwner, 'validate member migration');
    final errors = <String>[];
    final batch = batchId.trim();
    if (batch.length < 8 || batch.length > 100) errors.add('Batch ID must contain 8–100 characters');
    if (rows.isEmpty) errors.add('CSV contains no records');
    if (batch.isNotEmpty && await _db.count('SELECT COUNT(*) FROM member_migration_batches WHERE batch_id = ?', [batch]) > 0) {
      errors.add('This migration batch ID has already been imported');
    }
    final memberCodes = <String>{};
    final planNames = <String>{};
    final availableMembers = <String>{};
    final availablePlans = <String>{};
    for (final r in rows.where((r) => r.type == 'member')) {
      final code = r.get('code').toUpperCase();
      if (code.isEmpty || r.get('name').isEmpty) errors.add('Row ${r.rowNumber}: member code and name are required');
      if (!memberCodes.add(code)) errors.add('Row ${r.rowNumber}: duplicate member code $code in CSV');
      if (code.isNotEmpty) {
        final exists = await _db.count('SELECT COUNT(*) FROM members WHERE deleted = 0 AND code = ? COLLATE NOCASE', [code]);
        if (exists > 0) errors.add('Row ${r.rowNumber}: member code $code already exists');
        availableMembers.add(code);
      }
      if (r.get('gender').isNotEmpty && !const {'male', 'female', 'other'}.contains(r.get('gender').toLowerCase())) {
        errors.add('Row ${r.rowNumber}: gender must be male, female, other or blank');
      }
      if (r.get('status').isNotEmpty && !const {'active', 'inactive'}.contains(r.get('status').toLowerCase())) {
        errors.add('Row ${r.rowNumber}: status must be active or inactive');
      }
      if (r.get('joined_on').isNotEmpty && !_date(r.get('joined_on'))) errors.add('Row ${r.rowNumber}: joined_on must be a real YYYY-MM-DD date');
      if (r.get('dob').isNotEmpty && !_date(r.get('dob'))) errors.add('Row ${r.rowNumber}: dob must be a real YYYY-MM-DD date');
      final height = _number(r.get('height_cm'));
      if (height == null || height < 0 || height > 300) errors.add('Row ${r.rowNumber}: height_cm must be between 0 and 300');
    }
    for (final r in rows.where((r) => r.type == 'plan')) {
      final name = r.get('plan_name').trim();
      if (name.isEmpty) errors.add('Row ${r.rowNumber}: plan_name is required');
      if (!planNames.add(name.toLowerCase())) errors.add('Row ${r.rowNumber}: duplicate plan name $name in CSV');
      final price = _number(r.get('price'));
      final duration = int.tryParse(r.get('duration_value').isEmpty ? '1' : r.get('duration_value'));
      if (price == null || price < 0) errors.add('Row ${r.rowNumber}: plan price must be a valid non-negative number');
      if (r.get('kind').isNotEmpty && !const {'gym', 'pt'}.contains(r.get('kind').toLowerCase())) errors.add('Row ${r.rowNumber}: plan kind must be gym or pt');
      if (duration == null || duration < 1) errors.add('Row ${r.rowNumber}: duration_value must be at least 1');
      if (!const {'day', 'week', 'month', 'year'}.contains(r.get('duration_unit').isEmpty ? 'month' : r.get('duration_unit').toLowerCase())) {
        errors.add('Row ${r.rowNumber}: duration_unit must be day, week, month or year');
      }
      if (name.isNotEmpty) availablePlans.add(name.toLowerCase());
    }
    final membershipRefs = <String>{};
    final membershipRefCodes = <String, String>{};
    for (final r in rows.where((r) => r.type == 'membership')) {
      final ref = r.get('record_ref').trim();
      if (ref.isNotEmpty) {
        if (!membershipRefs.add(ref.toLowerCase())) errors.add('Row ${r.rowNumber}: duplicate membership record_ref $ref');
        membershipRefCodes[ref.toLowerCase()] = r.get('code').toUpperCase();
      }
      final code = r.get('code').toUpperCase();
      if (code.isEmpty) errors.add('Row ${r.rowNumber}: membership requires member code in code column');
      if (code.isNotEmpty && !availableMembers.contains(code)) {
        final exists = await _db.count('SELECT COUNT(*) FROM members WHERE deleted = 0 AND code = ? COLLATE NOCASE', [code]);
        if (exists > 0) availableMembers.add(code);
        else errors.add('Row ${r.rowNumber}: member code $code was not found in CSV or database');
      }
      if (!_date(r.get('start_date')) || !_date(r.get('end_date')) || r.get('end_date').compareTo(r.get('start_date')) < 0) {
        errors.add('Row ${r.rowNumber}: membership needs valid start_date and end_date (end >= start)');
      }
      final price = _number(r.get('price'));
      final admission = _number(r.get('admission_fee'));
      final discount = _number(r.get('discount'));
      if (price == null || admission == null || discount == null || price < 0 || admission < 0 || discount < 0 || discount > price + admission) {
        errors.add('Row ${r.rowNumber}: membership price/admission/discount is invalid');
      }
      final planName = r.get('plan_name').toLowerCase();
      if (planName.isNotEmpty && !availablePlans.contains(planName)) {
        final found = await _db.count('SELECT COUNT(*) FROM plans WHERE deleted = 0 AND lower(name) = ?', [planName]);
        if (found == 0) errors.add('Row ${r.rowNumber}: plan $planName was not found in CSV or existing plans');
      }
      if (r.get('status').isNotEmpty && !const {'active', 'cancelled'}.contains(r.get('status').toLowerCase())) {
        errors.add('Row ${r.rowNumber}: membership status must be active or cancelled');
      }
      if (r.get('kind').isNotEmpty && !const {'gym', 'pt'}.contains(r.get('kind').toLowerCase())) {
        errors.add('Row ${r.rowNumber}: membership kind must be gym or pt');
      }
    }
    final paymentRefs = <String>{};
    final receiptNos = <String>{};
    for (final r in rows.where((r) => r.type == 'payment')) {
      final code = r.get('code').toUpperCase();
      if (code.isEmpty) errors.add('Row ${r.rowNumber}: payment requires member code');
      if (code.isNotEmpty && !availableMembers.contains(code)) {
        final exists = await _db.count('SELECT COUNT(*) FROM members WHERE deleted = 0 AND code = ? COLLATE NOCASE', [code]);
        if (exists == 0) errors.add('Row ${r.rowNumber}: payment member $code was not found');
      }
      if (!_date(r.get('paid_on'))) errors.add('Row ${r.rowNumber}: paid_on must be a real YYYY-MM-DD date');
      final amount = _number(r.get('amount'));
      if (amount == null || amount <= 0) errors.add('Row ${r.rowNumber}: payment amount must be greater than zero');
      final ref = r.get('record_ref').trim();
      if (ref.isNotEmpty && !paymentRefs.add(ref.toLowerCase())) errors.add('Row ${r.rowNumber}: duplicate payment record_ref $ref');
      final receipt = r.get('receipt_no').trim();
      if (receipt.isNotEmpty) {
        if (!receiptNos.add(receipt.toLowerCase())) errors.add('Row ${r.rowNumber}: duplicate receipt_no $receipt in CSV');
        final existingReceipt = await _db.count('SELECT COUNT(*) FROM payments WHERE deleted = 0 AND receipt_no = ? COLLATE NOCASE', [receipt]);
        if (existingReceipt > 0) errors.add('Row ${r.rowNumber}: receipt_no $receipt already exists');
      }
      final membershipRef = r.get('membership_ref').trim();
      if (membershipRef.isNotEmpty && !membershipRefs.contains(membershipRef.toLowerCase())) {
        errors.add('Row ${r.rowNumber}: membership_ref $membershipRef was not found in CSV');
      } else if (membershipRef.isNotEmpty && membershipRefCodes[membershipRef.toLowerCase()] != code) {
        errors.add('Row ${r.rowNumber}: payment member code does not match the referenced membership');
      }
    }
    return errors;
  }

  static Future<MemberMigrationResult> commit({required String batchId, required List<MemberMigrationRow> rows}) async {
    Perm.require(Perm.isOwner, 'import members and memberships');
    final errors = await validate(batchId: batchId, rows: rows);
    if (errors.isNotEmpty) throw StateError(errors.join('\n'));
    final id = batchId.trim();
    return _db.atomic((tx) async {
      final prior = await tx.rows('SELECT batch_id FROM member_migration_batches WHERE batch_id = ?', [id]);
      if (prior.isNotEmpty) throw StateError('This migration batch was already imported');
      final planIds = <String, String>{};
      final memberIds = <String, String>{};
      var planCount = 0;
      var memberCount = 0;
      var membershipCount = 0;
      var paymentCount = 0;
      final membershipIds = <String, String>{};
      final membershipMemberCodes = <String, String>{};

      for (final r in rows.where((r) => r.type == 'plan')) {
        final name = r.get('plan_name').trim();
        final existing = await tx.rows('SELECT id FROM plans WHERE deleted = 0 AND lower(name) = ?', [name.toLowerCase()]);
        final planId = existing.isNotEmpty ? existing.first['id'].toString() : GymDb.newId();
        planIds[name.toLowerCase()] = planId;
        if (existing.isEmpty) {
          await tx.insert('plans', {
            'id': planId, 'name': name, 'kind': r.get('kind').isEmpty ? 'gym' : r.get('kind').toLowerCase(),
            'duration_value': int.parse(r.get('duration_value').isEmpty ? '1' : r.get('duration_value')),
            'duration_unit': r.get('duration_unit').isEmpty ? 'month' : r.get('duration_unit').toLowerCase(),
            'price': _number(r.get('price'))!, 'description': r.get('description'), 'active': 1, 'sort': 0,
          });
          planCount++;
        }
      }

      for (final r in rows.where((r) => r.type == 'member')) {
        final code = r.get('code').toUpperCase();
        final collision = await tx.rows('SELECT id FROM members WHERE deleted = 0 AND code = ? COLLATE NOCASE', [code]);
        if (collision.isNotEmpty) throw StateError('Member code $code was added while this import was being prepared');
        final memberId = GymDb.newId();
        memberIds[code] = memberId;
        await tx.insert('members', {
          'id': memberId, 'code': code, 'name': r.get('name'), 'phone': r.get('phone'), 'cnic': r.get('cnic'),
          'gender': r.get('gender').toLowerCase(), 'dob': r.get('dob').isEmpty ? null : r.get('dob'),
          'address': r.get('address'), 'emergency_name': r.get('emergency_name'), 'emergency_phone': r.get('emergency_phone'),
          'blood_group': r.get('blood_group'), 'timing': r.get('timing'), 'goal': r.get('goal'),
          'height_cm': _number(r.get('height_cm'))!, 'joined_on': r.get('joined_on').isEmpty ? null : r.get('joined_on'),
          'status': r.get('status').isEmpty ? 'active' : r.get('status').toLowerCase(), 'notes': r.get('note'),
        });
        memberCount++;
      }

      for (final r in rows.where((r) => r.type == 'membership')) {
        final code = r.get('code').toUpperCase();
        var memberId = memberIds[code];
        if (memberId == null) {
          final found = await tx.rows('SELECT id FROM members WHERE deleted = 0 AND code = ? COLLATE NOCASE', [code]);
          if (found.isEmpty) throw StateError('Member $code disappeared during import');
          memberId = found.first['id'].toString();
        }
        final planName = r.get('plan_name').trim();
        String? planId = planIds[planName.toLowerCase()];
        if (planName.isNotEmpty && planId == null) {
          final found = await tx.rows('SELECT id FROM plans WHERE deleted = 0 AND lower(name) = ?', [planName.toLowerCase()]);
          if (found.isEmpty) throw StateError('Plan $planName disappeared during import');
          planId = found.first['id'].toString();
        }
        final price = _number(r.get('price'))!;
        final admission = _number(r.get('admission_fee'))!;
        final discount = _number(r.get('discount'))!;
        final membershipId = GymDb.newId();
        final membershipRef = r.get('record_ref').trim();
        if (membershipRef.isNotEmpty) {
          membershipIds[membershipRef.toLowerCase()] = membershipId;
          membershipMemberCodes[membershipRef.toLowerCase()] = code;
        }
        await tx.insert('memberships', {
          'id': membershipId, 'member_id': memberId, 'plan_id': planId, 'plan_name': planName.isEmpty ? 'Imported membership' : planName,
          'kind': r.get('kind').isEmpty ? 'gym' : r.get('kind').toLowerCase(),
          'start_date': r.get('start_date'), 'end_date': r.get('end_date'), 'price': price,
          'admission_fee': admission, 'discount': discount, 'total': price + admission - discount,
          'frozen_days': 0, 'note': r.get('note'), 'status': r.get('status').isEmpty ? 'active' : r.get('status').toLowerCase(),
        });
        membershipCount++;
      }
      for (final r in rows.where((r) => r.type == 'payment')) {
        final code = r.get('code').toUpperCase();
        var memberId = memberIds[code];
        if (memberId == null) {
          final found = await tx.rows('SELECT id FROM members WHERE deleted = 0 AND code = ? COLLATE NOCASE', [code]);
          if (found.isEmpty) throw StateError('Member $code disappeared during payment import');
          memberId = found.first['id'].toString();
        }
        final receipt = r.get('receipt_no').trim();
        if (receipt.isNotEmpty) {
          final duplicateReceipt = await tx.rows('SELECT id FROM payments WHERE deleted = 0 AND receipt_no = ? COLLATE NOCASE', [receipt]);
          if (duplicateReceipt.isNotEmpty) throw StateError('Receipt $receipt was added while this import was being prepared');
        }
        final membershipRef = r.get('membership_ref').trim().toLowerCase();
        final membershipId = membershipRef.isEmpty ? null : membershipIds[membershipRef];
        if (membershipRef.isNotEmpty && membershipId == null) throw StateError('Membership reference ${r.get('membership_ref')} was not imported');
        if (membershipRef.isNotEmpty && membershipMemberCodes[membershipRef] != code) throw StateError('Payment member does not match referenced membership ${r.get('membership_ref')}');
        await tx.insert('payments', {
          'member_id': memberId, 'membership_id': membershipId, 'amount': _number(r.get('amount'))!,
          'method': r.get('method').isEmpty ? 'Cash' : r.get('method'), 'paid_on': r.get('paid_on'),
          'receipt_no': r.get('receipt_no'), 'note': r.get('note'), 'received_by': Session.displayName,
          'kind': 'payment',
        });
        paymentCount++;
      }
      await tx.insert('member_migration_batches', {
        'id': id, 'batch_id': id, 'imported_members': memberCount, 'imported_plans': planCount,
        'imported_memberships': membershipCount, 'imported_payments': paymentCount,
        'created_at': GymDb.nowMs(), 'created_by': Session.username ?? '',
      });
      await tx.insert('audit_log', {
        'at': GymDb.nowMs(), 'user': Session.username ?? '', 'role': 'admin', 'action': 'member_migration_import',
        'entity': 'member_migration_batches', 'entity_id': id,
        'summary': 'Imported $memberCount members, $planCount plans, $membershipCount memberships, $paymentCount payments',
        'amount': 0,
      });
      return MemberMigrationResult(batchId: id, members: memberCount, plans: planCount, memberships: membershipCount, payments: paymentCount);
    });
  }
}
