import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../db/accounts_repo.dart';
import '../db/accounting_audit_repo.dart';
import '../db/shop_repo.dart';
import '../db/user_repository.dart';
import '../models/shop_models.dart';
import '../services/perm.dart';
import '../theme/theme_manager.dart';
import '../utils/fmt.dart';
import '../utils/loc.dart';
import '../widgets/refresh.dart';
import '../widgets/ui.dart';
import 'opening_balance_screen.dart';
import 'products_screen.dart';
import 'shop_sales_screen.dart';
import 'suppliers_screen.dart';

// ======================================================================= hub

/// Hisaab kitaab (owner / manager): din ka hisaab, P&L, balance sheet, khareed, sale, cash book.
class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tiles = <(IconData, String, String, Color, Widget?, VoidCallback?)>[
      (Icons.today_outlined, Loc.t('Daily Summary', 'روزانہ خلاصہ'), Loc.t("Today's sale, fees, expenses, cash", 'آج کی سیل، فیس، خرچ، نقد'),
          pal.gold, const DailySummaryScreen(), null),
      (Icons.trending_up, Loc.t('Profit & Loss', 'نفع و نقصان'), Loc.t('Income − cost − expenses', 'آمدنی − لاگت − اخراجات'),
          pal.green, const ProfitLossScreen(), null),
      (Icons.account_balance_outlined, Loc.t('Balance Sheet', 'بیلنس شیٹ'), Loc.t('Cash, stock, dues, capital', 'نقد، اسٹاک، بقایا، سرمایہ'),
          pal.blue, const BalanceSheetScreen(), null),
      if (Perm.isOwner || Perm.canManage)
        (Icons.fact_check_outlined, Loc.t('Accounting Reconciliation', 'اکاؤنٹنگ جانچ'), Loc.t('Find orphan records, invalid amounts and ledger differences', 'غیر منسلک ریکارڈ، غلط رقوم اور کھاتوں کا فرق تلاش کریں'),
            pal.purple, const AccountingAuditScreen(), null),
      if (Perm.isOwner)
        (Icons.flag_outlined, Loc.t('Opening Balances', 'ابتدائی بیلنس'), Loc.t('Old cash, member dues, supplier balance, stock', 'پرانا نقد، ممبر بقایا، سپلائر، اسٹاک'),
            pal.amber, const OpeningBalanceScreen(), null),
      (Icons.receipt_long_outlined, Loc.t('Sales & Sale Returns', 'سیل اور سیل ریٹرن'), Loc.t('All counter bills', 'کاؤنٹر کے تمام بل'),
          pal.gold, const ShopSalesScreen(), null),
      (Icons.local_shipping_outlined, Loc.t('Purchases & Purchase Returns', 'خرید اور پرچیز ریٹرن'), Loc.t('Stock bought / returned', 'خریدا / واپس کیا مال'),
          pal.purple, const PurchasesScreen(), null),
      (Icons.handshake_outlined, Loc.t('Suppliers (payable)', 'سپلائرز (دینا)'), Loc.t('Credit purchases, payments, khata', 'ادھار خرید، ادائیگی، کھاتہ'),
          pal.red, const SuppliersScreen(), null),
      if (Perm.isOwner)
        (Icons.savings_outlined, Loc.t('Cash Book (owner)', 'کیش بک (مالک)'), Loc.t('Opening cash, money in / taken out', 'شروع کی رقم، ڈالی / نکالی رقم'),
            pal.red, const CashBookScreen(), null),
    ];
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Accounts', 'حساب کتاب')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            for (final (icon, title, sub, color, page, _) in tiles)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: PCard(
                  onTap: () => push(context, page!),
                  child: Row(children: [
                    Icon(icon, color: color, size: 28),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(title, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800, fontSize: 15.5)),
                        Text(sub, style: TextStyle(color: pal.muted, fontSize: 12.5)),
                      ]),
                    ),
                    Icon(Icons.chevron_right, color: pal.muted),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

// ======================================================================= shared rows

Widget _row(String label, double v, {bool bold = false, Color? color, bool minus = false, String? note}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: pal.ink, fontWeight: bold ? FontWeight.w900 : FontWeight.w500)),
            if (note != null) Text(note, style: TextStyle(color: pal.muted, fontSize: 11.5)),
          ]),
        ),
        Text('${minus && v.abs() > 0.009 ? '− ' : ''}${Fmt.money(v)}',
            style: TextStyle(color: color ?? pal.ink, fontWeight: bold ? FontWeight.w900 : FontWeight.w700, fontSize: bold ? 16 : 14)),
      ]),
    );

