import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../db/supplier_repo.dart';
import '../db/user_repository.dart';
import '../services/messaging.dart';
import '../services/perm.dart';
import '../theme/theme_manager.dart';
import '../utils/fmt.dart';
import '../utils/loc.dart';
import '../widgets/refresh.dart';
import '../widgets/ui.dart';

/// Supplier chunein (ya naya banayein). Wapas: chuna hua supplier, ya null.
Future<Supplier?> pickSupplier(BuildContext context) async {
  final list = await SupplierRepo.all(activeOnly: true);
  if (!context.mounted) return null;
  var q = '';
  return showGymSheet<Supplier>(
    context,
    title: Loc.t('Choose supplier', 'سپلائر چنیں'),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final s = q.trim().toLowerCase();
        final shown = s.isEmpty ? list : list.where((x) => x.name.toLowerCase().contains(s) || x.phone.contains(s)).toList();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            onChanged: (v) => setS(() => q = v),
            decoration: ThemeManager.field(Loc.t('Search', 'تلاش'), icon: Icons.search),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.45),
            child: ListView(shrinkWrap: true, children: [
              for (final x in shown)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.local_shipping_outlined, color: pal.gold),
                  title: Text(x.name, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    '${x.phone.isEmpty ? '' : '${x.phone} · '}${x.balance > 0.5 ? Loc.t('We owe ${Fmt.money(x.balance)}', 'دینا ${Fmt.money(x.balance)}') : Loc.t('Clear', 'صاف')}',
                    style: TextStyle(color: x.balance > 0.5 ? pal.red : pal.muted, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(ctx, x),
                ),
            ]),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () async {
              final created = await showSupplierForm(ctx, initialName: q.trim());
              if (created != null && ctx.mounted) Navigator.pop(ctx, created);
            },
            icon: const Icon(Icons.add),
            label: Text(Loc.t('New supplier', 'نیا سپلائر')),
          ),
        ]);
      },
    ),
  );
}

/// Naya / badla supplier. Wapas: save hua supplier.
Future<Supplier?> showSupplierForm(BuildContext context, {Supplier? s, String initialName = ''}) async {
  final name = TextEditingController(text: s?.name ?? initialName);
  final phone = TextEditingController(text: s?.phone ?? '');
  final note = TextEditingController(text: s?.note ?? '');
  Supplier? out;
  await showGymSheet<void>(
    context,
    title: s == null ? Loc.t('New supplier', 'نیا سپلائر') : Loc.t('Edit supplier', 'سپلائر میں ترمیم'),
    builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(controller: name, autofocus: true, decoration: ThemeManager.field(Loc.t('Name / company', 'نام / کمپنی'), icon: Icons.storefront)),
      const SizedBox(height: 10),
      TextField(
          controller: phone,
          keyboardType: TextInputType.phone,
          decoration: ThemeManager.field(Loc.t('Phone / WhatsApp', 'فون / واٹس ایپ'), icon: Icons.phone)),
      const SizedBox(height: 10),
      TextField(controller: note, decoration: ThemeManager.field(Loc.t('Note (items, address…)', 'نوٹ (مال، پتہ…)'), icon: Icons.notes)),
      const SizedBox(height: 14),
      GoldButton(
        label: Loc.t('SAVE', 'محفوظ کریں'),
        icon: Icons.check,
        onPressed: () async {
          try {
            final x = Supplier(id: s?.id ?? '', name: name.text, phone: phone.text, note: note.text, active: s?.active ?? true);
            if (s == null) {
              final id = await SupplierRepo.create(x);
              out = Supplier(id: id, name: x.name.trim(), phone: x.phone.trim(), note: x.note.trim());
            } else {
              await SupplierRepo.save(x);
              out = x;
            }
            if (ctx.mounted) Navigator.pop(ctx);
          } catch (e) {
            if (ctx.mounted) toast(ctx, e is ArgumentError ? '${e.message}' : '$e');
          }
        },
      ),
    ]),
  );
  return out;
}

