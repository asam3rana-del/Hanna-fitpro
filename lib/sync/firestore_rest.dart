import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_config_store.dart';

/// PC (Windows) ka Firebase — Firebase ke C++ SDK ke BAGHAIR, seedha Google ke REST API se
/// (Hanna Installment wala hal).
///
/// Kyun: Windows par `cloud_firestore` / `firebase_auth` ka C++ SDK sync ke dauran app ko gira deta tha
/// (Event Viewer: 0xe06d7363, KERNELBASE.dll). Yahan sirf `dart:io` HttpClient hai — koi native code nahi;
/// har ghalti Dart exception ban kar sync ke catch mein jati hai, app nahi girti.
///
/// Wahi Firebase project, wahi rules, wahi documents (`gyms/<GYM-CODE>/<table>/<id>`) — mobile (SDK) aur
/// PC (REST) ek hi data parhte / likhte hain.
///  * Auth: Identity Toolkit `accounts:signUp` (anonymous) + Secure Token refresh; refresh token
///    SharedPreferences mein (project ke hisaab se), is liye PC ka user har dafa naya nahi banta.
///  * Firestore: `runQuery` (server_at > X, order, limit) aur `commit` (server_at = REQUEST_TIME).
class RestFirebaseException implements Exception {
  final String code;
  final String message;
  final int status;
  const RestFirebaseException(this.code, this.message, [this.status = 0]);

  @override
  String toString() => '[$code] $message';
}

/// gRPC status (REST error.status) -> SDK jaisa code.
String restCodeFromStatus(String? status, int http) {
  switch (status) {
    case 'PERMISSION_DENIED':
      return 'permission-denied';
    case 'NOT_FOUND':
      return 'not-found';
    case 'ABORTED':
      return 'aborted';
    case 'FAILED_PRECONDITION':
      return 'failed-precondition';
    case 'RESOURCE_EXHAUSTED':
      return 'resource-exhausted';
    case 'UNAUTHENTICATED':
      return 'unauthenticated';
    case 'UNAVAILABLE':
      return 'unavailable';
    case 'DEADLINE_EXCEEDED':
      return 'deadline-exceeded';
    case 'INVALID_ARGUMENT':
      return 'invalid-argument';
  }
  if (http == 401) return 'unauthenticated';
  if (http == 403) return 'permission-denied';
  if (http == 404) return 'not-found';
  if (http == 409) return 'aborted';
  if (http == 429) return 'resource-exhausted';
  if (http >= 500) return 'unavailable';
  return 'unknown';
}

/// Identity Toolkit ka message ("OPERATION_NOT_ALLOWED : ...") -> code.
String authCodeFromMessage(String message) {
  final m = message.split(' ').first.trim().toUpperCase();
  switch (m) {
    case 'OPERATION_NOT_ALLOWED':
      return 'operation-not-allowed';
    case 'ADMIN_ONLY_OPERATION':
      return 'admin-restricted-operation';
    case 'TOKEN_EXPIRED':
    case 'INVALID_REFRESH_TOKEN':
    case 'USER_NOT_FOUND':
    case 'USER_DISABLED':
    case 'INVALID_GRANT_TYPE':
      return 'user-token-invalid';
    case 'TOO_MANY_ATTEMPTS_TRY_LATER':
      return 'resource-exhausted';
  }
  if (m.startsWith('API_KEY') || m.contains('API KEY')) return 'invalid-api-key';
  return 'auth-error';
}

// ------------------------------------------------------------------ value codec (PURE, test hota hai)

/// Dart -> Firestore REST `Value`.
Map<String, Object?> encodeValue(Object? v) {
  if (v == null) return {'nullValue': null};
  if (v is bool) return {'booleanValue': v};
  if (v is int) return {'integerValue': v.toString()};
  if (v is double) {
    if (v.isNaN) return {'doubleValue': 'NaN'};
    if (v.isInfinite) return {'doubleValue': v > 0 ? 'Infinity' : '-Infinity'};
    return {'doubleValue': v};
  }
  if (v is num) return {'doubleValue': v.toDouble()};
  if (v is String) return {'stringValue': v};
  if (v is DateTime) return {'timestampValue': v.toUtc().toIso8601String()};
  if (v is List) return {'arrayValue': {'values': [for (final e in v) encodeValue(e)]}};
  if (v is Map) {
    return {
      'mapValue': {'fields': {for (final e in v.entries) e.key.toString(): encodeValue(e.value)}}
    };
  }
  return {'stringValue': v.toString()};
}

