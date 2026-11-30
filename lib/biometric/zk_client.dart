import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// ZKTeco biometric machine (K40, MB160, F18, SpeedFace, iClock…) ka TCP protocol — port 4370.
/// Koi DLL / SDK nahi: seedha socket, is liye Windows PC aur Android phone dono par chalta hai (usi Wi-Fi / LAN par).
///
/// Mashhoor open-source `pyzk` wala protocol. Har paigham:
///   [50 50 82 7D][len u32]  +  [cmd u16][checksum u16][session u16][reply u16][data…]
class ZkException implements Exception {
  final String message;
  const ZkException(this.message);
  @override
  String toString() => message;
}

/// Machine par ek punch (haazri).
class ZkPunch {
  final String userId; // machine ka User ID (member ka number)
  final DateTime time; // machine ka local waqt
  final int status;
  final int punch;
  const ZkPunch(this.userId, this.time, {this.status = 0, this.punch = 0});

  @override
  String toString() => '$userId @ $time';
}

/// Machine par ek user.
class ZkUser {
  final int uid; // machine ka andar wala number (1..)
  final String userId; // dikhne wala User ID
  final String name;
  final int privilege;
  final int card;
  const ZkUser({required this.uid, required this.userId, this.name = '', this.privilege = 0, this.card = 0});
}

class ZkInfo {
  final int users;
  final int fingers;
  final int records;
  final int faces;
  const ZkInfo({this.users = 0, this.fingers = 0, this.records = 0, this.faces = 0});
}

// ------------------------------------------------------------------ PURE helpers (test hote hain)

const int _ushrtMax = 65535;

/// pyzk `__create_checksum`.
int zkChecksum(List<int> p) {
  var checksum = 0;
  var i = 0;
  var l = p.length;
  while (l > 1) {
    checksum += p[i] | (p[i + 1] << 8);
    if (checksum > _ushrtMax) checksum -= _ushrtMax;
    i += 2;
    l -= 2;
  }
  if (l > 0) checksum += p[p.length - 1];
  while (checksum > _ushrtMax) {
    checksum -= _ushrtMax;
  }
  checksum = ~checksum;
  while (checksum < 0) {
    checksum += _ushrtMax;
  }
  return checksum & 0xFFFF;
}

/// Machine ka 4-byte waqt -> DateTime (local, bina time zone).
DateTime zkDecodeTime(int t) {
  final second = t % 60;
  t ~/= 60;
  final minute = t % 60;
  t ~/= 60;
  final hour = t % 24;
  t ~/= 24;
  final day = t % 31 + 1;
  t ~/= 31;
  final month = t % 12 + 1;
  t ~/= 12;
  final year = t + 2000;
  return DateTime(year, month, day, hour, minute, second);
}

int zkEncodeTime(DateTime d) =>
    (((d.year % 100) * 12 * 31 + (d.month - 1) * 31 + d.day - 1) * (24 * 60 * 60)) + (d.hour * 60 + d.minute) * 60 + d.second;

/// pyzk `make_commkey` (machine ka password / Comm Key).
Uint8List zkCommKey(int key, int sessionId, {int ticks = 50}) {
  var k = 0;
  for (var i = 0; i < 32; i++) {
    k = (key & (1 << i)) != 0 ? ((k << 1) | 1) : (k << 1);
    k &= 0xFFFFFFFF;
  }
  k = (k + sessionId) & 0xFFFFFFFF;
  final b = ByteData(4)..setUint32(0, k, Endian.little);
  final x = [b.getUint8(0) ^ 0x5A, b.getUint8(1) ^ 0x4B, b.getUint8(2) ^ 0x53, b.getUint8(3) ^ 0x4F]; // Z K S O
  // unpack HH -> swap words
  final swapped = [x[2], x[3], x[0], x[1]];
  final t = ticks & 0xFF;
  return Uint8List.fromList([swapped[0] ^ t, swapped[1] ^ t, t, swapped[3] ^ t]);
}

