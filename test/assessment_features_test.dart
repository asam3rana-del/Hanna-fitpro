import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_fitness/models/models.dart';
import 'package:hanna_fitness/utils/fmt.dart';

MemberSummary _m({String? dob, String? joinedOn, String? lastVisit, String? endDate, String status = 'active'}) =>
    MemberSummary(
      member: Member(id: 'm1', code: 'GM-0001', name: 'Test', dob: dob, joinedOn: joinedOn, status: status),
      hasPhoto: false,
      endDate: endDate,
      lastVisit: lastVisit,
    );

void main() {
  final today = Fmt.today();
  String ago(int d) => Fmt.ymd(today.subtract(Duration(days: d)));
  String ahead(int d) => Fmt.ymd(today.add(Duration(days: d)));

  group('birthdays', () {
    test('today and within window', () {
      final t = DateTime.utc(2026, 11, 29);
      expect(_m(dob: '1995-11-29').birthdayIn(t), 0);
      expect(_m(dob: '1995-12-02').birthdayIn(t, within: 7), 3);
      expect(_m(dob: '1995-12-20').birthdayIn(t, within: 7), isNull);
      expect(_m().birthdayIn(t, within: 7), isNull);
    });

    test('window crosses new year', () {
      expect(_m(dob: '2000-01-02').birthdayIn(DateTime.utc(2026, 12, 30), within: 7), 3);
    });
  });

  group('absent members', () {
    test('daysSinceVisit', () {
      expect(_m(lastVisit: ago(5)).daysSinceVisit(today), 5);
      expect(_m().daysSinceVisit(today), isNull);
    });

    test('active member not seen for N days is absent', () {
      expect(_m(lastVisit: ago(10), endDate: ahead(20)).isAbsent(today, 7, 3), isTrue);
      expect(_m(lastVisit: ago(2), endDate: ahead(20)).isAbsent(today, 7, 3), isFalse);
    });

    test('expired membership is not counted as absent', () {
      expect(_m(lastVisit: ago(30), endDate: ago(5)).isAbsent(today, 7, 3), isFalse);
    });

    test('never visited counts only after join + N days', () {
      expect(_m(joinedOn: ago(10), endDate: ahead(20)).isAbsent(today, 7, 3), isTrue);
      expect(_m(joinedOn: ago(2), endDate: ahead(20)).isAbsent(today, 7, 3), isFalse);
    });
  });

  group('enquiries', () {
    test('map round trip and defaults', () {
      const e = Enquiry(
          id: 'e1', name: 'Ali', phone: '0300', interest: 'Weight loss', source: 'facebook', followUp: '2026-12-01');
      final back = Enquiry.fromMap({...e.toMap(), 'id': 'e1'});
      expect(back.name, 'Ali');
      expect(back.source, 'facebook');
      expect(back.followUp, '2026-12-01');
      expect(back.status, 'new');
      expect(back.open, isTrue);

      final d = Enquiry.fromMap({'id': 'x', 'name': 'B', 'status': 'joined'});
      expect(d.source, 'walk-in');
      expect(d.open, isFalse);
    });
  });
}
