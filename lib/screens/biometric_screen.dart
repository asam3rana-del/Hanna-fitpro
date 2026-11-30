import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../biometric/biometric_service.dart';
import '../db/gym_db.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import '../widgets/ui.dart';

/// Biometric (ZKTeco) machine: settings, haazri lena (network / USB), members machine par bhejna.
class BiometricScreen extends StatefulWidget {
  const BiometricScreen({super.key});

  @override
  State<BiometricScreen> createState() => _BiometricScreenState();
}

class _BiometricScreenState extends State<BiometricScreen> {
  final _ip = TextEditingController();
  final _port = TextEditingController(text: '4370');
  final _pass = TextEditingController(text: '0');
  bool _auto = false;
  int _every = 5;
  bool _busy = false;
  Map<String, int> _unknown = const {};
  DateTime? _lastRun;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_ip, _port, _pass]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final s = await BiometricService.settings();
    final u = await BiometricService.unknownIds();
    final l = await BiometricService.lastRun();
    if (!mounted) return;
    setState(() {
      _ip.text = s.ip;
      _port.text = '${s.port}';
      _pass.text = '${s.password}';
      _auto = s.auto;
      _every = s.everyMin;
      _unknown = u;
      _lastRun = l;
    });
  }

  Future<void> _save({bool quiet = false}) async {
    await BiometricService.saveSettings(BioSettings(
      ip: _ip.text.trim(),
      port: int.tryParse(_port.text.trim()) ?? 4370,
      password: int.tryParse(_pass.text.trim()) ?? 0,
      auto: _auto,
      everyMin: _every,
    ));
    if (!quiet && mounted) toast(context, Loc.t('Saved ✓', 'محفوظ ✓'));
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      if (mounted) await _info(Loc.t('Problem', 'مسئلہ'), '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  Future<void> _info(String title, String body) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(body)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );

  Future<void> _showResult(BioResult r) => _info(
        Loc.t('Attendance updated', 'حاضری لگ گئی'),
        [
          Loc.t('Punches read: ${r.punches}', 'پنچ پڑھے: ${r.punches}'),
          Loc.t('Matched to members: ${r.used}', 'ممبرز سے ملے: ${r.used}'),
          Loc.t('Attendance added / updated: ${r.members}', 'حاضری لگی / درست: ${r.members}'),
          if (r.unknown.isNotEmpty)
            Loc.t('Unknown machine IDs: ${r.unknown.keys.take(15).join(', ')} — assign them below.',
                'نامعلوم مشین ID: ${r.unknown.keys.take(15).join(', ')} — نیچے ممبر سے جوڑیں۔'),
          if (r.expiredNames.isNotEmpty)
            '\n⚠ ${Loc.t('Came today but membership is over', 'آج آئے مگر ممبرشپ ختم')}: ${r.expiredNames.join(', ')}',
        ].join('\n'),
      );

  Future<void> _assign(String machineId) async {
    final rows = await GymDb.instance.rows('SELECT id, code, name FROM members WHERE deleted = 0 ORDER BY name COLLATE NOCASE');
    if (!mounted) return;
    var q = '';
    final picked = await showGymSheet<String>(
      context,
      title: Loc.t('Machine ID $machineId is…', 'مشین ID $machineId کون ہے…'),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final s = q.trim().toLowerCase();
          final list = s.isEmpty
              ? rows
              : rows.where((r) => mStr(r, 'name').toLowerCase().contains(s) || mStr(r, 'code').toLowerCase().contains(s)).toList();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              autofocus: true,
              onChanged: (v) => setS(() => q = v),
              decoration: ThemeManager.field(Loc.t('Search member', 'ممبر تلاش کریں'), icon: Icons.search),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.5),
              child: ListView(shrinkWrap: true, children: [
                for (final r in list.take(100))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(mStr(r, 'name'), style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700)),
                    subtitle: Text(mStr(r, 'code'), style: TextStyle(color: pal.muted, fontSize: 12)),
                    onTap: () => Navigator.pop(ctx, mStr(r, 'id')),
                  ),
              ]),
            ),
          ]);
        },
      ),
    );
    if (picked == null) return;
    await BiometricService.assign(machineId, picked);
    await _load();
    if (mounted) toast(context, Loc.t('Linked ✓ — read the machine again', 'جوڑ دیا ✓ — مشین دوبارہ پڑھیں'));
  }

  @override
  Widget build(BuildContext context) {
    final configured = _ip.text.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Biometric Machine', 'بایومیٹرک مشین'), subtitle: 'ZKTeco · fingerprint / face / card'),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 40), children: [
            ValueListenableBuilder<String>(
              valueListenable: BiometricService.instance.status,
              builder: (_, st, __) => PCard(
                borderColor: configured ? pal.gold : pal.border,
                child: Row(children: [
                  Icon(Icons.fingerprint, color: configured ? pal.gold : pal.muted, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        configured
                            ? Loc.t('Machine ${_ip.text}${_auto ? ' · auto every $_every min' : ''}', 'مشین ${_ip.text}${_auto ? ' · ہر $_every منٹ خود' : ''}')
                            : Loc.t('No machine set yet', 'ابھی مشین سیٹ نہیں'),
                        style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800),
                      ),
                      if (st.isNotEmpty) Text(st, style: TextStyle(color: pal.muted, fontSize: 12.5)),
                      if (st.isEmpty && _lastRun != null)
                        Text(Loc.t('Last read: ${_lastRun.toString().substring(0, 16)}', 'آخری بار پڑھا: ${_lastRun.toString().substring(0, 16)}'),
                            style: TextStyle(color: pal.muted, fontSize: 12.5)),
                    ]),
                  ),
                ]),
              ),
            ),
            if (_busy) Padding(padding: const EdgeInsets.only(top: 10), child: LinearProgressIndicator(color: pal.gold)),
            SectionTitle(Loc.t('Get attendance', 'حاضری لیں')),
            PCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                GoldButton(
                  label: Loc.t('READ MACHINE NOW (Wi-Fi / LAN)', 'ابھی مشین پڑھیں (وائی فائی / LAN)'),
                  icon: Icons.download_for_offline_outlined,
                  busy: _busy,
                  onPressed: !configured
                      ? null
                      : () => _run(() async {
                            await _save(quiet: true);
                            final r = await BiometricService.instance.pullNow();
                            if (r != null && mounted) await _showResult(r);
                          }),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            final res = await FilePicker.platform.pickFiles(type: FileType.any);
                            final path = res?.files.single.path;
                            if (path == null) return;
                            final r = await BiometricService.instance.importFile(File(path));
                            if (mounted) await _showResult(r);
                          }),
                  icon: Icon(Icons.usb, color: pal.gold),
                  label: Text(Loc.t('Import USB file (attlog.dat / .txt)', 'USB فائل لائیں (attlog.dat / .txt)')),
                ),
                const SizedBox(height: 8),
                Text(
                  Loc.t(
                      'USB: on the machine Menu > Data Mgt / USB Manager > Download > Attendance (AttLog). Put the USB in this PC / phone (OTG) and choose the file.',
                      'USB: مشین پر Menu > Data Mgt / USB Manager > Download > Attendance (AttLog)۔ USB اس PC / فون (OTG) میں لگا کر فائل چنیں۔'),
                  style: TextStyle(color: pal.muted, fontSize: 12),
                ),
              ]),
            ),
            if (_unknown.isNotEmpty) ...[
              SectionTitle(Loc.t('Unknown machine IDs (${_unknown.length})', 'نامعلوم مشین ID (${_unknown.length})')),
              PCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(Loc.t('These IDs punched on the machine but no member has that number. Link each to a member:',
                      'ان IDs نے مشین پر پنچ کیا مگر کسی ممبر کا یہ نمبر نہیں۔ ہر ایک کو ممبر سے جوڑیں:'),
                      style: TextStyle(color: pal.muted, fontSize: 12.5)),
                  for (final e in _unknown.entries.take(50))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.help_outline, color: pal.amber),
                      title: Text('ID ${e.key}', style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700)),
                      subtitle: Text(Loc.t('${e.value} punches', '${e.value} پنچ'), style: TextStyle(color: pal.muted, fontSize: 12)),
                      trailing: TextButton(onPressed: () => _assign(e.key), child: Text(Loc.t('Link member', 'ممبر جوڑیں'))),
                    ),
                ]),
              ),
            ],
            SectionTitle(Loc.t('Machine settings (this device)', 'مشین سیٹنگ (یہ ڈیوائس)')),
            PCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  controller: _ip,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: ThemeManager.field(Loc.t('Machine IP (e.g. 192.168.1.201)', 'مشین کا IP (مثلاً 192.168.1.201)'), icon: Icons.router_outlined),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _port,
                      keyboardType: TextInputType.number,
                      decoration: ThemeManager.field(Loc.t('Port', 'پورٹ'), icon: Icons.settings_ethernet),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _pass,
                      keyboardType: TextInputType.number,
                      decoration: ThemeManager.field(Loc.t('Comm Key', 'کام کی'), icon: Icons.password),
                    ),
                  ),
                ]),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _auto,
                  onChanged: (v) => setState(() => _auto = v),
                  title: Text(Loc.t('Read automatically while the app is open', 'ایپ کھلی ہو تو خود پڑھے'), style: TextStyle(color: pal.ink)),
                  subtitle: Text(Loc.t('Turn on only on ONE device (usually the reception PC).', 'صرف ایک ڈیوائس پر آن کریں (عموماً ریسپشن PC)۔'),
                      style: TextStyle(color: pal.muted, fontSize: 12)),
                ),
                if (_auto)
                  Wrap(spacing: 8, children: [
                    for (final m in const [2, 5, 10, 30])
                      ChoiceChip(
                        label: Text(Loc.t('every $m min', 'ہر $m منٹ')),
                        selected: _every == m,
                        onSelected: (_) => setState(() => _every = m),
                      ),
                  ]),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_outlined), label: Text(Loc.t('Save', 'محفوظ')))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy || !configured
                          ? null
                          : () => _run(() async {
                                await _save(quiet: true);
                                final msg = await BiometricService.instance.test();
                                if (mounted) await _info(Loc.t('Machine', 'مشین'), msg);
                              }),
                      icon: Icon(Icons.wifi_tethering, color: pal.gold),
                      label: Text(Loc.t('Test', 'ٹیسٹ')),
                    ),
                  ),
                ]),
              ]),
            ),
            SectionTitle(Loc.t('Machine tools', 'مشین کے کام')),
            PCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                OutlinedButton.icon(
                  onPressed: _busy || !configured
                      ? null
                      : () => _run(() async {
                            final n = await BiometricService.instance.pushMembers();
                            if (mounted) {
                              await _info(
                                  Loc.t('Members sent', 'ممبرز بھیج دیے'),
                                  Loc.t('$n new members added to the machine. Now enroll each one\'s finger / face on the machine: Menu > User Mgt > find the ID > Enroll.',
                                      '$n نئے ممبر مشین میں شامل۔ اب مشین پر ہر ایک کی انگلی / چہرہ لگائیں: Menu > User Mgt > ID تلاش > Enroll۔'));
                            }
                          }),
                  icon: Icon(Icons.group_add_outlined, color: pal.gold),
                  label: Text(Loc.t('Send members to machine (name + ID)', 'ممبرز مشین میں بھیجیں (نام + ID)')),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy || !configured
                      ? null
                      : () => _run(() async {
                            await BiometricService.instance.syncClock();
                            if (mounted) toast(context, Loc.t('Machine clock set ✓', 'مشین کا وقت درست ✓'));
                          }),
                  icon: Icon(Icons.schedule, color: pal.gold),
                  label: Text(Loc.t('Set machine clock to this device', 'مشین کا وقت اس ڈیوائس جیسا کریں')),
                ),
              ]),
            ),
            SectionTitle(Loc.t('How members are matched', 'ممبر کیسے پہچانے جاتے ہیں')),
            PCard(
              child: Text(
                Loc.t(
                    '• On the machine, a member\'s User ID = the number in his member code (GM-0012 → 12).\n'
                        '• Different number on the machine? Link it once from "Unknown machine IDs".\n'
                        '• First punch of the day = check-in, last punch (10+ min later) = check-out.\n'
                        '• Reading again is safe — nothing is counted twice.\n'
                        '• Machine and this phone / PC must be on the same Wi-Fi / router. Give the machine a fixed IP (Menu > Comm > Ethernet).',
                    '• مشین پر ممبر کی User ID = اس کے ممبر کوڈ کا نمبر (GM-0012 → 12)۔\n'
                        '• مشین پر کوئی اور نمبر؟ "نامعلوم مشین ID" سے ایک بار جوڑ دیں۔\n'
                        '• دن کا پہلا پنچ = آنا، آخری پنچ (10+ منٹ بعد) = جانا۔\n'
                        '• دوبارہ پڑھنا محفوظ ہے — کچھ دو بار نہیں گنا جاتا۔\n'
                        '• مشین اور یہ فون / PC ایک ہی وائی فائی / راؤٹر پر ہوں۔ مشین کو مستقل IP دیں (Menu > Comm > Ethernet)۔'),
                style: TextStyle(color: pal.ink, fontSize: 13, height: 1.5),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