Map<String, Object?> encodeFields(Map<String, Object?> map) => {for (final e in map.entries) e.key: encodeValue(e.value)};

/// RFC3339 ("2026-11-29T10:15:30.123456789Z") -> UTC microseconds. Ghalat => null.
int? rfc3339Micros(String s) {
  final m = RegExp(r'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d+))?(Z|[+-]\d{2}:\d{2})$').firstMatch(s.trim());
  if (m == null) return null;
  final base = DateTime.tryParse('${m.group(1)}${m.group(3)}');
  if (base == null) return null;
  final frac = (m.group(2) ?? '').padRight(6, '0').substring(0, 6);
  return base.toUtc().microsecondsSinceEpoch + (int.tryParse(frac) ?? 0);
}

/// UTC microseconds -> RFC3339 (query filter ke liye).
String microsToRfc3339(int micros) => DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true).toIso8601String();

/// Firestore REST `Value` -> Dart (SDK ki `data()` jaisa). Timestamp -> millis (int).
Object? decodeValue(Object? raw) {
  if (raw is! Map) return null;
  if (raw.containsKey('nullValue')) return null;
  if (raw.containsKey('booleanValue')) return raw['booleanValue'] == true;
  if (raw.containsKey('integerValue')) {
    final x = raw['integerValue'];
    return x is num ? x.toInt() : int.tryParse(x.toString()) ?? 0;
  }
  if (raw.containsKey('doubleValue')) {
    final x = raw['doubleValue'];
    if (x is num) return x.toDouble();
    switch (x.toString()) {
      case 'NaN':
        return double.nan;
      case 'Infinity':
        return double.infinity;
      case '-Infinity':
        return double.negativeInfinity;
    }
    return double.tryParse(x.toString()) ?? 0.0;
  }
  if (raw.containsKey('stringValue')) return raw['stringValue']?.toString() ?? '';
  if (raw.containsKey('timestampValue')) {
    final us = rfc3339Micros(raw['timestampValue'].toString());
    return us == null ? null : us ~/ 1000;
  }
  if (raw.containsKey('arrayValue')) {
    final vals = (raw['arrayValue'] as Map?)?['values'];
    return vals is List ? [for (final e in vals) decodeValue(e)] : <Object?>[];
  }
  if (raw.containsKey('mapValue')) {
    final f = (raw['mapValue'] as Map?)?['fields'];
    return f is Map ? decodeFields(f) : <String, Object?>{};
  }
  return raw['referenceValue']?.toString();
}

Map<String, Object?> decodeFields(Map fields) =>
    {for (final e in fields.entries) e.key.toString(): decodeValue(e.value)};

/// Query ka ek document: id, data aur `server_at` (microseconds, na ho to 0).
class RestDoc {
  final String id;
  final Map<String, Object?> data;
  final int serverAtMicros;
  const RestDoc(this.id, this.data, this.serverAtMicros);

  static RestDoc fromJson(Map json, {String serverField = 'server_at'}) {
    final name = json['name']?.toString() ?? '';
    final id = Uri.decodeComponent(name.split('/').last);
    final f = json['fields'];
    var micros = 0;
    if (f is Map && f[serverField] is Map) {
      final ts = (f[serverField] as Map)['timestampValue'];
      if (ts != null) micros = rfc3339Micros(ts.toString()) ?? 0;
    }
    return RestDoc(id, f is Map ? decodeFields(f) : <String, Object?>{}, micros);
  }
}

/// PC ka Firestore + anonymous Auth client (REST). Ek project (Cloud Sync Setup) ke liye.
class FirestoreRest {
  FirestoreRest._();
  static final FirestoreRest instance = FirestoreRest._();

  static const Duration requestTimeout = Duration(seconds: 30);

  /// Ek hi client (keep-alive): har request par naya TLS connection bohat dheema hota.
  HttpClient? _client;
  HttpClient get _http => _client ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 6;

  String? _idToken;
  int _idTokenExpiresAt = 0; // ms
  String? _tokenProject;
  Future<String>? _inflight;

  Future<CloudConfig> _config() async {
    final c = await CloudConfigStore.get();
    if (c == null || c.projectId.trim().isEmpty || c.apiKey.trim().isEmpty) {
      throw const RestFirebaseException('no-project', 'Firebase project is not set (Cloud Sync Setup)');
    }
    return c;
  }

