import 'package:flutter/material.dart';

import '../db/gym_repo.dart';
import '../utils/fmt.dart';
import '../utils/loc.dart';
import '../widgets/refresh.dart';
import '../widgets/ui.dart';

/// Mahine ki report: aamdani, kharcha, munafa, 6 mahine ka rujhan, plan / tareeqa / kharche ki tafseel.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> with AutoRefresh {
  /// day / week / month / custom
  String _period = 'month';
  DateTime _anchor = Fmt.today();
  DateTimeRange? _custom;
  MonthReport? _r;

  (DateTime, DateTime) get _range {
    final a = _anchor;
    switch (_period) {
      case 'day':
        return (a, a);
      case 'week':
        final start = a.subtract(Duration(days: a.weekday - 1)); // Monday
        return (start, start.add(const Duration(days: 6)));
      case 'custom':
        final c = _custom;
        if (c != null) {
          return (DateTime.utc(c.start.year, c.start.month, c.start.day), DateTime.utc(c.end.year, c.end.month, c.end.day));
        }
        return (a, a);
      default:
        return (DateTime.utc(a.year, a.month, 1), DateTime.utc(a.year, a.month + 1, 0));
    }
  }

  String get _label {
    final (f, t) = _range;
    if (_period == 'month') return Fmt.monthLabel(f);
    if (f == t) return Fmt.dateOf(f);
    return '${Fmt.dateOf(f)} – ${Fmt.dateOf(t)}';
  }

  String get _periodWord => switch (_period) {
        'day' => Loc.t('this day', 'اس دن'),
        'week' => Loc.t('this week', 'اس ہفتے'),
        'custom' => Loc.t('these dates', 'ان تاریخوں میں'),
        _ => Loc.t('this month', 'اس مہینے'),
      };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final (f, t) = _range;
    final r = await MonthReport.loadRange(f, t);
    if (mounted) setState(() => _r = r);
  }

  void _shift(int n) {
    setState(() {
      _anchor = switch (_period) {
        'day' => _anchor.add(Duration(days: n)),
        'week' => _anchor.add(Duration(days: 7 * n)),
        _ => Fmt.addMonths(DateTime.utc(_anchor.year, _anchor.month, 1), n),
      };
      _r = null;
    });
    _load();
  }

  Future<void> _setPeriod(String p) async {
    if (p == 'custom') {
      final (f, t) = _range;
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2015),
        lastDate: DateTime(2100),
        initialDateRange: _custom ?? DateTimeRange(start: f, end: t),
      );
      if (picked == null) return;
      _custom = picked;
    } else if (_period == 'custom') {
      _anchor = Fmt.today();
    }
    setState(() {
      _period = p;
      _r = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Reports', 'رپورٹس')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            const SizedBox(height: 8),
            Center(
              child: ChoiceChips<String>(
                options: [
                  ('day', Loc.t('Daily', 'روزانہ')),
                  ('week', Loc.t('Weekly', 'ہفتہ وار')),
                  ('month', Loc.t('Monthly', 'ماہانہ')),
                  ('custom', Loc.t('Dates…', 'تاریخیں…')),
                ],
                value: _period,
                onChanged: _setPeriod,
              ),
            ),
            const SizedBox(height: 4),
            Row(children: [
              if (_period != 'custom') IconButton(onPressed: () => _shift(-1), icon: Icon(Icons.chevron_left, color: pal.ink)),
              Expanded(
                child: InkWell(
                  onTap: _period == 'custom' ? () => _setPeriod('custom') : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(_label,
                        textAlign: TextAlign.center, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w900, fontSize: 17)),
                  ),
                ),
              ),
              if (_period != 'custom') IconButton(onPressed: () => _shift(1), icon: Icon(Icons.chevron_right, color: pal.ink)),
            ]),
            const SizedBox(height: 8),
            if (r == null)
              Padding(padding: const EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(color: pal.gold)))
            else ...[
              HeroHeader(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(Loc.t('Net profit', 'خالص منافع'), style: TextStyle(color: pal.gold, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(Fmt.money(r.profit),
                      style: TextStyle(color: r.profit >= 0 ? pal.onHeader : pal.red, fontSize: 32, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 14),
                  Row(children: [
                    _mini(Loc.t('Cash in', 'آمدنی'), Fmt.money(r.cashIn), pal.green),
                    _mini(Loc.t('Cash out', 'خرچ'), Fmt.money(r.cashOut), pal.red),
                    _mini(Loc.t('Cash left', 'نقد بچت'), Fmt.money(r.cashNet), r.cashNet >= 0 ? pal.green : pal.red),
                    _mini(Loc.t('Margin', 'مارجن'),
                        (r.revenue + r.shop.total) <= 0 ? '-' : '${(r.profit / (r.revenue + r.shop.total) * 100).toStringAsFixed(0)}%', pal.gold),
                  ]),
                  const SizedBox(height: 10),
                  Text(
                    Loc.t(
                      'Profit = fees ${Fmt.money(r.revenue)} + counter profit ${Fmt.money(r.shop.grossProfit)} − expenses ${Fmt.money(r.expenses)}.  '
                          'Cash: in ${Fmt.money(r.cashIn)} (fees + counter cash), out ${Fmt.money(r.cashOut)} (expenses + stock bought ${Fmt.money(r.stockPurchases)}).',
                      'منافع = فیس ${Fmt.money(r.revenue)} + کاؤنٹر منافع ${Fmt.money(r.shop.grossProfit)} − اخراجات ${Fmt.money(r.expenses)}۔  '
                          'نقد: آیا ${Fmt.money(r.cashIn)}، گیا ${Fmt.money(r.cashOut)} (اخراجات + اسٹاک خرید ${Fmt.money(r.stockPurchases)})۔',
                    ),
                    style: TextStyle(color: pal.onHeader.withValues(alpha: 0.6), fontSize: 12),
                  ),
                ]),
              ),
              const SizedBox(height: 14),
              LayoutBuilder(builder: (context, c) {
                final cols = c.maxWidth >= 800 ? 4 : 2;
                final w = (c.maxWidth - (cols - 1) * 12) / cols;
                final cards = [
                  StatCard(icon: Icons.person_add_alt_1, label: Loc.t('New members', 'نئے ممبرز'), value: '${r.newMembers}', color: pal.blue, soft: pal.blueSoft),
                  StatCard(icon: Icons.autorenew, label: Loc.t('Memberships sold', 'فروخت شدہ ممبرشپ'), value: '${r.renewals}', color: pal.gold, soft: pal.goldSoft),
                  StatCard(icon: Icons.how_to_reg, label: Loc.t('Total visits', 'کل حاضری'), value: Fmt.number(r.visits), color: pal.green, soft: pal.greenSoft),
                  StatCard(icon: Icons.people_alt_outlined, label: Loc.t('Unique visitors', 'مختلف ممبرز'), value: '${r.uniqueVisitors}', color: pal.purple, soft: pal.purpleSoft),
                ];
                return Wrap(spacing: 12, runSpacing: 12, children: [for (final x in cards) SizedBox(width: w, child: x)]);
              }),
              if (r.enquiries > 0) ...[
                const SizedBox(height: 12),
                PCard(
                  child: Row(children: [
                    Icon(Icons.contact_phone_outlined, color: pal.blue),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        Loc.t('Enquiries: ${r.enquiries} · joined ${r.enquiriesJoined} (${(r.enquiriesJoined * 100 / r.enquiries).round()}%)',
                            'انکوائریاں: ${r.enquiries} · شامل ${r.enquiriesJoined} (${(r.enquiriesJoined * 100 / r.enquiries).round()}%)'),
                        style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ]),
                ),
              ],
              SectionTitle(Loc.t('Last 6 months', 'پچھلے 6 مہینے')),
              PCard(child: _TrendChart(trend: r.trend)),
              SectionTitle(Loc.t('Counter / shop', 'کاؤنٹر / شاپ')),
              PCard(
                child: Column(children: [
                  _line(Loc.t('Total sale', 'کل سیل'), Fmt.money(r.shop.total), bold: true),
                  _line(Loc.t('Bills', 'بل'), '${r.shop.count}'),
                  _line(Loc.t('Cash received', 'نقد وصول'), Fmt.money(r.shop.paid)),
                  _line(Loc.t('On members\' account', 'ممبرز کا ادھار'), Fmt.money(r.shop.credit)),
                  _line(Loc.t('Cost of goods sold', 'بکے مال کی لاگت'), Fmt.money(r.shop.cost)),
                  _line(Loc.t('Gross profit', 'مجموعی منافع'), Fmt.money(r.shop.grossProfit), bold: true, color: pal.green),
                  _line(Loc.t('Stock purchased', 'اسٹاک خریدا'), Fmt.money(r.stockPurchases)),
                  if (r.shop.best.isNotEmpty) ...[
                    Divider(color: pal.border),
                    for (final (n, q, t) in r.shop.best.take(5)) _line('$n  × ${Fmt.decimal(q)}', Fmt.money(t)),
                  ],
                ]),
              ),
              SectionTitle(Loc.t('Sales by plan', 'پلان کے حساب سے')),
              _breakdown(r.byPlan, pal.gold),
              SectionTitle(Loc.t('Collection by method', 'وصولی کا طریقہ')),
              _breakdown(r.byMethod, pal.green),
              SectionTitle(Loc.t('Expenses by category', 'اخراجات کی تفصیل')),
              _breakdown(r.byCategory, pal.red),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _mini(String label, String value, Color color) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(color: pal.onHeader.withValues(alpha: 0.6), fontSize: 12)),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 16)),
          ),
        ]),
      );

  Widget _line(String k, String v, {bool bold = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(k, style: TextStyle(color: pal.muted))),
          Text(v, style: TextStyle(color: color ?? pal.ink, fontWeight: bold ? FontWeight.w900 : FontWeight.w700)),
        ]),
      );

  Widget _breakdown(Map<String, double> data, Color color) {
    if (data.isEmpty) {
      return PCard(child: Text(Loc.t('Nothing $_periodWord', '$_periodWord کچھ نہیں'), style: TextStyle(color: pal.muted)));
    }
    final total = data.values.fold<double>(0, (a, b) => a + b);
    final entries = data.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return PCard(
      child: Column(children: [
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(e.key, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700))),
                Text(Fmt.money(e.value), style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
                const SizedBox(width: 8),
                SizedBox(
                  width: 44,
                  child: Text(total <= 0 ? '' : '${(e.value / total * 100).toStringAsFixed(0)}%',
                      textAlign: TextAlign.end, style: TextStyle(color: pal.muted, fontSize: 12)),
                ),
              ]),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: total <= 0 ? 0 : e.value / total,
                  minHeight: 8,
                  color: color,
                  backgroundColor: pal.cardAlt,
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}

