import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_fitness/models/models.dart';
import 'package:hanna_fitness/services/audit.dart';
import 'package:hanna_fitness/services/perm.dart';
import 'package:hanna_fitness/services/session.dart';
import 'package:hanna_fitness/sync/gym_sync.dart';
import 'package:hanna_fitness/utils/fmt.dart';

void main() {
  group('staff permissions', () {
    final today = Fmt.todayYmd();
    final old = Fmt.ymd(Fmt.today().subtract(const Duration(days: 3)));

    test('reception cannot delete, refund or see audit', () {
      Session.role = 'reception';
      expect(Perm.canDeletePayment(today), isFalse);
      expect(Perm.canVoidSale(today), isFalse);
      expect(Perm.canRefund, isFalse);
      expect(Perm.canExpenses, isFalse);
      expect(Perm.canSeeAudit, isFalse);
      expect(() => Perm.require(Perm.canRefund, 'refund'), throwsA(isA<PermissionDenied>()));
    });

    test('manager: refunds yes, delete only today', () {
      Session.role = 'manager';
      expect(Perm.canRefund, isTrue);
      expect(Perm.canDeletePayment(today), isTrue);
      expect(Perm.canDeletePayment(old), isFalse);
      expect(Perm.canVoidSale(old), isFalse);
      expect(Perm.canSeeAudit, isFalse);
    });

    test('owner can do everything', () {
      Session.role = 'admin';
      expect(Perm.canDeletePayment(old), isTrue);
      expect(Perm.canVoidSale(old), isTrue);
      expect(Perm.canSeeAudit, isTrue);
    });
  });

  group('join key', () {
    test('new keys are 10 chars from the safe alphabet', () {
      final a = GymSync.newJoinKey();
      final b = GymSync.newJoinKey();
      expect(a.length, 10);
      expect(RegExp(r'^[A-HJ-NP-Z2-9]{10}$').hasMatch(a), isTrue);
      expect(a == b, isFalse);
    });

    test('typed key is cleaned and shown grouped', () {
      expect(GymSync.cleanJoinKey(' abcde-fghjk '), 'ABCDEFGHJK');
      expect(GymSync.prettyJoinKey('ABCDEFGHJK'), 'ABCDE-FGHJK');
    });
  });

  group('refunds & audit', () {
    test('refund row is recognised', () {
      final p = Payment.fromMap({'id': 'r1', 'member_id': 'm', 'amount': -500, 'paid_on': '2026-11-29', 'kind': 'refund', 'ref_id': 'p1'});
      expect(p.isRefund, isTrue);
      expect(p.refId, 'p1');
      final q = Payment.fromMap({'id': 'p1', 'member_id': 'm', 'amount': 3000, 'paid_on': '2026-11-29'});
      expect(q.isRefund, isFalse);
      expect(q.kind, 'payment');
    });

    test('audit entry parsing and risk flag', () {
      final e = AuditEntry.fromMap({'id': 'a', 'at': 5, 'action': 'payment_delete', 'amount': 1200, 'user': 'Ali'});
      expect(e.risky, isTrue);
      expect(e.amount, 1200);
      expect(AuditEntry.fromMap({'id': 'b', 'action': 'payment'}).risky, isFalse);
      for (final a in Audit.risky) {
        expect(Audit.actions.containsKey(a), isTrue, reason: a);
      }
    });
  });
}