  String _root(String projectId) =>
      'https://firestore.googleapis.com/v1/projects/${Uri.encodeComponent(projectId)}/databases/(default)/documents';

  String docName(String projectId, String path) => 'projects/$projectId/databases/(default)/documents/$path';

  static String _prefKey(String projectId, String what) => 'rest_auth.$projectId.$what';

  // -------------------------------------------------------------- auth

  /// Is PC ka cloud user (anonymous UID) — pehli kamyab sign-in se pehle null.
  Future<String?> currentUid() async {
    try {
      final c = await CloudConfigStore.get();
      if (c == null) return null;
      return (await SharedPreferences.getInstance()).getString(_prefKey(c.projectId, 'uid'));
    } catch (_) {
      return null;
    }
  }

  /// Valid ID token (zaroorat ho to refresh / pehli dafa anonymous sign-up). Ek waqt mein sirf ek.
  Future<String> idToken({bool forceRefresh = false}) {
    if (forceRefresh) _idTokenExpiresAt = 0;
    final running = _inflight;
    if (running != null) return running;
    final f = _idTokenLocked(forceRefresh).whenComplete(() => _inflight = null);
    _inflight = f;
    return f;
  }

  Future<String> _idTokenLocked(bool forceRefresh) async {
    final c = await _config();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!forceRefresh && _tokenProject == c.projectId && _idToken != null && now < _idTokenExpiresAt - 60000) {
      return _idToken!;
    }
    final p = await SharedPreferences.getInstance();
    final refresh = p.getString(_prefKey(c.projectId, 'refresh'));
    if (refresh != null && refresh.isNotEmpty) {
      try {
        final r = await _postForm(
          Uri.parse('https://securetoken.googleapis.com/v1/token?key=${Uri.encodeComponent(c.apiKey)}'),
          {'grant_type': 'refresh_token', 'refresh_token': refresh},
        );
        _remember(c.projectId, r['id_token'] as String, int.tryParse('${r['expires_in']}') ?? 3600);
        final newRefresh = r['refresh_token']?.toString();
        if (newRefresh != null && newRefresh.isNotEmpty) await p.setString(_prefKey(c.projectId, 'refresh'), newRefresh);
        final uid = r['user_id']?.toString();
        if (uid != null && uid.isNotEmpty) await p.setString(_prefKey(c.projectId, 'uid'), uid);
        return _idToken!;
      } on RestFirebaseException catch (e) {
        // User mit gaya / token bekaar: naya anonymous user. Baqi ghaltiyan (internet) aage.
        if (e.code != 'user-token-invalid') rethrow;
        await p.remove(_prefKey(c.projectId, 'refresh'));
        await p.remove(_prefKey(c.projectId, 'uid'));
      }
    }
    final r = await _postJson(
      Uri.parse('https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=${Uri.encodeComponent(c.apiKey)}'),
      {'returnSecureToken': true},
      auth: false,
    );
    final token = r['idToken']?.toString();
    final uid = r['localId']?.toString();
    if (token == null || uid == null) throw const RestFirebaseException('auth-error', 'Anonymous sign-in: no token');
    await p.setString(_prefKey(c.projectId, 'uid'), uid);
    final rt = r['refreshToken']?.toString();
    if (rt != null) await p.setString(_prefKey(c.projectId, 'refresh'), rt);
    _remember(c.projectId, token, int.tryParse('${r['expiresIn']}') ?? 3600);
    return token;
  }

  void _remember(String project, String token, int expiresInSec) {
    _tokenProject = project;
    _idToken = token;
    _idTokenExpiresAt = DateTime.now().millisecondsSinceEpoch + expiresInSec * 1000;
  }

  /// Cloud Sync Setup badalne par purana token bhool jao.
  void forget() {
    _idToken = null;
    _idTokenExpiresAt = 0;
    _tokenProject = null;
  }

  // -------------------------------------------------------------- http

  Future<Map<String, Object?>> _postForm(Uri uri, Map<String, String> form) async {
    final body = form.entries.map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}').join('&');
    final res = await _raw('POST', uri, body: body, contentType: 'application/x-www-form-urlencoded', token: null);
    final v = _decode(res, isAuth: true);
    return v is Map ? Map<String, Object?>.from(v) : <String, Object?>{};
  }

  Future<Map<String, Object?>> _postJson(Uri uri, Object body, {bool auth = true}) async {
    final res = await _send('POST', uri, body: jsonEncode(body), auth: auth, isAuthApi: !auth);
    return res is Map ? Map<String, Object?>.from(res) : <String, Object?>{};
  }

  /// Token ke saath request; UNAUTHENTICATED par ek dafa token refresh karke dobara.
  Future<Object?> _send(String method, Uri uri, {String? body, bool auth = true, bool isAuthApi = false}) async {
    var token = auth ? await idToken() : null;
    for (var attempt = 0;; attempt++) {
      final res = await _raw(method, uri, body: body, contentType: 'application/json', token: token);
      if (res.status == 401 && auth && attempt == 0) {
        token = await idToken(forceRefresh: true);
        continue;
      }
      return _decode(res, isAuth: isAuthApi);
    }
  }

  Object? _decode(_RawRes res, {bool isAuth = false}) {
    Object? json;
    try {
      json = res.body.isEmpty ? null : jsonDecode(res.body);
    } catch (_) {
      json = null;
    }
    if (res.status >= 200 && res.status < 300) return json;
    var message = 'HTTP ${res.status}';
    String? status;
    final err = json is Map ? json['error'] : (json is List && json.isNotEmpty && json.first is Map ? json.first['error'] : null);
    if (err is Map) {
      message = err['message']?.toString() ?? message;
      status = err['status']?.toString();
    }
    final code = isAuth ? authCodeFromMessage(message) : restCodeFromStatus(status, res.status);
    throw RestFirebaseException(code == 'auth-error' ? restCodeFromStatus(status, res.status) : code, message, res.status);
  }

  Future<_RawRes> _raw(String method, Uri uri, {String? body, required String contentType, String? token}) async {
    final client = _http;
    try {
      final req = await client.openUrl(method, uri).timeout(requestTimeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        final bytes = utf8.encode(body);
        req.headers.set(HttpHeaders.contentTypeHeader, '$contentType; charset=utf-8');
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(requestTimeout);
      final text = await res.transform(utf8.decoder).join().timeout(requestTimeout);
      return _RawRes(res.statusCode, text);
    } on TimeoutException {
      _resetClient();
      throw const RestFirebaseException('deadline-exceeded', 'Request timed out (slow / no internet)');
    } on SocketException catch (e) {
      _resetClient();
      throw RestFirebaseException('unavailable', 'No internet: ${e.message}');
    } on HandshakeException catch (e) {
      _resetClient();
      throw RestFirebaseException('unavailable', 'Secure connection failed (check PC date/time): ${e.message}');
    } on HttpException catch (e) {
      _resetClient();
      throw RestFirebaseException('unavailable', 'Connection error: ${e.message}');
    }
  }

  void _resetClient() {
    final c = _client;
    _client = null;
    try {
      c?.close(force: true);
    } catch (_) {}
  }

  // -------------------------------------------------------------- firestore

  /// `parent/collection` mein (server_at, doc) > (afterMicros, afterId) wale docs, isi tarteeb se, [limit] tak.
  /// [afterId] khali = sirf server_at > afterMicros.
  Future<List<RestDoc>> queryAfter(String parentPath, String collection, int afterMicros, int limit, {String afterId = ''}) async {
    final c = await _config();
    final body = {
      'structuredQuery': {
        'from': [
          {'collectionId': collection}
        ],
        'orderBy': [
          {
            'field': {'fieldPath': 'server_at'},
            'direction': 'ASCENDING'
          },
          {
            'field': {'fieldPath': '__name__'},
            'direction': 'ASCENDING'
          }
        ],
        'startAt': {
          'values': [
            {'timestampValue': microsToRfc3339(afterMicros)},
            if (afterId.isNotEmpty) {'referenceValue': docName(c.projectId, '$parentPath/$collection/$afterId')},
          ],
          'before': false,
        },
        'limit': limit,
      }
    };
    final parent = parentPath.split('/').map(Uri.encodeComponent).join('/');
    final r = await _send('POST', Uri.parse('${_root(c.projectId)}/$parent:runQuery'), body: jsonEncode(body));
    final out = <RestDoc>[];
    if (r is List) {
      for (final item in r) {
        if (item is Map && item['document'] is Map) out.add(RestDoc.fromJson(item['document'] as Map));
      }
    }
    return out;
  }

  /// Poora document likho (replace) aur `server_at` = server ka waqt. [docs]: path -> fields.
  Future<void> commitSetWithServerTime(Map<String, Map<String, Object?>> docs, {String? stampDoc, String? stampField}) async {
    if (docs.isEmpty) return;
    final c = await _config();
    final writes = <Map<String, Object?>>[
      for (final e in docs.entries)
        {
          'update': {'name': docName(c.projectId, e.key), 'fields': encodeFields(e.value)},
          'updateTransforms': [
            {'fieldPath': 'server_at', 'setToServerValue': 'REQUEST_TIME'}
          ],
        },
      // Tabdeeli ka nishan: sirf yeh ek field (baqi fields wese hi), doc na ho to ban jata hai.
      if (stampDoc != null && stampField != null)
        {
          'update': {'name': docName(c.projectId, stampDoc), 'fields': <String, Object?>{}},
          'updateMask': {'fieldPaths': <String>[]},
          'updateTransforms': [
            {'fieldPath': stampField, 'setToServerValue': 'REQUEST_TIME'}
          ],
        },
    ];
    await _send('POST', Uri.parse('${_root(c.projectId)}:commit'), body: jsonEncode({'writes': writes}));
  }
}