/// Saada bar chart: har mahine aamdani (sabz) aur kharcha (laal).
class _TrendChart extends StatelessWidget {
  final List<(DateTime, double, double)> trend;
  const _TrendChart({required this.trend});

  @override
  Widget build(BuildContext context) {
    var maxV = 1.0;
    for (final t in trend) {
      if (t.$2 > maxV) maxV = t.$2;
      if (t.$3 > maxV) maxV = t.$3;
    }
    const h = 150.0;
    return Column(children: [
      SizedBox(
        height: h + 54,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final t in trend)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Text(Fmt.number(t.$2 - t.$3),
                    style: TextStyle(color: (t.$2 - t.$3) >= 0 ? pal.muted : pal.red, fontSize: 10)),
                const SizedBox(height: 4),
                Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  _bar(t.$2 / maxV * h, pal.green),
                  const SizedBox(width: 3),
                  _bar(t.$3 / maxV * h, pal.red),
                ]),
                const SizedBox(height: 6),
                Text(Fmt.monthLabel(t.$1).split(' ').first, style: TextStyle(color: pal.muted, fontSize: 11)),
              ]),
            ),
        ]),
      ),
      const SizedBox(height: 10),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        _legend(pal.green, Loc.t('Cash in', 'آمدنی')),
        const SizedBox(width: 18),
        _legend(pal.red, Loc.t('Cash out', 'خرچ')),
      ]),
    ]);
  }

  Widget _bar(double height, Color color) => Container(
        width: 14,
        height: height < 2 ? 2 : height,
        decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(top: Radius.circular(5))),
      );

  Widget _legend(Color c, String t) => Row(children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(t, style: TextStyle(color: pal.muted, fontSize: 12)),
      ]);
}
