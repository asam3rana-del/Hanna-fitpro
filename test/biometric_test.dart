import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_fitness/biometric/biometric_service.dart';
import 'package:hanna_fitness/biometric/zk_client.dart';

void main() {
  group('ZKTeco protocol (same numbers as pyzk)', () {
    test('checksum', () {
      final head = ByteData(8)
        ..setUint16(0, 1000, Endian.little)
        ..setUint16(2, 0, Endian.little)
        ..setUint16(4, 0, Endian.little)
        ..setUint16(6, 65534, Endian.little);
      expect(zkChecksum(head.buffer.asUint8List()), 64535);
      expect(zkChecksum([1, 2, 3, 4, 5]), 63989);
    });

    test('comm key', () {
      expect(zkCommKey(0, 12345), [97, 125, 50, 73]);
      expect(zkCommKey(123456, 4321), [38, 127, 50, 233]);
    });

    test('machine time encode / decode', () {
      final t = DateTime(2026, 11, 30, 8, 5, 9);
      expect(zkEncodeTime(t), 864979509);
      expect(zkDecodeTime(864979509), t);
    });

    test('40-byte attendance record', () {
      final rec = Uint8List(40);
      final b = ByteData.sublistView(rec)..setUint16(0, 7, Endian.little);
      rec.setRange(2, 4, '12'.codeUnits);
      b
        ..setUint8(26, 1)
        ..setUint32(27, zkEncodeTime(DateTime(2026, 11, 30, 7, 0)), Endian.little);
      final data = Uint8List(44);
      ByteData.sublistView(data).setUint32(0, 40, Endian.little);
      data.setRange(4, 44, rec);
      final p = zkParseAttendance(data, records: 1);
      expect(p.single.userId, '12');
      expect(p.single.time, DateTime(2026, 11, 30, 7, 0));
    });

    test('user record round trip (72 and 28 byte)', () {
      for (final size in [72, 28]) {
        final r = zkUserRecord(uid: 5, userId: '12', name: 'Ali', size: size);
        final data = Uint8List(4 + size);
        ByteData.sublistView(data).setUint32(0, size, Endian.little);
        data.setRange(4, 4 + size, r);
        final u = zkParseUsers(data, users: 1).single;
        expect(u.uid, 5);
        expect(u.userId, '12');
        expect(u.name, 'Ali');
      }
    });
  });

  group('matching & import rules', () {
    test('member code to machine ID', () {
      expect(bioKeyFromCode('GM-0012'), '12');
      expect(bioKeyFromCode('ABC'), isNull);
      expect(bioNorm('0012'), '12');
    });

    test('USB attlog file', () {
      const text = '        12\t2026-11-30 07:01:22\t1\t0\t1\t0\n'
          '  7,2026/11/30 19:45,1\n'
          'garbage line\n';
      final p = parseAttLogText(text);
      expect(p.length, 2);
      expect(p.first.userId, '12');
      expect(p.first.time, DateTime(2026, 11, 30, 7, 1, 22));
      expect(p.last.userId, '7');
    });

    test('first punch = in, last (10+ min later) = out', () {
      final a = DateTime(2026, 11, 30, 7, 0);
      final (inn, out) = dayInOut([a.add(const Duration(minutes: 90)), a, a.add(const Duration(minutes: 2))]);
      expect(inn, a.millisecondsSinceEpoch);
      expect(out, a.add(const Duration(minutes: 90)).millisecondsSinceEpoch);
      final (_, none) = dayInOut([a, a.add(const Duration(minutes: 3))]);
      expect(none, isNull);
    });
  });
}