String _cstr(Uint8List b) {
  final end = b.indexOf(0);
  final bytes = end < 0 ? b : b.sublist(0, end);
  try {
    return utf8.decode(bytes, allowMalformed: true).trim();
  } catch (_) {
    return latin1.decode(bytes).trim();
  }
}

/// Attendance buffer (pehle 4 byte = kul size) -> punches. [records] = machine ke records (read sizes se); 0 =
/// andaza (40 / 16 / 8 byte).
List<ZkPunch> zkParseAttendance(Uint8List data, {int records = 0}) {
  if (data.length < 4) return const [];
  final bd = ByteData.sublistView(data);
  final total = bd.getUint32(0, Endian.little);
  final body = data.sublist(4, (4 + total).clamp(4, data.length));
  if (body.isEmpty) return const [];
  int size;
  if (records > 0 && body.length % records == 0) {
    size = body.length ~/ records;
  } else if (body.length % 40 == 0) {
    size = 40;
  } else if (body.length % 16 == 0) {
    size = 16;
  } else {
    size = 8;
  }
  final out = <ZkPunch>[];
  for (var o = 0; o + size <= body.length; o += size) {
    final r = ByteData.sublistView(body, o, o + size);
    try {
      if (size == 8) {
        final uid = r.getUint16(0, Endian.little);
        final status = r.getUint8(2);
        final ts = r.getUint32(3, Endian.little);
        out.add(ZkPunch('$uid', zkDecodeTime(ts), status: status, punch: r.getUint8(7)));
      } else if (size == 16) {
        final uid = r.getUint32(0, Endian.little);
        final ts = r.getUint32(4, Endian.little);
        out.add(ZkPunch('$uid', zkDecodeTime(ts), status: r.getUint8(8), punch: r.getUint8(9)));
      } else {
        // 40: uid H, user_id 24s, status B, timestamp 4s, punch B, 8s
        final userId = _cstr(Uint8List.sublistView(body, o + 2, o + 26));
        final status = r.getUint8(26);
        final ts = r.getUint32(27, Endian.little);
        final uid = r.getUint16(0, Endian.little);
        out.add(ZkPunch(userId.isEmpty ? '$uid' : userId, zkDecodeTime(ts), status: status, punch: r.getUint8(31)));
      }
    } catch (_) {}
  }
  return out;
}

/// Users buffer -> users (28 ya 72 byte record).
List<ZkUser> zkParseUsers(Uint8List data, {int users = 0}) {
  if (data.length < 4) return const [];
  final total = ByteData.sublistView(data).getUint32(0, Endian.little);
  final body = data.sublist(4, (4 + total).clamp(4, data.length));
  if (body.isEmpty) return const [];
  final size = (users > 0 && body.length % users == 0) ? body.length ~/ users : (body.length % 72 == 0 ? 72 : 28);
  final out = <ZkUser>[];
  for (var o = 0; o + size <= body.length; o += size) {
    final r = ByteData.sublistView(body, o, o + size);
    if (size == 28) {
      // <HB5s8sIxBhI
      out.add(ZkUser(
        uid: r.getUint16(0, Endian.little),
        privilege: r.getUint8(2),
        name: _cstr(Uint8List.sublistView(body, o + 8, o + 16)),
        card: r.getUint32(16, Endian.little),
        userId: '${r.getUint32(24, Endian.little)}',
      ));
    } else {
      // <HB8s24sIx7sx24s
      out.add(ZkUser(
        uid: r.getUint16(0, Endian.little),
        privilege: r.getUint8(2),
        name: _cstr(Uint8List.sublistView(body, o + 11, o + 35)),
        card: r.getUint32(35, Endian.little),
        userId: _cstr(Uint8List.sublistView(body, o + 48, o + 72)),
      ));
    }
  }
  return out;
}

Uint8List _fixed(String s, int n) {
  final b = Uint8List(n);
  final enc = utf8.encode(s);
  b.setRange(0, enc.length.clamp(0, n), enc);
  return b;
}

