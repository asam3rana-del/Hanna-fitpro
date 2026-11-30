import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../services/perm.dart';
import '../services/session.dart';

/// Hanna Fitness ki local SQLite database.
///
/// Har sync hone wali table ke 4 sync columns hain:
///  * `id` TEXT — UUID (do devices ki IDs kabhi nahi takratein)
///  * `updated_at` — aakhri tabdeeli (ms); do devices mein takrao par nayi tabdeeli jeetti hai
///  * `deleted` — 1 = mitaya gaya (row rehti hai taake delete doosre devices tak pohnche)
///  * `dirty` — 1 = abhi cloud par nahi gayi
class GymDb {
  GymDb._();
  static final GymDb instance = GymDb._();

  static const fileName = 'hanna_fitness.db';
  static const schemaVersion = 10; // v10 = owner-approved member/plan/membership migration batches

  /// Cloud ke saath sync hone wali tables (is tarteeb mein push / pull).
  static const syncTables = <String>[
    'settings',
    'users',
    'plans',
    'trainers',
    'members',
    'memberships',
    'payments',
    'attendance',
    'expenses',
    'measurements',
    'products',
    'stock_moves',
    'sales',
    'sale_items',
    'enquiries',
    'member_notes',
    'audit_log',
    'cash_book',
    'suppliers',
    'supplier_payments',
    'opening_balances',
    'member_migration_batches',
  ];

  /// Har likhne par barhta hai — screens isay sun kar refresh hoti hain.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// Local tabdeeli ke baad (sync worker yahan jurta hai).
  static void Function()? onLocalWrite;

  static const _uuid = Uuid();
  static String newId() => _uuid.v4();

  Database? _db;
  final Map<String, Set<String>> _columns = {};

  Future<Database> get database async => _db ??= await _open();

  Future<String> get path async => join(await getDatabasesPath(), fileName);

