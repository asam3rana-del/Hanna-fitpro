import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_fitness/sync/firestore_rest.dart';

void main() {
  group('Firestore REST codec (PC sync)', () {
    test('encode / decode round trip', () {
      final row = <String, Object?>{
        'id': 'a1',
        'name': 'Ali',
        'amount': 2500.5,
        'qty': 3,
        'deleted': 0,
        'note': null,
      };
      final back = decodeFields(encodeFields(row));
      expect(back, row);
      expect(encodeValue(7), {'integerValue': '7'});
      expect(decodeValue({'integerValue': '1700000000000'}), 1700000000000);
    });

    test('server time keeps microseconds', () {
      expect(rfc3339Micros('1970-01-01T00:00:01.000002Z'), 1000002);
      expect(rfc3339Micros('1970-01-01T00:00:01.123456789Z'), 1123456);
      expect(rfc3339Micros('1970-01-01T00:00:01Z'), 1000000);
      expect(rfc3339Micros('bad'), isNull);
      const us = 1764400000123456;
      expect(rfc3339Micros(microsToRfc3339(us)), us);
    });

    test('query document parsing', () {
      final d = RestDoc.fromJson({
        'name': 'projects/p/databases/(default)/documents/gyms/GYM-1/members/m-9',
        'fields': {
          'name': {'stringValue': 'Sara'},
          'updated_at': {'integerValue': '55'},
          'server_at': {'timestampValue': '1970-01-01T00:00:02.5Z'},
        },
      });
      expect(d.id, 'm-9');
      expect(d.data['name'], 'Sara');
      expect(d.data['updated_at'], 55);
      expect(d.serverAtMicros, 2500000);
    });

    test('error codes', () {
      expect(restCodeFromStatus('PERMISSION_DENIED', 403), 'permission-denied');
      expect(restCodeFromStatus(null, 503), 'unavailable');
      expect(authCodeFromMessage('OPERATION_NOT_ALLOWED : anon off'), 'operation-not-allowed');
      expect(authCodeFromMessage('INVALID_REFRESH_TOKEN'), 'user-token-invalid');
    });
  });
}
