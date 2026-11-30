import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/gym_db.dart';
import 'zk_client.dart';

/// Biometric (ZKTeco) machine ki settings — sirf is device par (jo machine wale network par hai).
class BioSettings {
  final String ip;
  final int port;
  final int password;
  final bool auto;
  final int everyMin;
  const BioSettings({this.ip = '', this.port = 4370, this.password = 0, this.auto = false, this.everyMin = 5});

  bool get configured => ip.trim().isNotEmpty;
}

class BioResult {
  final int punches; // machine / file mein kul
  final int used; // jo kisi member se mile
  final int members; // kitne members ki haazri lagi / theek hui
  final Map<String, int> unknown; // machine ID -> kitni dafa (koi member nahi mila)
  final List<String> expiredNames; // aaj aaye magar membership khatam
  const BioResult({this.punches = 0, this.used = 0, this.members = 0, this.unknown = const {}, this.expiredNames = const []});
}

/// Punch ko member se milana: pehle member ka `bio_id`, warna member code ka number (GM-0012 -> "12").
String? bioKeyFromCode(String code) {
  final d = code.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.isEmpty) return null;
  final n = int.tryParse(d);
  return n == null ? null : '$n';
}

/// Machine ID ko ek jaisa karo ("0012" -> "12").
String bioNorm(String id) {
  final t = id.trim();
  final n = int.tryParse(t);
  return n == null ? t.toUpperCase() : '$n';
}

/// USB se nikli file (`1_attlog.dat`, `.txt`, `.csv`) -> punches. Har line: User ID … yyyy-MM-dd HH:mm[:ss] …
List<ZkPunch> parseAttLogText(String text) {
  final out = <ZkPunch>[];
  final dt = RegExp(r'(\d{4})[-/](\d{1,2})[-/](\d{1,2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?');
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final m = dt.firstMatch(line);
    if (m == null) continue;
    final before = line.substring(0, m.start).trim();
    final parts = before.split(RegExp(r'[\s,;\t]+')).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) continue;
    // Pehla number wala hissa = User ID (kuch files mein pehle "No." column hota hai: aakhri number lo).
    final nums = parts.where((p) => RegExp(r'^\d+$').hasMatch(p)).toList();
    final id = nums.isNotEmpty ? nums.last : parts.first;
    int g(int i) => int.parse(m.group(i) ?? '0');
    try {
      out.add(ZkPunch(id, DateTime(g(1), g(2), g(3), g(4), g(5), m.group(6) == null ? 0 : g(6))));
    } catch (_) {}
  }
  return out;
}

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Ek member ke ek din ke punches -> (check_in, check_out ya null). Pehla punch = andar, aakhri (10 min baad) = bahar.
(int, int?) dayInOut(List<DateTime> punches, {int? existingIn, int? existingOut}) {
  final ms = punches.map((e) => e.millisecondsSinceEpoch).toList()..sort();
  var inn = ms.first;
  if (existingIn != null && existingIn > 0 && existingIn < inn) inn = existingIn;
  int? out = existingOut;
  final last = ms.last;
  if (last - inn >= 10 * 60 * 1000 && (out == null || last > out)) out = last;
  return (inn, out);
}

class BiometricService {
  BiometricService._();
  static final BiometricService instance = BiometricService._();

  static const _kIp = 'bio_ip', _kPort = 'bio_port', _kPass = 'bio_pass', _kAuto = 'bio_auto', _kEvery = 'bio_every';
  static const _kLast = 'bio_last_ms', _kUnknown = 'bio_unknown', _kLastRun = 'bio_last_run';

  final ValueNotifier<String> status = ValueNotifier<String>('');
  Timer? _timer;
  bool _busy = false;
  bool get busy => _busy;

  static Future<BioSettings> settings() async {
    final p = await SharedPreferences.getInstance();
    return BioSettings(
      ip: p.getString(_kIp) ?? '',
      port: p.getInt(_kPort) ?? 4370,
      password: p.getInt(_kPass) ?? 0,
      auto: p.getBool(_kAuto) ?? false,
      everyMin: (p.getInt(_kEvery) ?? 5).clamp(1, 120),
    );
  }