/// Supplier ko payment (ya supplier se paisa wapas).
Future<void> showPaySupplierSheet(BuildContext context, Supplier s) async {
  final amount = TextEditingController(text: s.balance > 0.5 ? s.balance.toStringAsFixed(0) : '');
  final note = TextEditingController();
  var method = 'Cash';
  var date = Fmt.today();
  var received = false; // true = supplier ne hamein paisa lautaya
  var busy = false;
  await showGymSheet<void>(
    context,
    title: Loc.t('Pay ${s.name}', '${s.name} کو ادائیگی'),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          s.balance > 0.5
              ? Loc.t('We owe ${Fmt.money(s.balance)}', 'ہم نے ${Fmt.money(s.balance)} دینا ہے')
              : (s.balance < -0.5 ? Loc.t('Our advance with them ${Fmt.money(-s.balance)}', 'ان کے پاس ہمارا ایڈوانس ${Fmt.money(-s.balance)}') : Loc.t('Nothing due', 'کچھ باقی نہیں')),
          style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        ChoiceChips<bool>(
          options: [(false, Loc.t('We paid', 'ہم نے دیا')), (true, Loc.t('They paid us back', 'انہوں نے واپس دیا'))],
          value: received,
          onChanged: (v) => setS(() => received = v),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: amount,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: ThemeManager.field(Loc.t('Amount', 'رقم'), icon: Icons.payments_outlined),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, children: [
          for (final m in paymentMethods) ChoiceChip(label: Text(m), selected: method == m, onSelected: (_) => setS(() => method = m)),
        ]),
        const SizedBox(height: 10),
        DateField(label: Loc.t('Date', 'تاریخ'), value: date, onChanged: (d) => setS(() => date = d)),
        const SizedBox(height: 10),
        TextField(controller: note, decoration: ThemeManager.field(Loc.t('Note (bill no., cheque…)', 'نوٹ (بل نمبر، چیک…)'), icon: Icons.notes)),
        const SizedBox(height: 14),
        GoldButton(
          label: Loc.t('SAVE PAYMENT', 'ادائیگی محفوظ کریں'),
          icon: Icons.check,
          busy: busy,
          onPressed: () async {
            final a = Fmt.toDouble(amount.text);
            setS(() => busy = true);
            try {
              await SupplierRepo.pay(s, amount: received ? -a : a, method: method, note: note.text.trim(), date: date);
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) toast(context, Loc.t('Saved ✓', 'محفوظ ✓'));
            } catch (e) {
              setS(() => busy = false);
              if (ctx.mounted) toast(ctx, e is ArgumentError ? '${e.message}' : '$e');
            }
          },
        ),
      ]),
    ),
  );
}

