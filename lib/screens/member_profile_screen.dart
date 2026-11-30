import 'package:flutter/material.dart';

import '../biometric/biometric_service.dart';
import '../db/gym_repo.dart';
import '../db/shop_repo.dart';
import '../db/user_repository.dart';
import '../models/models.dart';
import '../models/shop_models.dart';
import '../services/messaging.dart';
import '../services/perm.dart';
import '../services/pdf_service.dart';
import '../services/photo_service.dart';
import '../services/session.dart';
import '../theme/theme_manager.dart';
import '../utils/fmt.dart';
import '../utils/loc.dart';
import '../widgets/refresh.dart';
import '../widgets/ui.dart';
import 'member_form_screen.dart';
import 'membership_sheets.dart';
import 'shop_screen.dart' show showSaleReceipt;

class MemberProfileScreen extends StatefulWidget {
  final String memberId;

  /// Naya member save hote hi membership sheet khud khul jaye.
  final bool openNewMembership;
  const MemberProfileScreen({super.key, required this.memberId, this.openNewMembership = false});

  @override
  State<MemberProfileScreen> createState() => _MemberProfileScreenState();
}

class _MemberProfileScreenState extends State<MemberProfileScreen> with AutoRefresh {
  MemberSummary? _s;
  List<Membership> _ms = [];
  List<Payment> _pays = [];
  List<Attendance> _att = [];
  List<Measurement> _meas = [];
  List<Sale> _sales = [];
  List<MemberNote> _notes = [];
  List<Trainer> _trainers = [];
  bool _inGym = false;
  int _tab = 0;
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    _load().then((_) {
      if (widget.openNewMembership && mounted && _s != null) {
        showNewMembershipSheet(context, widget.memberId);
      }
    });
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final s = await MemberRepo.summary(widget.memberId);
    if (s == null) {
      if (mounted) setState(() => _missing = true);
      return;
    }
    final ms = await MembershipRepo.forMember(widget.memberId);
    final pays = await PaymentRepo.forMember(widget.memberId);
    final att = await AttendanceRepo.forMember(widget.memberId);
    final meas = await MeasurementRepo.forMember(widget.memberId);
    final today = await AttendanceRepo.todayFor(widget.memberId);
    final trainers = await TrainerRepo.all();
    final sales = await ShopRepo.salesForMember(widget.memberId);
    final notes = await NoteRepo.forMember(widget.memberId);
    if (!mounted) return;
    setState(() {
      _s = s;
      _ms = ms;
      _pays = pays;
      _att = att;
      _meas = meas;
      _trainers = trainers;
      _sales = sales;
      _notes = notes;
      _inGym = today != null && today.checkOut == null;
    });
  }

  String _trainerName(String? id) {
    if (id == null) return '';
    for (final t in _trainers) {
      if (t.id == id) return t.name;
    }
    return '';
  }

  Future<void> _toggleAttendance() async {
    final s = _s!;
    if (!_inGym && s.stateFor(5) == MemberState.expired) {
      final ok = await confirm(
        context,
        Loc.t('Membership expired', 'ممبرشپ ختم ہو چکی'),
        Loc.t('${s.member.name}\'s membership ended on ${Fmt.date(s.endDate)}. Check in anyway?',
            '${s.member.name} کی ممبرشپ ${Fmt.date(s.endDate)} کو ختم ہو گئی۔ پھر بھی حاضری لگائیں؟'),
        yes: Loc.t('Check in', 'حاضری لگائیں'),
      );
      if (!ok) return;
    }
    final inNow = await AttendanceRepo.toggle(s.member.id);
    if (mounted) toast(context, inNow ? Loc.t('Checked in ✓', 'حاضری لگ گئی ✓') : Loc.t('Checked out ✓', 'چیک آؤٹ ✓'));
  }

  Future<void> _idCard() async {
    final s = _s!;
    final photo = s.hasPhoto ? await PhotoService.bytesFor(s.member.id) : null;
    final bytes = await PdfService.memberCard(member: s.member, photo: photo, validTill: s.endDate, planName: s.planName);
    if (!mounted) return;
    await showGymSheet<void>(
      context,
      title: Loc.t('Member ID card', 'ممبر کارڈ'),
      builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          Loc.t('ATM-card size with QR code. Scan it (or type the ID) at Check-in.',
              'اے ٹی ایم کارڈ سائز، QR کوڈ کے ساتھ۔ حاضری پر اسکین کریں (یا آئی ڈی لکھیں)۔'),
          style: TextStyle(color: pal.muted),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => PdfService.printPdf(bytes, 'Card ${s.member.code}'),
          icon: const Icon(Icons.print),
          label: Text(Loc.t('Print card', 'کارڈ پرنٹ کریں')),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => PdfService.sharePdf(bytes, 'card-${s.member.code}.pdf'),
          icon: Icon(Icons.share, color: pal.gold),
          label: Text(Loc.t('Share PDF', 'پی ڈی ایف شیئر')),
        ),
      ]),
    );
  }

  Future<void> _delete() async {
    final s = _s!;
    final ok = await confirm(
      context,
      Loc.t('Delete ${s.member.name}?', '${s.member.name} کو مٹائیں؟'),
      Loc.t('All memberships, payments and attendance of this member will also be removed.',
          'اس ممبر کی تمام ممبرشپ، ادائیگیاں اور حاضری بھی مٹ جائیں گی۔'),
      yes: Loc.t('Delete', 'مٹائیں'),
      danger: true,
    );
    if (!ok) return;
    await MemberRepo.delete(s.member.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (_missing) {
      return Scaffold(
        backgroundColor: pal.bg,
        appBar: gymAppBar(Loc.t('Member', 'ممبر')),
        body: EmptyState(icon: Icons.person_off_outlined, title: Loc.t('Member not found', 'ممبر نہیں ملا')),
      );
    }
    if (s == null) {
      return Scaffold(backgroundColor: pal.bg, body: Center(child: CircularProgressIndicator(color: pal.gold)));
    }
    final Widget tabBody = switch (_tab) {
      1 => _memberships(),
      2 => _payments(),
      3 => _attendance(),
      4 => _progress(s),
      5 => _shop(),
      6 => _plans(s),
      _ => _overview(s),
    };
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(
        s.member.code,
        actions: [
          IconButton(
            tooltip: Loc.t('Edit', 'ترمیم'),
            icon: Icon(Icons.edit_outlined, color: pal.gold),
            onPressed: () async {
              await push(context, MemberFormScreen(member: s.member));
              _load();
            },
          ),
          PopupMenuButton<String>(
            color: pal.card,
            icon: Icon(Icons.more_vert, color: pal.ink),
            onSelected: (v) {
              if (v == 'card') _idCard();
              if (v == 'delete') _delete();
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'card', child: Text(Loc.t('Member ID card (QR)', 'ممبر کارڈ (QR)'))),
              if (Session.canManage)
                PopupMenuItem(value: 'delete', child: Text(Loc.t('Delete member', 'ممبر مٹائیں'), style: TextStyle(color: pal.red))),
            ],
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            _hero(s),
            const SizedBox(height: 14),
            ChoiceChips<int>(
              options: [
                (0, Loc.t('Overview', 'تفصیل')),
                (1, '${Loc.t('Memberships', 'ممبرشپ')} ${_ms.length}'),
                (2, '${Loc.t('Payments', 'ادائیگیاں')} ${_pays.length}'),
                (3, '${Loc.t('Attendance', 'حاضری')} ${_att.length}'),
                (4, '${Loc.t('Progress', 'پیش رفت')} ${_meas.length}'),
                (5, '${Loc.t('Counter', 'کاؤنٹر')} ${_sales.length}'),
                (6, '${Loc.t('Workout & diet', 'ورزش اور خوراک')} ${_notes.length}'),
              ],
              value: _tab,
              onChanged: (v) => setState(() => _tab = v),
            ),
            const SizedBox(height: 12),
            tabBody,
          ]),
        ),
      ),
    );
  }

  Widget _hero(MemberSummary s) => HeroHeader(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            MemberAvatar(memberId: s.member.id, name: s.member.name, hasPhoto: s.hasPhoto, size: 78),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.member.name,
                    style: TextStyle(color: pal.onHeader, fontSize: 21, fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                Text(
                  [s.member.code, if (s.member.phone.isNotEmpty) s.member.phone].join('  ·  '),
                  style: TextStyle(color: pal.onHeader.withValues(alpha: 0.65), fontSize: 13),
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  StatePill(s),
                  if (_inGym) Pill(Loc.t('In gym now', 'ابھی جم میں'), color: pal.green, soft: pal.greenSoft, icon: Icons.circle),
                ]),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
          Row(children: [
            _heroStat(Loc.t('Plan', 'پلان'), s.planName ?? '-'),
            _heroStat(Loc.t('Valid till', 'آخری تاریخ'), Fmt.date(s.endDate)),
            _heroStat(
                Loc.t('Balance', 'بقایا'),
                s.dues > 0.5
                    ? Fmt.money(s.dues)
                    : (s.dues < -0.5 ? Loc.t('Advance ${Fmt.money(-s.dues)}', 'ایڈوانس ${Fmt.money(-s.dues)}') : Loc.t('Clear', 'صاف')),
                color: s.dues > 0.5 ? pal.amber : pal.green),
          ]),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _action(Icons.workspace_premium, s.endDate == null ? Loc.t('Add plan / fee', 'پلان / فیس') : Loc.t('Next fee / Renew', 'اگلی فیس / تجدید'), true,
                () => showNewMembershipSheet(context, s.member.id)),
            _action(Icons.payments_outlined, Loc.t('Collect balance', 'بقایا وصول'), false, () => showCollectPaymentSheet(context, s)),
            _action(_inGym ? Icons.logout : Icons.how_to_reg, _inGym ? Loc.t('Check out', 'چیک آؤٹ') : Loc.t('Check in', 'حاضری'),
                false, _toggleAttendance),
            if (Session.canManage) _action(Icons.fingerprint, Loc.t('Biometric', 'بایومیٹرک'), false, () => _biometric(s)),
            if (s.member.phone.isNotEmpty) ...[
              _action(Icons.chat_outlined, 'WhatsApp', false,
                  () => Messaging.whatsApp(context, s.member.phone, Messaging.reminderText(s))),
              _action(Icons.call_outlined, Loc.t('Call', 'کال'), false, () => Messaging.call(context, s.member.phone)),
            ],
          ]),
        ]),
      );

  Widget _heroStat(String label, String value, {Color? color}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(color: pal.onHeader.withValues(alpha: 0.55), fontSize: 11.5)),
          const SizedBox(height: 2),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color ?? pal.onHeader, fontWeight: FontWeight.w800, fontSize: 14)),
        ]),
      );

  Widget _action(IconData icon, String label, bool primary, VoidCallback onTap) => Material(
        color: primary ? pal.gold : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(30),
        child: InkWell(
          borderRadius: BorderRadius.circular(30),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 17, color: primary ? pal.onGold : pal.onHeader),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(color: primary ? pal.onGold : pal.onHeader, fontWeight: FontWeight.w700, fontSize: 13)),
            ]),
          ),
        ),
      );

  // ---------------- tabs ----------------

  Widget _overview(MemberSummary s) {
    final m = s.member;
    final dob = Fmt.parseYmd(m.dob);
    final age = dob == null ? '' : '${Fmt.today().difference(dob).inDays ~/ 365} ${Loc.t('years', 'سال')}';
    String gender(String g) => g == 'male'
        ? Loc.t('Male', 'مرد')
        : g == 'female'
            ? Loc.t('Female', 'خاتون')
            : g;
    String timing(String t) => switch (t) {
          'morning' => Loc.t('Morning', 'صبح'),
          'evening' => Loc.t('Evening', 'شام'),
          'ladies' => Loc.t('Ladies time', 'خواتین کا وقت'),
          _ => Loc.t('Any', 'کوئی بھی'),
        };
    final monthStart = Fmt.ymd(DateTime.utc(Fmt.today().year, Fmt.today().month, 1));
    final visitsThisMonth = _att.where((a) => a.date.compareTo(monthStart) >= 0).map((a) => a.date).toSet().length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: StatCard(
            icon: Icons.calendar_month,
            label: Loc.t('Visits this month', 'اس مہینے حاضری'),
            value: '$visitsThisMonth',
            color: pal.blue,
            soft: pal.blueSoft,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: StatCard(
            icon: Icons.history,
            label: Loc.t('Last visit', 'آخری حاضری'),
            value: Fmt.date(s.lastVisit),
            color: pal.green,
            soft: pal.greenSoft,
          ),
        ),
      ]),
      const SizedBox(height: 12),
      PCard(
        child: Column(children: [
          InfoRow(Loc.t('Phone', 'فون'), m.phone, icon: Icons.phone_outlined),
          InfoRow(Loc.t('Gender', 'جنس'), gender(m.gender), icon: Icons.wc),
          InfoRow(Loc.t('Age', 'عمر'), age, icon: Icons.cake_outlined),
          InfoRow(Loc.t('Joined', 'شمولیت'), Fmt.date(m.joinedOn), icon: Icons.event_available),
          InfoRow(Loc.t('Timing', 'وقت'), timing(m.timing), icon: Icons.schedule),
          InfoRow(Loc.t('Goal', 'مقصد'), m.goal, icon: Icons.flag_outlined),
          InfoRow(Loc.t('Trainer', 'ٹرینر'), _trainerName(m.trainerId), icon: Icons.sports_gymnastics),
          InfoRow(Loc.t('Height', 'قد'), m.heightCm > 0 ? '${Fmt.decimal(m.heightCm)} cm' : '', icon: Icons.height),
          InfoRow(Loc.t('Blood group', 'بلڈ گروپ'), m.bloodGroup, icon: Icons.bloodtype_outlined),
          InfoRow(Loc.t('CNIC', 'شناختی کارڈ'), m.cnic, icon: Icons.credit_card),
          InfoRow(Loc.t('Emergency', 'ہنگامی'), [m.emergencyName, m.emergencyPhone].where((e) => e.isNotEmpty).join(' · '),
              icon: Icons.emergency_outlined),
          InfoRow(Loc.t('Address', 'پتہ'), m.address, icon: Icons.home_outlined),
          if (m.notes.isNotEmpty) InfoRow(Loc.t('Notes', 'نوٹس'), m.notes, icon: Icons.notes),
        ]),
      ),
    ]);
  }

  Widget _memberships() {
    if (_ms.isEmpty) {
      return EmptyState(
        icon: Icons.workspace_premium_outlined,
        title: Loc.t('No membership yet', 'ابھی کوئی ممبرشپ نہیں'),
        action: FilledButton.icon(
          onPressed: () => showNewMembershipSheet(context, widget.memberId),
          icon: const Icon(Icons.add),
          label: Text(Loc.t('Add membership', 'ممبرشپ شامل کریں')),
        ),
      );
    }
    return Column(children: [
      for (final m in _ms)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: PCard(
            borderColor: m.cancelled || m.isAdmission ? pal.border : (Fmt.daysLeft(m.endDate) >= 0 ? pal.gold.withValues(alpha: 0.5) : pal.border),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: m.kind == 'pt' ? pal.purpleSoft : pal.goldSoft, borderRadius: BorderRadius.circular(12)),
                child: Icon(m.kind == 'pt' ? Icons.sports_gymnastics : (m.isAdmission ? Icons.how_to_reg_outlined : Icons.workspace_premium),
                    color: m.kind == 'pt' ? pal.purple : pal.gold),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(m.planName,
                      style: TextStyle(
                          color: pal.ink,
                          fontWeight: FontWeight.w800,
                          decoration: m.cancelled ? TextDecoration.lineThrough : null)),
                  const SizedBox(height: 2),
                  Text(m.isAdmission ? Fmt.date(m.startDate) : '${Fmt.date(m.startDate)}  →  ${Fmt.date(m.endDate)}',
                      style: TextStyle(color: pal.muted, fontSize: 12.5)),
                  if (m.trainerId != null && _trainerName(m.trainerId).isNotEmpty)
                    Text('${Loc.t('Trainer', 'ٹرینر')}: ${_trainerName(m.trainerId)}', style: TextStyle(color: pal.muted, fontSize: 12.5)),
                  if (m.frozenDays > 0)
                    Text(Loc.t('Extended ${m.frozenDays} days', '${m.frozenDays} دن بڑھائی گئی'), style: TextStyle(color: pal.blue, fontSize: 12)),
                  if (m.note.isNotEmpty) Text(m.note, style: TextStyle(color: pal.muted, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, children: [
                    Pill(Fmt.money(m.total), color: pal.ink, soft: pal.cardAlt),
                    if (m.discount > 0) Pill('-${Fmt.money(m.discount)}', color: pal.green, soft: pal.greenSoft),
                    if (m.cancelled) Pill(Loc.t('Cancelled', 'منسوخ'), color: pal.red, soft: pal.redSoft),
                  ]),
                ]),
              ),
              if (!m.cancelled && Session.canManage)
                PopupMenuButton<String>(
                  color: pal.card,
                  icon: Icon(Icons.more_vert, color: pal.muted),
                  onSelected: (v) async {
                    if (v == 'extend') await showExtendSheet(context, m);
                    if (v == 'cancel' && mounted) {
                      final ok = await confirm(context, Loc.t('Cancel this membership?', 'یہ ممبرشپ منسوخ کریں؟'),
                          Loc.t('Its fee will be removed from the balance. Payments stay recorded.', 'اس کی فیس بقایا سے نکل جائے گی۔ ادائیگیاں ریکارڈ میں رہیں گی۔'),
                          danger: true);
                      if (ok) await MembershipRepo.cancel(m.id);
                    }
                  },
                  itemBuilder: (_) => [
                    if (Session.canManage && !m.isAdmission) PopupMenuItem(value: 'extend', child: Text(Loc.t('Freeze / extend', 'فریز / بڑھائیں'))),
                    if (Session.canManage)
                      PopupMenuItem(value: 'cancel', child: Text(Loc.t('Cancel membership', 'منسوخ کریں'), style: TextStyle(color: pal.red))),
                  ],
                ),
            ]),
          ),
        ),
    ]);
  }

  /// Repo ki ijazat wali ghalti (PermissionDenied / ArgumentError) toast mein, app nahi girti.
  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) toast(context, e is ArgumentError ? '${e.message}' : '$e');
    }
  }

  /// Member ko biometric machine mein daalna: Machine ID + machine mein bhejna.
  Future<void> _biometric(MemberSummary s) async {
    final current = await BiometricService.machineIdOf(s.member.id) ?? '';
    final bio = await BiometricService.settings();
    if (!mounted) return;
    final idCtl = TextEditingController(text: current);
    var saved = current;
    var busy = false;
    await showGymSheet<void>(
      context,
      title: Loc.t('Biometric · ${s.member.name}', 'بایومیٹرک · ${s.member.name}'),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: idCtl,
            keyboardType: TextInputType.number,
            decoration: ThemeManager.field(Loc.t('Machine ID (number)', 'مشین ID (نمبر)'), icon: Icons.badge_outlined),
          ),
          const SizedBox(height: 6),
          Text(
            Loc.t('By default the member code number is used (GM-0012 → 12). Change only if the machine already has another ID for this member.',
                'عام طور پر ممبر کوڈ کا نمبر استعمال ہوتا ہے (GM-0012 → 12)۔ صرف تب بدلیں جب مشین میں اس ممبر کا کوئی اور ID ہو۔'),
            style: TextStyle(color: pal.muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: busy
                ? null
                : () async {
                    try {
                      await BiometricService.setMachineId(s.member.id, idCtl.text);
                      saved = idCtl.text.trim();
                      if (ctx.mounted) toast(ctx, Loc.t('Machine ID saved ✓', 'مشین ID محفوظ ✓'));
                    } catch (e) {
                      if (ctx.mounted) toast(ctx, e is ArgumentError ? '${e.message}' : '$e');
                    }
                  },
            icon: const Icon(Icons.save_outlined),
            label: Text(Loc.t('Save Machine ID', 'مشین ID محفوظ کریں')),
          ),
          const SizedBox(height: 10),
          GoldButton(
            label: bio.configured
                ? Loc.t('SEND TO MACHINE', 'مشین میں بھیجیں')
                : Loc.t('SET MACHINE IP FIRST (More → Biometric)', 'پہلے مشین کا IP لگائیں (مزید → بایومیٹرک)'),
            icon: Icons.fingerprint,
            busy: busy,
            onPressed: !bio.configured
                ? null
                : () async {
                    if (idCtl.text.trim() != saved) {
                      toast(ctx, Loc.t('Save the Machine ID first', 'پہلے مشین ID محفوظ کریں'));
                      return;
                    }
                    setS(() => busy = true);
                    try {
                      final added = await BiometricService.instance.pushMember(s.member.id);
                      if (ctx.mounted) {
                        toast(
                            ctx,
                            added
                                ? Loc.t('Sent ✓ Now add finger / face on the machine for ID $saved',
                                    'بھیج دیا ✓ اب مشین پر ID $saved کے لیے انگلی / چہرہ لگائیں')
                                : Loc.t('Already in machine (ID $saved). Add finger / face on the machine.',
                                    'مشین میں پہلے سے ہے (ID $saved)۔ مشین پر انگلی / چہرہ لگائیں۔'));
                      }
                    } catch (e) {
                      if (ctx.mounted) toast(ctx, e is ArgumentError ? '${e.message}' : '$e');
                    } finally {
                      if (ctx.mounted) setS(() => busy = false);
                    }
                  },
          ),
          const SizedBox(height: 12),
          PCard(
            child: Text(
              Loc.t(
                  'Fingerprint is registered on the machine itself:\nMenu → User Mgt → find ID → Fingerprint (press finger 3 times) / Face.\n'
                      'No Wi-Fi? On the machine: Menu → User Mgt → New User → User ID = this Machine ID → enroll finger.',
                  'انگلی مشین پر ہی رجسٹر ہوتی ہے:\nMenu → User Mgt → ID تلاش کریں → Fingerprint (انگلی 3 بار) / Face۔\n'
                      'وائی فائی نہیں؟ مشین پر: Menu → User Mgt → New User → User ID = یہی مشین ID → انگلی لگائیں۔'),
              style: TextStyle(color: pal.ink, fontSize: 12.5),
            ),
          ),
        ]),
      ),
    );
    idCtl.dispose();
  }

  Future<void> _refund(Payment p) async {
    final left = p.amount - await PaymentRepo.refundedFor(p.id);
    if (!mounted) return;
    if (left <= 0.009) {
      toast(context, Loc.t('This payment is already fully refunded', 'یہ ادائیگی پوری واپس ہو چکی ہے'));
      return;
    }
    final amount = TextEditingController(text: left.toStringAsFixed(0));
    final reason = TextEditingController();
    var method = p.method;
    var adjust = true;
    var busy = false;
    await showGymSheet<void>(
      context,
      title: Loc.t('Refund ${p.receiptNo}', 'واپسی ${p.receiptNo}'),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(Loc.t('Paid ${Fmt.money(p.amount)} · can refund up to ${Fmt.money(left)}', 'ادا ${Fmt.money(p.amount)} · زیادہ سے زیادہ ${Fmt.money(left)} واپس'),
              style: TextStyle(color: pal.muted)),
          const SizedBox(height: 12),
          TextField(
            controller: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: TextStyle(color: pal.ink),
            decoration: ThemeManager.field(Loc.t('Refund amount', 'واپسی کی رقم'), icon: Icons.payments_outlined),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: reason,
            style: TextStyle(color: pal.ink),
            decoration: ThemeManager.field(Loc.t('Reason (required)', 'وجہ (ضروری)'), icon: Icons.edit_note),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, children: [
            for (final m in paymentMethods)
              ChoiceChip(label: Text(m), selected: method == m, onSelected: (_) => setS(() => method = m)),
          ]),
          if (p.membershipId != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: adjust,
              onChanged: (v) => setS(() => adjust = v),
              title: Text(Loc.t('Reduce membership fee too', 'ممبرشپ فیس بھی کم کریں'), style: TextStyle(color: pal.ink)),
              subtitle: Text(
                  Loc.t('On: member owes nothing for this amount. Off: it shows as balance due again.',
                      'آن: اس رقم کا بقایا نہیں بنے گا۔ آف: یہ دوبارہ بقایا میں آئے گی۔'),
                  style: TextStyle(color: pal.muted, fontSize: 12)),
            ),
          const SizedBox(height: 12),
          GoldButton(
            label: Loc.t('GIVE REFUND', 'رقم واپس کریں'),
            icon: Icons.undo,
            busy: busy,
            onPressed: () async {
              final a = double.tryParse(amount.text.trim()) ?? 0;
              if (reason.text.trim().isEmpty) {
                toast(ctx, Loc.t('Write the reason', 'وجہ لکھیں'));
                return;
              }
              setS(() => busy = true);
              try {
                await PaymentRepo.refund(p, amount: a, method: method, reason: reason.text.trim(), adjustFee: adjust);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) toast(context, Loc.t('Refund saved ✓', 'واپسی محفوظ ✓'));
              } catch (e) {
                setS(() => busy = false);
                if (ctx.mounted) toast(ctx, e is ArgumentError ? '${e.message}' : '$e');
              }
            },
          ),
        ]),
      ),
    );
    _load();
  }

  Widget _payments() {
    if (_pays.isEmpty) {
      return EmptyState(icon: Icons.payments_outlined, title: Loc.t('No payments yet', 'ابھی کوئی ادائیگی نہیں'));
    }
    final total = _pays.fold<double>(0, (a, p) => a + p.amount);
    return Column(children: [
      PCard(
        color: pal.cardAlt,
        child: Row(children: [
          Expanded(child: Text(Loc.t('Total paid (after refunds)', 'کل ادا (واپسی کے بعد)'), style: TextStyle(color: pal.muted))),
          Text(Fmt.money(total), style: TextStyle(color: pal.ink, fontWeight: FontWeight.w900, fontSize: 17)),
        ]),
      ),
      const SizedBox(height: 10),
      for (final p in _pays)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: PCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            onTap: () async {
              final bal = await PaymentRepo.duesOf(widget.memberId);
              if (!mounted) return;
              await showReceiptActions(context, p, balance: bal, phone: _s?.member.phone ?? '');
            },
            child: Row(children: [
              Icon(p.isRefund ? Icons.undo : Icons.receipt_long, color: p.isRefund ? pal.red : pal.green),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    p.isRefund ? '${Loc.t('Refund', 'واپسی')} ${Fmt.money(-p.amount)}' : Fmt.money(p.amount),
                    style: TextStyle(color: p.isRefund ? pal.red : pal.ink, fontWeight: FontWeight.w800),
                  ),
                  Text('${Fmt.date(p.paidOn)} · ${p.method} · ${p.receiptNo}${p.receivedBy.isEmpty ? '' : ' · ${p.receivedBy}'}',
                      style: TextStyle(color: pal.muted, fontSize: 12)),
                  if (p.note.isNotEmpty) Text(p.note, style: TextStyle(color: pal.muted, fontSize: 12)),
                ]),
              ),
              if ((!p.isRefund && Perm.canRefund) || Perm.canDeletePayment(p.paidOn))
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert, color: pal.muted),
                  onSelected: (v) async {
                    if (v == 'refund') await _refund(p);
                    if (v == 'delete' && mounted) {
                      final ok = await confirm(
                          context,
                          Loc.t('Delete this payment?', 'یہ ادائیگی مٹائیں؟'),
                          '${Fmt.money(p.amount)} · ${p.receiptNo}\n'
                              '${Loc.t('Prefer "Refund" if money was returned — delete is only for wrong entries. It is recorded in the audit log.', 'اگر پیسے واپس کیے تو "واپسی" استعمال کریں — مٹانا صرف غلط اندراج کے لیے ہے۔ یہ آڈٹ لاگ میں درج ہوگا۔')}',
                          danger: true);
                      if (ok) await _guard(() => PaymentRepo.delete(p.id));
                    }
                  },
                  itemBuilder: (_) => [
                    if (!p.isRefund && Perm.canRefund)
                      PopupMenuItem(value: 'refund', child: Text(Loc.t('Refund', 'رقم واپس کریں'))),
                    if (Perm.canDeletePayment(p.paidOn))
                      PopupMenuItem(value: 'delete', child: Text(Loc.t('Delete (wrong entry)', 'مٹائیں (غلط اندراج)'), style: TextStyle(color: pal.red))),
                  ],
                ),            ]),
          ),
        ),
    ]);
  }

  static const _templates = <String, List<(String, String)>>{
    'workout': [
      (
        '3-day full body (beginner)',
        'Day 1 / 3 / 5 (rest in between)\n'
            '• Warm-up: 10 min treadmill / cycle\n'
            '• Squats 3×12\n• Chest press 3×12\n• Lat pulldown 3×12\n'
            '• Shoulder press 3×10\n• Leg curl 3×12\n• Plank 3×30 sec\n'
            '• Cool-down + stretching 5 min',
      ),
      (
        '5-day split (intermediate)',
        'Mon: Chest + triceps\nTue: Back + biceps\nWed: Legs\nThu: Shoulders + abs\nFri: Arms + cardio 20 min\n'
            'Sat / Sun: Rest\n\nEach exercise 4 sets × 8–12 reps, 60–90 sec rest.',
      ),
      (
        'Weight loss (fat burn)',
        '• Cardio 30–40 min daily (treadmill incline walk / cycle)\n'
            '• Circuit 3 rounds: squats 15, push-ups 10, lunges 12 each, rope 1 min, plank 40 sec\n'
            '• 10,000 steps a day\n• 2 litres+ water',
      ),
    ],
    'diet': [
      (
        'Weight loss diet',
        'Breakfast: 2 boiled eggs + 1 brown bread / oats + green tea\n'
            'Snack: 1 fruit (apple / orange)\n'
            'Lunch: grilled chicken / daal + salad + ½ roti\n'
            'Evening: roasted chanay / yogurt\n'
            'Dinner: chicken / fish + vegetables (no rice)\n\n'
            'Avoid: cold drinks, sweets, fried food. Water 3 litres.',
      ),
      (
        'Muscle gain diet',
        'Breakfast: 4 eggs + 2 roti / oats with milk + banana\n'
            'Snack: peanut butter sandwich / dates + nuts\n'
            'Lunch: chicken / beef + rice + daal + salad\n'
            'Post-workout: protein shake + banana\n'
            'Dinner: chicken + 2 roti + yogurt\n\nProtein ~1.6–2 g per kg body weight. Water 3–4 litres.',
      ),
    ],
  };

  String _planText(MemberNote n) =>
      '*${GymSettings.gymName}* — ${n.kind == 'diet' ? 'Diet plan' : 'Workout plan'}\n'
      'For: ${_s?.member.name ?? ''}\n'
      '${n.title.isEmpty ? '' : '*${n.title}*\n'}\n${n.body}';

  Future<void> _editNote(MemberSummary s, [MemberNote? n]) async {
    final title = TextEditingController(text: n?.title ?? '');
    final body = TextEditingController(text: n?.body ?? '');
    var kind = n?.kind ?? 'workout';
    await showGymSheet<void>(
      context,
      title: n == null ? Loc.t('New plan', 'نیا پلان') : Loc.t('Edit plan', 'پلان میں ترمیم'),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ChoiceChips<String>(
            options: [('workout', Loc.t('Workout', 'ورزش')), ('diet', Loc.t('Diet', 'خوراک'))],
            value: kind,
            onChanged: (v) => setSheet(() => kind = v),
          ),
          const SizedBox(height: 10),
          Text(Loc.t('Quick templates (tap to fill)', 'تیار نمونے (دبا کر بھریں)'), style: TextStyle(color: pal.muted, fontSize: 12.5)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in _templates[kind] ?? const <(String, String)>[])
              ActionChip(
                label: Text(t.$1),
                onPressed: () => setSheet(() {
                  title.text = t.$1;
                  body.text = t.$2;
                }),
              ),
          ]),
          const SizedBox(height: 12),
          TextField(controller: title, decoration: ThemeManager.field(Loc.t('Title', 'عنوان'), icon: Icons.title)),
          const SizedBox(height: 10),
          TextField(
            controller: body,
            minLines: 6,
            maxLines: 16,
            keyboardType: TextInputType.multiline,
            decoration: ThemeManager.field(Loc.t('Plan details', 'پلان کی تفصیل')),
          ),
          const SizedBox(height: 18),
          GoldButton(
            label: Loc.t('SAVE', 'محفوظ کریں'),
            onPressed: () async {
              if (body.text.trim().isEmpty) return;
              final x = MemberNote(
                id: n?.id ?? '',
                memberId: s.member.id,
                kind: kind,
                title: title.text.trim(),
                body: body.text.trim(),
                date: n?.date ?? Fmt.todayYmd(),
              );
              if (n == null) {
                await NoteRepo.create(x);
              } else {
                await NoteRepo.save(x);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]),
      ),
    );
  }

  Widget _plans(MemberSummary s) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OutlinedButton.icon(
        onPressed: () => _editNote(s),
        icon: Icon(Icons.add, color: pal.gold),
        label: Text(Loc.t('Add workout / diet plan', 'ورزش / خوراک کا پلان شامل کریں')),
      ),
      const SizedBox(height: 10),
      if (_notes.isEmpty)
        EmptyState(icon: Icons.fitness_center, title: Loc.t('No plans yet', 'ابھی کوئی پلان نہیں'))
      else
        for (final n in _notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PCard(
              onTap: () => _editNote(s, n),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(n.kind == 'diet' ? Icons.restaurant_menu : Icons.fitness_center, color: pal.gold),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(n.title.isEmpty ? (n.kind == 'diet' ? Loc.t('Diet plan', 'خوراک کا پلان') : Loc.t('Workout plan', 'ورزش کا پلان')) : n.title,
                        style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800)),
                  ),
                  Text(Fmt.date(n.date), style: TextStyle(color: pal.muted, fontSize: 12)),
                ]),
                const SizedBox(height: 6),
                Text(n.body, maxLines: 6, overflow: TextOverflow.ellipsis, style: TextStyle(color: pal.muted, height: 1.35)),
                const SizedBox(height: 8),
                Row(children: [
                  if (s.member.phone.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => Messaging.whatsApp(context, s.member.phone, _planText(n)),
                      icon: Icon(Icons.chat, color: pal.green, size: 18),
                      label: Text(Loc.t('Send on WhatsApp', 'واٹس ایپ پر بھیجیں')),
                    ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.delete_outline, color: pal.muted, size: 20),
                    onPressed: () async {
                      final ok = await confirm(context, Loc.t('Delete plan?', 'پلان مٹائیں؟'), n.title, danger: true);
                      if (ok) await NoteRepo.delete(n.id);
                    },
                  ),
                ]),
              ]),
            ),
          ),
    ]);
  }

  Widget _shop() {
    if (_sales.isEmpty) {
      return EmptyState(icon: Icons.storefront_outlined, title: Loc.t('No counter purchases', 'کاؤنٹر سے کوئی خریداری نہیں'));
    }
    return Column(children: [
      for (final sale in _sales)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: PCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            onTap: () => showSaleReceipt(context, sale),
            child: Row(children: [
              Icon(sale.isVoid ? Icons.block : Icons.shopping_bag_outlined, color: sale.isVoid ? pal.red : pal.gold),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${sale.receiptNo} · ${Fmt.date(sale.date)}', style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700)),
                  Text(
                    sale.credit > 0 && !sale.isVoid
                        ? '${Loc.t('Paid', 'ادا')} ${Fmt.money(sale.paid)} · ${Loc.t('On account', 'ادھار')} ${Fmt.money(sale.credit)}'
                        : '${Loc.t('Paid', 'ادا')} ${Fmt.money(sale.paid)} · ${sale.method}',
                    style: TextStyle(color: pal.muted, fontSize: 12),
                  ),
                ]),
              ),
              Text(Fmt.money(sale.total),
                  style: TextStyle(
                      color: sale.isVoid ? pal.muted : pal.ink,
                      fontWeight: FontWeight.w900,
                      decoration: sale.isVoid ? TextDecoration.lineThrough : null)),
            ]),
          ),
        ),
    ]);
  }

  Widget _attendance() {
    if (_att.isEmpty) {
      return EmptyState(icon: Icons.event_available_outlined, title: Loc.t('No visits yet', 'ابھی کوئی حاضری نہیں'));
    }
    return PCard(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(children: [
        for (final a in _att)
          ListTile(
            dense: true,
            leading: Icon(Icons.check_circle, color: pal.green),
            title: Text(Fmt.date(a.date), style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700)),
            subtitle: Text(
              '${Loc.t('In', 'آمد')} ${Fmt.time(a.checkIn)}${a.checkOut != null ? '  ·  ${Loc.t('Out', 'روانگی')} ${Fmt.time(a.checkOut)}' : ''}',
              style: TextStyle(color: pal.muted, fontSize: 12),
            ),
          ),
      ]),
    );
  }

  Widget _progress(MemberSummary s) {
    final h = s.member.heightCm;
    String bmi(double w) {
      if (h <= 0 || w <= 0) return '';
      final v = w / ((h / 100) * (h / 100));
      return 'BMI ${v.toStringAsFixed(1)}';
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OutlinedButton.icon(
        onPressed: () => _addMeasurement(s),
        icon: Icon(Icons.add_chart, color: pal.gold),
        label: Text(Loc.t('Add body measurement', 'جسمانی پیمائش شامل کریں')),
      ),
      const SizedBox(height: 10),
      if (_meas.isEmpty)
        EmptyState(icon: Icons.monitor_weight_outlined, title: Loc.t('No measurements yet', 'ابھی کوئی پیمائش نہیں'))
      else ...[
        if (_meas.length >= 2)
          PCard(
            color: pal.cardAlt,
            child: Row(children: [
              Icon(Icons.trending_flat, color: pal.gold),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  Loc.t(
                    'Weight ${Fmt.decimal(_meas.last.weight)} → ${Fmt.decimal(_meas.first.weight)} kg '
                        '(${(_meas.first.weight - _meas.last.weight) >= 0 ? '+' : ''}${Fmt.decimal(_meas.first.weight - _meas.last.weight)})',
                    'وزن ${Fmt.decimal(_meas.last.weight)} → ${Fmt.decimal(_meas.first.weight)} کلو',
                  ),
                  style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700),
                ),
              ),
            ]),
          ),
        const SizedBox(height: 10),
        for (final m in _meas)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(Fmt.date(m.date), style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800))),
                  if (bmi(m.weight).isNotEmpty) Pill(bmi(m.weight), color: pal.blue, soft: pal.blueSoft),
                  IconButton(
                    icon: Icon(Icons.delete_outline, color: pal.muted, size: 20),
                    onPressed: () => MeasurementRepo.delete(m.id),
                  ),
                ]),
                Wrap(spacing: 14, runSpacing: 4, children: [
                  if (m.weight > 0) Text('${Loc.t('Weight', 'وزن')}: ${Fmt.decimal(m.weight)} kg', style: TextStyle(color: pal.ink)),
                  if (m.bodyFat > 0) Text('${Loc.t('Fat', 'چربی')}: ${Fmt.decimal(m.bodyFat)}%', style: TextStyle(color: pal.ink)),
                  if (m.chest > 0) Text('${Loc.t('Chest', 'سینہ')}: ${Fmt.decimal(m.chest)}"', style: TextStyle(color: pal.ink)),
                  if (m.waist > 0) Text('${Loc.t('Waist', 'کمر')}: ${Fmt.decimal(m.waist)}"', style: TextStyle(color: pal.ink)),
                  if (m.arms > 0) Text('${Loc.t('Arms', 'بازو')}: ${Fmt.decimal(m.arms)}"', style: TextStyle(color: pal.ink)),
                  if (m.thigh > 0) Text('${Loc.t('Thigh', 'ران')}: ${Fmt.decimal(m.thigh)}"', style: TextStyle(color: pal.ink)),
                ]),
                if (m.note.isNotEmpty) Text(m.note, style: TextStyle(color: pal.muted, fontSize: 12)),
              ]),
            ),
          ),
      ],
    ]);
  }

  Future<void> _addMeasurement(MemberSummary s) async {
    final c = {
      for (final k in ['weight', 'fat', 'chest', 'waist', 'arms', 'thigh', 'note']) k: TextEditingController(),
    };
    DateTime date = Fmt.today();
    Widget numField(String k, String label) => Expanded(
          child: TextField(
            controller: c[k],
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: ThemeManager.field(label),
          ),
        );
    await showGymSheet<void>(
      context,
      title: Loc.t('Body measurement', 'جسمانی پیمائش'),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DateField(label: Loc.t('Date', 'تاریخ'), value: date, onChanged: (d) => setSheet(() => date = d)),
          const SizedBox(height: 10),
          Row(children: [numField('weight', Loc.t('Weight (kg)', 'وزن (کلو)')), const SizedBox(width: 10), numField('fat', Loc.t('Body fat %', 'چربی %'))]),
          const SizedBox(height: 10),
          Row(children: [numField('chest', Loc.t('Chest (in)', 'سینہ (انچ)')), const SizedBox(width: 10), numField('waist', Loc.t('Waist (in)', 'کمر (انچ)'))]),
          const SizedBox(height: 10),
          Row(children: [numField('arms', Loc.t('Arms (in)', 'بازو (انچ)')), const SizedBox(width: 10), numField('thigh', Loc.t('Thigh (in)', 'ران (انچ)'))]),
          const SizedBox(height: 10),
          TextField(controller: c['note'], decoration: ThemeManager.field(Loc.t('Note', 'نوٹ'), icon: Icons.notes)),
          const SizedBox(height: 18),
          GoldButton(
            label: Loc.t('SAVE', 'محفوظ کریں'),
            onPressed: () async {
              await MeasurementRepo.create(Measurement(
                id: '',
                memberId: s.member.id,
                date: Fmt.ymd(date),
                weight: Fmt.toDouble(c['weight']!.text),
                bodyFat: Fmt.toDouble(c['fat']!.text),
                chest: Fmt.toDouble(c['chest']!.text),
                waist: Fmt.toDouble(c['waist']!.text),
                arms: Fmt.toDouble(c['arms']!.text),
                thigh: Fmt.toDouble(c['thigh']!.text),
                note: c['note']!.text.trim(),
              ));
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]),
      ),
    );
  }
}
