import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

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
import '../services/session.dart';
import '../utils/loc.dart';
import 'clock_check.dart';
import 'cloud_config_store.dart';
import 'device_tag.dart';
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
  static const _kJoinKey = 'sync_join_key';
  static const _kJoined = 'sync_joined';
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
      final cloud = await _cloud(code);
      // Hifazat: sirf register hue devices hi is gym ka data parh / likh sakte hain (Firestore rules).
      final joinErr = await _ensureJoined(cloud, code);
      if (joinErr != null) {
        status.value = status.value.copyWith(running: false, ok: false, message: joinErr);
        return joinErr;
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
      if (_isDenied(e) && await _wasJoined()) {
        // Pehle register tha, ab inkaar: owner ne device hataya ya rules badle. Dobara join karna hoga.
        final p = await SharedPreferences.getInstance();
        await p.remove(_kJoined);
        m = Loc.t('This device is no longer allowed (removed by owner?). Enter the new Join Key in Cloud sync setup.',
            'اس ڈیوائس کی اجازت ختم (مالک نے ہٹا دیا؟)۔ Cloud sync setup میں نئی Join Key ڈالیں۔');
      }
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

  // ---------------- device join (security) ----------------
  //
  // Cloud par: gyms/<CODE>/_meta/join {key}  — parha nahi ja sakta (rules), sirf rules isay milate hain.
  //            gyms/<CODE>/_devices/<uid> {key, name, ...} — sirf sahi key wala device apna doc bana sakta hai.
  // Baqi tables sirf un devices ke liye jin ka _devices doc hai. Pehla device gym "claim" karta hai (naya key
  // banta hai); baqi devices ko owner se Join Key leni hoti hai. Device hatane par key badal jati hai.

  static const _keyChars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String newJoinKey() {
    final r = Random.secure();
    return List.generate(10, (_) => _keyChars[r.nextInt(_keyChars.length)]).join();
  }

  /// User ka likha key: bade huroof, sirf harf / number (dash / space hata do).
  static String cleanJoinKey(String raw) => raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// Dikhane ke liye: ABCDE-FGHJK.
  static String prettyJoinKey(String k) => k.length == 10 ? '${k.substring(0, 5)}-${k.substring(5)}' : k;

  static Future<String> joinKey() async => (await SharedPreferences.getInstance()).getString(_kJoinKey) ?? '';

  /// Cloud setup se: doosre device ki di hui key. Agli sync is se join karegi.
  static Future<void> setJoinKey(String raw) async {
    final p = await SharedPreferences.getInstance();
    final k = cleanJoinKey(raw);
    if (k.isEmpty) {
      await p.remove(_kJoinKey);
    } else {
      await p.setString(_kJoinKey, k);
    }
    await p.remove(_kJoined);
  }

  static bool _isDenied(Object e) =>
      (e is FirebaseException && e.code == 'permission-denied') || (e is RestFirebaseException && e.code == 'permission-denied');

  Future<bool> _wasJoined() async => ((await SharedPreferences.getInstance()).getString(_kJoined) ?? '').isNotEmpty;

  static String get _platform => kIsWeb ? 'web' : Platform.operatingSystem;

  Future<String?> _ensureJoined(_Cloud cloud, String code) async {
    final prefs = await SharedPreferences.getInstance();
    final cfg = await CloudConfigStore.get();
    final marker = '${cfg?.projectId}|$code|${cloud.uid}';
    if (prefs.getString(_kJoined) == marker) return null;

    // Pehle se register? (apna device doc parhna hamesha jaiz)
    try {
      if (await cloud.getDoc('_devices/${cloud.uid}') != null) {
        await prefs.setString(_kJoined, marker);
        return null;
      }
    } catch (e) {
      if (!_isDenied(e)) rethrow;
    }

    var key = cleanJoinKey(prefs.getString(_kJoinKey) ?? '');
    if (key.isEmpty) {
      // Purane (khule) rules par join doc parha ja sakta hai — wahi key apna lo (doosre device ki key na badlo).
      try {
        final j = await cloud.getDoc('_meta/join');
        final k = j == null ? '' : cleanJoinKey('${j['key'] ?? ''}');
        if (k.isNotEmpty) key = k;
      } catch (e) {
        if (!_isDenied(e)) rethrow;
      }
    }
    if (key.isEmpty) {
      // Naya gym: claim. Agar kisi aur ne pehle hi claim kiya ho to rules inkaar karenge.
      final fresh = newJoinKey();
      try {
        await cloud.setDoc('_meta/join', {'key': fresh, 'owner': cloud.uid, 'created_at': GymDb.nowMs()});
        key = fresh;
      } catch (e) {
        if (_isDenied(e)) {
          return Loc.t('This Gym Code is already used by other devices. Enter the Join Key from the first device '
              '(its Settings > Cloud sync setup).', 'یہ جم کوڈ پہلے سے دوسرے ڈیوائسز پر ہے۔ پہلے ڈیوائس کی Join Key ڈالیں '
              '(اس کی Settings > Cloud sync setup میں)۔');
        }
        rethrow;
      }
    }
    try {
      await cloud.setDoc('_devices/${cloud.uid}', {
        'key': key,
        'name': '${_platform == 'windows' ? 'PC' : _platform} · ${DeviceTag.current}',
        'platform': _platform,
        'tag': DeviceTag.current,
        'user': Session.displayName.isNotEmpty ? Session.displayName : (Session.username ?? ''),
        'at': GymDb.nowMs(),
      });
    } catch (e) {
      if (_isDenied(e)) {
        return Loc.t('Wrong Join Key — check it on the first device (Settings > Cloud sync setup).',
            'Join Key غلط ہے — پہلے ڈیوائس پر چیک کریں (Settings > Cloud sync setup)۔');
      }
      rethrow;
    }
    await prefs.setString(_kJoinKey, key);
    await prefs.setString(_kJoined, marker);
    return null;
  }

  Future<_Cloud> _readyCloud() async {
    final code = await gymCode();
    if (code.isEmpty || !await CloudConfigStore.isConfigured()) throw StateError('Cloud sync is not set up');
    final cloud = await _cloud(code);
    final err = await _ensureJoined(cloud, code);
    if (err != null) throw StateError(err);
    return cloud;
  }

  /// Is gym ke register devices.
  Future<List<CloudDevice>> devices() async {
    final cloud = await _readyCloud();
    final docs = await cloud.listDocs('_devices');
    return [
      for (final d in docs)
        CloudDevice(
          uid: d.id,
          name: '${d.data['name'] ?? d.id}',
          user: '${d.data['user'] ?? ''}',
          atMs: d.data['at'] is num ? (d.data['at'] as num).toInt() : 0,
          isThis: d.id == cloud.uid,
        ),
    ]..sort((a, b) => b.atMs.compareTo(a.atMs));
  }

  /// Nayi Join Key (purani se naye devices join nahi kar sakenge; jo jure hain wo jure rehte hain).
  Future<String> rotateJoinKey() async {
    final cloud = await _readyCloud();
    final k = newJoinKey();
    await cloud.setDoc('_meta/join', {'key': k, 'owner': cloud.uid, 'rotated_by': cloud.uid, 'at': GymDb.nowMs()});
    final mine = await cloud.getDoc('_devices/${cloud.uid}');
    await cloud.setDoc('_devices/${cloud.uid}', {...?mine, 'key': k, 'at': GymDb.nowMs()});
    final p = await SharedPreferences.getInstance();
    await p.setString(_kJoinKey, k);
    return k;
  }

  /// Device ko sync se nikaalo (phone gum / staff chhor gaya) — saath hi key badal jati hai. Wapas: nayi key.
  Future<String> removeDevice(CloudDevice d) async {
    final cloud = await _readyCloud();
    if (d.uid == cloud.uid) throw StateError('Cannot remove this device');
    await cloud.deleteDoc('_devices/${d.uid}');
    await Audit.log('device_remove', entity: '_devices', entityId: d.uid, summary: d.name);
    return rotateJoinKey();
  }

  /// PC = REST, mobile = Firebase SDK.
  static bool get usesRest => !kIsWeb && Platform.isWindows;

  Future<_Cloud> _cloud(String code) async {
    if (usesRest) {
      await FirestoreRest.instance.idToken().timeout(const Duration(seconds: 40));
      return _RestCloud(code, await FirestoreRest.instance.currentUid() ?? '');
    }
    final app = await CloudConfigStore.firebaseApp();
    if (app == null) throw StateError('Firebase project not set');
    final auth = FirebaseAuth.instanceFor(app: app);
    if (auth.currentUser == null) {
      await auth.signInAnonymously().timeout(const Duration(seconds: 25));
    }
    return _SdkCloud(FirebaseFirestore.instanceFor(app: app).collection('gyms').doc(code), auth.currentUser!.uid);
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

  Future<int> _pull(_Cloud cloud, String code, String table) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'sync_pull_${code}_$table';
    var since = prefs.getInt(key) ?? 0; // microseconds (server waqt)
    final cols = await GymDb.instance.columnsOf(table);
    final db = await GymDb.instance.database;
    var applied = 0;
    for (var round = 0; round < 200; round++) {
      final docs = await cloud.pageAfter(table, since, _pullPage).timeout(Duration(seconds: usesRest ? 120 : 90));
      if (docs.isEmpty) break;
      var maxSeen = since;
      await db.transaction((txn) async {
        for (final d in docs) {
          if (d.serverMicros > maxSeen) maxSeen = d.serverMicros;
          if (await _apply(txn, table, d.id, d.data, cols)) applied++;
        }
      });
      if (maxSeen <= since) break;
      since = maxSeen;
      await prefs.setInt(key, since);
      if (docs.length < _pullPage) break;
    }
    return applied;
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
  final String user;
  final int atMs;
  final bool isThis;
  const CloudDevice({required this.uid, required this.name, this.user = '', this.atMs = 0, this.isThis = false});
}

abstract class _Cloud {
  /// Is device ka cloud user (anonymous UID).
  String get uid;

  /// `gyms/<CODE>/` ke andar ka path ("_meta/join"). Na ho to null.
  Future<Map<String, Object?>?> getDoc(String rel);
  Future<void> setDoc(String rel, Map<String, Object?> data);
  Future<void> deleteDoc(String rel);
  Future<List<CloudDoc>> listDocs(String relCollection);

  /// Poore docs likho, har ek par `server_at` = server ka waqt.
  Future<void> setAll(String table, Map<String, Map<String, Object?>> docs);

  /// `server_at > since` (microseconds) wale docs, tarteeb se.
  Future<List<CloudDoc>> pageAfter(String table, int since, int limit);
}

class _SdkCloud implements _Cloud {
  _SdkCloud(this.root, this.uid);
  final DocumentReference<Map<String, dynamic>> root;
  @override
  final String uid;

  DocumentReference<Map<String, dynamic>> _doc(String rel) {
    final parts = rel.split('/');
    return root.collection(parts[0]).doc(parts[1]);
  }

  @override
  Future<Map<String, Object?>?> getDoc(String rel) async {
    final d = await _doc(rel).get(const GetOptions(source: Source.server));
    final data = d.data();
    return d.exists && data != null ? Map<String, Object?>.from(data) : null;
  }

  @override
  Future<void> setDoc(String rel, Map<String, Object?> data) => _doc(rel).set(Map<String, dynamic>.from(data));

  @override
  Future<void> deleteDoc(String rel) => _doc(rel).delete();

  @override
  Future<List<CloudDoc>> listDocs(String relCollection) async {
    final snap = await root.collection(relCollection).get(const GetOptions(source: Source.server));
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
  Future<List<CloudDoc>> pageAfter(String table, int since, int limit) async {
    final after = Timestamp(since ~/ 1000000, (since % 1000000) * 1000);
    final snap = await root
        .collection(table)
        .where('server_at', isGreaterThan: after)
        .orderBy('server_at')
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
  Future<Map<String, Object?>?> getDoc(String rel) async => (await _fs.getDoc('gyms/$code/$rel'))?.data;

  @override
  Future<void> setDoc(String rel, Map<String, Object?> data) => _fs.setDoc('gyms/$code/$rel', data);

  @override
  Future<void> deleteDoc(String rel) => _fs.deleteDoc('gyms/$code/$rel');

  @override
  Future<List<CloudDoc>> listDocs(String relCollection) async =>
      [for (final d in await _fs.listDocs('gyms/$code/$relCollection')) CloudDoc(d.id, d.data, 0)];

  @override
  Future<void> setAll(String table, Map<String, Map<String, Object?>> docs) =>
      _fs.commitSetWithServerTime({for (final e in docs.entries) 'gyms/$code/$table/${e.key}': e.value});

  @override
  Future<List<CloudDoc>> pageAfter(String table, int since, int limit) async {
    final docs = await _fs.queryAfter('gyms/$code', table, since, limit);
    return [for (final d in docs) CloudDoc(d.id, d.data, d.serverAtMicros)];
  }
}