/// Suppliers aur un ka udhaar.
class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> with AutoRefresh {
  List<Supplier>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final l = await SupplierRepo.all();
    l.sort((a, b) => b.balance.compareTo(a.balance));
    if (mounted) setState(() => _list = l);
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    final owe = (l ?? const <Supplier>[]).where((s) => s.balance > 0.5).fold<double>(0, (a, s) => a + s.balance);
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Suppliers', 'سپلائرز'), subtitle: Loc.t('Purchases on credit & payments', 'ادھار خرید اور ادائیگیاں')),
      floatingActionButton: Perm.canAdjustStock
          ? FloatingActionButton.extended(
              backgroundColor: pal.gold,
              foregroundColor: pal.onGold,
              onPressed: () async {
                await showSupplierForm(context);
                _load();
              },
              icon: const Icon(Icons.add),
              label: Text(Loc.t('Supplier', 'سپلائر'), style: const TextStyle(fontWeight: FontWeight.w800)),
            )
          : null,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: l == null
              ? Center(child: CircularProgressIndicator(color: pal.gold))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 96), children: [
                  HeroHeader(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(Loc.t('Total we owe suppliers', 'سپلائرز کا کل دینا'), style: TextStyle(color: pal.gold, fontWeight: FontWeight.w700)),
                      Text(Fmt.money(owe), style: TextStyle(color: pal.onHeader, fontSize: 30, fontWeight: FontWeight.w900)),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  if (l.isEmpty)
                    EmptyState(
                      icon: Icons.local_shipping_outlined,
                      title: Loc.t('No suppliers yet', 'ابھی کوئی سپلائر نہیں'),
                      subtitle: Loc.t('Add the people you buy protein / drinks from.', 'جن سے پروٹین / ڈرنکس خریدتے ہیں انہیں شامل کریں۔'),
                    ),
                  for (final s in l)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: PCard(
                        onTap: () => push(context, SupplierLedgerScreen(supplierId: s.id)),
                        child: Row(children: [
                          Icon(Icons.local_shipping_outlined, color: s.active ? pal.gold : pal.muted),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(s.name, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
                              if (s.phone.isNotEmpty) Text(s.phone, style: TextStyle(color: pal.muted, fontSize: 12)),
                            ]),
                          ),
                          Text(
                            s.balance > 0.5
                                ? Fmt.money(s.balance)
                                : (s.balance < -0.5 ? Loc.t('Adv ${Fmt.money(-s.balance)}', 'ایڈوانس ${Fmt.money(-s.balance)}') : Loc.t('Clear', 'صاف')),
                            style: TextStyle(color: s.balance > 0.5 ? pal.red : pal.green, fontWeight: FontWeight.w900),
                          ),
                        ]),
                      ),
                    ),
                ]),
        ),
      ),
    );
  }
}

/// Ek supplier ka khata: har khareed, return, payment aur baqi udhaar.
class SupplierLedgerScreen extends StatefulWidget {
  final String supplierId;
  const SupplierLedgerScreen({super.key, required this.supplierId});

  @override
  State<SupplierLedgerScreen> createState() => _SupplierLedgerScreenState();
}