extension FirestoreRestDocs on FirestoreRest {
  /// Ek document (na ho to null). Ijazat na ho to RestFirebaseException('permission-denied').
  Future<RestDoc?> getDoc(String path) async {
    final c = await _config();
    final p = path.split('/').map(Uri.encodeComponent).join('/');
    try {
      final r = await _send('GET', Uri.parse('${_root(c.projectId)}/$p'));
      return r is Map ? RestDoc.fromJson(r) : null;
    } on RestFirebaseException catch (e) {
      if (e.code == 'not-found') return null;
      rethrow;
    }
  }

  /// Document ke saare timestamp fields (microseconds). Doc na ho to khali.
  Future<Map<String, int>> getStamps(String path) async {
    final c = await _config();
    final p = path.split('/').map(Uri.encodeComponent).join('/');
    try {
      final r = await _send('GET', Uri.parse('${_root(c.projectId)}/$p'));
      final f = r is Map ? r['fields'] : null;
      final out = <String, int>{};
      if (f is Map) {
        f.forEach((k, v) {
          final ts = v is Map ? v['timestampValue'] : null;
          final us = ts == null ? null : rfc3339Micros(ts.toString());
          if (us != null) out['$k'] = us;
        });
      }
      return out;
    } on RestFirebaseException catch (e) {
      if (e.code == 'not-found') return {};
      rethrow;
    }
  }