  static Future<void> saveSettings(BioSettings s) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kIp, s.ip.trim());
    await p.setInt(_kPort, s.port);
    await p.setInt(_kPass, s.password);
    await p.setBool(_kAuto, s.auto);
    await p.setInt(_kEvery, s.everyMin);
    instance.start();
  }

  static Future<Map<String, int>> unknownIds() async {
    final p = await SharedPreferences.getInstance();
    try {
      final m = jsonDecode(p.getString(_kUnknown) ?? '{}') as Map;
      return m.map((k, v) => MapEntry('$k', (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  static Future<DateTime?> lastRun() async {
    final v = (await SharedPreferences.getInstance()).getInt(_kLastRun);
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  /// App khulne par / settings badalne par: auto pull ka timer.
  void start() {
    _timer?.cancel();
    _timer = null;
    settings().then((s) {
      if (!s.configured || !s.auto) return;
      _timer = Timer.periodic(Duration(minutes: s.everyMin), (_) => pullNow(silent: true));
      pullNow(silent: true);
    });
  }

  ZkClient _client(BioSettings s) => ZkClient(s.ip.trim(), port: s.port, password: s.password);

  /// Machine se baat ho rahi hai? Wapas: machine ka haal (users / records / waqt).
  Future<String> test() async {
    final s = await settings();
    if (!s.configured) throw const ZkException('Enter the machine IP first');
    final c = _client(s);
    try {
      await c.connect();
      final i = await c.info();
      final t = await c.getTime();
      return 'Connected ✓  users ${i.users} · fingers ${i.fingers} · records ${i.records}'
          '${i.faces > 0 ? ' · faces ${i.faces}' : ''}${t == null ? '' : ' · machine time ${t.toString().substring(0, 16)}'}';
    } finally {
      await c.close();
    }
  }

  /// Machine se nayi haazri app mein. [silent] = auto (ghalti par sirf status).
  Future<BioResult?> pullNow({bool silent = false}) async {
    if (_busy) return null;
    final s = await settings();
    if (!s.configured) {
      if (!silent) throw const ZkException('Enter the machine IP first');
      return null;
    }
    _busy = true;
    status.value = 'Reading machine…';
    final c = _client(s);
    try {
      await c.connect();
      List<ZkPunch> punches;
      try {
        await c.disable();
      } catch (_) {}
      try {
        punches = await c.attendance();
      } finally {
        try {
          await c.enable();
        } catch (_) {}
      }
      final p = await SharedPreferences.getInstance();
      final last = p.getInt(_kLast) ?? 0;
      // 1 ghanta peeche se (machine / phone ki ghadi ka farq) — dobara lagana mehfooz hai (merge).
      final fresh = punches.where((e) => e.time.millisecondsSinceEpoch > last - 3600 * 1000).toList();
      final r = await importPunches(fresh);
      if (punches.isNotEmpty) {
        final maxMs = punches.map((e) => e.time.millisecondsSinceEpoch).reduce((a, b) => a > b ? a : b);
        if (maxMs > last) await p.setInt(_kLast, maxMs);
      }
      await p.setInt(_kLastRun, DateTime.now().millisecondsSinceEpoch);
      status.value = 'Last read ${_hm(DateTime.now())}: ${r.used} punches, ${r.members} members'
          '${r.unknown.isEmpty ? '' : ' · ${r.unknown.length} unknown IDs'}';
      return r;
    } catch (e) {
      status.value = 'Machine: $e';
      if (!silent) rethrow;
      return null;
    } finally {
      await c.close();
      _busy = false;
    }
  }

  /// USB file se.
  Future<BioResult> importFile(File f) async {
    final bytes = await f.readAsBytes();
    String text;
    try {
      text = utf8.decode(bytes);
    } catch (_) {
      text = latin1.decode(bytes);
    }
    final punches = parseAttLogText(text);
    if (punches.isEmpty) throw const ZkException('No attendance lines found in this file (expected: ID  yyyy-mm-dd hh:mm:ss)');
    return importPunches(punches);
  }

  /// Punches ko attendance mein (member + din: pehla = andar, aakhri = bahar). Dobara chalana mehfooz.
  Future<BioResult> importPunches(List<ZkPunch> punches) async {
    final db = GymDb.instance;
    final map = <String, String>{}; // bio key -> member id
    final names = <String, String>{};
    final rows = await db.rows('SELECT id, code, name, bio_id FROM members WHERE deleted = 0');
    for (final r in rows) {
      final k = bioKeyFromCode(mStr(r, 'code'));
      if (k != null) map.putIfAbsent(k, () => mStr(r, 'id'));
      names[mStr(r, 'id')] = mStr(r, 'name');
    }
    for (final r in rows) {
      final b = mStr(r, 'bio_id');
      if (b.isNotEmpty) map[bioNorm(b)] = mStr(r, 'id'); // khud diya hua ID sab se upar
    }

    final groups = <(String, String), List<DateTime>>{};
    final unknown = <String, int>{};
    var used = 0;
    for (final pu in punches) {
      final key = bioNorm(pu.userId);
      final mid = map[key];
      if (mid == null) {
        unknown[key] = (unknown[key] ?? 0) + 1;
        continue;
      }
      used++;
      groups.putIfAbsent((mid, _ymd(pu.time)), () => []).add(pu.time);
    }

    var changed = 0;
    final today = _ymd(DateTime.now());
    final todayMembers = <String>{};
    await db.atomic((tx) async {
      for (final e in groups.entries) {
        final (mid, date) = e.key;
        if (date == today) todayMembers.add(mid);
        final ex = await tx.rows(
            'SELECT id, check_in, check_out FROM attendance WHERE member_id = ? AND date = ? AND deleted = 0 ORDER BY check_in LIMIT 1',
            [mid, date]);
        if (ex.isEmpty) {
          final (inn, out) = dayInOut(e.value);
          await tx.insert('attendance', {'member_id': mid, 'date': date, 'check_in': inn, 'check_out': out, 'by_user': 'biometric'});
          changed++;
        } else {
          final oldIn = ex.first['check_in'] is num ? (ex.first['check_in'] as num).toInt() : null;
          final oldOut = ex.first['check_out'] is num ? (ex.first['check_out'] as num).toInt() : null;
          final (inn, out) = dayInOut(e.value, existingIn: oldIn, existingOut: oldOut);
          if (inn != oldIn || out != oldOut) {
            await tx.update('attendance', mStr(ex.first, 'id'), {'check_in': inn, 'check_out': out});
            changed++;
          }
        }
      }
    });

    // Aaj aaye magar membership khatam — reception ko batao.
    final expired = <String>[];
    for (final mid in todayMembers) {
      final end = await db.rows(
          "SELECT MAX(end_date) AS e FROM memberships WHERE member_id = ? AND deleted = 0 AND status != 'cancelled' AND kind != 'admission'", [mid]);
      final e = end.isEmpty ? '' : mStr(end.first, 'e');
      if (e.isEmpty || e.compareTo(today) < 0) expired.add(names[mid] ?? mid);
    }

    final p = await SharedPreferences.getInstance();
    final keep = await unknownIds();
    unknown.forEach((k, v) => keep[k] = (keep[k] ?? 0) + v);
    // jo ab kisi member se jur gaye, unhein list se hatao
    keep.removeWhere((k, _) => map.containsKey(k));
    await p.setString(_kUnknown, jsonEncode(keep));

    return BioResult(punches: punches.length, used: used, members: changed, unknown: unknown, expiredNames: expired);
  }

  /// Machine ka ID kisi member ko do (unknown list se).
  static Future<void> assign(String machineId, String memberId) async {
    await GymDb.instance.update('members', memberId, {'bio_id': bioNorm(machineId)});
    final p = await SharedPreferences.getInstance();
    final keep = await unknownIds();
    keep.remove(bioNorm(machineId));
    await p.setString(_kUnknown, jsonEncode(keep));
  }

  /// Machine ki ghadi phone / PC ke waqt par.
  Future<void> syncClock() async {
    final s = await settings();
    final c = _client(s);
    try {
      await c.connect();
      await c.setTime(DateTime.now());
      try {
        await c.refresh();
      } catch (_) {}
    } finally {
      await c.close();
    }
  }

  /// Active members machine par (naam + ID) — phir machine par sirf fingerprint / face lagana hai.
  /// Wapas: kitne naye bheje.
  Future<int> pushMembers() async {
    final s = await settings();
    final c = _client(s);
    try {
      await c.connect();
      try {
        await c.disable();
      } catch (_) {}
      try {
        final (existing, size) = await c.users();
        final have = existing.map((u) => bioNorm(u.userId)).toSet();
        var nextUid = existing.fold<int>(0, (a, u) => u.uid > a ? u.uid : a) + 1;
        final rows = await GymDb.instance.rows("SELECT code, name, bio_id FROM members WHERE deleted = 0 AND status = 'active'");
        var sent = 0;
        for (final r in rows) {
          final b = mStr(r, 'bio_id');
          final key = b.isNotEmpty ? bioNorm(b) : bioKeyFromCode(mStr(r, 'code'));
          if (key == null || have.contains(key) || int.tryParse(key) == null) continue;
          if (nextUid > 65000) break;
          await c.setUser(uid: nextUid, userId: key, name: mStr(r, 'name'), size: size);
          have.add(key);
          nextUid++;
          sent++;
        }
        if (sent > 0) await c.refresh();
        return sent;
      } finally {
        try {
          await c.enable();
        } catch (_) {}
      }
    } finally {
      await c.close();
    }
  }

  /// Member ka machine ID: khud diya hua `bio_id`, warna member code ka number (GM-0012 -> 12).
  static Future<String?> machineIdOf(String memberId) async {
    final r = await GymDb.instance.byId('members', memberId);
    if (r == null) return null;
    final b = mStr(r, 'bio_id');
    return b.isNotEmpty ? bioNorm(b) : bioKeyFromCode(mStr(r, 'code'));
  }

  /// Member ko khas machine ID dena (sirf number). Kisi aur member ke paas yahi ID ho to ghalti.
  static Future<void> setMachineId(String memberId, String id) async {
    final key = bioNorm(id);
    if (int.tryParse(key) == null || int.parse(key) <= 0) throw ArgumentError('Machine ID must be a number, e.g. 12');
    final rows = await GymDb.instance.rows('SELECT id, code, bio_id FROM members WHERE deleted = 0 AND id != ?', [memberId]);
    for (final r in rows) {
      final b = mStr(r, 'bio_id');
      final other = b.isNotEmpty ? bioNorm(b) : bioKeyFromCode(mStr(r, 'code'));
      if (other == key) throw ArgumentError('Machine ID $key already belongs to member ${mStr(r, 'code')}');
    }
    await assign(key, memberId);
  }

  /// Ek member machine mein bhejo (naam + ID). Phir machine par usi ID par finger / face lagayein.
  /// Wapas: true = naya bheja, false = machine mein pehle se tha.
  Future<bool> pushMember(String memberId) async {
    final s = await settings();
    if (!s.configured) throw const ZkException('Set the machine IP first (More → Biometric Machine)');
    final r = await GymDb.instance.byId('members', memberId);
    if (r == null) throw ArgumentError('Member not found');
    final key = await machineIdOf(memberId);
    if (key == null || int.tryParse(key) == null) throw ArgumentError('Give this member a number Machine ID first');
    final c = _client(s);
    try {
      await c.connect();
      try {
        await c.disable();
      } catch (_) {}
      try {
        final (existing, size) = await c.users();
        if (existing.any((u) => bioNorm(u.userId) == key)) return false;
        final nextUid = existing.fold<int>(0, (a, u) => u.uid > a ? u.uid : a) + 1;
        if (nextUid > 65000) throw const ZkException('Machine user list is full');
        await c.setUser(uid: nextUid, userId: key, name: mStr(r, 'name'), size: size);
        await c.refresh();
        return true;
      } finally {
        try {
          await c.enable();
        } catch (_) {}
      }
    } finally {
      await c.close();
    }
  }

  static String _hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