/// Naya user record (machine ke format [size] mein: 28 ya 72).
Uint8List zkUserRecord({required int uid, required String userId, required String name, int privilege = 0, int size = 72}) {
  if (size == 28) {
    final b = ByteData(28)
      ..setUint16(0, uid, Endian.little)
      ..setUint8(2, privilege);
    final bytes = b.buffer.asUint8List();
    bytes.setRange(8, 16, _fixed(name, 8));
    b
      ..setUint32(16, 0, Endian.little) // card
      ..setUint8(21, 1) // group
      ..setUint16(22, 0, Endian.little) // timezone
      ..setUint32(24, int.tryParse(userId) ?? uid, Endian.little);
    return bytes;
  }
  final b = ByteData(72)
    ..setUint16(0, uid, Endian.little)
    ..setUint8(2, privilege);
  final bytes = b.buffer.asUint8List();
  bytes.setRange(11, 35, _fixed(name, 24));
  b.setUint32(35, 0, Endian.little); // card
  bytes.setRange(40, 47, _fixed('1', 7)); // group
  bytes.setRange(48, 72, _fixed(userId, 24));
  return bytes;
}

// ------------------------------------------------------------------ client

class _Frame {
  final int cmd;
  final int session;
  final int reply;
  final Uint8List data;
  const _Frame(this.cmd, this.session, this.reply, this.data);
}

/// Socket se bytes padhne ka chhota buffer.
class _Reader {
  _Reader(Socket s) {
    _sub = s.listen(
      (d) {
        _chunks.add(d);
        _len += d.length;
        _wake();
      },
      onError: (Object e) {
        _error = e;
        _wake();
      },
      onDone: () {
        _closed = true;
        _wake();
      },
      cancelOnError: true,
    );
  }

  late final StreamSubscription<Uint8List> _sub;
  final _chunks = Queue<Uint8List>();
  int _len = 0;
  Object? _error;
  bool _closed = false;
  Completer<void>? _waiter;

  void _wake() {
    final w = _waiter;
    _waiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<Uint8List> read(int n, Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (_len < n) {
      if (_error != null) throw ZkException('Connection error: $_error');
      if (_closed) throw const ZkException('Machine closed the connection');
      final left = deadline.difference(DateTime.now());
      if (left.isNegative) throw const ZkException('Machine did not answer (timeout)');
      _waiter = Completer<void>();
      await _waiter!.future.timeout(left, onTimeout: () {});
    }
    final out = Uint8List(n);
    var o = 0;
    while (o < n) {
      final c = _chunks.first;
      final take = (n - o) < c.length ? (n - o) : c.length;
      out.setRange(o, o + take, c);
      o += take;
      if (take == c.length) {
        _chunks.removeFirst();
      } else {
        _chunks
          ..removeFirst()
          ..addFirst(Uint8List.sublistView(c, take));
      }
    }
    _len -= n;
    return out;
  }

  Future<void> cancel() => _sub.cancel();
}

class ZkClient {
  ZkClient(this.host, {this.port = 4370, this.password = 0, this.timeout = const Duration(seconds: 10)});

  final String host;
  final int port;
  final int password; // machine ka Comm Key (aam taur par 0)
  final Duration timeout;

  static const cmdConnect = 1000;
  static const cmdExit = 1001;
  static const cmdEnableDevice = 1002;
  static const cmdDisableDevice = 1003;
  static const cmdAckOk = 2000;
  static const cmdAckError = 2001;
  static const cmdAckData = 2002;
  static const cmdAckUnauth = 2005;
  static const cmdAuth = 1102;
  static const cmdPrepareData = 1500;
  static const cmdData = 1501;
  static const cmdFreeData = 1502;
  static const cmdPrepareBuffer = 1503;
  static const cmdReadBuffer = 1504;
  static const cmdAttLogRrq = 13;
  static const cmdUserTempRrq = 9;
  static const cmdUserWrq = 8;
  static const cmdGetFreeSizes = 50;
  static const cmdRefreshData = 1013;
  static const cmdSetTime = 202;
  static const cmdGetTime = 201;
  static const fctUser = 5;

