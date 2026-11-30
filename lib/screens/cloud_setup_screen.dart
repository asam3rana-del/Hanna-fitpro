import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db/user_repository.dart';
import '../services/session.dart';
import '../sync/cloud_config_store.dart';
import '../sync/gym_sync.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import '../widgets/ui.dart';

/// Online sync (mobile + PC, kai devices) ka setup: Firebase project + Gym Code.
class CloudSetupScreen extends StatefulWidget {
  /// true = login screen se "maujooda gym jorein" (sync ke baad wapas login par).
  final bool joining;
  const CloudSetupScreen({super.key, this.joining = false});

  @override
  State<CloudSetupScreen> createState() => _CloudSetupScreenState();
}

class _CloudSetupScreenState extends State<CloudSetupScreen> {
  final _json = TextEditingController();
  final _project = TextEditingController();
  final _apiKey = TextEditingController();
  final _appId = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  String _deviceId = '';
  bool _idBusy = false;
  List<CloudDevice>? _devices;
  bool _devBusy = false;
  bool _configured = false;
  String _savedCode = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_json, _project, _apiKey, _appId, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final c = await CloudConfigStore.get();
    final code = await GymSync.gymCode();
    final id = await GymSync.savedDeviceId();
    if (!mounted) return;
    setState(() {
      _deviceId = id;
      if (c != null) {
        _project.text = c.projectId;
        _apiKey.text = c.apiKey;
        _appId.text = c.appId;
      }
      _code.text = code;
      _savedCode = code;
      _configured = c != null && code.isNotEmpty;
    });
  }

  /// Andaza na lag sakne wala code (pehle device par banayein, phir baqi devices par wahi likhein).
  String _strongCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    String part() => List.generate(4, (_) => chars[r.nextInt(chars.length)]).join();
    return 'GYM-${part()}-${part()}';
  }

  void _parseJson() {
    final c = parseGoogleServicesJson(_json.text);
    if (c == null) {
      toast(context, Loc.t('Could not read this JSON — paste the full google-services.json', 'یہ JSON نہیں پڑھا جا سکا — پوری google-services.json پیسٹ کریں'));
      return;
    }
    setState(() {
      _project.text = c.projectId;
      _apiKey.text = c.apiKey;
      _appId.text = c.appId;
    });
    toast(context, Loc.t('Filled from JSON ✓', 'JSON سے بھر دیا ✓'));
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text ?? '';
    if (t.isEmpty) return;
    _json.text = t;
    _parseJson();
  }

  Future<void> _saveAndSync() async {
    final code = GymSync.cleanCode(_code.text);
    if (_project.text.trim().isEmpty || _apiKey.text.trim().isEmpty || _appId.text.trim().isEmpty) {
      toast(context, Loc.t('Fill Project ID, API Key and App ID', 'Project ID، API Key اور App ID بھریں'));
      return;
    }
    if (code.length < 4) {
      toast(context, Loc.t('Gym Code must be at least 4 letters (e.g. GYM-BHIKHI)', 'جم کوڈ کم از کم 4 حروف (مثلاً GYM-BHIKHI)'));
      return;
    }
    setState(() => _busy = true);
    await CloudConfigStore.save(CloudConfig(
      projectId: _project.text.trim(),
      apiKey: _apiKey.text.trim(),
      appId: _appId.text.trim(),
    ));
    GymSync.forgetCloudLogin();
    if (code != _savedCode) {
      await GymSync.setGymCode(code);
      await GymSync.resetMarkers();
    }
    final msg = await GymSync.instance.syncNow();
    final id = await GymSync.savedDeviceId();
    if (!mounted) return;
    setState(() {
      _deviceId = id;
      _busy = false;
      _savedCode = code;
      _code.text = code;
      _configured = true;
    });
    toast(context, msg);
    if (widget.joining && GymSync.instance.status.value.ok && await UserRepository.instance.hasAnyUser()) {
      if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _loadDevices() async {
    setState(() => _devBusy = true);
    try {
      final d = await GymSync.instance.devices();
      if (mounted) setState(() => _devices = d);
    } catch (e) {
      if (mounted) toast(context, '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _devBusy = false);
    }
  }

  Future<void> _getDeviceId() async {
    setState(() => _idBusy = true);
    try {
      final id = await GymSync.instance.deviceId();
      if (mounted) setState(() => _deviceId = id);
    } catch (e) {
      if (mounted) toast(context, '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _idBusy = false);
    }
  }

  Future<void> _remove(CloudDevice d) async {
    final ok = await confirm(
      context,
      Loc.t('Remove ${d.name}?', '${d.name} ہٹائیں؟'),
      Loc.t('It stops syncing immediately (lost phone / staff left). To add it back, create its document again in Firebase Console.',
          'یہ فوراً سنک بند کر دے گا (گم فون / اسٹاف چلا گیا)۔ واپس لانے کے لیے Firebase Console میں دوبارہ document بنائیں۔'),
      danger: true,
    );
    if (!ok) return;
    try {
      await GymSync.instance.removeDevice(d);
      if (!mounted) return;
      toast(context, Loc.t('Removed ✓', 'ہٹا دیا ✓'));
      await _loadDevices();
    } catch (e) {
      if (mounted) toast(context, '$e'.replaceFirst('Bad state: ', ''));
    }
  }

  Widget _securityCard() {
    final code = _code.text.trim().toUpperCase();
    return PCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(Loc.t('Device ID of this phone / PC', 'اس فون / PC کی Device ID'), style: TextStyle(color: pal.muted, fontSize: 12.5)),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(
            child: _deviceId.isEmpty
                ? Text(Loc.t('Not yet — tap "Get ID" (needs internet)', 'ابھی نہیں — "ID لیں" دبائیں (انٹرنیٹ چاہیے)'),
                    style: TextStyle(color: pal.muted))
                : SelectableText(_deviceId, style: TextStyle(color: pal.gold, fontWeight: FontWeight.w800, fontSize: 15)),
          ),
          if (_deviceId.isNotEmpty)
            IconButton(
              tooltip: Loc.t('Copy', 'کاپی'),
              icon: Icon(Icons.copy, color: pal.gold),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: _deviceId));
                if (mounted) toast(context, Loc.t('Device ID copied', 'Device ID کاپی ہو گئی'));
              },
            )
          else
            TextButton(
              onPressed: _idBusy ? null : _getDeviceId,
              child: _idBusy
                  ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: pal.gold))
                  : Text(Loc.t('Get ID', 'ID لیں')),
            ),
        ]),
        const SizedBox(height: 8),
        Text(
          Loc.t(
              'Owner adds this device once in Firebase Console > Firestore Database > Start collection "gym_members" > '
                  'Document ID = this Device ID > field gym (string) = ${code.isEmpty ? 'your Gym Code' : code} '
                  '(on the owner\'s phone also add field owner (boolean) = true). Then Save & Sync. Without this, nobody can '
                  'open your data — even with your Firebase file and Gym Code.',
              'مالک اس ڈیوائس کو ایک بار Firebase Console > Firestore Database > collection "gym_members" میں شامل کرے: '
                  'Document ID = یہ Device ID، field gym (string) = ${code.isEmpty ? 'آپ کا جم کوڈ' : code} '
                  '(مالک کے فون پر field owner (boolean) = true بھی)۔ پھر محفوظ اور سنک۔ اس کے بغیر کوئی ڈیٹا نہیں کھول سکتا، '
                  'چاہے Firebase فائل اور جم کوڈ اس کے پاس ہوں۔'),
          style: TextStyle(color: pal.muted, fontSize: 12),
        ),
        if (_configured && Session.isAdmin && !widget.joining) ...[
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: Text(Loc.t('Devices of this gym', 'اس جم کے ڈیوائسز'), style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
            ),
            TextButton.icon(
              onPressed: _devBusy ? null : _loadDevices,
              icon: _devBusy
                  ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: pal.gold))
                  : Icon(Icons.devices, color: pal.gold),
              label: Text(_devices == null ? Loc.t('Show', 'دکھائیں') : Loc.t('Refresh', 'تازہ')),
            ),
          ]),
          for (final d in _devices ?? const <CloudDevice>[])
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(d.owner ? Icons.verified_user_outlined : Icons.smartphone, color: d.isThis ? pal.green : pal.muted),
              title: Text('${d.name}${d.isThis ? Loc.t('  (this device)', '  (یہ ڈیوائس)') : ''}', style: TextStyle(color: pal.ink)),
              subtitle: Text('${d.owner ? Loc.t('Owner · ', 'مالک · ') : ''}${d.uid}', style: TextStyle(color: pal.muted, fontSize: 11.5)),
              trailing: d.isThis || !GymSync.instance.isOwnerDevice
                  ? null
                  : IconButton(
                      tooltip: Loc.t('Remove', 'ہٹائیں'), icon: Icon(Icons.remove_circle_outline, color: pal.red), onPressed: () => _remove(d)),
            ),
          if (_devices != null && !GymSync.instance.isOwnerDevice)
            Text(Loc.t('To remove devices from here, set owner = true on this device in Firebase.', 'یہاں سے ڈیوائس ہٹانے کے لیے Firebase میں اس ڈیوائس پر owner = true لگائیں۔'),
                style: TextStyle(color: pal.muted, fontSize: 11.5)),
        ],
      ]),
    );
  }

  Future<void> _disconnect() async {
    final ok = await confirm(
      context,
      Loc.t('Turn off cloud sync?', 'کلاؤڈ سنک بند کریں؟'),
      Loc.t('Data on this device stays safe. Other devices will stop receiving updates from this one.',
          'اس ڈیوائس کا ڈیٹا محفوظ رہے گا۔ دوسرے ڈیوائسز کو اس سے اپڈیٹ نہیں ملے گی۔'),
      danger: true,
    );
    if (!ok) return;
    await CloudConfigStore.clear();
    await GymSync.setGymCode('');
    await _load();
    GymSync.instance.status.value = const SyncStatus(message: 'Off');
  }

  Widget _step(String n, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: pal.goldSoft, shape: BoxShape.circle),
            child: Text(n, style: TextStyle(color: pal.gold, fontWeight: FontWeight.w800, fontSize: 12)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: pal.ink, height: 1.35))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Online Sync', 'آن لائن سنک'),
          subtitle: Loc.t('Mobile + PC · multiple devices', 'موبائل + کمپیوٹر · کئی ڈیوائسز')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            ValueListenableBuilder<SyncStatus>(
              valueListenable: GymSync.instance.status,
              builder: (context, s, _) => PCard(
                borderColor: _configured ? (s.ok ? pal.green : pal.red) : pal.border,
                child: Row(children: [
                  Icon(
                    !_configured ? Icons.cloud_off_outlined : (s.running ? Icons.sync : (s.ok ? Icons.cloud_done_outlined : Icons.error_outline)),
                    color: !_configured ? pal.muted : (s.ok ? pal.green : pal.red),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        _configured
                            ? Loc.t('Connected · Gym Code: $_savedCode', 'جڑا ہوا · جم کوڈ: $_savedCode')
                            : Loc.t('Not connected (app works fully offline)', 'جڑا نہیں (ایپ آف لائن مکمل چلتی ہے)'),
                        style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700),
                      ),
                      if (s.message.isNotEmpty) Text(s.message, style: TextStyle(color: pal.muted, fontSize: 12.5)),
                    ]),
                  ),
                ]),
              ),
            ),
            SectionTitle(Loc.t('How it works', 'طریقہ')),
            PCard(
              child: Column(children: [
                _step('1', Loc.t('Create a free Firebase project (console.firebase.google.com).', 'مفت Firebase پراجیکٹ بنائیں (console.firebase.google.com)۔')),
                _step('2', Loc.t('Build > Firestore Database > Create. Then Rules: paste firebase/firestore.rules and Publish.', 'Firestore Database بنائیں، پھر Rules میں firebase/firestore.rules پیسٹ کر کے Publish کریں۔')),
                _step('3', Loc.t('Authentication > Sign-in method > turn ON "Anonymous".', 'Authentication > Sign-in method میں "Anonymous" آن کریں۔')),
                _step('4', Loc.t('Project settings > Add Android app (com.hannasolutions.fitness) > download google-services.json and paste it below.', 'Project settings میں Android ایپ (com.hannasolutions.fitness) شامل کریں، google-services.json نیچے پیسٹ کریں۔')),
                _step('5', Loc.t('Every phone / PC: same Gym Code. Copy its Device ID and add it in Firebase (gym_members) — see Security below.',
                    'ہر فون / PC: ایک ہی جم کوڈ۔ اس کی Device ID کاپی کر کے Firebase (gym_members) میں شامل کریں — نیچے حفاظت دیکھیں۔')),
              ]),
            ),
            SectionTitle(Loc.t('Firebase project', 'Firebase پراجیکٹ')),
            PCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  controller: _json,
                  minLines: 3,
                  maxLines: 6,
                  style: TextStyle(color: pal.ink, fontFamily: 'monospace', fontSize: 12),
                  decoration: ThemeManager.field(Loc.t('Paste google-services.json here', 'google-services.json یہاں پیسٹ کریں')),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                        onPressed: _paste, icon: const Icon(Icons.content_paste), label: Text(Loc.t('Paste', 'پیسٹ'))),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                        onPressed: _parseJson, icon: const Icon(Icons.auto_fix_high), label: Text(Loc.t('Read JSON', 'JSON پڑھیں'))),
                  ),
                ]),
                const SizedBox(height: 14),
                TextField(controller: _project, decoration: ThemeManager.field('Project ID', icon: Icons.folder_outlined)),
                const SizedBox(height: 10),
                TextField(controller: _apiKey, decoration: ThemeManager.field('API Key', icon: Icons.key_outlined)),
                const SizedBox(height: 10),
                TextField(controller: _appId, decoration: ThemeManager.field('App ID', icon: Icons.apps_outlined)),
              ]),
            ),
            SectionTitle(Loc.t('Gym Code', 'جم کوڈ')),
            PCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  controller: _code,
                  textCapitalization: TextCapitalization.characters,
                  decoration: ThemeManager.field(
                    Loc.t('Gym Code', 'جم کوڈ'),
                    icon: Icons.tag,
                    suffix: IconButton(
                      tooltip: Loc.t('Make a strong code', 'مضبوط کوڈ بنائیں'),
                      icon: Icon(Icons.autorenew, color: pal.gold),
                      onPressed: () => setState(() => _code.text = _strongCode()),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  Loc.t('Same code on every device of this gym (and in Firebase gym_members).',
                      'اس جم کے ہر ڈیوائس پر یہی کوڈ (اور Firebase gym_members میں بھی)۔'),
                  style: TextStyle(color: pal.muted, fontSize: 12),
                ),
              ]),
            ),
            SectionTitle(Loc.t('Security (add device in Firebase)', 'حفاظت (Firebase میں ڈیوائس شامل کریں)')),
            _securityCard(),
            const SizedBox(height: 18),
            GoldButton(
              label: Loc.t('SAVE & SYNC NOW', 'محفوظ کریں اور سنک کریں'),
              icon: Icons.cloud_sync,
              busy: _busy,
              onPressed: _saveAndSync,
            ),
            if (_configured && !widget.joining) ...[
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: _disconnect,
                icon: Icon(Icons.link_off, color: pal.red),
                label: Text(Loc.t('Turn off cloud sync on this device', 'اس ڈیوائس پر کلاؤڈ سنک بند کریں'), style: TextStyle(color: pal.red)),
              ),
            ],
            const SizedBox(height: 30),
          ]),
        ),
      ),
    );
  }
}
