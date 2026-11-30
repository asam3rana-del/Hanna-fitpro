import 'dart:async';
import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' as sql;

import '../db/gym_db.dart';
import '../db/user_repository.dart';
import '../services/audit.dart';
import '../services/photo_service.dart';
import '../utils/loc.dart';
import 'clock_check.dart';
import 'cloud_config_store.dart';
import 'firestore_rest.dart';

/// Sync ki haalat (Settings > Cloud Sync aur header ka chhota sa nishan).
@immutable
class SyncStatus {
  final bool running;
  final bool ok;
  final String message;
  final int lastOkMs;

  const SyncStatus({this.running = false, this.ok = true, this.message = '', this.lastOkMs = 0});

  SyncStatus copyWith({bool? running, bool? ok, String? message, int? lastOkMs}) => SyncStatus(
        running: running ?? this.running,
        ok: ok ?? this.ok,
        message: message ?? this.message,
        lastOkMs: lastOkMs ?? this.lastOkMs,
      );
}

/// Online sync — mobile aur PC, ek gym ke kai devices.
///
/// Firestore mein: `gyms/<GYM-CODE>/<table>/<row id>`. Har row ke saath `server_at` (server ka waqt):
///  * PUSH: `dirty = 1` wali rows (400 ki batch) upar; kamyabi par `dirty = 0`.
///  * PULL: har table se sirf wo docs jin ka `server_at` pichhli pull ke baad ka hai (device ki ghari
///    ghalat ho tab bhi kuch miss nahi hota). Takrao: jis ka `updated_at` naya, wahi jeetta hai.
///  * Delete: row `deleted = 1` ke saath jati hai — doosre devices par bhi chhup jati hai.
/// Internet na ho to app poori tarah offline chalti hai; net aate hi sab khud sync.
///
/// PC (Windows) par Firebase ka C++ SDK NAHI — [FirestoreRest] (Hanna Installment wala hal: SDK sync ke dauran
/// app gira deta tha). Mobile par Firebase SDK. Dono ek hi documents likhte / parhte hain.
class GymSync {
  GymSync._();
  static final GymSync instance = GymSync._();

  static const _kCode = 'sync_gym_code';
  static const _kLastOk = 'sync_last_ok';
  static const _pushBatch = 400;
  static const _pullPage = 300;

  final ValueNotifier<SyncStatus> status = ValueNotifier<SyncStatus>(const SyncStatus());

  bool _running = false;
  bool _again = false;
  Timer? _debounce;
  Timer? _periodic;

  // ---------------- config ----------------

  /// Gym code = cloud par is gym ka folder. Har device par BILKUL ek jaisa likhein.
  static Future<String> gymCode() async {
    final p = await SharedPreferences.getInstance();
    return (p.getString(_kCode) ?? '').trim();
  }

