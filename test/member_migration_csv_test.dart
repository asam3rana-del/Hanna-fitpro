import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanna_fitness/utils/member_migration_csv.dart';

void main() {
  group('MemberMigrationCsv', () {
    test('parses member, plan, membership and payment records', () {
      final result = MemberMigrationCsv.parse(utf8.encode(MemberMigrationCsv.template));
      expect(result.errors, isEmpty);
      expect(result.rows.map((r) => r.type).toList(), ['plan', 'member', 'membership', 'payment']);
      expect(result.rows.last.get('membership_ref'), 'mem-1001');
      expect(result.rows.last.get('amount'), '1500');
    });

    test('supports quoted commas and escaped quotes', () {
      const csv = '''record_type,record_ref,membership_ref,code,name,phone,cnic,gender,dob,address,emergency_name,emergency_phone,blood_group,timing,goal,height_cm,joined_on,status,plan_name,kind,duration_value,duration_unit,price,description,start_date,end_date,admission_fee,discount,paid_on,amount,method,receipt_no,note
member,,,,"Ali, Khan",,,,,,,,,,,,,,,,,,,,,,,,,,,,"Owner said ""verified"""''';
      final result = MemberMigrationCsv.parse(utf8.encode(csv));
      expect(result.errors, isEmpty);
      expect(result.rows.single.get('name'), 'Ali, Khan');
      expect(result.rows.single.get('note'), 'Owner said "verified"');
    });

    test('rejects duplicate or missing headers', () {
      final duplicate = MemberMigrationCsv.parse(utf8.encode('record_type,record_type\nmember,member'));
      expect(duplicate.errors.single, contains('duplicate column'));
      final missing = MemberMigrationCsv.parse(utf8.encode('record_type,code\nmember,GM-1'));
      expect(missing.errors.single, contains('Missing columns'));
    });

    test('rejects unknown record type', () {
      final header = MemberMigrationCsv.headers.join(',');
      final values = List<String>.filled(MemberMigrationCsv.headers.length, '');
      values[0] = 'unknown';
      final result = MemberMigrationCsv.parse(utf8.encode('$header\n${values.join(',')}'));
      expect(result.rows, isEmpty);
      expect(result.errors.single, contains('record_type'));
    });
  });
}