  /// Collection ke documents (300 tak — devices ki fehrist ke liye kaafi).
  Future<List<RestDoc>> listDocs(String collectionPath) async {
    final c = await _config();
    final p = collectionPath.split('/').map(Uri.encodeComponent).join('/');
    final r = await _send('GET', Uri.parse('${_root(c.projectId)}/$p?pageSize=300'));
    final docs = r is Map ? r['documents'] : null;
    return docs is List ? [for (final d in docs) if (d is Map) RestDoc.fromJson(d)] : <RestDoc>[];
  }

  /// Jarr ki collection mein `field == value` (gym_members ke liye).
  Future<List<RestDoc>> queryEq(String collection, String field, String value) async {
    final c = await _config();
    final r = await _send('POST', Uri.parse('${_root(c.projectId)}:runQuery'),
        body: jsonEncode({
          'structuredQuery': {
            'from': [
              {'collectionId': collection}
            ],
            'where': {
              'fieldFilter': {
                'field': {'fieldPath': field},
                'op': 'EQUAL',
                'value': {'stringValue': value},
              }
            },
            'limit': 200,
          }
        }));
    final out = <RestDoc>[];
    if (r is List) {
      for (final item in r) {
        if (item is Map && item['document'] is Map) out.add(RestDoc.fromJson(item['document'] as Map));
      }
    }
    return out;
  }

  /// Poora document likho (server_at ke baghair).
  Future<void> setDoc(String path, Map<String, Object?> data) async {
    final c = await _config();
    await _send('POST', Uri.parse('${_root(c.projectId)}:commit'),
        body: jsonEncode({
          'writes': [
            {
              'update': {'name': docName(c.projectId, path), 'fields': encodeFields(data)}
            }
          ]
        }));
  }

  Future<void> deleteDoc(String path) async {
    final c = await _config();
    await _send('POST', Uri.parse('${_root(c.projectId)}:commit'),
        body: jsonEncode({
          'writes': [
            {'delete': docName(c.projectId, path)}
          ]
        }));
  }
}

class _RawRes {
  final int status;
  final String body;
  const _RawRes(this.status, this.body);
}