  Socket? _sock;
  _Reader? _in;
  int _session = 0;
  int _reply = _ushrtMax - 1;

  Future<void> connect() async {
    try {
      _sock = await Socket.connect(host, port, timeout: timeout);
    } on SocketException catch (e) {
      throw ZkException('Cannot reach the machine at $host:$port (${e.osError?.message ?? e.message}). '
          'Check the IP, that this phone / PC is on the same Wi-Fi / LAN, and the machine is on.');
    }
    _sock!.setOption(SocketOption.tcpNoDelay, true);
    _in = _Reader(_sock!);
    _session = 0;
    _reply = _ushrtMax - 1;
    var f = await _command(cmdConnect);
    _session = f.session;
    if (f.cmd == cmdAckUnauth) {
      f = await _command(cmdAuth, zkCommKey(password, _session));
    }
    if (f.cmd != cmdAckOk) {
      await close();
      throw ZkException(f.cmd == cmdAckUnauth ? 'Wrong machine password (Comm Key)' : 'Machine refused the connection (${f.cmd})');
    }
  }

  Future<void> close() async {
    try {
      if (_sock != null && _session != 0) {
        await _send(cmdExit);
      }
    } catch (_) {}
    try {
      await _in?.cancel();
      await _sock?.close();
    } catch (_) {}
    _sock?.destroy();
    _sock = null;
    _in = null;
  }

  Future<void> _send(int cmd, [List<int> data = const []]) async {
    final s = _sock;
    if (s == null) throw const ZkException('Not connected');
    final head = ByteData(8)
      ..setUint16(0, cmd, Endian.little)
      ..setUint16(2, 0, Endian.little)
      ..setUint16(4, _session, Endian.little)
      ..setUint16(6, _reply, Endian.little);
    final forSum = [...head.buffer.asUint8List(), ...data];
    final sum = zkChecksum(forSum);
    _reply += 1;
    if (_reply >= _ushrtMax) _reply -= _ushrtMax;
    head
      ..setUint16(2, sum, Endian.little)
      ..setUint16(6, _reply, Endian.little);
    final packet = [...head.buffer.asUint8List(), ...data];
    final top = ByteData(8)
      ..setUint16(0, 0x5050, Endian.little)
      ..setUint16(2, 0x7D82, Endian.little)
      ..setUint32(4, packet.length, Endian.little);
    s.add([...top.buffer.asUint8List(), ...packet]);
    await s.flush();
  }

  Future<_Frame> _readFrame() async {
    final r = _in;
    if (r == null) throw const ZkException('Not connected');
    final top = await r.read(8, timeout);
    final t = ByteData.sublistView(top);
    if (t.getUint16(0, Endian.little) != 0x5050 || t.getUint16(2, Endian.little) != 0x7D82) {
      throw const ZkException('Unexpected answer from machine (is it a ZKTeco on port 4370?)');
    }
    final len = t.getUint32(4, Endian.little);
    if (len < 8 || len > 16 * 1024 * 1024) throw ZkException('Bad packet size $len');
    final body = await r.read(len, timeout);
    final h = ByteData.sublistView(body);
    return _Frame(h.getUint16(0, Endian.little), h.getUint16(4, Endian.little), h.getUint16(6, Endian.little),
        Uint8List.sublistView(body, 8));
  }

  Future<_Frame> _command(int cmd, [List<int> data = const []]) async {
    await _send(cmd, data);
    return _readFrame();
  }

  Future<void> _expectOk(int cmd, [List<int> data = const []]) async {
    final f = await _command(cmd, data);
    if (f.cmd != cmdAckOk && f.cmd != cmdAckData) throw ZkException('Machine said no ($cmd → ${f.cmd})');
  }

  Future<void> disable() => _expectOk(cmdDisableDevice);
  Future<void> enable() => _expectOk(cmdEnableDevice);