Widget _section(String title, List<Widget> rows) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle(title),
      PCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows)),
    ]);

Widget _divider() => Divider(color: pal.border, height: 14);

Widget _hero(String label, double v, String sub) => HeroHeader(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(color: pal.gold, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(Fmt.money(v), style: TextStyle(color: v >= 0 ? pal.onHeader : pal.red, fontSize: 30, fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        Text(sub, style: TextStyle(color: pal.onHeader.withValues(alpha: 0.6), fontSize: 12.5)),
      ]),
    );

Widget _stepper(String label, VoidCallback prev, VoidCallback next, {VoidCallback? onTap}) => Row(children: [
      IconButton(onPressed: prev, icon: Icon(Icons.chevron_left, color: pal.ink)),
      Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(label, textAlign: TextAlign.center, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800, fontSize: 16)),
          ),
        ),
      ),
      IconButton(onPressed: next, icon: Icon(Icons.chevron_right, color: pal.ink)),
    ]);

// ======================================================================= daily summary

/// Ek din ka poora hisaab (default aaj): sale, return, fees, refund, kharche, khareed, munafa, galla.
class DailySummaryScreen extends StatefulWidget {
  const DailySummaryScreen({super.key});

  @override
  State<DailySummaryScreen> createState() => _DailySummaryScreenState();
}

class _DailySummaryScreenState extends State<DailySummaryScreen> with AutoRefresh {
  DateTime _day = Fmt.today();
  AccountSummary? _s;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final d = Fmt.ymd(_day);
    final s = await AccountSummary.load(d, d);
    if (mounted) setState(() => _s = s);
  }

  void _shift(int days) {
    final n = _day.add(Duration(days: days));
    if (n.isAfter(Fmt.today())) return;
    setState(() {
      _day = n;
      _s = null;
    });
    _load();
  }

  Future<void> _pick() async {
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime.utc(2020), lastDate: Fmt.today());
    if (d == null) return;
    setState(() {
      _day = DateTime.utc(d.year, d.month, d.day);
      _s = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final isToday = Fmt.ymd(_day) == Fmt.todayYmd();
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Daily Summary', 'روزانہ خلاصہ'), actions: [
        if (s != null)
          IconButton(
            tooltip: Loc.t('Share', 'شیئر'),
            icon: Icon(Icons.share_outlined, color: pal.gold),
            onPressed: () => Share.share(s.shareText(GymSettings.gymName), subject: 'Daily summary ${Fmt.date(s.from)}'),
          ),
      ]),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            _stepper(isToday ? Loc.t('Today · ${Fmt.dateOf(_day)}', 'آج · ${Fmt.dateOf(_day)}') : Fmt.dateOf(_day), () => _shift(-1),
                () => _shift(1),
                onTap: _pick),
            if (s == null)
              Padding(padding: const EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(color: pal.gold)))
            else ...[
              _hero(Loc.t('Profit of the day', 'دن کا منافع'), s.profit,
                  Loc.t('Fees ${Fmt.money(s.feesNet)} + counter profit ${Fmt.money(s.counterProfit)} − expenses ${Fmt.money(s.expenses)}',
                      'فیس ${Fmt.money(s.feesNet)} + کاؤنٹر منافع ${Fmt.money(s.counterProfit)} − خرچ ${Fmt.money(s.expenses)}')),
              _section(Loc.t('Counter sale', 'کاؤنٹر سیل'), [
                _row(Loc.t('Total sale (${s.bills} bills)', 'کل سیل (${s.bills} بل)'), s.salesGross),
                _row(Loc.t('Sale return (${s.returnBills})', 'سیل ریٹرن (${s.returnBills})'), s.salesReturns, minus: true, color: pal.red),
                _divider(),
                _row(Loc.t('Net sale', 'خالص سیل'), s.salesNet, bold: true),
                _row(Loc.t('Cost of goods sold', 'بکے مال کی لاگت'), s.cogs, minus: true),
                _row(Loc.t('Counter profit', 'کاؤنٹر منافع'), s.counterProfit, bold: true, color: pal.green),
                if (s.counterCredit.abs() > 0.5)
                  _row(Loc.t('On member account', 'ممبر کے ادھار میں'), s.counterCredit, color: pal.purple),
              ]),
              _section(Loc.t('Fees', 'فیس'), [
                _row(Loc.t('Fees received', 'فیس وصول'), s.feesReceived),
                _row(Loc.t('Refunds given', 'رقم واپس'), s.feeRefunds, minus: true, color: pal.red),
                _divider(),
                _row(Loc.t('Net fees', 'خالص فیس'), s.feesNet, bold: true),
              ]),
              _section(Loc.t('Expenses & purchases', 'اخراجات اور خرید'), [
                for (final e in s.expensesByCategory.entries) _row(e.key, e.value),
                if (s.expensesByCategory.isEmpty) Text(Loc.t('No expenses', 'کوئی خرچ نہیں'), style: TextStyle(color: pal.muted)),
                _divider(),
                _row(Loc.t('Total expenses', 'کل اخراجات'), s.expenses, bold: true, color: pal.red),
                if (s.purchases > 0 || s.purchaseReturns > 0 || s.supplierPaid.abs() > 0.5) ...[
                  const SizedBox(height: 6),
                  _row(Loc.t('Stock purchased', 'خریدا مال'), s.purchases),
                  _row(Loc.t('Purchase return', 'پرچیز ریٹرن'), s.purchaseReturns, minus: true),
                  _row(Loc.t('Paid on purchase', 'خرید پر دیا'), s.purchasePaid),
                  if (s.supplierPaid.abs() > 0.5) _row(Loc.t('Paid to suppliers (old credit)', 'سپلائرز کو ادائیگی (پرانا ادھار)'), s.supplierPaid),
                  if (s.supplierCreditChange.abs() > 0.5)
                    _row(s.supplierCreditChange > 0 ? Loc.t('Supplier credit increased', 'سپلائر ادھار بڑھا') : Loc.t('Supplier credit reduced', 'سپلائر ادھار کم ہوا'),
                        s.supplierCreditChange.abs(), color: s.supplierCreditChange > 0 ? pal.red : pal.green),
                ],
              ]),
              _section(Loc.t('Cash drawer (galla)', 'گلّہ (نقد حساب)'), [
                Text(Loc.t('Money in', 'پیسہ آیا'), style: TextStyle(color: pal.muted, fontWeight: FontWeight.w700)),
                for (final e in s.cashIn.entries) _row('  ${e.key}', e.value, color: pal.green),
                const SizedBox(height: 6),
                Text(Loc.t('Money out', 'پیسہ گیا'), style: TextStyle(color: pal.muted, fontWeight: FontWeight.w700)),
                for (final e in s.cashOut.entries) _row('  ${e.key}', e.value, minus: true, color: pal.red),
                _divider(),
                _row(Loc.t('Should be left (net)', 'باقی ہونا چاہیے'), s.netCash, bold: true, color: s.netCash >= 0 ? pal.green : pal.red),
                if (s.drawings > 0) _row(Loc.t('Owner took', 'مالک نے نکالا'), s.drawings, minus: true),
              ]),
              _section(Loc.t('Gym', 'جم'), [
                _countRow(Loc.t('Check-ins', 'حاضری'), s.checkins),
                _countRow(Loc.t('New members', 'نئے ممبر'), s.newMembers),
                _countRow(Loc.t('Memberships started / renewed', 'ممبرشپ شروع / تجدید'), s.renewals),
              ]),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _countRow(String l, int v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(child: Text(l, style: TextStyle(color: pal.ink))),
          Text('$v', style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
        ]),
      );
}

