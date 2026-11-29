import 'package:flutter/material.dart';

import '../db/gym_repo.dart';
import '../db/user_repository.dart';
import '../models/models.dart';
import '../services/messaging.dart';
import '../theme/theme_manager.dart';
import '../utils/fmt.dart';
import '../utils/loc.dart';
import '../widgets/refresh.dart';
import '../widgets/ui.dart';
import 'member_form_screen.dart';
import 'member_profile_screen.dart';

enum _EnqFilter { due, open, joined, lost, all }

String enquirySourceLabel(String s) => switch (s) {
      'phone' => Loc.t('Phone call', 'فون کال'),
      'facebook' => 'Facebook',
      'instagram' => 'Instagram',
      'whatsapp' => 'WhatsApp',
      'referral' => Loc.t('Referral', 'حوالہ'),
      'banner' => Loc.t('Banner / flex', 'بینر / فلیکس'),
      'other' => Loc.t('Other', 'دیگر'),
      _ => Loc.t('Walk-in', 'خود آیا'),
    };

/// Enquiries (leads): jo log poochne aaye — follow-up, WhatsApp, aur member banana.
class EnquiriesScreen extends StatefulWidget {
  const EnquiriesScreen({super.key});

  @override
  State<EnquiriesScreen> createState() => _EnquiriesScreenState();
}

class _EnquiriesScreenState extends State<EnquiriesScreen> with AutoRefresh {
  List<Enquiry>? _all;
  _EnqFilter _filter = _EnqFilter.due;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void onDataChanged() => _load();

  Future<void> _load() async {
    final r = await EnquiryRepo.all();
    if (!mounted) return;
    setState(() {
      _all = r;
      // Aaj koi follow-up na ho to seedha khuli enquiries dikhao.
      if (_filter == _EnqFilter.due && !r.any(_isDue)) _filter = _EnqFilter.open;
    });
  }

  bool _isDue(Enquiry e) {
    final f = e.followUp;
    return e.open && f != null && f.isNotEmpty && f.compareTo(Fmt.todayYmd()) <= 0;
  }

  bool _match(Enquiry e, _EnqFilter f) => switch (f) {
        _EnqFilter.due => _isDue(e),
        _EnqFilter.open => e.open,
        _EnqFilter.joined => e.status == 'joined',
        _EnqFilter.lost => e.status == 'lost',
        _EnqFilter.all => true,
      };

  String _followText(Enquiry e) =>
      'Assalam o Alaikum ${e.name}!\n'
      'Thank you for visiting ${GymSettings.gymName}.'
      '${e.interest.isEmpty ? '' : ' Your ${e.interest} plan is ready for you.'}\n'
      'Join this week and start your fitness journey with our trainers. 💪\n'
      '${GymSettings.gymPhone.isEmpty ? '' : 'Call: ${GymSettings.gymPhone}\n'}'
      '— ${GymSettings.gymName}';

