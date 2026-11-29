import 'package:flutter/material.dart';

import '../services/audit.dart';
import '../utils/fmt.dart';
import '../utils/loc.dart';
import '../widgets/refresh.dart';
import '../widgets/ui.dart';

/// Owner ke liye: kis staff ne kab kya kiya (fees, refund, delete, void, stock, login).
/// Sab devices ka (sync se). Sirf parhne ke liye — yahan se kuch badla / mitaya nahi ja sakta.
class AuditScreen extends StatefulWidget {
  const AuditScreen({super.key});

  @override
  State<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<AuditScreen> with AutoRefresh {
  DateTime _day = Fmt.today();
  bool _riskyOnly = false;
  int _span = 1; // 1 = ek din, 7 = hafta, 30 = mahina
  String _user = '';
  List<String> _users = const [];
  List<AuditEntry>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final end = DateTime(_day.year, _day.month, _day.day).add(const Duration(days: 1));
    final start = end.subtract(Duration(days: _span));
    final l = await AuditRepo.between(start.millisecondsSinceEpoch, end.millisecondsSinceEpoch,
        riskyOnly: _riskyOnly, user: _user);
    final u = await AuditRepo.users();
    if (mounted) {
      setState(() {
        _list = l;
        _users = u;
      });
    }
  }

  void _shift(int days) {
    setState(() {
      _day = _day.add(Duration(days: days * _span));
      _list = null;
    });
    _load();
  }

  String _label(String action) {
    final a = Audit.actions[action];
    return a == null ? action : Loc.t(a.$1, a.$2);
  }

  String _range() {
    if (_span == 1) return Fmt.date(Fmt.ymd(_day));
    final from = _day.subtract(Duration(days: _span - 1));
    return '${Fmt.date(Fmt.ymd(from))} – ${Fmt.date(Fmt.ymd(_day))}';
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final risky = (list ?? const <AuditEntry>[]).where((e) => e.risky).length;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Audit log', 'آڈٹ لاگ'), subtitle: Loc.t('Who did what, and when', 'کس نے کب کیا کیا')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Row(children: [
                IconButton(onPressed: () => _shift(-1), icon: Icon(Icons.chevron_left, color: pal.ink)),
                Expanded(
                  child: Text(_range(),
                      textAlign: TextAlign.center, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800, fontSize: 16)),
                ),
                IconButton(onPressed: () => _shift(1), icon: Icon(Icons.chevron_right, color: pal.ink)),
              ]),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                for (final (d, l) in [(1, Loc.t('Day', 'دن')), (7, Loc.t('Week', 'ہفتہ')), (30, Loc.t('Month', 'مہینہ'))])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(l),
                      selected: _span == d,
                      onSelected: (_) {
                        setState(() => _span = d);
                        _load();
                      },
                    ),
                  ),
                FilterChip(
                  label: Text(Loc.t('Risky only', 'صرف خطرناک')),
                  selected: _riskyOnly,
                  onSelected: (v) {
                    setState(() => _riskyOnly = v);
                    _load();
                  },
                ),
                const SizedBox(width: 8),
                if (_users.isNotEmpty)
                  DropdownButton<String>(
                    value: _user,
                    underline: const SizedBox.shrink(),
                    dropdownColor: pal.card,
                    style: TextStyle(color: pal.ink),
                    items: [
                      DropdownMenuItem(value: '', child: Text(Loc.t('All staff', 'سب اسٹاف'))),
                      for (final u in _users) DropdownMenuItem(value: u, child: Text(u)),
                    ],
                    onChanged: (v) {
                      setState(() => _user = v ?? '');
                      _load();
                    },
                  ),
              ]),
            ),
            Expanded(
              child: list == null
                  ? Center(child: CircularProgressIndicator(color: pal.gold))
                  : list.isEmpty
                      ? EmptyState(icon: Icons.fact_check_outlined, title: Loc.t('Nothing recorded', 'کچھ درج نہیں'))
                      : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
                          if (risky > 0)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                Loc.t('$risky risky action(s) — check them', '$risky خطرناک کام — چیک کریں'),
                                style: TextStyle(color: pal.red, fontWeight: FontWeight.w700),
                              ),
                            ),
                          for (final e in list)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: PCard(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Icon(e.risky ? Icons.warning_amber_rounded : Icons.check_circle_outline,
                                      color: e.risky ? pal.red : pal.green),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Text(_label(e.action),
                                          style: TextStyle(color: e.risky ? pal.red : pal.ink, fontWeight: FontWeight.w800)),
                                      if (e.summary.isNotEmpty) Text(e.summary, style: TextStyle(color: pal.ink, fontSize: 13)),
                                      Text(
                                        '${Fmt.time(e.at)}${_span > 1 ? ' · ${Fmt.date(Fmt.ymd(DateTime.fromMillisecondsSinceEpoch(e.at)))}' : ''}'
                                        ' · ${e.user.isEmpty ? '-' : e.user} · ${e.device}',
                                        style: TextStyle(color: pal.muted, fontSize: 12),
                                      ),
                                    ]),
                                  ),
                                  if (e.amount.abs() > 0.009)
                                    Text(Fmt.money(e.amount), style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
                                ]),
                              ),
                            ),
                        ]),
            ),
          ]),
        ),
      ),
    );
  }
}
