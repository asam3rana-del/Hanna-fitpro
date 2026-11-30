import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db/member_migration_repo.dart';
import '../services/perm.dart';
import '../theme/theme_manager.dart';
import '../utils/member_migration_csv.dart';
import '../utils/loc.dart';
import '../widgets/ui.dart';

class MemberMigrationScreen extends StatefulWidget {
  const MemberMigrationScreen({super.key});
  @override
  State<MemberMigrationScreen> createState() => _MemberMigrationScreenState();
}

class _MemberMigrationScreenState extends State<MemberMigrationScreen> {
  final _batch = TextEditingController(text: 'member-migration-${DateTime.now().millisecondsSinceEpoch}');
  List<MemberMigrationRow> _rows = [];
  List<String> _errors = [];
  String? _fileName;
  bool _busy = false;
  MemberMigrationResult? _result;

  @override
  void dispose() {
    _batch.dispose();
    super.dispose();
  }

  Future<void> _copyTemplate() async {
    await Clipboard.setData(const ClipboardData(text: MemberMigrationCsv.template));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(Loc.t('CSV template copied. Paste into Excel and save as CSV UTF-8.', 'CSV ٹیمپلیٹ کاپی ہوگیا؛ Excel میں پیسٹ کرکے CSV UTF-8 میں محفوظ کریں۔')),
    ));
  }

  Future<void> _pickCsv() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['csv'], withData: true, allowMultiple: false,
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.single;
      final Uint8List? bytes = file.bytes;
      if (bytes == null) throw StateError('Could not read the selected file. Choose it again.');
      final parsed = MemberMigrationCsv.parse(bytes);
      setState(() {
        _fileName = file.name;
        _rows = parsed.rows;
        _errors = parsed.errors;
        _result = null;
      });
      if (_errors.isEmpty) await _validate();
    } catch (e) {
      if (mounted) setState(() => _errors = [e.toString()]);
    }
  }

  Future<void> _validate() async {
    setState(() { _busy = true; _result = null; });
    try {
      final errors = await MemberMigrationRepo.validate(batchId: _batch.text, rows: _rows);
      if (mounted) setState(() => _errors = errors);
    } catch (e) {
      if (mounted) setState(() => _errors = [e.toString()]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _commit() async {
    if (_busy || _rows.isEmpty || _errors.isNotEmpty) return;
    final members = _rows.where((r) => r.type == 'member').length;
    final plans = _rows.where((r) => r.type == 'plan').length;
    final memberships = _rows.where((r) => r.type == 'membership').length;
    final payments = _rows.where((r) => r.type == 'payment').length;
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Confirm member migration'),
      content: Text('Import $members members, $plans plans, $memberships memberships and $payments payments?\n\nTake and verify a full backup first. This batch is atomic and cannot be rolled back from this screen. Import once on the Owner device only.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Import now')),
      ],
    ));
    if (accepted != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = await MemberMigrationRepo.commit(batchId: _batch.text, rows: _rows);
      if (mounted) setState(() { _result = result; _errors = []; });
    } catch (e) {
      if (mounted) setState(() => _errors = [e.toString()]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Perm.isOwner) {
      return Scaffold(backgroundColor: pal.bg, appBar: gymAppBar('Member Migration'),
        body: Center(child: Text(Loc.t('Owner access required.', 'صرف مالک استعمال کر سکتا ہے۔'), style: TextStyle(color: pal.red))));
    }
    final counts = {for (final t in ['member', 'plan', 'membership', 'payment']) t: _rows.where((r) => r.type == t).length};
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Member Migration', 'ممبرز کی منتقلی'), subtitle: Loc.t('Owner-only CSV import', 'صرف مالک کے لیے CSV درآمد')),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 850), child: ListView(padding: const EdgeInsets.all(16), children: [
        PCard(borderColor: pal.amber, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(Loc.t('Important before import', 'درآمد سے پہلے ضروری باتیں'), style: TextStyle(color: pal.ink, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          Text(Loc.t('Take and verify a full backup. Import once on one Owner device, then allow sync to finish before using another device. This imports member profiles, plans, membership history and fee payment history. It does not import photos, attendance, measurements, biometric IDs, trainer links or workout/diet records. Existing member codes are not overwritten.',
            'مکمل بیک اپ لیں اور تصدیق کریں۔ صرف ایک Owner ڈیوائس پر درآمد کریں، پھر دوسری ڈیوائس استعمال کرنے سے پہلے Sync مکمل ہونے دیں۔ یہ ممبر پروفائل، پلان، ممبرشپ ہسٹری اور فیس ادائیگیوں کی تاریخ درآمد کرتا ہے۔ تصاویر، حاضری، پیمائش، بایومیٹرک IDs، ٹرینر لنکس اور ورزش/غذا ریکارڈ شامل نہیں۔ پہلے سے موجود ممبر کوڈ تبدیل نہیں ہوں گے۔'), style: TextStyle(color: pal.ink)),
        ])),
        const SizedBox(height: 10),
        PCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('1. CSV file', style: TextStyle(color: pal.ink, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: _copyTemplate, icon: const Icon(Icons.copy), label: const Text('Copy CSV template')),
          OutlinedButton.icon(onPressed: _busy ? null : _pickCsv, icon: const Icon(Icons.upload_file), label: Text(_fileName ?? 'Choose CSV file')),
          const SizedBox(height: 6),
          Text('Record types: plan, member, membership, payment. Required columns: ${MemberMigrationCsv.headers.join(', ')}', style: TextStyle(color: pal.muted, fontSize: 11)),
        ])),
        const SizedBox(height: 10),
        PCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('2. Batch details', style: TextStyle(color: pal.ink, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          TextField(controller: _batch, decoration: const InputDecoration(labelText: 'Unique batch ID (8–100 characters)')),
          const SizedBox(height: 6),
          Text('A batch ID can be imported only once in this local database.', style: TextStyle(color: pal.muted, fontSize: 11)),
        ])),
        if (_rows.isNotEmpty) ...[
          const SizedBox(height: 10),
          PCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('3. Preview', style: TextStyle(color: pal.ink, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: counts.entries.map((e) => Chip(label: Text('${e.key}: ${e.value}'))).toList()),
            const SizedBox(height: 6),
            for (final r in _rows.take(20))
              Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text('Row ${r.rowNumber} · ${r.type} · ${r.get('code')} · ${r.get('name').isEmpty ? r.get('plan_name') : r.get('name')}', style: TextStyle(color: pal.ink, fontSize: 12))),
            if (_rows.length > 20) Text('… ${_rows.length - 20} more rows', style: TextStyle(color: pal.muted)),
          ])),
        ],
        if (_errors.isNotEmpty) ...[
          const SizedBox(height: 10),
          PCard(borderColor: pal.red, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Fix these errors before import', style: TextStyle(color: pal.red, fontWeight: FontWeight.w900)),
            OutlinedButton.icon(onPressed: () async {
              await Clipboard.setData(ClipboardData(text: MemberMigrationCsv.errorReport(_errors)));
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Error report copied.')));
            }, icon: const Icon(Icons.copy), label: const Text('Copy error report')),
            for (final e in _errors) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text('• $e', style: TextStyle(color: pal.ink, fontSize: 12))),
          ])),
        ],
        if (_result != null) ...[
          const SizedBox(height: 10),
          PCard(borderColor: pal.green, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Migration completed', style: TextStyle(color: pal.green, fontWeight: FontWeight.w900)),
            Text('Batch ${_result!.batchId}', style: TextStyle(color: pal.ink)),
            Text('Members ${_result!.members} · Plans ${_result!.plans} · Memberships ${_result!.memberships} · Payments ${_result!.payments}', style: TextStyle(color: pal.ink)),
          ])),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: _busy || _rows.isEmpty ? null : _validate,
          icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.fact_check),
          label: const Text('Validate / Refresh preview')),
        const SizedBox(height: 8),
        FilledButton.icon(onPressed: _busy || _rows.isEmpty || _errors.isNotEmpty || _result != null ? null : _commit,
          icon: const Icon(Icons.lock), label: const Text('Owner approve and import')),
      ]))),
    );
  }
}