  Future<void> _edit([Enquiry? e]) async {
    final name = TextEditingController(text: e?.name ?? '');
    final phone = TextEditingController(text: e?.phone ?? '');
    final note = TextEditingController(text: e?.note ?? '');
    final plans = await PlanRepo.all(activeOnly: true);
    if (!mounted) return;
    var gender = e?.gender ?? 'male';
    var interest = e?.interest ?? '';
    var source = e?.source ?? 'walk-in';
    var status = e?.status ?? 'new';
    DateTime? follow = Fmt.parseYmd(e?.followUp) ?? (e == null ? Fmt.today().add(const Duration(days: 2)) : null);
    await showGymSheet<void>(
      context,
      title: e == null ? Loc.t('New enquiry', 'نئی انکوائری') : Loc.t('Edit enquiry', 'انکوائری میں ترمیم'),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: name,
            textCapitalization: TextCapitalization.words,
            decoration: ThemeManager.field(Loc.t('Name', 'نام'), icon: Icons.person_outline),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: ThemeManager.field(Loc.t('Mobile / WhatsApp', 'موبائل / واٹس ایپ'), icon: Icons.phone_outlined),
          ),
          const SizedBox(height: 10),
          ChoiceChips<String>(
            options: [('male', Loc.t('Male', 'مرد')), ('female', Loc.t('Female', 'خاتون'))],
            value: gender,
            onChanged: (v) => setSheet(() => gender = v),
          ),
          const SizedBox(height: 12),
          Text(Loc.t('Interested in', 'دلچسپی'), style: TextStyle(color: pal.muted, fontSize: 12.5)),
          const SizedBox(height: 6),
          ChoiceChips<String>(
            options: [('', Loc.t('Not sure', 'پتہ نہیں')), for (final p in plans) (p.name, p.name)],
            value: plans.any((p) => p.name == interest) ? interest : '',
            onChanged: (v) => setSheet(() => interest = v),
          ),
          const SizedBox(height: 12),
          Text(Loc.t('How did they find us?', 'ہمارے بارے میں کیسے پتہ چلا؟'), style: TextStyle(color: pal.muted, fontSize: 12.5)),
          const SizedBox(height: 6),
          ChoiceChips<String>(
            options: [for (final s in EnquiryRepo.sources) (s, enquirySourceLabel(s))],
            value: source,
            onChanged: (v) => setSheet(() => source = v),
          ),
          const SizedBox(height: 12),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () async {
              final d = await showDatePicker(
                context: ctx,
                initialDate: follow ?? Fmt.today(),
                firstDate: DateTime(2015),
                lastDate: DateTime(2100),
              );
              if (d != null) setSheet(() => follow = DateTime.utc(d.year, d.month, d.day));
            },
            child: InputDecorator(
              decoration: ThemeManager.field(Loc.t('Follow-up date', 'دوبارہ رابطے کی تاریخ'), icon: Icons.event_repeat),
              child: Text(follow == null ? Loc.t('None', 'کوئی نہیں') : Fmt.dateOf(follow!), style: TextStyle(color: pal.ink)),
            ),
          ),
          if (e != null) ...[
            const SizedBox(height: 12),
            ChoiceChips<String>(
              options: [
                ('new', Loc.t('New', 'نئی')),
                ('contacted', Loc.t('Contacted', 'رابطہ ہو گیا')),
                ('joined', Loc.t('Joined', 'شامل')),
                ('lost', Loc.t('Not interested', 'دلچسپی نہیں')),
              ],
              value: status,
              onChanged: (v) => setSheet(() => status = v),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: note,
            maxLines: 2,
            decoration: ThemeManager.field(Loc.t('Note (budget, timing, goal…)', 'نوٹ (بجٹ، وقت، مقصد…)'), icon: Icons.notes),
          ),
          const SizedBox(height: 18),
          GoldButton(
            label: Loc.t('SAVE', 'محفوظ کریں'),
            onPressed: () async {
              if (name.text.trim().isEmpty) {
                toast(ctx, Loc.t('Enter name', 'نام لکھیں'));
                return;
              }
              final f = follow;
              final x = Enquiry(
                id: e?.id ?? '',
                name: name.text.trim(),
                phone: phone.text.trim(),
                gender: gender,
                interest: interest,
                source: source,
                note: note.text.trim(),
                followUp: f == null ? null : Fmt.ymd(f),
                status: status,
                memberId: e?.memberId,
              );
              if (e == null) {
                await EnquiryRepo.create(x);
              } else {
                await EnquiryRepo.save(x);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (e != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () async {
                final ok = await confirm(ctx, Loc.t('Delete enquiry?', 'انکوائری مٹائیں؟'), e!.name, danger: true);
                if (!ok) return;
                await EnquiryRepo.delete(e!.id);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              icon: Icon(Icons.delete_outline, color: pal.red),
              label: Text(Loc.t('Delete', 'مٹائیں'), style: TextStyle(color: pal.red)),
            ),
          ],
        ]),
      ),
    );
  }

  Future<void> _convert(Enquiry e) async {
    await push(
      context,
      MemberFormScreen(prefillName: e.name, prefillPhone: e.phone, prefillGender: e.gender, enquiryId: e.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final list = (all ?? []).where((e) => _match(e, _filter)).toList()
      ..sort((a, b) => (a.followUp ?? '9999').compareTo(b.followUp ?? '9999'));
    int count(_EnqFilter f) => (all ?? []).where((e) => _match(e, f)).length;
    final joined = count(_EnqFilter.joined);
    final total = (all ?? []).length;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: gymAppBar(
        Loc.t('Enquiries', 'انکوائریاں'),
        subtitle: total == 0
            ? null
            : Loc.t('$joined of $total joined (${(joined * 100 / total).round()}%)', '$total میں سے $joined شامل (${(joined * 100 / total).round()}%)'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: pal.gold,
        foregroundColor: pal.onGold,
        onPressed: () => _edit(),
        icon: const Icon(Icons.person_add_alt),
        label: Text(Loc.t('New enquiry', 'نئی انکوائری'), style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: ChoiceChips<_EnqFilter>(
            options: [
              (_EnqFilter.due, '${Loc.t('Follow-up today', 'آج رابطہ')} ${count(_EnqFilter.due)}'),
              (_EnqFilter.open, '${Loc.t('Open', 'کھلی')} ${count(_EnqFilter.open)}'),
              (_EnqFilter.joined, '${Loc.t('Joined', 'شامل')} $joined'),
              (_EnqFilter.lost, '${Loc.t('Lost', 'رہ گئے')} ${count(_EnqFilter.lost)}'),
              (_EnqFilter.all, '${Loc.t('All', 'سب')} $total'),
            ],
            value: _filter,
            onChanged: (f) => setState(() => _filter = f),
          ),
        ),
        Expanded(
          child: all == null
              ? Center(child: CircularProgressIndicator(color: pal.gold))
              : list.isEmpty
                  ? EmptyState(
                      icon: Icons.contact_phone_outlined,
                      title: Loc.t('No enquiries here', 'یہاں کوئی انکوائری نہیں'),
                      subtitle: Loc.t('Save everyone who asks about the gym — and follow up to turn them into members.',
                          'جو بھی جم کا پوچھے اسے محفوظ کریں — اور رابطہ کر کے ممبر بنائیں۔'),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                      itemCount: list.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final e = list[i];
                        final due = _isDue(e);
                        final (sColor, sSoft, sLabel) = switch (e.status) {
                          'joined' => (pal.green, pal.greenSoft, Loc.t('Joined', 'شامل')),
                          'lost' => (pal.muted, pal.cardAlt, Loc.t('Not interested', 'دلچسپی نہیں')),
                          'contacted' => (pal.blue, pal.blueSoft, Loc.t('Contacted', 'رابطہ ہو گیا')),
                          _ => (pal.amber, pal.amberSoft, Loc.t('New', 'نئی')),
                        };
                        return PCard(
                          padding: const EdgeInsets.all(12),
                          borderColor: due ? pal.amber : null,
                          onTap: () => _edit(e),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(
                                child: Text(e.name, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800, fontSize: 15)),
                              ),
                              Pill(sLabel, color: sColor, soft: sSoft),
                            ]),
                            const SizedBox(height: 2),
                            Text(
                              [
                                if (e.phone.isNotEmpty) e.phone,
                                if (e.interest.isNotEmpty) e.interest,
                                enquirySourceLabel(e.source),
                              ].join('  ·  '),
                              style: TextStyle(color: pal.muted, fontSize: 12.5),
                            ),
                            if (e.followUp != null)
                              Text(
                                '${Loc.t('Follow-up', 'رابطہ')}: ${Fmt.date(e.followUp)}',
                                style: TextStyle(color: due ? pal.amber : pal.muted, fontSize: 12.5, fontWeight: due ? FontWeight.w800 : FontWeight.w500),
                              ),
                            if (e.note.isNotEmpty) Text(e.note, style: TextStyle(color: pal.muted, fontSize: 12)),
                            const SizedBox(height: 8),
                            Wrap(spacing: 8, runSpacing: 6, children: [
                              if (e.phone.isNotEmpty) ...[
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 38)),
                                  onPressed: () async {
                                    await Messaging.whatsApp(context, e.phone, _followText(e));
                                    if (e.status == 'new') await EnquiryRepo.setStatus(e.id, 'contacted');
                                  },
                                  icon: Icon(Icons.chat, color: pal.green, size: 18),
                                  label: const Text('WhatsApp'),
                                ),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 38)),
                                  onPressed: () => Messaging.call(context, e.phone),
                                  icon: Icon(Icons.call, color: pal.blue, size: 18),
                                  label: Text(Loc.t('Call', 'کال')),
                                ),
                              ],
                              if (e.open)
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(minimumSize: const Size(0, 38)),
                                  onPressed: () => _convert(e),
                                  icon: const Icon(Icons.how_to_reg, size: 18),
                                  label: Text(Loc.t('Make member', 'ممبر بنائیں')),
                                ),
                              if (e.status == 'joined' && e.memberId != null)
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 38)),
                                  onPressed: () => push(context, MemberProfileScreen(memberId: e.memberId!)),
                                  icon: Icon(Icons.person, color: pal.gold, size: 18),
                                  label: Text(Loc.t('Open member', 'ممبر کھولیں')),
                                ),
                            ]),
                          ]),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}