class _SupplierLedgerScreenState extends State<SupplierLedgerScreen> with AutoRefresh {
  Supplier? _s;
  List<SupplierEntry>? _rows;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final s = await SupplierRepo.get(widget.supplierId);
    final r = await SupplierRepo.ledger(widget.supplierId);
    if (mounted) {
      setState(() {
        _s = s;
        _rows = r;
      });
    }
  }

  String _statement(Supplier s, List<SupplierEntry> rows) {
    final b = StringBuffer()
      ..writeln('*${GymSettings.gymName}*')
      ..writeln('Khata: ${s.name}')
      ..writeln('');
    for (final e in rows.length > 30 ? rows.sublist(rows.length - 30) : rows) {
      final what = e.kind == 'payment' ? 'Payment ${e.method}' : (e.kind == 'purchase_return' ? 'Return ${e.text}' : 'Maal ${e.text}');
      b.writeln('${Fmt.date(e.date)}  $what  ${e.change >= 0 ? '+' : '-'}${Fmt.money(e.change.abs())}  = ${Fmt.money(e.balance)}');
    }
    b
      ..writeln('')
      ..writeln('*Baqi: ${Fmt.money(s.balance)}*');
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final rows = _rows;
    if (s == null || rows == null) {
      return Scaffold(backgroundColor: pal.bg, appBar: gymAppBar(Loc.t('Supplier', 'سپلائر')), body: Center(child: CircularProgressIndicator(color: pal.gold)));
    }
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(s.name, subtitle: s.phone, actions: [
        IconButton(icon: Icon(Icons.share_outlined, color: pal.gold), onPressed: () => Share.share(_statement(s, rows), subject: s.name)),
        if (Perm.canAdjustStock)
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'edit') await showSupplierForm(context, s: s);
              if (v == 'toggle') await SupplierRepo.save(Supplier(id: s.id, name: s.name, phone: s.phone, note: s.note, active: !s.active));
              if (v == 'delete') {
                try {
                  await SupplierRepo.delete(s);
                  if (context.mounted) Navigator.pop(context);
                  return;
                } catch (e) {
                  if (context.mounted) toast(context, e is ArgumentError ? '${e.message}' : '$e');
                }
              }
              _load();
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'edit', child: Text(Loc.t('Edit', 'ترمیم'))),
              PopupMenuItem(value: 'toggle', child: Text(s.active ? Loc.t('Mark inactive', 'غیر فعال') : Loc.t('Mark active', 'فعال'))),
              if (Perm.isOwner) PopupMenuItem(value: 'delete', child: Text(Loc.t('Delete', 'مٹائیں'), style: TextStyle(color: pal.red))),
            ],
          ),
      ]),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            HeroHeader(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.balance >= 0 ? Loc.t('We owe', 'ہم نے دینا ہے') : Loc.t('Our advance with them', 'ان کے پاس ہمارا ایڈوانس'),
                    style: TextStyle(color: pal.gold, fontWeight: FontWeight.w700)),
                Text(Fmt.money(s.balance.abs()),
                    style: TextStyle(color: s.balance > 0.5 ? pal.red : pal.onHeader, fontSize: 30, fontWeight: FontWeight.w900)),
                const SizedBox(height: 12),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  if (Perm.canManage)
                    FilledButton.icon(
                      onPressed: () => showPaySupplierSheet(context, s),
                      icon: const Icon(Icons.payments_outlined),
                      label: Text(Loc.t('Pay', 'ادائیگی')),
                    ),
                  if (s.phone.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => Messaging.whatsApp(context, s.phone, _statement(s, rows)),
                      icon: Icon(Icons.chat, color: pal.gold),
                      label: Text('WhatsApp', style: TextStyle(color: pal.onHeader)),
                    ),
                  if (s.phone.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => Messaging.call(context, s.phone),
                      icon: Icon(Icons.call, color: pal.gold),
                      label: Text(Loc.t('Call', 'کال'), style: TextStyle(color: pal.onHeader)),
                    ),
                ]),
              ]),
            ),
            SectionTitle(Loc.t('Account (khata)', 'کھاتہ')),
            if (rows.isEmpty) EmptyState(icon: Icons.receipt_long_outlined, title: Loc.t('No entries yet', 'ابھی کوئی اندراج نہیں')),
            for (final e in rows.reversed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: PCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(children: [
                    Icon(
                      e.kind == 'payment' ? Icons.payments_outlined : (e.kind == 'purchase_return' ? Icons.assignment_return_outlined : Icons.add_box_outlined),
                      color: e.kind == 'payment' ? pal.green : (e.kind == 'purchase_return' ? pal.purple : pal.gold),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(
                          e.kind == 'payment'
                              ? (e.paid >= 0 ? Loc.t('Paid · ${e.method}', 'ادا کیا · ${e.method}') : Loc.t('Received back · ${e.method}', 'واپس ملا · ${e.method}'))
                              : e.text,
                          style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${Fmt.date(e.date)}'
                          '${e.kind != 'payment' ? ' · ${Loc.t('bill', 'بل')} ${Fmt.money(e.bill)} · ${Loc.t('paid', 'دیا')} ${Fmt.money(e.paid)}' : ''}'
                          '${e.kind == 'payment' && e.text.isNotEmpty ? ' · ${e.text}' : ''}',
                          style: TextStyle(color: pal.muted, fontSize: 12),
                        ),
                      ]),
                    ),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text('${e.change >= 0 ? '+' : '−'} ${Fmt.money(e.change.abs())}',
                          style: TextStyle(color: e.change > 0.5 ? pal.red : pal.green, fontWeight: FontWeight.w800)),
                      Text('= ${Fmt.money(e.balance)}', style: TextStyle(color: pal.muted, fontSize: 12)),
                    ]),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