  static String cleanCode(String raw) => raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9_-]'), '');

  static Future<void> setGymCode(String code) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kCode, cleanCode(code));
  }

  static Future<bool> isConfigured() async =>
      (await gymCode()).isNotEmpty && await CloudConfigStore.isConfigured();

  // ---------------- triggers ----------------

  /// main() se: har 3 minute, local tabdeeli ke 6 second baad, aur internet wapas aane par.
  Future<void> start() async {
    final p = await SharedPreferences.getInstance();
    status.value = status.value.copyWith(lastOkMs: p.getInt(_kLastOk) ?? 0);
    GymDb.onLocalWrite = schedule;
    _periodic?.cancel();
    _periodic = Timer.periodic(const Duration(minutes: 3), (_) => syncNow());
    Timer(const Duration(seconds: 4), () => syncNow());
  }

  void schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 6), () => syncNow());
  }

  // ---------------- sync ----------------

  /// Wapas: user ke liye ek line ka natija.
  Future<String> syncNow() async {
    if (_running) {
      _again = true;
      return Loc.t('Sync already running…', 'سنک پہلے سے چل رہا ہے…');
    }
    final code = await gymCode();
    if (code.isEmpty || !await CloudConfigStore.isConfigured()) {
      final m = Loc.t('Cloud sync is not set up (works offline)', 'کلاؤڈ سنک سیٹ نہیں (آف لائن چل رہا ہے)');
      status.value = status.value.copyWith(running: false, ok: true, message: m);
      return m;
    }
    try {
      final c = await Connectivity().checkConnectivity();
      if (c.every((e) => e == ConnectivityResult.none)) {
        final m = Loc.t('Offline — will sync when internet is back', 'آف لائن — انٹرنیٹ آنے پر سنک ہو گا');
        status.value = status.value.copyWith(running: false, ok: true, message: m);
        return m;
      }
    } catch (_) {}

    _running = true;
    status.value = status.value.copyWith(running: true, message: Loc.t('Syncing…', 'سنک ہو رہا ہے…'));
    try {
      // Ghadi bahut ghalat ho to sync roko (warna "kaun sa record naya" ka faisla ulat jata hai).
      final clock = await ClockCheck.problem();
      if (clock != null) {
        status.value = status.value.copyWith(running: false, ok: false, message: clock);
        return clock;
      }
      await _repullOnceForCursorFix();
      final cloud = await _cloud(code);
      // Hifazat: sirf Firebase Console mein add devices hi is gym ka data parh / likh sakte hain (rules).
      final memberErr = await _checkMember(cloud, code);
      if (memberErr != null) {
        status.value = status.value.copyWith(running: false, ok: false, message: memberErr);
        return memberErr;
      }

      var pushed = 0;
      for (final t in GymDb.syncTables) {
        pushed += await _push(cloud, t);
      }
      var pulled = 0;
      var membersPulled = 0;
      for (final t in GymDb.syncTables) {
        final n = await _pull(cloud, code, t);
        pulled += n;
        if (t == 'members') membersPulled = n;
      }
      // Doosre device ne member ki tasveer badli ho to purani cache na dikhe.
      if (membersPulled > 0) PhotoService.clearAll();
      if (pulled > 0) {
        await GymSettings.load();
        GymDb.instance.notifyChanged(local: false);
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final p = await SharedPreferences.getInstance();
      await p.setInt(_kLastOk, now);
      final m = Loc.t('Synced ✓  (sent $pushed, received $pulled)', 'سنک مکمل ✓  (بھیجے $pushed، ملے $pulled)');
      status.value = SyncStatus(running: false, ok: true, message: m, lastOkMs: now);
      return m;
    } catch (e) {
      var m = _explain(e);
      if (_isDenied(e)) m = notAddedMessage(await savedDeviceId());
      status.value = status.value.copyWith(running: false, ok: false, message: m);
      return m;
    } finally {
      _running = false;
      if (_again) {
        _again = false;
        schedule();
      }
    }
  }

  // ---------------- device approval (security) — Hanna Installment wala tareeqa ----------------
  //
  // Har device ka Firebase UID ("Device ID") owner Firebase Console mein add karta hai:
  //   gym_members/<Device ID>  { gym: "<GYM-CODE>", name: "...", owner: true (sirf malik ke device par) }
  // App khud yeh document nahi bana sakti (rules) — is liye API key / Gym Code kisi ke paas ho tab bhi
  // jab tak owner Console mein add na kare, us device ko kuch nahi milta. Hatana: Console se doc delete
  // (ya owner device app se).

  static const _kUid = 'sync_device_uid';

  /// Is device ki ID (Firebase UID) — Console mein yahi document ID likhni hai. Pehli sign-in se pehle khali.
  static Future<String> savedDeviceId() async => (await SharedPreferences.getInstance()).getString(_kUid) ?? '';

  /// Sign in kar ke Device ID lao (internet chahiye). Ghalti par StateError (wajah ke saath).
  Future<String> deviceId() async {
    final code = await gymCode();
    if (!await CloudConfigStore.isConfigured()) throw StateError('Paste the Firebase file first');
    final cloud = await _cloud(code.isEmpty ? 'NONE' : code);
    return cloud.uid;
  }

  static bool _isDenied(Object e) =>
      (e is FirebaseException && e.code == 'permission-denied') || (e is RestFirebaseException && e.code == 'permission-denied');

  static String notAddedMessage(String uid) => Loc.t(
      'This device is not added yet. Owner: Firebase Console > Firestore > gym_members > Add document — '
          'ID: $uid, field gym = your Gym Code. Then Sync again.',
      'یہ ڈیوائس ابھی شامل نہیں۔ مالک: Firebase Console > Firestore > gym_members > Add document — '
          'ID: $uid، field gym = آپ کا جم کوڈ۔ پھر دوبارہ سنک کریں۔');

  /// null = theek (ya purane rules — tables khud batayenge). Warna user ke liye wajah.
  Future<String?> _checkMember(_Cloud cloud, String code) async {
    try {
      final m = await cloud.getTop('gym_members/${cloud.uid}');
      if (m == null) return notAddedMessage(cloud.uid);
      final g = '${m['gym'] ?? ''}'.trim().toUpperCase();
      if (g != code) {
        return Loc.t('In Firebase this device is added to gym "$g", but the app has "$code". Make them the same.',
            'Firebase میں یہ ڈیوائس جم "$g" میں ہے، ایپ میں "$code" ہے۔ دونوں ایک جیسے کریں۔');
      }
      _isOwnerDevice = m['owner'] == true;
      return null;
    } catch (e) {
      if (_isDenied(e)) return null; // purane rules: gym_members parhne ki ijazat nahi — tables batayenge
      rethrow;
    }
  }

  bool _isOwnerDevice = false;

  /// Firebase Console mein is device par `owner: true` hai? (devices ki list / hatana sirf us par.)
  bool get isOwnerDevice => _isOwnerDevice;

  Future<(_Cloud, String)> _readyCloud() async {
    final code = await gymCode();
    if (code.isEmpty || !await CloudConfigStore.isConfigured()) throw StateError('Cloud sync is not set up');
    final cloud = await _cloud(code);
    final err = await _checkMember(cloud, code);
    if (err != null) throw StateError(err);
    return (cloud, code);
  }

  /// Is gym ke Console mein add devices.
  Future<List<CloudDevice>> devices() async {
    final (cloud, code) = await _readyCloud();
    final docs = await cloud.membersOf(code);
    return [
      for (final d in docs)
        CloudDevice(
          uid: d.id,
          name: '${d.data['name'] ?? ''}'.trim().isEmpty ? d.id : '${d.data['name']}',
          owner: d.data['owner'] == true,
          isThis: d.id == cloud.uid,
        ),
    ]..sort((a, b) => a.isThis ? -1 : (b.isThis ? 1 : a.name.compareTo(b.name)));
  }

  /// Owner device se kisi device ko sync se nikaalo (phone gum / staff chhor gaya).
  Future<void> removeDevice(CloudDevice d) async {
    final (cloud, _) = await _readyCloud();
    if (d.isThis) throw StateError('Cannot remove this device');
    if (!_isOwnerDevice) throw StateError('Only the owner device can remove devices (owner = true in Firebase)');
    await cloud.deleteTop('gym_members/${d.uid}');
    await Audit.log('device_remove', entity: 'gym_members', entityId: d.uid, summary: d.name);
  }

  /// PC = REST, mobile = Firebase SDK.
  static bool get usesRest => !kIsWeb && Platform.isWindows;

  Future<_Cloud> _cloud(String code) async {
    if (usesRest) {
      await FirestoreRest.instance.idToken().timeout(const Duration(seconds: 40));
      final uid = await FirestoreRest.instance.currentUid() ?? '';
      await _rememberUid(uid);
      return _RestCloud(code, uid);
    }
    final app = await CloudConfigStore.firebaseApp();
    if (app == null) throw StateError('Firebase project not set');
    final auth = FirebaseAuth.instanceFor(app: app);
    if (auth.currentUser == null) {
      await auth.signInAnonymously().timeout(const Duration(seconds: 25));
    }
    final uid = auth.currentUser!.uid;
    await _rememberUid(uid);
    final fs = FirebaseFirestore.instanceFor(app: app);
    return _SdkCloud(fs, fs.collection('gyms').doc(code), uid);
  }

  static Future<void> _rememberUid(String uid) async {
    if (uid.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    if (p.getString(_kUid) != uid) await p.setString(_kUid, uid);
  }

  /// Cloud Sync Setup badalne par (naya project): PC ka purana token bhool jao.
  static void forgetCloudLogin() => FirestoreRest.instance.forget();

  String _explain(Object e) {
    final code = e is FirebaseException ? e.code : (e is RestFirebaseException ? e.code : '');
    if (code == 'invalid-api-key' || code == 'no-project') {
      return Loc.t('Firebase settings are wrong — paste google-services.json again in Cloud sync setup.',
          'Firebase سیٹنگ غلط ہے — Cloud sync setup میں google-services.json دوبارہ ڈالیں۔');
    }
    if (code == 'permission-denied') {
      return Loc.t('Cloud refused (permission denied) — publish the Firestore rules from firebase/firestore.rules.',
          'کلاؤڈ نے انکار کیا — firebase/firestore.rules والے Rules شائع کریں۔');
    }
    if (code == 'operation-not-allowed' || code == 'admin-restricted-operation') {
      return Loc.t('Turn ON Anonymous sign-in in Firebase Console > Authentication.',
          'Firebase Console > Authentication میں Anonymous سائن اِن آن کریں۔');
    }
    if (e is TimeoutException || code == 'unavailable' || code == 'network-request-failed' || code == 'deadline-exceeded') {
      return Loc.t('Internet too slow — will retry automatically.', 'انٹرنیٹ سست ہے — خود دوبارہ کوشش ہو گی۔');
    }
    return Loc.t('Sync failed: $e', 'سنک ناکام: $e');
  }

  Future<int> _push(_Cloud cloud, String table) async {
    final db = await GymDb.instance.database;
    var total = 0;
    for (var round = 0; round < 100; round++) {
      final rows = await db.query(table, where: 'dirty = 1', limit: _pushBatch);
      if (rows.isEmpty) break;
      final docs = <String, Map<String, Object?>>{};
      final sent = <Map<String, Object?>>[];
      for (final r in rows) {
        final id = (r['id'] ?? '').toString();
        if (id.isEmpty) continue;
        if (table == 'settings' && localOnlySettings.contains(id)) {
          await db.update(table, {'dirty': 0}, where: 'id = ?', whereArgs: [id]);
          continue;
        }
        final data = <String, Object?>{};
        r.forEach((k, v) {
          if (k != 'dirty') data[k] = v;
        });
        docs[id] = data;
        sent.add(r);
      }
      if (sent.isNotEmpty) {
        await cloud.setAll(table, docs).timeout(const Duration(seconds: 90));
        for (final r in sent) {
          // Push ke dauran dobara badli ho to dirty rehne do (agli baar phir jayegi).
          await db.update(table, {'dirty': 0},
              where: 'id = ? AND updated_at = ?', whereArgs: [r['id'], r['updated_at']]);
        }
      }
      total += sent.length;
      if (rows.length < _pushBatch) break;
    }
    return total;
  }

  /// Pull ka cursor: (server_at, doc id). Sirf waqt par cursor rakhna ghalat tha — ek push batch (400 docs)
  /// ko server ek hi waqt deta hai, aur page 300 ka tha: baqi 100 "isi waqt ke baad" wali query mein kabhi na
  /// aate. Ab usi waqt ke andar doc id se aage barhte hain, koi doc nahi chhoota.
  Future<int> _pull(_Cloud cloud, String code, String table) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'sync_pull_${code}_$table';
    final idKey = 'sync_pull_id_${code}_$table';
    var since = prefs.getInt(key) ?? 0; // microseconds (server waqt)
    var lastId = prefs.getString(idKey) ?? '';
    final cols = await GymDb.instance.columnsOf(table);
    final db = await GymDb.instance.database;
    var applied = 0;
    for (var round = 0; round < 500; round++) {
      final docs = await cloud.pageAfter(table, since, lastId, _pullPage).timeout(Duration(seconds: usesRest ? 120 : 90));
      if (docs.isEmpty) break;
      await db.transaction((txn) async {
        for (final d in docs) {
          if (await _apply(txn, table, d.id, d.data, cols)) applied++;
        }
      });
      final last = docs.last;
      if (last.serverMicros < since || (last.serverMicros == since && last.id == lastId)) break; // aage nahi barha
      since = last.serverMicros;
      lastId = last.id;
      await prefs.setInt(key, since);
      await prefs.setString(idKey, lastId);
      if (docs.length < _pullPage) break;
    }
    return applied;
  }

  /// Purane (sirf-waqt wale) cursor se shayad kuch docs chhoot gaye hon: ek dafa sab dobara parho
  /// (last-write-wins hai, is liye dobara lagana mehfooz hai).
  static Future<void> _repullOnceForCursorFix() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool('sync_cursor_v2') == true) return;
    for (final k in p.getKeys().where((k) => k.startsWith('sync_pull_')).toList()) {
      await p.remove(k);
    }
    await p.setBool('sync_cursor_v2', true);
  }

  /// Ek cloud doc local table mein (sirf jab woh local se naya ho). true = laga diya.
  Future<bool> _apply(
    sql.DatabaseExecutor txn,
    String table,
    String id,
    Map<String, Object?> data,
    Set<String> cols,
  ) async {
    if (table == 'settings' && localOnlySettings.contains(id)) return false;
    final remoteUpdated = _asInt(data['updated_at']);
    final local = await txn.query(table, columns: ['updated_at'], where: 'id = ?', whereArgs: [id], limit: 1);
    if (local.isNotEmpty && _asInt(local.first['updated_at']) >= remoteUpdated) return false;
    final row = <String, Object?>{};
    data.forEach((k, v) {
      if (cols.contains(k) && k != 'dirty') row[k] = _toSql(v);
    });
    row['id'] = id;
    row['dirty'] = 0;
    if (local.isEmpty) {
      await txn.insert(table, row, conflictAlgorithm: sql.ConflictAlgorithm.replace);
    } else {
      await txn.update(table, row, where: 'id = ?', whereArgs: [id]);
    }
    return true;
  }

  static int _asInt(Object? v) {
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}') ?? 0;
  }

  static Object? _toSql(Object? v) {
    if (v == null || v is num || v is String) return v;
    if (v is bool) return v ? 1 : 0;
    if (v is Timestamp) return v.millisecondsSinceEpoch;
    return v.toString();
  }

  /// Gym code badalne / naye gym se jurne par: is device ka sab data dobara upar bhejo aur neeche se sab lo.
  static Future<void> resetMarkers() async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().toList()) {
      if (k.startsWith('sync_pull_')) await p.remove(k);
    }
    final db = await GymDb.instance.database;
    for (final t in GymDb.syncTables) {
      await db.update(t, {'dirty': 1});
    }
  }
}

