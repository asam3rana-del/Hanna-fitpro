import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../db/gym_db.dart';
import '../db/user_repository.dart';
import '../sync/gym_sync.dart';
import 'audit.dart';
import 'photo_service.dart';

/// Backup / Restore + roz ka khud-kaar (auto) backup (aakhri 7 din device par).
class BackupService {
  BackupService._();

  static bool get _desktop => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  static String _stamp() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}${two(n.month)}${two(n.day)}-${two(n.hour)}${two(n.minute)}';
  }

  /// SQLite-consistent snapshot. VACUUM INTO reads a single consistent database
  /// image, including committed WAL content, without racing a live file copy.
  static Future<File> _snapshot(String targetPath) async {
    final db = await GymDb.instance.database;
    final out = File(targetPath);
    await out.parent.create(recursive: true);
    // SQLite VACUUM INTO refuses to overwrite an existing destination.
    if (await out.exists()) await out.delete();
    try {
      await db.execute('VACUUM INTO ?', [targetPath]);
    } catch (e) {
      // Purane Android (SQLite 3.27 se pehle) par VACUUM INTO nahi hota. Wahan pehle WAL ko file mein likho
      // (checkpoint TRUNCATE), phir copy — aur neeche integrity check copy ko jaanchta hai.
      try {
        if (await out.exists()) await out.delete();
      } catch (_) {}
      try {
        final r = await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
        final busy = r.isEmpty ? 0 : ((r.first.values.first as num?)?.toInt() ?? 0);
        if (busy != 0) throw StateError('database busy');
        await File(await GymDb.instance.path).copy(targetPath);
      } catch (e2) {
        throw StateError('Could not create a consistent SQLite backup: $e / $e2');
      }
    }
    final problem = await checkBackupFile(out);
    if (problem != null) {
      try {
        await out.delete();
      } catch (_) {}
      throw StateError('Backup check failed: $problem');
    }
    return out;
  }

  /// Backup file ki jaanch: SQLite hai, Hanna Fitness ki tables hain, `PRAGMA integrity_check` = ok, aur
  /// is app se naye version ki nahi. null = theek, warna wajah.
  static Future<String?> checkBackupFile(File f) async {
    try {
      final raf = await f.open();
      final head = await raf.read(16);
      await raf.close();
      if (String.fromCharCodes(head.take(15)) != 'SQLite format 3') return 'not a database file';
      final db = await openDatabase(f.path, readOnly: true, singleInstance: false);
      try {
        final t = (await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'")).map((r) => '${r['name']}').toSet();
        for (final need in ['members', 'memberships', 'payments', 'settings']) {
          if (!t.contains(need)) return 'missing table $need';
        }
        final ok = await db.rawQuery('PRAGMA integrity_check');
        final first = ok.isEmpty ? '' : '${ok.first.values.first}';
        if (first.toLowerCase() != 'ok') return 'damaged file ($first)';
        final v = await db.getVersion();
        if (v > GymDb.schemaVersion) return 'made by a newer app version — update the app first';
        return null;
      } finally {
        await db.close();
      }
    } catch (e) {
      return '$e';
    }
  }

  /// Backup file bana kar share (phone) ya "Save as" (PC). Wapas: user ke liye message.
  static Future<String> exportBackup() async {
    final name = 'HannaFitness-backup-${_stamp()}.hfbackup';
    if (_desktop) {
      final path = await FilePicker.platform.saveFile(dialogTitle: 'Save backup', fileName: name);
      if (path == null || path.isEmpty) return 'Cancelled';
      await _snapshot(path);
      return 'Backup saved: $path';
    }
    final tmp = await getTemporaryDirectory();
    final f = await _snapshot(p.join(tmp.path, name));
    await Share.shareXFiles([XFile(f.path)], subject: 'Hanna Fitness backup ${_stamp()}');
    return 'Backup ready — save it to Google Drive / WhatsApp / USB';
  }

  /// File chun kar poora data us backup se badal do. Wapas: message (null = cancel).
  /// Restore is refused unless a verified safety snapshot can be made first.
  /// The selected backup is staged and validated beside the live DB, then swapped
  /// with a rollback file so a failed copy/open never leaves a partial database.
  static Future<String?> restoreBackup() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.any, withData: false);
    final path = res?.files.single.path;
    if (path == null) return null;
    final file = File(path);
    final problem = await checkBackupFile(file);
    if (problem != null) return 'This file cannot be restored: $problem';

    final dbPath = await GymDb.instance.path;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final staged = File('$dbPath.restore-stage-$stamp');
    final rollback = File('$dbPath.restore-rollback-$stamp');
    var originalMoved = false;

    // Safety backup failure is a hard stop. Never proceed without a verified copy.
    try {
      final dir = await _autoDir();
      await _snapshot(p.join(dir.path, 'before-restore-$stamp.hfbackup'));
    } catch (e) {
      return 'Restore cancelled: a verified safety backup could not be created. $e';
    }

    try {
      // Stage on the same volume as the live DB so rename is an atomic file operation.
      await file.copy(staged.path);
      final stagedProblem = await checkBackupFile(staged);
      if (stagedProblem != null) {
        return 'Restore cancelled: staged backup verification failed: $stagedProblem';
      }

      await GymDb.instance.close();
      // Remove stale SQLite sidecars before swapping database files.
      for (final ext in ['-wal', '-shm', '-journal']) {
        final sidecar = File('$dbPath$ext');
        if (await sidecar.exists()) await sidecar.delete();
      }

      final current = File(dbPath);
      if (await current.exists()) {
        await current.rename(rollback.path);
        originalMoved = true;
      }
      await staged.rename(dbPath);

      try {
        // Opening performs any required schema migration on the restored database.
        await GymDb.instance.database;
        await GymSettings.load();
        PhotoService.clearAll();
        await GymSync.resetMarkers();
        GymDb.instance.notifyChanged();
        await Audit.log('restore');
      } catch (e) {
        // New DB failed to open or initialize: put the untouched original back.
        await GymDb.instance.close();
        final installed = File(dbPath);
        if (await installed.exists()) await installed.delete();
        if (originalMoved && await rollback.exists()) {
          await rollback.rename(dbPath);
          originalMoved = false;
        }
        await GymDb.instance.database;
        return 'Restore failed, your previous data is back: $e';
      }

      if (originalMoved && await rollback.exists()) {
        // Cleanup is best-effort; a leftover rollback file is safer than undoing a valid restore.
        try {
          await rollback.delete();
        } catch (_) {}
      }
      originalMoved = false;
      return 'Restore complete ✓';
    } catch (e) {
      // Covers copy/rename failures, including Windows file replacement failures.
      try {
        await GymDb.instance.close();
        final current = File(dbPath);
        if (originalMoved && await rollback.exists()) {
          if (await current.exists()) await current.delete();
          await rollback.rename(dbPath);
          originalMoved = false;
        }
        await GymDb.instance.database;
      } catch (recoveryError) {
        return 'Restore failed: $e. Automatic recovery also failed: $recoveryError. Keep the verified before-restore backup and do not continue using this device.';
      }
      return 'Restore failed; the previous database was recovered: $e';
    } finally {
      if (await staged.exists()) {
        try {
          await staged.delete();
        } catch (_) {}
      }
    }
  }

  static Future<Directory> _autoDir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, 'auto_backups'));
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// App khulne par din mein ek dafa. Aakhri 7 rakhta hai.
  static Future<void> autoBackupIfDue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final today = DateTime.now().toIso8601String().substring(0, 10);
      if (prefs.getString('auto_backup_day') == today) return;
      final dir = await _autoDir();
      final made = await _snapshot(p.join(dir.path, 'auto-$today.hfbackup'));
      await prefs.setString('auto_backup_day', today);
      await copyToMirror(made);
      final files = dir.listSync().whereType<File>().where((f) => p.basename(f.path).startsWith('auto-')).toList()
        ..sort((a, b) => b.path.compareTo(a.path));
      for (final f in files.skip(7)) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }

  // ---------------- doosra folder (PC) — Hanna Installment wala ----------------

  /// PC par har roz ke backup ki ek aur copy user ke chune folder mein (D: drive / USB). C: drive ya Windows
  /// kharab ho to data wahan se wapas. Khali = band.
  static const _kMirror = 'backup_mirror_dir';
  static const mirrorKeep = 30;
  static bool get mirrorSupported => _desktop;

  static Future<String> mirrorDir() async {
    try {
      return (await SharedPreferences.getInstance()).getString(_kMirror)?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> setMirrorDir(String path) async {
    final prefs = await SharedPreferences.getInstance();
    if (path.trim().isEmpty) {
      await prefs.remove(_kMirror);
    } else {
      await prefs.setString(_kMirror, path.trim());
    }
  }

  /// [file] ki copy doosre folder (`<folder>\HannaFitness-Backups`) mein; purane 30 ke baad khud hat'te hain.
  /// Folder na mile (USB nikli hui) to chup chaap false — asal backup theek.
  static Future<bool> copyToMirror(File file) async {
    if (!mirrorSupported) return false;
    final base = await mirrorDir();
    if (base.isEmpty) return false;
    try {
      if (!await Directory(base).exists()) return false;
      final dir = Directory(p.join(base, 'HannaFitness-Backups'));
      if (!await dir.exists()) await dir.create(recursive: true);
      await file.copy(p.join(dir.path, p.basename(file.path)));
      final old = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.hfbackup')).toList()
        ..sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
      for (final f in old.skip(mirrorKeep)) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Abhi ek backup bana kar doosre folder mein (Settings ka "Copy now"). Wapas: kamyab?
  static Future<bool> mirrorNow() async {
    try {
      final dir = await _autoDir();
      final made = await _snapshot(p.join(dir.path, 'manual-${_stamp()}.hfbackup'));
      return copyToMirror(made);
    } catch (_) {
      return false;
    }
  }

  /// Device par rakhe auto backups (naya pehle).
  static Future<List<File>> autoBackups() async {
    try {
      final dir = await _autoDir();
      final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.hfbackup')).toList()
        ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      return files;
    } catch (_) {
      return [];
    }
  }

  /// Auto backup ko share / save (agar phone hi badal raha ho).
  static Future<void> shareFile(File f) async {
    if (_desktop) {
      final path = await FilePicker.platform.saveFile(dialogTitle: 'Save backup', fileName: p.basename(f.path));
      if (path != null && path.isNotEmpty) await f.copy(path);
      return;
    }
    await Share.shareXFiles([XFile(f.path)], subject: 'Hanna Fitness backup');
  }

  /// Text (CSV) file share / save.
  static Future<String> shareText(String fileName, String content) async {
    if (_desktop) {
      final path = await FilePicker.platform.saveFile(dialogTitle: 'Save file', fileName: fileName);
      if (path == null || path.isEmpty) return 'Cancelled';
      await File(path).writeAsString(content);
      return 'Saved: $path';
    }
    final tmp = await getTemporaryDirectory();
    final f = File(p.join(tmp.path, fileName));
    await f.writeAsString(content);
    await Share.shareXFiles([XFile(f.path)], subject: fileName);
    return 'Ready to share';
  }
}
