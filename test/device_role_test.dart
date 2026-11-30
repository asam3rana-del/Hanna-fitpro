import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hanna_fitness/models/models.dart';
import 'package:hanna_fitness/services/session.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Session.username = null;
    Session.displayName = '';
    Session.role = 'reception';
    Session.deviceAccess = 'admin';
  });

  test('admin account is capped to reception on a reception device', () async {
    SharedPreferences.setMockInitialValues({'sync_device_access': 'reception'});
    await Session.start(const AppUser(
      id: 'owner',
      username: 'owner',
      displayName: 'Owner',
      passwordHash: 'hash',
      role: 'admin',
    ));
    expect(Session.isAdmin, isFalse);
    expect(Session.role, 'reception');
  });

  test('admin account is capped to manager on a manager device', () async {
    SharedPreferences.setMockInitialValues({'sync_device_access': 'manager'});
    await Session.start(const AppUser(
      id: 'owner',
      username: 'owner',
      displayName: 'Owner',
      passwordHash: 'hash',
      role: 'admin',
    ));
    expect(Session.isAdmin, isFalse);
    expect(Session.isManager, isTrue);
  });

  test('verified owner device retains admin role', () async {
    SharedPreferences.setMockInitialValues({'sync_device_access': 'admin'});
    await Session.start(const AppUser(
      id: 'owner',
      username: 'owner',
      displayName: 'Owner',
      passwordHash: 'hash',
      role: 'admin',
    ));
    expect(Session.isAdmin, isTrue);
  });
}
