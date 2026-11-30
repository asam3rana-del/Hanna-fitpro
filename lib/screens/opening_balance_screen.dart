import 'package:flutter/material.dart';

import '../db/gym_repo.dart';
import '../db/opening_balance_repo.dart';
import '../db/shop_repo.dart';
import '../db/supplier_repo.dart';
import '../models/models.dart';
import '../theme/theme_manager.dart';
import '../utils/fmt.dart';
import '../utils/loc.dart';
import '../widgets/refresh.dart';
import '../widgets/ui.dart';

/// Owner-only: app shuru karte waqt purana hisaab (cut-over) ek dafa darj karna —
/// naqad/bank, members ka baqaya/advance, suppliers ka dena/advance, aur mojooda stock.
class OpeningBalanceScreen extends StatefulWidget {
  const OpeningBalanceScreen({super.key});

  @override
  State<OpeningBalanceScreen> createState() => _OpeningBalanceScreenState();
}

String _q(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

class _Draft {
  final OpeningBalanceLine line;
  final String label;
  const _Draft(this.line, this.label);
}

class _OpeningBalanceScreenState extends State<OpeningBalanceScreen> with AutoRefresh {
  DateTime _cutover = Fmt.today();
  final List<_Draft> _lines = [];
  List<Map<String, Object?>>? _batches;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    try {
      final b = await OpeningBalanceRepo.batches();
      if (mounted) setState(() => _batches = b);
    } catch (_) {
      if (mounted) setState(() => _batches = const []);
    }
  }

  String _typeLabel(String t) => switch (t) {
        'cash' => Loc.t('Cash / Bank', 'نقد / بینک'),
        'customer' => Loc.t('Member', 'ممبر'),
        'supplier' => Loc.t('Supplier', 'سپلائر'),
        _ => Loc.t('Stock', 'اسٹاک'),
      };

  String _lineText(_Draft d) {
    final l = d.line;
    return switch (l.entityType) {
      'cash' => '${l.method} · ${Fmt.money(l.amount)}',
      'customer' => l.amount >= 0
          ? Loc.t('Owes gym ${Fmt.money(l.amount)}', 'جم کا ${Fmt.money(l.amount)} دینا ہے')
          : Loc.t('Advance ${Fmt.money(-l.amount)}', 'ایڈوانس ${Fmt.money(-l.amount)}'),
      'supplier' => l.amount >= 0
          ? Loc.t('We owe ${Fmt.money(l.amount)}', 'ہم نے ${Fmt.money(l.amount)} دینا ہے')
          : Loc.t('Advance with supplier ${Fmt.money(-l.amount)}', 'سپلائر کے پاس ایڈوانس ${Fmt.money(-l.amount)}'),
      _ => '${_q(l.qty)} × ${Fmt.money(l.unitCost)} = ${Fmt.money(l.qty * l.unitCost)}',
    };
  }

  Future<void> _addLine() async {
    var type = 'cash';
    var method = 'Cash';
    var positive = true; // customer: owes gym / supplier: we owe
    String entityId = '';
    String entityName = '';
    final amount = TextEditingController();
    final qty = TextEditingController();
    final cost = TextEditingController();
    final note = TextEditingController();
    final search = TextEditingController();
    List<MemberSummary> found = const [];
    final suppliers = await SupplierRepo.all();
    final products = (await ShopRepo.products()).where((p) => p.tracksStock).toList();
    if (!mounted) return;

    await showGymSheet<void>(
      context,
      title: Loc.t('Add opening balance', 'ابتدائی بیلنس شامل کریں'),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        final needsEntity = type != 'cash';
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ChoiceChips<String>(
            options: [for (final t in const ['cash', 'customer', 'supplier', 'stock']) (t, _typeLabel(t))],
            value: type,
            onChanged: (v) => setS(() {
              type = v;
              entityId = '';
              entityName = '';
              positive = true;
            }),
          ),
          const SizedBox(height: 12),
          if (type == 'cash')
            Wrap(spacing: 8, children: [
              for (final m in paymentMethods)
                ChoiceChip(label: Text(m), selected: method == m, onSelected: (_) => setS(() => method = m)),
            ]),
          if (type == 'customer') ...[
            if (entityId.isNotEmpty)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.person, color: pal.gold),
                title: Text(entityName, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700)),
                trailing: IconButton(icon: Icon(Icons.close, color: pal.muted), onPressed: () => setS(() => entityId = '')),
              )
            else ...[
              TextField(
                controller: search,
                decoration: ThemeManager.field(Loc.t('Search member (code, name, phone)', 'ممبر تلاش کریں (کوڈ، نام، فون)'),
                    icon: Icons.search),
                onChanged: (t) async {
                  final r = await MemberRepo.search(t, limit: 8);
                  if (ctx.mounted) setS(() => found = r);
                },
              ),
              for (final s in found)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${s.member.code} · ${s.member.name}', style: TextStyle(color: pal.ink)),
                  onTap: () => setS(() {
                    entityId = s.member.id;
                    entityName = '${s.member.code} · ${s.member.name}';
                    found = const [];
                  }),
                ),
            ],
          ],
          if (type == 'supplier')
            DropdownButtonFormField<String>(
              value: entityId.isEmpty ? null : entityId,
              isExpanded: true,
              decoration: ThemeManager.field(Loc.t('Supplier', 'سپلائر'), icon: Icons.local_shipping_outlined),
              items: [for (final s in suppliers) DropdownMenuItem(value: s.id, child: Text(s.name))],
              onChanged: (v) => setS(() {
                entityId = v ?? '';
                entityName = suppliers.where((s) => s.id == v).map((s) => s.name).firstOrNull ?? '';
              }),
            ),
          if (type == 'stock')
            DropdownButtonFormField<String>(
              value: entityId.isEmpty ? null : entityId,
              isExpanded: true,
              decoration: ThemeManager.field(Loc.t('Product', 'پروڈکٹ'), icon: Icons.inventory_2_outlined),
              items: [for (final p in products) DropdownMenuItem(value: p.id, child: Text(p.name))],
              onChanged: (v) => setS(() {
                entityId = v ?? '';
                final p = products.where((p) => p.id == v).firstOrNull;
                entityName = p?.name ?? '';
                if (p != null && cost.text.trim().isEmpty && p.cost > 0) cost.text = _q(p.cost);
              }),
            ),
          if (type == 'customer' || type == 'supplier') ...[
            const SizedBox(height: 10),
            ChoiceChips<bool>(
              options: type == 'customer'
                  ? [(true, Loc.t('Member owes gym', 'ممبر نے دینا ہے')), (false, Loc.t('Member paid advance', 'ممبر کا ایڈوانس'))]
                  : [(true, Loc.t('We owe supplier', 'ہم نے دینا ہے')), (false, Loc.t('Advance with supplier', 'سپلائر کے پاس ایڈوانس'))],
              value: positive,
              onChanged: (v) => setS(() => positive = v),
            ),
          ],
          const SizedBox(height: 10),
          if (type == 'stock') ...[
            TextField(
              controller: qty,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: ThemeManager.field(Loc.t('Quantity in stock', 'اسٹاک میں تعداد'), icon: Icons.numbers),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: cost,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: ThemeManager.field(Loc.t('Purchase cost per unit', 'فی یونٹ خرید قیمت'), icon: Icons.sell_outlined),
            ),
          ] else
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: ThemeManager.field(Loc.t('Amount', 'رقم'), icon: Icons.payments_outlined),
            ),
          const SizedBox(height: 10),
          TextField(controller: note, decoration: ThemeManager.field(Loc.t('Note', 'نوٹ'), icon: Icons.edit_note)),
          const SizedBox(height: 14),
          GoldButton(
            label: Loc.t('ADD LINE', 'لائن شامل کریں'),
            icon: Icons.add,
            onPressed: () {
              if (needsEntity && entityId.isEmpty) {
                toast(ctx, Loc.t('Select ${_typeLabel(type).toLowerCase()} first', 'پہلے ${_typeLabel(type)} چنیں'));
                return;
              }
              final a = (double.tryParse(amount.text.trim()) ?? 0).abs();
              final line = OpeningBalanceLine(
                lineKey: 'L${DateTime.now().microsecondsSinceEpoch}',
                entityType: type,
                entityId: type == 'cash' ? '' : entityId,
                amount: type == 'stock' ? 0 : (positive ? a : -a),
                qty: type == 'stock' ? (double.tryParse(qty.text.trim()) ?? 0) : 0,
                unitCost: type == 'stock' ? (double.tryParse(cost.text.trim()) ?? 0) : 0,
                method: type == 'cash' ? method : '',
                note: note.text.trim(),
              );
              final err = line.validate();
              if (err != null) {
                toast(ctx, err);
                return;
              }
              setState(() => _lines.add(_Draft(line, type == 'cash' ? _typeLabel('cash') : entityName)));
              Navigator.pop(ctx);
            },
          ),
        ]);
      }),
    );
  }

  Future<void> _import() async {
    if (_lines.isEmpty) return;
    final lines = [for (final d in _lines) d.line];
    setState(() => _busy = true);
    try {
      final errors = await OpeningBalanceRepo.validate(cutoverDate: Fmt.ymd(_cutover), lines: lines);
      if (errors.isNotEmpty) {
        if (mounted) toast(context, errors.join('\n'));
        return;
      }
      final before = await OpeningBalanceRepo.entriesBefore(Fmt.ymd(_cutover));
      if (!mounted) return;
      final warn = before == 0
          ? ''
          : Loc.t('\n\nNote: the app already has $before entries dated before this date. Do not include those amounts again.',
              '\n\nنوٹ: اس تاریخ سے پہلے کے $before اندراج ایپ میں پہلے سے ہیں۔ وہ رقم دوبارہ شامل نہ کریں۔');
      final ok = await confirm(
        context,
        Loc.t('Import opening balances?', 'ابتدائی بیلنس درج کریں؟'),
        Loc.t(
            '${lines.length} line(s) on ${Fmt.dateOf(_cutover)}. Take a backup first. Imported lines cannot be edited or deleted later.',
            '${Fmt.dateOf(_cutover)} کو ${lines.length} لائنیں۔ پہلے بیک اپ لے لیں۔ درج ہونے کے بعد یہ تبدیل یا ڈیلیٹ نہیں ہوں گی۔') +
            warn,
        yes: Loc.t('Import', 'درج کریں'),
      );
      if (!ok) return;
      final r = await OpeningBalanceRepo.commit(
        batchId: 'OB-${DateTime.now().millisecondsSinceEpoch}',
        cutoverDate: Fmt.ymd(_cutover),
        lines: lines,
      );
      if (!mounted) return;
      setState(() => _lines.clear());
      toast(context, Loc.t('${r.importedLines} opening line(s) saved', '${r.importedLines} ابتدائی لائنیں محفوظ ہو گئیں'));
      _load();
    } catch (e) {
      if (mounted) toast(context, e is ArgumentError ? '${e.message}' : '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final batches = _batches;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Opening Balances', 'ابتدائی بیلنس'),
          subtitle: Loc.t('Old cash, dues, supplier balance and stock — one time', 'پرانا نقد، بقایا، سپلائر اور اسٹاک — ایک دفعہ')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            PCard(
              borderColor: pal.amber,
              child: Text(
                Loc.t(
                    'Use this once when you start using the app: enter what was already there on the start date. '
                        'Don\'t enter anything here that is already recorded in the app.',
                    'ایپ شروع کرتے وقت ایک دفعہ استعمال کریں: شروع کی تاریخ پر جو پہلے سے تھا وہ درج کریں۔ '
                        'جو ایپ میں پہلے سے درج ہے وہ یہاں دوبارہ نہ ڈالیں۔'),
                style: TextStyle(color: pal.ink, fontSize: 13),
              ),
            ),
            const SizedBox(height: 12),
            DateField(
              label: Loc.t('Start (cut-over) date', 'شروع کی تاریخ'),
              value: _cutover,
              last: Fmt.today(),
              onChanged: (d) => setState(() => _cutover = d),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < _lines.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: PCard(
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${_typeLabel(_lines[i].line.entityType)} · ${_lines[i].label}',
                            style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 3),
                        Text(_lineText(_lines[i]), style: TextStyle(color: pal.muted, fontSize: 12.5)),
                      ]),
                    ),
                    IconButton(
                      icon: Icon(Icons.delete_outline, color: pal.red),
                      onPressed: _busy ? null : () => setState(() => _lines.removeAt(i)),
                    ),
                  ]),
                ),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _addLine,
              icon: const Icon(Icons.add),
              label: Text(Loc.t('Add line', 'لائن شامل کریں')),
            ),
            const SizedBox(height: 12),
            if (_lines.isNotEmpty)
              GoldButton(
                label: Loc.t('IMPORT ${_lines.length} LINE(S)', '${_lines.length} لائنیں درج کریں'),
                icon: Icons.upload_outlined,
                busy: _busy,
                onPressed: _import,
              ),
            const SizedBox(height: 20),
            SectionTitle(Loc.t('Previous imports', 'پچھلے اندراج')),
            if (batches == null)
              Center(child: Padding(padding: const EdgeInsets.all(16), child: CircularProgressIndicator(color: pal.gold)))
            else if (batches.isEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(Loc.t('Nothing imported yet', 'ابھی کچھ درج نہیں ہوا'), style: TextStyle(color: pal.muted)),
              )
            else
              for (final b in batches)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: PCard(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${Fmt.date('${b['cutover_date'] ?? ''}')} · ${b['lines']} ${Loc.t('lines', 'لائنیں')}',
                          style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 3),
                      Text(
                          '${Loc.t('Cash', 'نقد')}: ${Fmt.money((b['cash_total'] as num?) ?? 0)} · '
                          '${Loc.t('Stock', 'اسٹاک')}: ${Fmt.money((b['stock_value'] as num?) ?? 0)}',
                          style: TextStyle(color: pal.muted, fontSize: 12.5)),
                      Text('${b['batch_id']}', style: TextStyle(color: pal.muted, fontSize: 11)),
                    ]),
                  ),
                ),
          ]),
        ),
      ),
    );
  }
}