  /// Machine par kitne users / records.
  Future<ZkInfo> info() async {
    final f = await _command(cmdGetFreeSizes);
    if (f.data.length < 80) return const ZkInfo();
    final b = ByteData.sublistView(f.data);
    int at(int i) => b.getInt32(i * 4, Endian.little);
    return ZkInfo(users: at(4), fingers: at(6), records: at(8), faces: f.data.length >= 92 ? b.getInt32(80, Endian.little) : 0);
  }

  /// pyzk `read_with_buffer`: bara data tukron mein.
  Future<Uint8List> _readBuffer(int command, {int fct = 0, int ext = 0}) async {
    const maxChunk = 0xFFC0;
    final arg = ByteData(11)
      ..setInt8(0, 1)
      ..setInt16(1, command, Endian.little)
      ..setInt32(3, fct, Endian.little)
      ..setInt32(7, ext, Endian.little);
    final f = await _command(cmdPrepareBuffer, arg.buffer.asUint8List());
    if (f.cmd == cmdData) return f.data;
    if (f.cmd != cmdAckOk || f.data.length < 5) throw ZkException('Machine could not prepare data (${f.cmd})');
    final size = ByteData.sublistView(f.data).getUint32(1, Endian.little);
    final out = BytesBuilder(copy: false);
    var start = 0;
    while (start < size) {
      final n = (size - start) > maxChunk ? maxChunk : (size - start);
      out.add(await _readChunk(start, n));
      start += n;
    }
    try {
      await _command(cmdFreeData);
    } catch (_) {}
    return out.toBytes();
  }

  Future<Uint8List> _readChunk(int start, int size) async {
    final arg = ByteData(8)
      ..setInt32(0, start, Endian.little)
      ..setInt32(4, size, Endian.little);
    final f = await _command(cmdReadBuffer, arg.buffer.asUint8List());
    if (f.cmd == cmdData) return f.data;
    if (f.cmd != cmdPrepareData) throw ZkException('Unexpected chunk answer (${f.cmd})');
    final want = ByteData.sublistView(f.data).getUint32(0, Endian.little);
    final out = BytesBuilder(copy: false);
    while (out.length < want) {
      final d = await _readFrame();
      if (d.cmd != cmdData) break;
      out.add(d.data);
    }
    // aakhir mein ACK_OK
    try {
      final end = await _readFrame();
      if (end.cmd != cmdAckOk && end.cmd != cmdData) {
        throw ZkException('Chunk not finished (${end.cmd})');
      }
    } on ZkException {
      rethrow;
    }
    return out.toBytes();
  }

  /// Machine ki saari haazri (punches).
  Future<List<ZkPunch>> attendance() async {
    final i = await info();
    final data = await _readBuffer(cmdAttLogRrq);
    return zkParseAttendance(data, records: i.records);
  }

  Future<(List<ZkUser>, int)> users() async {
    final i = await info();
    final data = await _readBuffer(cmdUserTempRrq, fct: fctUser);
    final list = zkParseUsers(data, users: i.users);
    var size = 72;
    if (data.length > 4 && i.users > 0) size = (data.length - 4) ~/ i.users;
    return (list, size == 28 ? 28 : 72);
  }

  /// User machine par likho (fingerprint machine par hi lagta hai). [size] = machine ka format.
  Future<void> setUser({required int uid, required String userId, required String name, int size = 72}) =>
      _expectOk(cmdUserWrq, zkUserRecord(uid: uid, userId: userId, name: name, size: size));

  Future<void> refresh() => _expectOk(cmdRefreshData);

  Future<void> setTime(DateTime t) {
    final b = ByteData(4)..setUint32(0, zkEncodeTime(t), Endian.little);
    return _expectOk(cmdSetTime, b.buffer.asUint8List());
  }

  Future<DateTime?> getTime() async {
    final f = await _command(cmdGetTime);
    if (f.data.length < 4) return null;
    return zkDecodeTime(ByteData.sublistView(f.data).getUint32(0, Endian.little));
  }
}
