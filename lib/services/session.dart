import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// Login shuda user (is device par). Roles:
///  * admin — sab kuch (users, settings, delete, reports)
///  * manager — sab kuch siwaye users / cloud settings
///  * reception — members, check-in, fees (reports / expenses / delete nahi)
class Session {
  Session._();

  static String? username;
  static String displayName = '';
  static String role = 'reception';

  /// Trusted device-level ceiling populated from the approved gym_members document.
  /// Standalone/offline installs default to admin until a cloud device policy is received.
  static String deviceAccess = 'admin';

  static String _effectiveRole(String requested, String access) {
    if (access == 'admin') return requested;
    if (access == 'manager') return requested == 'admin' ? 'manager' : requested;
    return 'reception';
  }

  static bool get isLoggedIn => username != null;
  static bool get isAdmin => role == 'admin';
  static bool get isManager => role == 'manager';
  static bool get canManage => isAdmin || isManager;

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    username = p.getString('session_username');
    displayName = p.getString('session_display') ?? '';
    deviceAccess = p.getString('sync_device_access') ?? 'admin';
    role = username == null ? 'reception' : _effectiveRole(p.getString('session_role') ?? 'reception', deviceAccess);
  }

  static Future<void> start(AppUser u) async {
    username = u.username;
    displayName = u.displayName;
    final p = await SharedPreferences.getInstance();
    deviceAccess = p.getString('sync_device_access') ?? 'admin';
    role = _effectiveRole(u.role, deviceAccess);
    await p.setString('session_username', u.username);
    await p.setString('session_display', u.displayName);
    await p.setString('session_role', u.role);
    await p.setString('last_username', u.username);
  }

  /// Apply the Firebase-approved device role immediately after membership verification.
  /// A synced admin account cannot elevate a reception-only device.
  static Future<void> applyDeviceAccess({required bool owner, required String access}) async {
    final normalized = owner ? 'admin' : (access == 'manager' ? 'manager' : 'reception');
    deviceAccess = normalized;
    final p = await SharedPreferences.getInstance();
    await p.setString('sync_device_access', normalized);
    if (username != null) {
      // session_role = login wale user ka asal rol; is device ki hadd ke hisaab se kam / poora.
      role = _effectiveRole(p.getString('session_role') ?? role, normalized);
    }
  }

  static Future<String> lastUsername() async {
    final p = await SharedPreferences.getInstance();
    return p.getString('last_username') ?? '';
  }

  static Future<void> clear() async {
    username = null;
    displayName = '';
    role = 'reception';
    final p = await SharedPreferences.getInstance();
    await p.remove('session_username');
    await p.remove('session_display');
    await p.remove('session_role');
  }

  static String roleLabel(String r) {
    switch (r) {
      case 'admin':
        return 'Owner / Admin';
      case 'manager':
        return 'Manager';
      default:
        return 'Reception';
    }
  }
}
