import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_info.dart';
import '../utils/loc.dart';

/// App ke andar "naya update aaya hai" (Play Store ke baghair) — Hanna Installment wala tareeqa.
///
/// Public file [AppInfo.updateUrl] (repo `hanna-updates`, file `fitness.json`, tafseel docs/UPDATES.md):
/// ```json
/// {
///   "android": {"version": "1.0.31", "build": 31, "url": "https://.../app-release.apk", "sha256": "...", "notes": "Kya naya hai"},
///   "windows": {"version": "1.0.31", "build": 31, "url": "https://.../HannaFitness-Setup.exe", "sha256": "...", "notes": ""},
///   "min_build": 0
/// }
/// ```
/// App ka build ([AppInfo.build] = CI run number) chhota ho to dialog. Mobile: APK app ke andar download, phir
/// Android ka "Update" parda (purani app ke upar — data aur license wahi). PC: Setup download, sha256 milao, chup
/// chaap install, app khud dobara khulti hai. `min_build` se purani app par dialog band nahi hota (zaroori update).
/// Hifazat: sirf https; Android sirf usi signing key wali APK ko update maanta hai; sha256 na mile to install nahi.
class UpdateInfo {
  final String version;
  final int build;
  final String url;
  final String notes;
  final int minBuild;
  final String sha256;

  const UpdateInfo({
    required this.version,
    required this.build,
    required this.url,
    this.notes = '',
    this.minBuild = 0,
    this.sha256 = '',
  });

  String get _path => url.toLowerCase().split('?').first;
  bool get isWindowsInstaller => _path.endsWith('.exe');
  bool get isApk => _path.endsWith('.apk');

  bool newerThan(int current) => build > current;
  bool requiredFor(int current) => current < minBuild && build > current;
}

/// PURE (test hota hai). [platform]: 'android' / 'windows' / 'ios'. Ghalat / adhuri file = null.
UpdateInfo? parseUpdateInfo(String body, String platform) {
  try {
    final j = jsonDecode(body);
    if (j is! Map) return null;
    final m = j[platform];
    if (m is! Map) return null;
    final build = m['build'];
    final url = m['url'];
    if (build is! num || url is! String || !url.startsWith('https://')) return null;
    final minBuild = m['min_build'] ?? j['min_build'];
    return UpdateInfo(
      version: '${m['version'] ?? ''}',
      build: build.toInt(),
      url: url,
      notes: '${m['notes'] ?? ''}',
      minBuild: minBuild is num ? minBuild.toInt() : 0,
      sha256: '${m['sha256'] ?? ''}'.trim().toLowerCase(),
    );
  } catch (_) {
    return null;
  }
}

class UpdateService {
  UpdateService._();

  static const _kLast = 'update_last_check';
  static const _every = Duration(hours: 6);
  static bool _showing = false;

  /// Chalta download: null = kuch nahi, warna 0..1 (0 = size pata nahi).
  static final ValueNotifier<double?> downloading = ValueNotifier<double?>(null);
  static bool get busy => downloading.value != null;
  static bool _cancel = false;

  /// Download poora hua magar app peeche thi: saamne aate hi installer.
  static String? _readyApk;
  static _Lifecycle? _lifecycle;

  /// CI build number (local build par 0 => auto check band).
  static int get currentBuild => int.tryParse(AppInfo.build) ?? 0;

  /// Aakhri nakaam koshish ki wajah.
  static String lastError = '';

  static String? get _platform {
    if (kIsWeb) return null;
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    if (Platform.isIOS) return 'ios';
    return null;
  }

  /// Pehle raw.githubusercontent, na khule (kuch ISP / DNS) to GitHub API, phir jsDelivr CDN.
  static List<(Uri, Map<String, String>)> _sources() {
    final t = '${DateTime.now().millisecondsSinceEpoch ~/ 60000}';
    final raw = Uri.parse(AppInfo.updateUrl);
    final out = <(Uri, Map<String, String>)>[(raw.replace(queryParameters: {'t': t}), const {})];
    final seg = raw.pathSegments;
    if (raw.host == 'raw.githubusercontent.com' && seg.length >= 4) {
      final owner = seg[0], repo = seg[1], branch = seg[2], path = seg.sublist(3).join('/');
      out.add((
        Uri.https('api.github.com', '/repos/$owner/$repo/contents/$path', {'ref': branch}),
        const {'Accept': 'application/vnd.github.raw', 'User-Agent': 'hanna-fitness'},
      ));
      out.add((Uri.https('cdn.jsdelivr.net', '/gh/$owner/$repo@$branch/$path', {'t': t}), const {}));
    }
    return out;
  }