// ======================================================================= P & L

class ProfitLossScreen extends StatefulWidget {
  const ProfitLossScreen({super.key});

  @override
  State<ProfitLossScreen> createState() => _ProfitLossScreenState();
}

class _ProfitLossScreenState extends State<ProfitLossScreen> with AutoRefresh {
  DateTime _month = DateTime.utc(Fmt.today().year, Fmt.today().month, 1);
  bool _year = false;
  DateTimeRange? _custom;
  AccountSummary? _s;
  double _uncosted = 0; // FIFO: bika maal jis ki khareed qeemat darj nahi thi

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  (String, String) get _range {
    final c = _custom;
    if (c != null) return (Fmt.ymd(c.start), Fmt.ymd(c.end));
    if (_year) return (Fmt.ymd(DateTime.utc(_month.year, 1, 1)), Fmt.ymd(DateTime.utc(_month.year, 12, 31)));
    return (Fmt.ymd(_month), Fmt.ymd(DateTime.utc(_month.year, _month.month + 1, 0)));
  }

  String get _label {
    final c = _custom;
    if (c != null) return '${Fmt.dateOf(c.start)} – ${Fmt.dateOf(c.end)}';
    return _year ? '${_month.year}' : Fmt.monthLabel(_month);
  }

  Future<void> _load() async {
    final (f, t) = _range;
    final s = await AccountSummary.load(f, t);
    final u = await ShopRepo.uncostedSalesQty(f, t);
    if (mounted) {
      setState(() {
        _s = s;
        _uncosted = u;
      });
    }
  }