/// Cloud ka ek document (pull).
class CloudDoc {
  final String id;
  final Map<String, Object?> data;
  final int serverMicros;
  const CloudDoc(this.id, this.data, this.serverMicros);
}

/// Sync ka cloud hissa — mobile (SDK) ya PC (REST). Faisle (dirty / last-write-wins) GymSync mein hi.
/// Sync mein jura hua ek device.
class CloudDevice {
  final String uid;
  final String name;
  final bool owner;
  final bool isThis;
  const CloudDevice({required this.uid, required this.name, this.owner = false, this.isThis = false});
}

abstract class _Cloud {
  /// Is device ka cloud user (anonymous UID).
  String get uid;

  /// Database ki jarr se path ("gym_members/<uid>"). Na ho to null.
  Future<Map<String, Object?>?> getTop(String path);
  Future<void> deleteTop(String path);

  /// gym_members jahan gym == [code].
  Future<List<CloudDoc>> membersOf(String code);

  /// Poore docs likho, har ek par `server_at` = server ka waqt.
  Future<void> setAll(String table, Map<String, Map<String, Object?>> docs);

  /// (server_at, id) > (since, lastId) wale docs, isi tarteeb se. [lastId] khali = server_at > since.
  Future<List<CloudDoc>> pageAfter(String table, int since, String lastId, int limit);
}

