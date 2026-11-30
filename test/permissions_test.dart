import 'package:flutter_test/flutter_test.dart';
import 'package:hanna_fitness/services/perm.dart';
import 'package:hanna_fitness/services/session.dart';

void main() {
  setUp(() {
    Session.username = 'reception1';
    Session.displayName = 'Reception';
    Session.role = 'reception';
  });

  tearDown(() {
    Session.username = null;
    Session.displayName = '';
    Session.role = 'reception';
  });

  test('reception can receive a fee and create a counter sale', () {
    expect(() => Perm.authorizeWrite('payments', 'insert', {'kind': 'payment'}), returnsNormally);
    expect(() => Perm.authorizeWrite('sales', 'insert', {'status': 'done'}), returnsNormally);
    expect(() => Perm.authorizeWrite('stock_moves', 'insert', {'kind': 'sale'}), returnsNormally);
  });

  test('reception cannot change staff, settings, expenses or stock purchases', () {
    expect(() => Perm.authorizeWrite('users', 'insert', {'role': 'reception'}), throwsA(isA<PermissionDenied>()));
    expect(() => Perm.authorizeWrite('settings', 'update', {'value': 'x'}), throwsA(isA<PermissionDenied>()));
    expect(() => Perm.authorizeWrite('expenses', 'insert', {'amount': 10}), throwsA(isA<PermissionDenied>()));
    expect(() => Perm.authorizeWrite('stock_moves', 'insert', {'kind': 'purchase'}), throwsA(isA<PermissionDenied>()));
    expect(() => Perm.authorizeWrite('payments', 'insert', {'kind': 'refund'}), throwsA(isA<PermissionDenied>()));
  });

  test('manager can manage operations but cannot manage users or settings', () {
    Session.role = 'manager';
    expect(() => Perm.authorizeWrite('expenses', 'insert', {'amount': 10}), returnsNormally);
    expect(() => Perm.authorizeWrite('stock_moves', 'insert', {'kind': 'purchase'}), returnsNormally);
    expect(() => Perm.authorizeWrite('users', 'update', {'role': 'admin'}), throwsA(isA<PermissionDenied>()));
    expect(() => Perm.authorizeWrite('settings', 'update', {'value': 'x'}), throwsA(isA<PermissionDenied>()));
  });

  test('audit history is append-only even for owner', () {
    Session.role = 'admin';
    expect(() => Perm.authorizeWrite('audit_log', 'insert', {'action': 'login'}), returnsNormally);
    expect(() => Perm.authorizeWrite('audit_log', 'update', {'summary': 'edited'}), throwsA(isA<PermissionDenied>()));
  });
}