  Future<Database> _open() async {
    final p = await path;
    await _copyBeforeUpgrade(p);
    return openDatabase(
      p,
      version: schemaVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = OFF');
      },
      onCreate: (db, version) async {
        await createSchema(db);
      },
      onUpgrade: (db, oldV, newV) async {
        // Purana data kabhi na mitayein: sirf nayi tables (IF NOT EXISTS) aur naye columns (ALTER TABLE ADD).
        // Pehle columns (index inhi par banta hai), phir baqi schema.
        await _addColumn(db, 'payments', 'kind', "TEXT NOT NULL DEFAULT 'payment'");
        await _addColumn(db, 'payments', 'ref_id', 'TEXT');
        await _addColumn(db, 'sales', 'kind', "TEXT NOT NULL DEFAULT 'sale'");
        await _addColumn(db, 'sales', 'ref_id', 'TEXT');
        await _addColumn(db, 'sale_items', 'ref_id', 'TEXT');
        // v6: khareed par kitna diya / kis tareeqe se / kis supplier se (purani khareed: paid = NULL = poora naqad).
        await _addColumn(db, 'stock_moves', 'supplier_id', 'TEXT');
        await _addColumn(db, 'stock_moves', 'paid', 'REAL');
        await _addColumn(db, 'stock_moves', 'method', 'TEXT');
        // v7: biometric machine par member ka User ID (khali = member code ka number, GM-0012 -> 12).
        await _addColumn(db, 'members', 'bio_id', 'TEXT');
        // v8: quantity of sale stock whose FIFO layer had no reliable unit cost.
        await _addColumn(db, 'sale_items', 'uncosted_qty', 'REAL NOT NULL DEFAULT 0');
        await createSchema(db);
      },
    );
  }

  static Future<void> _addColumn(Database db, String table, String column, String type) async {
    final cols = (await db.rawQuery('PRAGMA table_info($table)')).map((r) => r['name']?.toString()).toSet();
    if (!cols.contains(column)) await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
  }

  /// Schema badalne (app update) se pehle DB file ki copy `pre_upgrade/` mein — update mein kuch ghalat ho to
  /// data wapas. Aakhri 3 rakhte hain. Koi ghalti app ko nahi rokti.
  static Future<void> _copyBeforeUpgrade(String dbPath) async {
    try {
      final f = File(dbPath);
      if (!await f.exists()) return;
      final ro = await openReadOnlyDatabase(dbPath);
      final v = await ro.getVersion();
      await ro.close();
      if (v <= 0 || v >= schemaVersion) return;
      final dir = Directory(join(File(dbPath).parent.path, 'pre_upgrade'));
      if (!await dir.exists()) await dir.create(recursive: true);
      await f.copy(join(dir.path, 'hanna_fitness-v$v-${DateTime.now().millisecondsSinceEpoch}.db'));
      final old = dir.listSync().whereType<File>().toList()..sort((a, b) => b.path.compareTo(a.path));
      for (final x in old.skip(3)) {
        try {
          x.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Restore ke liye: DB band karo (file badalne se pehle), phir agla call nayi file kholega.
  Future<void> close() async {
    final d = _db;
    _db = null;
    _columns.clear();
    if (d != null) await d.close();
  }

  static const _sync = 'created_at INTEGER NOT NULL DEFAULT 0, '
      'updated_at INTEGER NOT NULL DEFAULT 0, '
      'deleted INTEGER NOT NULL DEFAULT 0, '
      'dirty INTEGER NOT NULL DEFAULT 1';

  /// `IF NOT EXISTS` — dobara chalana mehfooz hai.
  static Future<void> createSchema(Database db) async {
    final stmts = <String>[
      'CREATE TABLE IF NOT EXISTS settings (id TEXT PRIMARY KEY, value TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS users (id TEXT PRIMARY KEY, username TEXT NOT NULL, display_name TEXT, '
          'password_hash TEXT, role TEXT NOT NULL DEFAULT \'reception\', active INTEGER NOT NULL DEFAULT 1, $_sync)',
      'CREATE TABLE IF NOT EXISTS plans (id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL DEFAULT \'gym\', '
          'duration_value INTEGER NOT NULL DEFAULT 1, duration_unit TEXT NOT NULL DEFAULT \'month\', '
          'price REAL NOT NULL DEFAULT 0, description TEXT, active INTEGER NOT NULL DEFAULT 1, '
          'sort INTEGER NOT NULL DEFAULT 0, $_sync)',
      'CREATE TABLE IF NOT EXISTS trainers (id TEXT PRIMARY KEY, name TEXT NOT NULL, phone TEXT, specialty TEXT, '
          'salary REAL NOT NULL DEFAULT 0, commission_pct REAL NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1, '
          'notes TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS members (id TEXT PRIMARY KEY, code TEXT, name TEXT NOT NULL, phone TEXT, cnic TEXT, '
          'gender TEXT, dob TEXT, address TEXT, emergency_name TEXT, emergency_phone TEXT, blood_group TEXT, '
          'joined_on TEXT, trainer_id TEXT, timing TEXT, goal TEXT, height_cm REAL, notes TEXT, photo TEXT, '
          'status TEXT NOT NULL DEFAULT \'active\', bio_id TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS memberships (id TEXT PRIMARY KEY, member_id TEXT NOT NULL, plan_id TEXT, '
          'plan_name TEXT, kind TEXT NOT NULL DEFAULT \'gym\', trainer_id TEXT, start_date TEXT NOT NULL, '
          'end_date TEXT NOT NULL, price REAL NOT NULL DEFAULT 0, admission_fee REAL NOT NULL DEFAULT 0, '
          'discount REAL NOT NULL DEFAULT 0, total REAL NOT NULL DEFAULT 0, frozen_days INTEGER NOT NULL DEFAULT 0, '
          'note TEXT, status TEXT NOT NULL DEFAULT \'active\', $_sync)',
      'CREATE TABLE IF NOT EXISTS payments (id TEXT PRIMARY KEY, member_id TEXT NOT NULL, membership_id TEXT, '
          'amount REAL NOT NULL DEFAULT 0, method TEXT, paid_on TEXT NOT NULL, receipt_no TEXT, note TEXT, '
          'received_by TEXT, kind TEXT NOT NULL DEFAULT \'payment\', ref_id TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS attendance (id TEXT PRIMARY KEY, member_id TEXT NOT NULL, date TEXT NOT NULL, '
          'check_in INTEGER, check_out INTEGER, by_user TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS expenses (id TEXT PRIMARY KEY, category TEXT NOT NULL, amount REAL NOT NULL DEFAULT 0, '
          'date TEXT NOT NULL, note TEXT, paid_to TEXT, method TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS measurements (id TEXT PRIMARY KEY, member_id TEXT NOT NULL, date TEXT NOT NULL, '
          'weight REAL, body_fat REAL, chest REAL, waist REAL, arms REAL, thigh REAL, note TEXT, $_sync)',
      // ---- Counter / shop (v2) ----
      'CREATE TABLE IF NOT EXISTS products (id TEXT PRIMARY KEY, name TEXT NOT NULL, category TEXT, '
          'kind TEXT NOT NULL DEFAULT \'item\', barcode TEXT, price REAL NOT NULL DEFAULT 0, cost REAL NOT NULL DEFAULT 0, '
          'low_stock REAL NOT NULL DEFAULT 0, serving_name TEXT, servings_per_unit REAL NOT NULL DEFAULT 0, '
          'serving_price REAL NOT NULL DEFAULT 0, parts TEXT, active INTEGER NOT NULL DEFAULT 1, notes TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS stock_moves (id TEXT PRIMARY KEY, product_id TEXT NOT NULL, qty REAL NOT NULL DEFAULT 0, '
          'kind TEXT NOT NULL, ref_id TEXT, date TEXT NOT NULL, cost REAL NOT NULL DEFAULT 0, expiry TEXT, supplier TEXT, '
          'note TEXT, supplier_id TEXT, paid REAL, method TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS sales (id TEXT PRIMARY KEY, member_id TEXT, customer_name TEXT, date TEXT NOT NULL, '
          'subtotal REAL NOT NULL DEFAULT 0, discount REAL NOT NULL DEFAULT 0, total REAL NOT NULL DEFAULT 0, '
          'paid REAL NOT NULL DEFAULT 0, method TEXT, receipt_no TEXT, note TEXT, by_user TEXT, '
          'status TEXT NOT NULL DEFAULT \'done\', kind TEXT NOT NULL DEFAULT \'sale\', ref_id TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS sale_items (id TEXT PRIMARY KEY, sale_id TEXT NOT NULL, product_id TEXT, name TEXT, '
          'qty REAL NOT NULL DEFAULT 0, unit TEXT, price REAL NOT NULL DEFAULT 0, cost REAL NOT NULL DEFAULT 0, '
          'total REAL NOT NULL DEFAULT 0, ref_id TEXT, uncosted_qty REAL NOT NULL DEFAULT 0, $_sync)',
      // ---- Enquiries (leads) + member workout / diet plans (v3) ----
      'CREATE TABLE IF NOT EXISTS enquiries (id TEXT PRIMARY KEY, name TEXT NOT NULL, phone TEXT, gender TEXT, '
          'interest TEXT, source TEXT, note TEXT, follow_up TEXT, status TEXT NOT NULL DEFAULT \'new\', member_id TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS member_notes (id TEXT PRIMARY KEY, member_id TEXT NOT NULL, kind TEXT NOT NULL, '
          'title TEXT, body TEXT, date TEXT, $_sync)',
      // ---- Audit log (v4): kaun, kab, kya — sirf naya likha jata hai, kabhi badla / mitaya nahi ----
      'CREATE TABLE IF NOT EXISTS audit_log (id TEXT PRIMARY KEY, at INTEGER NOT NULL DEFAULT 0, user TEXT, role TEXT, '
          'device TEXT, action TEXT NOT NULL, entity TEXT, entity_id TEXT, summary TEXT, amount REAL NOT NULL DEFAULT 0, $_sync)',
      'CREATE INDEX IF NOT EXISTS ix_audit_at ON audit_log(at)',
      // ---- Cash book (v5): opening balance, owner ka paisa daalna / nikaalna ----
      'CREATE TABLE IF NOT EXISTS cash_book (id TEXT PRIMARY KEY, date TEXT NOT NULL, kind TEXT NOT NULL, '
          'amount REAL NOT NULL DEFAULT 0, method TEXT, note TEXT, by_user TEXT, $_sync)',
      'CREATE INDEX IF NOT EXISTS ix_cash_date ON cash_book(date)',
      // ---- Suppliers (v6): udhaar par khareed, supplier ko payment ----
      'CREATE TABLE IF NOT EXISTS suppliers (id TEXT PRIMARY KEY, name TEXT NOT NULL, phone TEXT, note TEXT, '
          'active INTEGER NOT NULL DEFAULT 1, $_sync)',
      'CREATE TABLE IF NOT EXISTS supplier_payments (id TEXT PRIMARY KEY, supplier_id TEXT NOT NULL, date TEXT NOT NULL, '
          'amount REAL NOT NULL DEFAULT 0, method TEXT, note TEXT, by_user TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS member_migration_batches (id TEXT PRIMARY KEY, batch_id TEXT NOT NULL UNIQUE, imported_members INTEGER NOT NULL DEFAULT 0, imported_plans INTEGER NOT NULL DEFAULT 0, imported_memberships INTEGER NOT NULL DEFAULT 0, imported_payments INTEGER NOT NULL DEFAULT 0, created_by TEXT, $_sync)',
      'CREATE TABLE IF NOT EXISTS opening_balances (id TEXT PRIMARY KEY, batch_id TEXT NOT NULL, line_key TEXT NOT NULL, '
          'entity_type TEXT NOT NULL, entity_id TEXT, date TEXT NOT NULL, amount REAL NOT NULL DEFAULT 0, '
          'qty REAL NOT NULL DEFAULT 0, unit_cost REAL NOT NULL DEFAULT 0, method TEXT, note TEXT, $_sync)',
      'CREATE UNIQUE INDEX IF NOT EXISTS ux_opening_batch_line ON opening_balances(batch_id, line_key)',
      'CREATE INDEX IF NOT EXISTS ix_opening_entity_date ON opening_balances(entity_type, entity_id, date)',
      'CREATE INDEX IF NOT EXISTS ix_moves_supplier ON stock_moves(supplier_id)',
      'CREATE INDEX IF NOT EXISTS ix_spay_supplier ON supplier_payments(supplier_id, date)',
      'CREATE INDEX IF NOT EXISTS ix_sales_ref ON sales(ref_id)',
      'CREATE INDEX IF NOT EXISTS ix_items_ref ON sale_items(ref_id)',
      'CREATE INDEX IF NOT EXISTS ix_pay_ref ON payments(ref_id)',
      'CREATE INDEX IF NOT EXISTS ix_enq_follow ON enquiries(status, follow_up)',
      'CREATE INDEX IF NOT EXISTS ix_notes_member ON member_notes(member_id)',
      'CREATE INDEX IF NOT EXISTS ix_moves_product ON stock_moves(product_id)',
      'CREATE INDEX IF NOT EXISTS ix_moves_ref ON stock_moves(ref_id)',
      'CREATE INDEX IF NOT EXISTS ix_sales_date ON sales(date)',
      'CREATE INDEX IF NOT EXISTS ix_sales_member ON sales(member_id)',
      'CREATE INDEX IF NOT EXISTS ix_items_sale ON sale_items(sale_id)',
      'CREATE INDEX IF NOT EXISTS ix_ms_member ON memberships(member_id, end_date)',
      'CREATE INDEX IF NOT EXISTS ix_pay_member ON payments(member_id)',
      'CREATE INDEX IF NOT EXISTS ix_pay_date ON payments(paid_on)',
      'CREATE INDEX IF NOT EXISTS ix_att_member ON attendance(member_id, date)',
      'CREATE INDEX IF NOT EXISTS ix_att_date ON attendance(date)',
      'CREATE INDEX IF NOT EXISTS ix_exp_date ON expenses(date)',
      'CREATE INDEX IF NOT EXISTS ix_meas_member ON measurements(member_id, date)',
      'CREATE INDEX IF NOT EXISTS ix_members_code ON members(code)',
    ];
    for (final s in stmts) {
      await db.execute(s);
    }
    for (final t in syncTables) {
      await db.execute('CREATE INDEX IF NOT EXISTS ix_${t}_dirty ON $t(dirty)');
    }
  }

  /// Table ke column names (cloud se aaye anjaan fields chhorne ke liye).
  Future<Set<String>> columnsOf(String table) async {
    final cached = _columns[table];
    if (cached != null) return cached;
    final db = await database;
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    final set = rows.map((r) => (r['name'] ?? '').toString()).where((e) => e.isNotEmpty).toSet();
    _columns[table] = set;
    return set;
  }

  static int nowMs() => DateTime.now().millisecondsSinceEpoch;

  void notifyChanged({bool local = true}) {
    changes.value++;
    if (local) onLocalWrite?.call();
  }

  /// First-run setup is allowed only while the database has no account yet.
  /// After the first account exists, all writes require an authenticated role.
  Future<void> _authorizeWrite(String table, String operation, Map<String, Object?> values) async {
    if (!Session.isLoggedIn) {
      final db = await database;
      final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM users WHERE deleted = 0')) ?? 0;
      final bootstrapTable = table == 'settings' || table == 'plans' || table == 'users';
      final bootstrapAdmin = table != 'users' || (values['role'] ?? '') == 'admin';
      if (count == 0 && bootstrapTable && bootstrapAdmin) return;
    }
    Perm.authorizeWrite(table, operation, values);
  }

  /// Nayi row. [values] mein `id` ho to wahi (warna naya UUID). Wapas: id.
  Future<String> insert(String table, Map<String, Object?> values) async {
    await _authorizeWrite(table, 'insert', values);
    final db = await database;
    final now = nowMs();
    final row = Map<String, Object?>.from(values);
    final given = row['id'];
    final id = (given is String && given.isNotEmpty) ? given : newId();
    row['id'] = id;
    row['created_at'] = now;
    row['updated_at'] = now;
    row['deleted'] = 0;
    row['dirty'] = 1;
    await db.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
    notifyChanged();
    return id;
  }

  /// Kai nayi rows EK transaction mein (sale + items + stock: ya sab save, ya kuch nahi). Wapas: ids.
  Future<List<String>> insertAll(List<(String, Map<String, Object?>)> rows) async {
    for (final (table, values) in rows) {
      await _authorizeWrite(table, 'insert', values);
    }
    final db = await database;
    final now = nowMs();
    final ids = <String>[];
    await db.transaction((txn) async {
      for (final (table, values) in rows) {
        final row = Map<String, Object?>.from(values);
        final given = row['id'];
        final id = (given is String && given.isNotEmpty) ? given : newId();
        row['id'] = id;
        row['created_at'] = now;
        row['updated_at'] = now;
        row['deleted'] = 0;
        row['dirty'] = 1;
        await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
        ids.add(id);
      }
    });
    notifyChanged();
    return ids;
  }

  /// Kai kaam EK transaction mein, jaanch samait (maslan refund: "kitna baqi" dekho + entry + fee kam). Do kaam
  /// ek saath (do button / double tap) aayen to SQLite inhein ek ke baad ek chalata hai — dono purani ginti par
  /// faisla nahi kar sakte. Ghalti par kuch bhi save nahi hota.
  Future<T> atomic<T>(Future<T> Function(GymTx tx) body) async {
    final db = await database;
    final r = await db.transaction((txn) => body(GymTx(txn)));
    notifyChanged();
    return r;
  }

  /// Maujooda row ke kuch fields badlo.
  Future<void> update(String table, String id, Map<String, Object?> values) async {
    await _authorizeWrite(table, 'update', values);
    final db = await database;
    final row = Map<String, Object?>.from(values)
      ..remove('id')
      ..remove('created_at');
    row['updated_at'] = nowMs();
    row['dirty'] = 1;
    await db.update(table, row, where: 'id = ?', whereArgs: [id]);
    notifyChanged();
  }

  /// Delete = `deleted = 1` (row cloud par bhi "mitayi gayi" ke taur par jati hai).
  Future<void> softDelete(String table, String id) => update(table, id, {'deleted': 1});

  Future<Map<String, Object?>?> byId(String table, String id) async {
    final db = await database;
    final rows = await db.query(table, where: 'id = ? AND deleted = 0', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, Object?>>> rows(String sql, [List<Object?> args = const []]) async {
    final db = await database;
    return db.rawQuery(sql, args);
  }

  Future<double> sum(String sql, [List<Object?> args = const []]) async {
    final r = await rows(sql, args);
    if (r.isEmpty) return 0;
    final v = r.first.values.first;
    return v is num ? v.toDouble() : 0;
  }

  Future<int> count(String sql, [List<Object?> args = const []]) async {
    final r = await rows(sql, args);
    if (r.isEmpty) return 0;
    final v = r.first.values.first;
    return v is num ? v.toInt() : 0;
  }
}

/// Map se mehfooz parhne ke helpers (DB / cloud dono ke liye).
String mStr(Map<String, Object?> m, String k) => (m[k] ?? '').toString();
String? mStrN(Map<String, Object?> m, String k) {
  final v = m[k];
  if (v == null) return null;
  final s = v.toString();
  return s.isEmpty ? null : s;
}

double mDbl(Map<String, Object?> m, String k) {
  final v = m[k];
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}') ?? 0;
}

int mInt(Map<String, Object?> m, String k) {
  final v = m[k];
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? 0;
}

int? mIntN(Map<String, Object?> m, String k) {
  final v = m[k];
  if (v == null) return null;
  if (v is num) return v.toInt();
  return int.tryParse('$v');
}

bool mBool(Map<String, Object?> m, String k) => mInt(m, k) != 0;


/// [GymDb.atomic] ke andar ke kaam.
class GymTx {
  GymTx(this.txn);
  final Transaction txn;

  Future<String> insert(String table, Map<String, Object?> values) async {
    Perm.authorizeWrite(table, 'insert', values);
    final now = GymDb.nowMs();
    final row = Map<String, Object?>.from(values);
    final given = row['id'];
    final id = (given is String && given.isNotEmpty) ? given : GymDb.newId();
    row['id'] = id;
    row['created_at'] = now;
    row['updated_at'] = now;
    row['deleted'] = 0;
    row['dirty'] = 1;
    await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
    return id;
  }

  Future<void> update(String table, String id, Map<String, Object?> values) async {
    Perm.authorizeWrite(table, 'update', values);
    final row = Map<String, Object?>.from(values)
      ..remove('id')
      ..remove('created_at');
    row['updated_at'] = GymDb.nowMs();
    row['dirty'] = 1;
    await txn.update(table, row, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, Object?>>> rows(String sql, [List<Object?> args = const []]) => txn.rawQuery(sql, args);

  Future<double> sum(String sql, [List<Object?> args = const []]) async {
    final r = await txn.rawQuery(sql, args);
    if (r.isEmpty) return 0;
    final v = r.first.values.first;
    return v is num ? v.toDouble() : 0;
  }

}