class _SdkCloud implements _Cloud {
  _SdkCloud(this.fs, this.root, this.uid);
  final FirebaseFirestore fs;
  final DocumentReference<Map<String, dynamic>> root;
  @override
  final String uid;

  @override
  Future<Map<String, Object?>?> getTop(String path) async {
    final d = await fs.doc(path).get(const GetOptions(source: Source.server));
    final data = d.data();
    return d.exists && data != null ? Map<String, Object?>.from(data) : null;
  }

  @override
  Future<void> deleteTop(String path) => fs.doc(path).delete();

  @override
  Future<List<CloudDoc>> membersOf(String code) async {
    final snap = await fs.collection('gym_members').where('gym', isEqualTo: code).get(const GetOptions(source: Source.server));
    return [for (final d in snap.docs) CloudDoc(d.id, Map<String, Object?>.from(d.data()), 0)];
  }

  @override
  Future<void> setAll(String table, Map<String, Map<String, Object?>> docs) async {
    final batch = root.firestore.batch();
    docs.forEach((id, data) {
      batch.set(root.collection(table).doc(id), <String, dynamic>{...data, 'server_at': FieldValue.serverTimestamp()});
    });
    await batch.commit();
  }

  @override
  Future<List<CloudDoc>> pageAfter(String table, int since, String lastId, int limit) async {
    final after = Timestamp(since ~/ 1000000, (since % 1000000) * 1000);
    final snap = await root
        .collection(table)
        .orderBy('server_at')
        .orderBy(FieldPath.documentId)
        .startAfter(lastId.isEmpty ? [after] : [after, lastId])
        .limit(limit)
        .get(const GetOptions(source: Source.server));
    return [
      for (final d in snap.docs)
        () {
          final data = d.data();
          final ts = data['server_at'];
          final micros = ts is Timestamp ? ts.seconds * 1000000 + ts.nanoseconds ~/ 1000 : 0;
          return CloudDoc(d.id, Map<String, Object?>.from(data), micros);
        }(),
    ];
  }
}

class _RestCloud implements _Cloud {
  _RestCloud(this.code, this.uid);
  final String code;
  @override
  final String uid;
  FirestoreRest get _fs => FirestoreRest.instance;

  @override
  Future<Map<String, Object?>?> getTop(String path) async => (await _fs.getDoc(path))?.data;

  @override
  Future<void> deleteTop(String path) => _fs.deleteDoc(path);

  @override
  Future<List<CloudDoc>> membersOf(String code) async =>
      [for (final d in await _fs.queryEq('gym_members', 'gym', code)) CloudDoc(d.id, d.data, 0)];

  @override
  Future<void> setAll(String table, Map<String, Map<String, Object?>> docs) =>
      _fs.commitSetWithServerTime({for (final e in docs.entries) 'gyms/$code/$table/${e.key}': e.value});

  @override
  Future<List<CloudDoc>> pageAfter(String table, int since, String lastId, int limit) async {
    final docs = await _fs.queryAfter('gyms/$code', table, since, limit, afterId: lastId);
    return [for (final d in docs) CloudDoc(d.id, d.data, d.serverAtMicros)];
  }
}
