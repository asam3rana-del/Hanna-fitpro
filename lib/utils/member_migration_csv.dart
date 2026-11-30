import 'dart:convert';

class MemberMigrationRow {
  final int rowNumber;
  final String type;
  final Map<String, String> values;
  const MemberMigrationRow(this.rowNumber, this.type, this.values);
  String get(String key) => values[key] ?? '';
}

class MemberMigrationCsvResult {
  final List<MemberMigrationRow> rows;
  final List<String> errors;
  const MemberMigrationCsvResult(this.rows, this.errors);
  bool get isValid => rows.isNotEmpty && errors.isEmpty;
}

/// One CSV can contain plan, member, membership and payment records. Import order is
/// plans -> members -> memberships -> payments regardless of their row order in the file.
class MemberMigrationCsv {
  static const headers = <String>[
    'record_type', 'record_ref', 'membership_ref', 'code', 'name', 'phone', 'cnic', 'gender', 'dob', 'address',
    'emergency_name', 'emergency_phone', 'blood_group', 'timing', 'goal', 'height_cm', 'joined_on', 'status',
    'plan_name', 'kind', 'duration_value', 'duration_unit', 'price', 'description',
    'start_date', 'end_date', 'admission_fee', 'discount', 'paid_on', 'amount', 'method', 'receipt_no', 'note',
  ];

  static const template = '''
record_type,record_ref,membership_ref,code,name,phone,cnic,gender,dob,address,emergency_name,emergency_phone,blood_group,timing,goal,height_cm,joined_on,status,plan_name,kind,duration_value,duration_unit,price,description,start_date,end_date,admission_fee,discount,paid_on,amount,method,receipt_no,note
plan,monthly-plan,,,,,,,,,,,,,,,,,Monthly Gym,gym,1,month,3000,Standard monthly plan,,,,,,,,,
member,,,GM-1001,Ali Khan,03001234567,,male,,,,,,morning,fitness,,2026-01-01,active,,,,,,,,,,,,,,,Imported member
membership,mem-1001,,GM-1001,,,,,,,,,,,,,,,Monthly Gym,gym,,,3000,,2026-01-01,2026-01-31,0,0,,,,,Historical membership
payment,pay-1001,mem-1001,GM-1001,,,,,,,,,,,,,,,,,,,,,,,,,2026-01-05,1500,Cash,R-1001,Part payment
''';

  static String errorReport(List<String> errors) {
    String q(String s) => '"${s.replaceAll('"', '""')}"';
    return <String>['row,error', ...errors.asMap().entries.map((e) => '${e.key + 1},${q(e.value)}')].join('\r\n');
  }

  static MemberMigrationCsvResult parse(List<int> bytes) {
    late final String source;
    try {
      source = utf8.decode(bytes).replaceFirst('\uFEFF', '');
    } catch (_) {
      return const MemberMigrationCsvResult([], ['CSV is not valid UTF-8']);
    }
    final records = _parseRecords(source);
    if (records.isEmpty) return const MemberMigrationCsvResult([], ['CSV is empty or has malformed quotes']);
    final header = records.first.map((v) => v.trim().toLowerCase()).toList();
    if (header.toSet().length != header.length) {
      return const MemberMigrationCsvResult([], ['CSV contains duplicate column names']);
    }
    final missing = headers.where((h) => !header.contains(h)).toList();
    if (missing.isNotEmpty) return MemberMigrationCsvResult([], ['Missing columns: ${missing.join(', ')}']);
    final index = {for (var i = 0; i < header.length; i++) header[i]: i};
    final rows = <MemberMigrationRow>[];
    final errors = <String>[];
    for (var i = 1; i < records.length; i++) {
      final record = records[i];
      if (record.every((v) => v.trim().isEmpty)) continue;
      if (record.length != header.length) {
        errors.add('CSV row ${i + 1}: expected ${header.length} columns, found ${record.length}');
        continue;
      }
      final values = <String, String>{for (final h in headers) h: record[index[h]!].trim()};
      final type = values['record_type']!.toLowerCase();
      if (!const {'member', 'plan', 'membership', 'payment'}.contains(type)) {
        errors.add('CSV row ${i + 1}: record_type must be plan, member, membership or payment');
        continue;
      }
      rows.add(MemberMigrationRow(i + 1, type, values));
    }
    if (rows.isEmpty && errors.isEmpty) errors.add('CSV has no importable rows');
    return MemberMigrationCsvResult(rows, errors);
  }

  static List<List<String>> _parseRecords(String source) {
    final out = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var quoted = false;
    for (var i = 0; i < source.length; i++) {
      final c = source[i];
      if (quoted) {
        if (c == '"') {
          if (i + 1 < source.length && source[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          cell.write(c);
        }
      } else if (c == '"' && cell.length == 0) {
        quoted = true;
      } else if (c == ',') {
        row.add(cell.toString());
        cell.clear();
      } else if (c == '\n' || c == '\r') {
        if (c == '\r' && i + 1 < source.length && source[i + 1] == '\n') i++;
        row.add(cell.toString());
        cell.clear();
        out.add(row);
        row = <String>[];
      } else {
        cell.write(c);
      }
    }
    if (quoted) return [];
    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString());
      out.add(row);
    }
    return out;
  }
}