  void _shift(int n) {
    setState(() {
      _custom = null;
      _month = _year ? DateTime.utc(_month.year + n, _month.month, 1) : Fmt.addMonths(_month, n);
      _s = null;
    });
    _load();
  }

  Future<void> _pickRange() async {
    final r = await showDateRangePicker(context: context, firstDate: DateTime.utc(2020), lastDate: Fmt.today());
    if (r == null) return;
    setState(() {
      _custom = r;
      _s = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Profit & Loss', 'نفع و نقصان'), actions: [
        IconButton(tooltip: Loc.t('Dates', 'تاریخیں'), icon: Icon(Icons.date_range, color: pal.gold), onPressed: _pickRange),
        if (s != null)
          IconButton(
            icon: Icon(Icons.share_outlined, color: pal.gold),
            onPressed: () => Share.share(s.shareText(GymSettings.gymName, accrual: true), subject: 'Profit & Loss $_label'),
          ),
      ]),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            ChoiceChips<bool>(
              options: [(false, Loc.t('Month', 'مہینہ')), (true, Loc.t('Year', 'سال'))],
              value: _year,
              onChanged: (v) {
                setState(() {
                  _year = v;
                  _custom = null;
                  _s = null;
                });
                _load();
              },
            ),
            _stepper(_label, () => _shift(-1), () => _shift(1), onTap: _pickRange),
            if (s == null)
              Padding(padding: const EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(color: pal.gold)))
            else ...[
              _hero(s.profitAccrual >= 0 ? Loc.t('Net profit', 'خالص منافع') : Loc.t('Net loss', 'خالص نقصان'), s.profitAccrual,
                  Loc.t('Income − cost of goods − expenses', 'آمدنی − مال کی لاگت − اخراجات')),
              _section(Loc.t('Income', 'آمدنی'), [
                _row(Loc.t('Membership fees (billed)', 'ممبرشپ فیس (بنی)'), s.feesBilled,
                    note: Loc.t('Collected in cash: ${Fmt.money(s.feesNet)}', 'نقد وصول: ${Fmt.money(s.feesNet)}')),
                _row(Loc.t('Counter sales', 'کاؤنٹر سیل'), s.salesGross),
                _row(Loc.t('Less: sale returns', 'منہا: سیل ریٹرن'), s.salesReturns, minus: true, color: pal.red),
                _divider(),
                _row(Loc.t('Total income', 'کل آمدنی'), s.feesBilled + s.salesNet, bold: true),
              ]),
              _section(Loc.t('Cost of goods sold', 'بکے مال کی لاگت'), [
                _row(Loc.t('Cost of counter items sold (FIFO)', 'بکے مال کی خرید قیمت (FIFO)'), s.cogs, minus: true),
                if (_uncosted > 0.0001)
                  Text(
                    Loc.t('${Fmt.decimal(_uncosted)} units sold had no purchase cost recorded (stock added by adjustment) — enter purchases with cost for exact profit.',
                        '${Fmt.decimal(_uncosted)} یونٹس کی خرید قیمت درج نہیں تھی (درستی سے ڈالا اسٹاک) — درست منافع کے لیے خرید قیمت کے ساتھ درج کریں۔'),
                    style: TextStyle(color: pal.amber, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                _divider(),
                _row(Loc.t('Gross profit', 'مجموعی منافع'), s.feesBilled + s.counterProfit, bold: true, color: pal.green),
              ]),
              _section(Loc.t('Expenses', 'اخراجات'), [
                for (final e in s.expensesByCategory.entries) _row(e.key, e.value, minus: true),
                if (s.expensesByCategory.isEmpty) Text(Loc.t('No expenses', 'کوئی خرچ نہیں'), style: TextStyle(color: pal.muted)),
                _divider(),
                _row(Loc.t('Total expenses', 'کل اخراجات'), s.expenses, bold: true, minus: true, color: pal.red),
              ]),
              _section(Loc.t('Result', 'نتیجہ'), [
                _row(s.profitAccrual >= 0 ? Loc.t('NET PROFIT', 'خالص منافع') : Loc.t('NET LOSS', 'خالص نقصان'), s.profitAccrual,
                    bold: true, color: s.profitAccrual >= 0 ? pal.green : pal.red),
                const SizedBox(height: 6),
                Text(
                  Loc.t(
                      'Stock bought (${Fmt.money(s.purchasesNet)}) is not an expense — it becomes cost only when sold. Cash-basis profit (fees actually received): ${Fmt.money(s.profit)}.',
                      'خریدا گیا مال (${Fmt.money(s.purchasesNet)}) خرچ نہیں — بکنے پر لاگت بنتا ہے۔ نقد بنیاد پر منافع (جو فیس واقعی آئی): ${Fmt.money(s.profit)}۔'),
                  style: TextStyle(color: pal.muted, fontSize: 12),
                ),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}

// ======================================================================= accounting reconciliation

class AccountingAuditScreen extends StatefulWidget {
  const AccountingAuditScreen({super.key});

  @override
  State<AccountingAuditScreen> createState() => _AccountingAuditScreenState();
}

class _AccountingAuditScreenState extends State<AccountingAuditScreen> with AutoRefresh {
  DateTime _asOf = Fmt.today();
  AccountingAuditReport? _report;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    try {
      final report = await AccountingAuditRepo.load(Fmt.ymd(_asOf));
      if (mounted) setState(() { _report = report; _error = null; });
    } catch (e) {
      if (mounted) setState(() { _report = null; _error = e.toString(); });
    }
  }

  Future<void> _pick() async {
    final d = await showDatePicker(context: context, initialDate: _asOf,
        firstDate: DateTime.utc(2020), lastDate: Fmt.today());
    if (d == null) return;
    setState(() { _asOf = DateTime.utc(d.year, d.month, d.day); _report = null; });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Accounting Reconciliation', 'اکاؤنٹنگ جانچ'),
          subtitle: Loc.t('Read-only checks up to ${Fmt.dateOf(_asOf)}', '${Fmt.dateOf(_asOf)} تک صرف جانچ'),
          actions: [IconButton(icon: Icon(Icons.event, color: pal.gold), onPressed: _pick)]),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 800),
        child: r == null
            ? Center(child: _error == null ? CircularProgressIndicator(color: pal.gold) : Padding(
                padding: const EdgeInsets.all(20), child: Text(_error!, style: TextStyle(color: pal.red))))
            : ListView(padding: const EdgeInsets.all(16), children: [
                PCard(borderColor: r.isClean ? pal.green : pal.red, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [Icon(r.isClean ? Icons.verified : Icons.warning_amber_rounded,
                      color: r.isClean ? pal.green : pal.red), const SizedBox(width: 10),
                    Expanded(child: Text(r.isClean ? Loc.t('No reconciliation issues found', 'اکاؤنٹنگ جانچ میں مسئلہ نہیں ملا')
                        : Loc.t('${r.issues.length} issue(s) need review', '${r.issues.length} مسائل کی جانچ ضروری ہے'),
                        style: TextStyle(color: pal.ink, fontWeight: FontWeight.w900, fontSize: 16))) ]),
                  const SizedBox(height: 8),
                  Text(Loc.t('Balance Sheet difference: ${Fmt.money(r.balanceSheet.difference)}',
                      'بیلنس شیٹ کا فرق: ${Fmt.money(r.balanceSheet.difference)}'), style: TextStyle(color: pal.ink)),
                  Text(Loc.t('This report is read-only. It does not alter or auto-correct your accounts.',
                      'یہ رپورٹ صرف جانچ کرتی ہے؛ آپ کے کھاتوں میں خودکار تبدیلی نہیں کرتی۔'),
                      style: TextStyle(color: pal.muted, fontSize: 12)),
                ])),
                for (final f in r.findings)
                  Padding(padding: const EdgeInsets.only(top: 9), child: PCard(
                    borderColor: f.hasIssue ? (f.blocking ? pal.red : pal.amber) : pal.green,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(f.hasIssue ? Icons.error_outline : Icons.check_circle_outline,
                          color: f.hasIssue ? (f.blocking ? pal.red : pal.amber) : pal.green),
                      const SizedBox(width: 10), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(f.title, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 3),
                        Text(f.detail, style: TextStyle(color: pal.muted, fontSize: 12)),
                        if (f.hasIssue) Text(f.code.startsWith('duplicate_')
                            ? '${f.count} possible duplicate group(s) — verify manually'
                            : '${f.count} record(s) · ${Fmt.money(f.amount)}',
                            style: TextStyle(color: f.blocking ? pal.red : pal.amber, fontWeight: FontWeight.w800)),
                        if (!f.hasIssue) Text(Loc.t('No issue detected', 'کوئی مسئلہ نہیں ملا'),
                            style: TextStyle(color: pal.green, fontSize: 12, fontWeight: FontWeight.w700)),
                      ])),
                    ]),
                  )),
              ]))),
    );
  }
}