  static Future<({UpdateInfo? info, String error})> fetchDetailed() async {
    final plat = _platform;
    if (plat == null || AppInfo.updateUrl.isEmpty) return (info: null, error: 'not supported');
    final errors = <String>[];
    for (final (uri, headers) in _sources()) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      try {
        final req = await client.getUrl(uri);
        headers.forEach(req.headers.set);
        final res = await req.close().timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) {
          await res.drain<void>();
          errors.add('${uri.host}: HTTP ${res.statusCode}');
          continue;
        }
        final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 10));
        if (body.length > 20000) {
          errors.add('${uri.host}: too big');
          continue;
        }
        final info = parseUpdateInfo(body, plat);
        if (info == null) {
          errors.add('${uri.host}: bad file');
          continue;
        }
        lastError = '';
        return (info: info, error: '');
      } on HandshakeException catch (_) {
        errors.add('${uri.host}: secure connection failed (date/time?)');
      } on SocketException catch (e) {
        errors.add('${uri.host}: ${e.osError?.message ?? e.message}');
      } on TimeoutException catch (_) {
        errors.add('${uri.host}: timeout');
      } catch (e) {
        errors.add('${uri.host}: $e');
      } finally {
        client.close(force: true);
      }
    }
    lastError = errors.join(' | ');
    return (info: null, error: lastError);
  }

  /// App khulne par: 6 ghante mein ek dafa, chup chaap. Kabhi app nahi rokta.
  static Future<void> checkOnStart(BuildContext context) async {
    final cur = currentBuild;
    if (cur <= 0 || _showing) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_kLast) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - last < _every.inMilliseconds && now >= last) return;
      final info = (await fetchDetailed()).info;
      if (info == null) return;
      await prefs.setInt(_kLast, now);
      if (!info.newerThan(cur) || !context.mounted) return;
      await _dialog(context, info, required: info.requiredFor(cur));
    } catch (_) {}
  }

  /// Settings > "Check for update".
  static Future<void> checkNow(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    if (busy) {
      _showProgress(context);
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text(Loc.t('Checking for update...', 'اپڈیٹ دیکھ رہے ہیں...'))));
    final r = await fetchDetailed();
    final info = r.info;
    if (!context.mounted) return;
    messenger.hideCurrentSnackBar();
    final cur = currentBuild;
    if (info == null) {
      messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 10),
        content: Text('${Loc.t('Could not check for update.', 'اپڈیٹ چیک نہیں ہو سکا۔')}\n${r.error}'),
      ));
      return;
    }
    if (!info.newerThan(cur)) {
      messenger.showSnackBar(SnackBar(
          content: Text(Loc.t('You have the latest version (build $cur).', 'آپ کے پاس نیا ورژن ہے (build $cur)۔'))));
      return;
    }
    await _dialog(context, info, required: info.requiredFor(cur));
  }

  static Future<void> _dialog(BuildContext context, UpdateInfo info, {required bool required}) async {
    _showing = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: !required,
        builder: (ctx) => PopScope(
          canPop: !required,
          child: AlertDialog(
            icon: const Icon(Icons.system_update, size: 36),
            title: Text(required
                ? Loc.t('Update required', 'اپڈیٹ ضروری ہے')
                : Loc.t('New update available', 'نیا اپڈیٹ آ گیا ہے')),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${AppInfo.appName} ${info.version} (build ${info.build})',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                if (info.notes.trim().isNotEmpty) ...[const SizedBox(height: 8), Text(info.notes.trim())],
                const SizedBox(height: 10),
                Text(
                  Loc.t('Install it over the current app. Do NOT uninstall — your data and license stay.',
                      'موجودہ ایپ کے اوپر انسٹال کریں۔ ان انسٹال نہ کریں — ڈیٹا اور لائسنس وہی رہیں گے۔'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ]),
            ),
            actions: [
              if (!required) TextButton(onPressed: () => Navigator.pop(ctx), child: Text(Loc.t('Later', 'بعد میں'))),
              FilledButton.icon(
                icon: const Icon(Icons.system_update_alt),
                label: Text(Loc.t('Update now', 'ابھی اپڈیٹ کریں')),
                onPressed: () async {
                  if (busy) {
                    Navigator.pop(ctx);
                    _showProgress(context);
                    return;
                  }
                  if (!kIsWeb && Platform.isWindows && info.isWindowsInstaller) {
                    Navigator.pop(ctx);
                    await _installWindows(context, info);
                    return;
                  }
                  if (!kIsWeb && Platform.isAndroid && info.isApk) {
                    Navigator.pop(ctx);
                    await _installAndroid(context, info);
                    return;
                  }
                  final ok = await launchUrl(Uri.parse(info.url), mode: LaunchMode.externalApplication);
                  if (!ok && ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(info.url)));
                  }
                  if (!required && ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      _showing = false;
    }
  }

  /// Progress dialog: "Background" = band, download chalta rahe; "Cancel" = rok do.
  static void _showProgress(BuildContext context) {
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => ValueListenableBuilder<double?>(
        valueListenable: downloading,
        builder: (_, v, __) {
          if (v == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (ctx.mounted && Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
            });
          }
          final p = v ?? 0;
          return AlertDialog(
            title: Text(Loc.t('Downloading update...', 'اپڈیٹ ڈاؤن لوڈ ہو رہا ہے...')),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              LinearProgressIndicator(value: p > 0 ? p : null),
              const SizedBox(height: 8),
              Text(p > 0 ? '${(p * 100).round()}%' : ''),
              const SizedBox(height: 8),
              Text(
                Loc.t('You can keep using the app — it will ask to install when ready.',
                    'آپ ایپ استعمال کرتے رہیں — تیار ہونے پر انسٹال پوچھے گی۔'),
                style: const TextStyle(fontSize: 12.5),
              ),
            ]),
            actions: [
              TextButton(
                onPressed: () {
                  _cancel = true;
                  Navigator.pop(ctx);
                },
                child: Text(Loc.t('Cancel', 'منسوخ')),
              ),
              FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(Loc.t('Background', 'پیچھے چلنے دیں'))),
            ],
          );
        },
      ),
    );
  }

  /// Temp folder mein download; sha256 mile to milao. Kamyab => file; Cancel => null; ghalti => throw.
  static Future<File?> _download(BuildContext context, UpdateInfo info, String fileName) async {
    _cancel = false;
    downloading.value = 0;
    _showProgress(context);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    File? file;
    try {
      final dir = await getTemporaryDirectory();
      file = File('${dir.path}${Platform.pathSeparator}$fileName');
      final req = await client.getUrl(Uri.parse(info.url));
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final total = res.contentLength;
      final sink = file.openWrite();
      var got = 0;
      final hashSink = _DigestSink();
      final hasher = crypto.sha256.startChunkedConversion(hashSink);
      try {
        await for (final chunk in res) {
          if (_cancel) break;
          sink.add(chunk);
          hasher.add(chunk);
          got += chunk.length;
          if (total > 0) downloading.value = got / total;
        }
      } finally {
        await sink.close();
        hasher.close();
      }
      if (_cancel) {
        _tryDelete(file);
        return null;
      }
      if (total > 0 && got != total) {
        _tryDelete(file);
        throw const HttpException('Download incomplete (internet dropped)');
      }
      if (info.sha256.isNotEmpty && hashSink.value?.toString() != info.sha256) {
        _tryDelete(file);
        throw const FormatException('Downloaded file does not match (sha256) — not installed.');
      }
      return file;
    } finally {
      client.close(force: true);
      downloading.value = null;
    }
  }

  static void _tryDelete(File f) {
    try {
      f.deleteSync();
    } catch (_) {}
  }

  static Future<void> _failed(BuildContext context, UpdateInfo info, Object e) async {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(Loc.t('Update failed: $e — opening the download link.', 'اپڈیٹ ناکام: $e — لنک کھول رہے ہیں۔'))));
    await launchUrl(Uri.parse(info.url), mode: LaunchMode.externalApplication);
  }

  /// PC: Setup chup chaap (`/VERYSILENT`) — installer purani app band karta hai, nayi lagata hai aur khud kholta
  /// hai (installer.iss [Run] WizardSilent). Data (%APPDATA%) aur license wahi.
  static Future<void> _installWindows(BuildContext context, UpdateInfo info) async {
    try {
      final file = await _download(context, info, 'HannaFitness-Setup-${info.build}.exe');
      if (file == null) return;
      await Process.start(
        file.path,
        ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS'],
        mode: ProcessStartMode.detached,
      );
      exit(0);
    } catch (e) {
      if (context.mounted) await _failed(context, info, e);
    }
  }

  /// Mobile: APK app ke cache mein, phir Android ka "Update" parda (aakhir mein ek tap user ka).
  static Future<void> _installAndroid(BuildContext context, UpdateInfo info) async {
    _lifecycle ??= _Lifecycle()..attach();
    try {
      try {
        final dir = await getTemporaryDirectory();
        for (final f in dir.listSync()) {
          if (f is File && f.path.contains('hanna-fitness-update-') && f.path.endsWith('.apk')) f.deleteSync();
        }
      } catch (_) {}
      final file = await _download(context, info, 'hanna-fitness-update-${info.build}.apk');
      if (file == null) return;
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await _openInstaller(file.path);
      } else {
        _readyApk = file.path;
      }
    } catch (e) {
      if (context.mounted) await _failed(context, info, e);
    }
  }

  static Future<void> _openInstaller(String path) async {
    final r = await OpenFilex.open(path, type: 'application/vnd.android.package-archive');
    if (r.type != ResultType.done) throw Exception(r.message.isEmpty ? r.type.name : r.message);
  }

  static Future<void> _onResumed() async {
    final path = _readyApk;
    if (path == null) return;
    _readyApk = null;
    try {
      if (File(path).existsSync()) await _openInstaller(path);
    } catch (_) {}
  }
}

class _Lifecycle with WidgetsBindingObserver {
  void attach() => WidgetsBinding.instance.addObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) UpdateService._onResumed();
  }
}

class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