// ======================================================================= balance sheet

class BalanceSheetScreen extends StatefulWidget {
  const BalanceSheetScreen({super.key});

  @override
  State<BalanceSheetScreen> createState() => _BalanceSheetScreenState();
}

class _BalanceSheetScreenState extends State<BalanceSheetScreen> with AutoRefresh {
  DateTime _asOf = Fmt.today();
  BalanceSheet? _b;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final b = await BalanceSheet.load(Fmt.ymd(_asOf));
    if (mounted) setState(() => _b = b);
  }

  Future<void> _pick() async {
    final d = await showDatePicker(context: context, initialDate: _asOf, firstDate: DateTime.utc(2020), lastDate: Fmt.today());
    if (d == null) return;
    setState(() {
      _asOf = DateTime.utc(d.year, d.month, d.day);
      _b = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final b = _b;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Balance Sheet', 'بیلنس شیٹ'),
          subtitle: Loc.t('As of ${Fmt.dateOf(_asOf)}', '${Fmt.dateOf(_asOf)} تک'),
          actions: [IconButton(icon: Icon(Icons.event, color: pal.gold), onPressed: _pick)]),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: b == null
              ? Center(child: CircularProgressIndicator(color: pal.gold))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
                  _hero(Loc.t('Net worth of the business', 'کاروبار کی کل مالیت'), b.netWorth,
                      Loc.t('What the gym has − what it owes', 'جم کے پاس جو ہے − جو دینا ہے')),
                  if (b.capital <= 0 && Perm.isOwner)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: PCard(
                        borderColor: pal.amber,
                        onTap: () => push(context, const CashBookScreen()),
                        child: Text(
                          Loc.t('Tip: enter the opening cash in Cash Book so the cash balance is correct.',
                              'مشورہ: کیش بک میں شروع کی نقد رقم درج کریں تاکہ نقد بیلنس درست ہو۔'),
                          style: TextStyle(color: pal.ink),
                        ),
                      ),
                    ),
                  if (!b.stockValuationComplete)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: PCard(
                        borderColor: pal.amber,
                        child: Text(
                          Loc.t(
                            'Stock valuation incomplete: ${Fmt.decimal(b.uncostedStockQty)} units have no purchase-cost record on or before this date. Enter opening/purchase cost before relying on this Balance Sheet.',
                            'اسٹاک کی قیمت نامکمل ہے: ${Fmt.decimal(b.uncostedStockQty)} یونٹس کی اس تاریخ تک خرید لاگت موجود نہیں۔ اس بیلنس شیٹ پر اعتماد کرنے سے پہلے اوپننگ/خرید لاگت درج کریں۔',
                          ),
                          style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  _section(Loc.t('Assets (what the gym has)', 'اثاثے (جم کے پاس)'), [
                    for (final e in b.cashByMethod.entries) _row(e.key == 'Cash' ? Loc.t('Cash in hand', 'نقد ہاتھ میں') : e.key, e.value),
                    if (b.cashByMethod.isEmpty) _row(Loc.t('Cash in hand', 'نقد ہاتھ میں'), 0),
                    _row(Loc.t('Stock (at cost)', 'اسٹاک (خرید قیمت پر)'), b.stockValue),
                    _row(Loc.t('Members owe us (${b.debtors})', 'ممبرز کا بقایا (${b.debtors})'), b.receivables),
                    if (b.supplierAdvance > 0.5) _row(Loc.t('Advance with suppliers', 'سپلائرز کے پاس ایڈوانس'), b.supplierAdvance),
                    _divider(),
                    _row(Loc.t('Total assets', 'کل اثاثے'), b.totalAssets, bold: true),
                  ]),
                  _section(Loc.t('Liabilities (what the gym owes)', 'واجبات (جم نے دینا ہے)'), [
                    _row(Loc.t('Owed to suppliers (${b.suppliersOwed})', 'سپلائرز کا دینا (${b.suppliersOwed})'), b.supplierPayable),
                    _row(Loc.t('Advance paid by members (${b.creditors})', 'ممبرز کا ایڈوانس (${b.creditors})'), b.advances),
                    _divider(),
                    _row(Loc.t('Total liabilities', 'کل واجبات'), b.totalLiabilities, bold: true),
                  ]),
                  _section(Loc.t("Owner's equity", 'مالک کا سرمایہ'), [
                    _row(Loc.t('Capital (opening + added)', 'سرمایہ (شروع + ڈالا)'), b.capital),
                    _row(Loc.t('Owner drawings', 'مالک نے نکالا'), b.drawings, minus: true),
                    _row(Loc.t('Profit to date', 'اب تک کا منافع'), b.profitToDate, color: b.profitToDate >= 0 ? pal.green : pal.red),
                    _row(Loc.t('Stock adjustments', 'اسٹاک ایڈجسٹمنٹ'), b.stockAdjustment,
                        note: Loc.t('Damage, count difference, price change', 'خراب، گنتی کا فرق، قیمت کی تبدیلی')),
                    if (b.openingLedgerEquity.abs() > 0.005)
                      _row(Loc.t('Opening ledger equity', 'ابتدائی کھاتوں کا سرمایہ'), b.openingLedgerEquity,
                          note: Loc.t('Balancing equity for imported customer/supplier opening balances', 'درآمد شدہ کسٹمر/سپلائر بیلنس کی متوازن انٹری')),
                    _divider(),
                    _row(Loc.t('Total equity', 'کل سرمایہ'), b.totalEquity, bold: true),
                  ]),
                  const SizedBox(height: 12),
                  PCard(
                    borderColor: b.isBalanced ? pal.green : pal.red,
                    child: Row(children: [
                      Icon(b.isBalanced ? Icons.verified_outlined : Icons.error_outline,
                          color: b.isBalanced ? pal.green : pal.red),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          b.isBalanced
                              ? Loc.t('Balanced: assets − liabilities = equity; stock cost is recorded', 'برابر: اثاثے − واجبات = سرمایہ؛ اسٹاک کی لاگت درج ہے')
                              : Loc.t('Not fully verified. Difference: ${Fmt.money(b.difference)}. Check stock-cost warning and sync all devices.',
                                  'مکمل تصدیق نہیں ہوئی۔ فرق: ${Fmt.money(b.difference)}۔ اسٹاک لاگت کی تنبیہ دیکھیں اور تمام ڈیوائسز سنک کریں۔'),
                          style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700),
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

// ======================================================================= purchases

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> with AutoRefresh {
  DateTime _month = DateTime.utc(Fmt.today().year, Fmt.today().month, 1);
  List<StockMove>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final l = await ShopRepo.purchasesBetween(Fmt.ymd(_month), Fmt.ymd(DateTime.utc(_month.year, _month.month + 1, 0)));
    if (mounted) setState(() => _list = l);
  }

  void _shift(int n) {
    setState(() {
      _month = Fmt.addMonths(_month, n);
      _list = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    final bought = (l ?? const <StockMove>[]).where((m) => m.kind == 'purchase').fold<double>(0, (a, m) => a + m.qty * m.cost);
    final back = (l ?? const <StockMove>[]).where((m) => m.kind == 'purchase_return').fold<double>(0, (a, m) => a - m.qty * m.cost);
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Purchases', 'خرید')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            if (Perm.canAdjustStock)
              Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => showPurchasePicker(context),
                    icon: const Icon(Icons.local_shipping_outlined),
                    label: Text(Loc.t('Purchase', 'خرید')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => showPurchaseReturnPicker(context),
                    icon: Icon(Icons.assignment_return_outlined, color: pal.red),
                    label: Text(Loc.t('Purchase return', 'پرچیز ریٹرن'), style: TextStyle(color: pal.red)),
                  ),
                ),
              ]),
            const SizedBox(height: 6),
            _stepper(Fmt.monthLabel(_month), () => _shift(-1), () => _shift(1)),
            PCard(
              child: Column(children: [
                _row(Loc.t('Bought', 'خریدا'), bought),
                _row(Loc.t('Returned to supplier', 'سپلائر کو واپس'), back, minus: true, color: pal.red),
                _divider(),
                _row(Loc.t('Net purchases', 'خالص خرید'), bought - back, bold: true),
              ]),
            ),
            const SizedBox(height: 10),
            if (l == null)
              Padding(padding: const EdgeInsets.all(30), child: Center(child: CircularProgressIndicator(color: pal.gold)))
            else if (l.isEmpty)
              EmptyState(icon: Icons.local_shipping_outlined, title: Loc.t('No purchases this month', 'اس مہینے کوئی خرید نہیں'))
            else
              for (final m in l)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: PCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(children: [
                      Icon(m.kind == 'purchase_return' ? Icons.assignment_return_outlined : Icons.add_box_outlined,
                          color: m.kind == 'purchase_return' ? pal.red : pal.green),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(m.productName.isEmpty ? '?' : m.productName, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
                          Text(
                            '${m.kind == 'purchase_return' ? Loc.t('Return · ', 'ریٹرن · ') : ''}${Fmt.date(m.date)} · ${Fmt.decimal(m.qty.abs())} × ${Fmt.money(m.cost)}'
                            '${m.supplier.isEmpty ? '' : ' · ${m.supplier}'}${m.expiry == null || m.expiry!.isEmpty ? '' : ' · exp ${Fmt.date(m.expiry)}'}',
                            style: TextStyle(color: pal.muted, fontSize: 12),
                          ),
                          if (m.note.isNotEmpty) Text(m.note, style: TextStyle(color: pal.muted, fontSize: 12)),
                        ]),
                      ),
                      Text('${m.kind == 'purchase_return' ? '− ' : ''}${Fmt.money((m.qty * m.cost).abs())}',
                          style: TextStyle(color: m.kind == 'purchase_return' ? pal.red : pal.ink, fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ),
          ]),
        ),
      ),
    );
  }
}

// ======================================================================= cash book

class CashBookScreen extends StatefulWidget {
  const CashBookScreen({super.key});

  @override
  State<CashBookScreen> createState() => _CashBookScreenState();
}

class _CashBookScreenState extends State<CashBookScreen> with AutoRefresh {
  List<CashEntry>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final l = await CashBookRepo.all();
    if (mounted) setState(() => _list = l);
  }

  String _kind(String k) => switch (k) {
        'opening' => Loc.t('Opening cash', 'شروع کی نقد رقم'),
        'capital' => Loc.t('Owner put money in', 'مالک نے رقم ڈالی'),
        _ => Loc.t('Owner took money out', 'مالک نے رقم نکالی'),
      };

  Future<void> _add() async {
    final amount = TextEditingController();
    final note = TextEditingController();
    var kind = (_list ?? const []).any((e) => e.kind == 'opening') ? 'capital' : 'opening';
    var method = 'Cash';
    var date = Fmt.today();
    await showGymSheet<void>(
      context,
      title: Loc.t('Cash book entry', 'کیش بک اندراج'),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ChoiceChips<String>(
            options: [for (final k in CashBookRepo.kinds) (k, _kind(k))],
            value: kind,
            onChanged: (v) => setS(() => kind = v),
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
          TextField(controller: note, decoration: ThemeManager.field(Loc.t('Note', 'نوٹ'), icon: Icons.edit_note)),
          const SizedBox(height: 14),
          GoldButton(
            label: Loc.t('SAVE', 'محفوظ کریں'),
            icon: Icons.check,
            onPressed: () async {
              try {
                await CashBookRepo.add(
                    kind: kind, amount: double.tryParse(amount.text.trim()) ?? 0, method: method, note: note.text.trim(), date: date);
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (e) {
                if (ctx.mounted) toast(ctx, e is ArgumentError ? '${e.message}' : '$e');
              }
            },
          ),
        ]),
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(Loc.t('Cash Book', 'کیش بک'), subtitle: Loc.t('Owner money — not income or expense', 'مالک کی رقم — آمدنی یا خرچ نہیں')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: pal.gold,
        foregroundColor: pal.onGold,
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: Text(Loc.t('Add entry', 'اندراج'), style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: l == null
              ? Center(child: CircularProgressIndicator(color: pal.gold))
              : l.isEmpty
                  ? EmptyState(
                      icon: Icons.savings_outlined,
                      title: Loc.t('No entries yet', 'ابھی کوئی اندراج نہیں'),
                      subtitle: Loc.t('Start with the cash you had on day one (opening cash).', 'پہلے دن کی نقد رقم سے شروع کریں (اوپننگ)۔'),
                    )
                  : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                      for (final e in l)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: PCard(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            child: Row(children: [
                              Icon(e.kind == 'drawing' ? Icons.north_east : Icons.south_west,
                                  color: e.kind == 'drawing' ? pal.red : pal.green),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(_kind(e.kind), style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
                                  Text('${Fmt.date(e.date)} · ${e.method}${e.note.isEmpty ? '' : ' · ${e.note}'}',
                                      style: TextStyle(color: pal.muted, fontSize: 12)),
                                ]),
                              ),
                              Text('${e.kind == 'drawing' ? '− ' : ''}${Fmt.money(e.amount)}',
                                  style: TextStyle(color: e.kind == 'drawing' ? pal.red : pal.ink, fontWeight: FontWeight.w800)),
                              IconButton(
                                icon: Icon(Icons.delete_outline, color: pal.muted),
                                onPressed: () async {
                                  final ok = await confirm(context, Loc.t('Delete this entry?', 'یہ اندراج مٹائیں؟'),
                                      '${_kind(e.kind)} · ${Fmt.money(e.amount)}', danger: true);
                                  if (ok) await CashBookRepo.delete(e);
                                },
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
