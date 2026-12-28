// Community calendar and meet-up invitations (migration 040).
import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/community.dart';
import '../theme.dart';
import 'community_screens.dart' show pickReportReason;
import 'invite.dart' show UrlOpener, inviteUrl, openExternal, showInviteSheet;
import 'social_screens.dart' show BusyMixin;

/// "Dibatalkan", "Selesai", "Jadwal diperbarui" or null.
String? eventNote(CommunityEvent e) => e.cancelled
    ? tr('Dibatalkan')
    : e.ended
    ? tr('Sudah selesai')
    : e.moved
    ? tr('Jadwal atau tempat diperbarui')
    : null;

/// Ikut / Mungkin / Tidak.
class EventAnswers extends StatelessWidget {
  final CommunityEvent event;
  final ValueChanged<String>? onAnswer;
  const EventAnswers({super.key, required this.event, this.onAnswer});

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    children: [
      for (final (code, label) in [
        ('going', tr('Ikut')),
        ('maybe', tr('Mungkin')),
        ('no', tr('Tidak')),
      ])
        ChoiceChip(
          key: ValueKey('answer-$code-${event.id}'),
          label: Text(label),
          selected: event.myAnswer == code,
          onSelected: onAnswer == null ? null : (_) => onAnswer!(code),
        ),
    ],
  );
}

/// The invitation, in the chat and in the calendar.
class EventCard extends StatelessWidget {
  final CommunityEvent event;
  final VoidCallback? onOpen;
  final ValueChanged<String>? onAnswer;
  const EventCard({super.key, required this.event, this.onOpen, this.onAnswer});

  @override
  Widget build(BuildContext context) {
    final e = event;
    final day = e.startsAt.toLocal();
    final note = eventNote(e);
    final faded = !e.open;
    return InkWell(
      key: ValueKey('event-${e.id}'),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: BoxDecoration(
                  color: faded ? KumpawColors.line : KumpawColors.coralDeep,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: DefaultTextStyle(
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: faded ? KumpawColors.ink : Colors.white,
                    fontWeight: FontWeight.w800,
                    fontFamily: 'Nunito',
                  ),
                  child: Column(
                    children: [
                      Text(
                        monthShort(day.month),
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text('${day.day}', style: const TextStyle(fontSize: 20)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        decoration: e.cancelled
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    Text(eventWhen(e.startsAt, e.endsAt)),
                    Text(e.place, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ],
          ),
          if (note != null)
            Text(
              note,
              style: const TextStyle(
                color: KumpawColors.coralDeep,
                fontWeight: FontWeight.w700,
              ),
            ),
          const SizedBox(height: 4),
          Text(
            tr('{0} ikut, {1} mungkin', [e.going, e.maybe]),
            style: Theme.of(context).textTheme.labelMedium,
          ),
          if (e.open) EventAnswers(event: e, onAnswer: onAnswer),
        ],
      ),
    );
  }
}

/// Month view with a dot on days that have a meet-up, and the list below.
class CommunityCalendar extends StatefulWidget {
  final List<CommunityEvent> events;
  final VoidCallback? onCreate;
  final ValueChanged<CommunityEvent> onOpen;
  final void Function(CommunityEvent, String)? onAnswer;
  final DateTime? now;
  const CommunityCalendar({
    super.key,
    required this.events,
    required this.onOpen,
    this.onCreate,
    this.onAnswer,
    this.now,
  });
  @override
  State<CommunityCalendar> createState() => _CommunityCalendarState();
}

class _CommunityCalendarState extends State<CommunityCalendar> {
  late final today = DateUtils.dateOnly(widget.now ?? DateTime.now());
  late DateTime month = DateTime(today.year, today.month);
  DateTime? day;

  bool on(CommunityEvent e, DateTime d) {
    final from = DateUtils.dateOnly(e.startsAt.toLocal());
    final to = DateUtils.dateOnly((e.endsAt ?? e.startsAt).toLocal());
    return !d.isBefore(from) && !d.isAfter(to);
  }

  /// The chosen day, else a browsed month, else everything still to come.
  List<CommunityEvent> get shown {
    final d = day;
    if (d != null) return widget.events.where((e) => on(e, d)).toList();
    if (!DateUtils.isSameMonth(month, today)) {
      return widget.events
          .where((e) => DateUtils.isSameMonth(e.startsAt.toLocal(), month))
          .toList();
    }
    return widget.events.where((e) => !e.ended).toList();
  }

  void go(int months) => setState(() {
    month = DateTime(month.year, month.month + months);
    day = null;
  });

  Widget cell(DateTime d) {
    final has = widget.events.any((e) => !e.cancelled && on(e, d));
    final chosen = d == day;
    final isToday = d == today;
    return InkResponse(
      key: ValueKey('day-${d.year}-${d.month}-${d.day}'),
      onTap: () => setState(() => day = chosen ? null : d),
      child: Semantics(
        label: has ? '${dayLabel(d)}, ${tr('ada acara')}' : dayLabel(d),
        selected: chosen,
        excludeSemantics: true,
        child: Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: chosen
                ? KumpawColors.coralDeep
                : has
                ? KumpawColors.peach
                : null,
            border: isToday
                ? Border.all(color: KumpawColors.coralDeep, width: 1.5)
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            '${d.day}',
            style: TextStyle(
              fontWeight: has || isToday ? FontWeight.w800 : FontWeight.w400,
              color: chosen ? Colors.white : KumpawColors.ink,
            ),
          ),
        ),
      ),
    );
  }

  Widget grid() {
    final blanks = month.weekday - 1;
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final cells = [
      for (var i = 1; i <= 7; i++)
        Center(
          child: Text(
            weekdayShort(i),
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      for (var i = 0; i < blanks; i++) const SizedBox.shrink(),
      for (var i = 1; i <= days; i++)
        cell(DateTime(month.year, month.month, i)),
    ];
    while (cells.length % 7 != 0) {
      cells.add(const SizedBox.shrink());
    }
    return Column(
      children: [
        for (var row = 0; row < cells.length; row += 7)
          SizedBox(
            height: row == 0 ? 24 : 44,
            child: Row(
              children: [
                for (final c in cells.sublist(row, row + 7)) Expanded(child: c),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final list = shown;
    return ListView(
      key: const ValueKey('community-calendar'),
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      key: const ValueKey('month-back'),
                      tooltip: tr('Bulan sebelumnya'),
                      onPressed: () => go(-1),
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Expanded(
                      child: Text(
                        '${monthShort(month.month)} ${month.year}',
                        textAlign: TextAlign.center,
                        style: t.titleMedium,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('month-next'),
                      tooltip: tr('Bulan berikutnya'),
                      onPressed: () => go(1),
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
                grid(),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('create-event'),
          onPressed: widget.onCreate,
          icon: const Icon(Icons.event_available_rounded),
          label: Text(tr('Ajak ngumpul')),
        ),
        const SizedBox(height: 12),
        Text(
          day != null
              ? dayLabel(day!)
              : DateUtils.isSameMonth(month, today)
              ? tr('Acara mendatang')
              : '${monthShort(month.month)} ${month.year}',
          style: t.titleMedium,
        ),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              tr('Belum ada acara. Ajak anggota lain ngumpul! 🐾'),
              textAlign: TextAlign.center,
            ),
          ),
        for (final e in list)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: EventCard(
                event: e,
                onOpen: () => widget.onOpen(e),
                onAnswer: widget.onAnswer == null
                    ? null
                    : (a) => widget.onAnswer!(e, a),
              ),
            ),
          ),
      ],
    );
  }
}

/// New meet-up, or change one of mine. Pops true once saved.
class EventFormScreen extends StatefulWidget {
  final Backend backend;
  final Community community;
  final CommunityEvent? existing;
  const EventFormScreen({
    super.key,
    required this.backend,
    required this.community,
    this.existing,
  });
  @override
  State<EventFormScreen> createState() => _EventFormScreenState();
}

class _EventFormScreenState extends State<EventFormScreen> with BusyMixin {
  late final title = TextEditingController(text: widget.existing?.title);
  late final place = TextEditingController(text: widget.existing?.place);
  late final notes = TextEditingController(text: widget.existing?.description);
  late DateTime start = widget.existing?.startsAt.toLocal() ?? _nextSaturday();
  late DateTime? end = widget.existing?.endsAt?.toLocal();

  /// Next Saturday 08.00, a likely time for a walk together.
  static DateTime _nextSaturday() {
    final n = DateTime.now();
    final days = (DateTime.saturday - n.weekday + 7) % 7;
    return DateTime(n.year, n.month, n.day + (days == 0 ? 7 : days), 8);
  }

  @override
  void dispose() {
    title.dispose();
    place.dispose();
    notes.dispose();
    super.dispose();
  }

  Future<DateTime?> pick(DateTime from) async {
    final now = DateTime.now();
    final first = from.isBefore(now) ? from : now;
    final d = await showDatePicker(
      context: context,
      initialDate: from,
      firstDate: DateUtils.dateOnly(first),
      lastDate: now.add(const Duration(days: 364)),
    );
    if (d == null || !mounted) return null;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(from),
    );
    return t == null
        ? null
        : DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  Future<void> pickStart() async {
    final d = await pick(start);
    if (d == null) return;
    setState(() {
      // Keep the length.
      end = end?.add(d.difference(start));
      start = d;
    });
  }

  Future<void> pickEnd() async {
    final d = await pick(end ?? start.add(const Duration(hours: 2)));
    if (d != null) setState(() => end = d);
  }

  String? get problem {
    if (title.text.trim().length < 3) {
      return tr('Tulis judul acara, minimal 3 karakter.');
    }
    if (place.text.trim().length < 3) return tr('Tulis tempat acaranya.');
    if (start != widget.existing?.startsAt.toLocal() &&
        !start.isAfter(DateTime.now())) {
      return tr('Pilih waktu yang akan datang.');
    }
    if (end != null && !end!.isAfter(start)) {
      return tr('Waktu selesai harus setelah waktu mulai.');
    }
    return null;
  }

  Future<void> save() => run(() async {
    final p = problem;
    setState(() => status = p ?? '');
    if (p != null) return;
    await widget.backend.saveCommunityEvent(
      widget.community.id,
      EventDraft(
        title: title.text,
        place: place.text,
        startsAt: start,
        endsAt: end,
        description: notes.text,
      ),
      eventId: widget.existing?.id,
    );
    if (mounted) Navigator.pop(context, true);
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.existing == null ? tr('Ajak ngumpul') : tr('Ubah acara'),
      ),
    ),
    body: SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('event-title'),
              controller: title,
              maxLength: 80,
              decoration: InputDecoration(
                labelText: tr('Judul acara'),
                hintText: tr('mis. Jalan pagi bareng anabul'),
              ),
            ),
            ListTile(
              key: const ValueKey('event-start'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule_rounded),
              title: Text(tr('Mulai')),
              subtitle: Text(eventWhen(start, null)),
              trailing: const Icon(Icons.edit_calendar_outlined),
              onTap: busy ? null : pickStart,
            ),
            ListTile(
              key: const ValueKey('event-end'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.timelapse_rounded),
              title: Text(tr('Selesai (opsional)')),
              subtitle: Text(end == null ? '-' : eventWhen(end!, null)),
              trailing: end == null
                  ? const Icon(Icons.edit_calendar_outlined)
                  : IconButton(
                      tooltip: tr('Hapus'),
                      onPressed: () => setState(() => end = null),
                      icon: const Icon(Icons.close_rounded),
                    ),
              onTap: busy ? null : pickEnd,
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('event-place'),
              controller: place,
              maxLength: 200,
              decoration: InputDecoration(
                labelText: tr('Tempat'),
                hintText: tr('mis. Taman Langsat, pintu timur'),
                helperText: tr('Pilih tempat umum. Jangan tulis alamat rumah.'),
              ),
            ),
            TextField(
              key: const ValueKey('event-notes'),
              controller: notes,
              maxLength: 1000,
              minLines: 2,
              maxLines: 6,
              decoration: InputDecoration(
                labelText: tr('Catatan (opsional)'),
                hintText: tr('mis. bawa tali, air minum, dan buku vaksin'),
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(status, key: const ValueKey('event-status')),
              ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('event-save'),
              onPressed: busy ? null : save,
              child: Text(
                widget.existing == null ? tr('Kirim ajakan') : tr('Simpan'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Everything about one meet-up: who comes, map, phone calendar, share.
class EventDetailScreen extends StatefulWidget {
  final Backend backend;
  final Community community;
  final CommunityEvent event;
  final UrlOpener open;
  const EventDetailScreen({
    super.key,
    required this.backend,
    required this.community,
    required this.event,
    this.open = openExternal,
  });
  @override
  State<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends State<EventDetailScreen> with BusyMixin {
  late CommunityEvent e = widget.event;
  List<EventGuest> guests = [];
  Backend get api => widget.backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
    final events = await api.communityEventList(widget.community.id);
    final people = await api.communityEventGuests(e.id);
    if (!mounted) return;
    setState(() {
      e = events.where((x) => x.id == e.id).firstOrNull ?? e;
      guests = people;
    });
  }

  Future<void> answer(String a) => run(() async {
    await api.answerCommunityEvent(e.id, a);
    await load();
  });

  Future<void> launch(Uri uri) => run(() async {
    if (!await widget.open(uri) && mounted) {
      setState(() => status = tr('Tautan tidak bisa dibuka.'));
    }
  });

  Future<void> edit() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => EventFormScreen(
          backend: api,
          community: widget.community,
          existing: e,
        ),
      ),
    );
    if (saved == true) await run(load);
  }

  Future<void> cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Batalkan acara?')),
        content: Text(
          tr(
            'Acara tetap terlihat dengan tanda "Dibatalkan" agar anggota tahu.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Kembali')),
          ),
          FilledButton(
            key: const ValueKey('confirm-cancel-event'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Batalkan acara')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.cancelCommunityEvent(e.id);
      await load();
    });
  }

  Future<void> report() async {
    final reason = await pickReportReason(context);
    if (reason == null) return;
    await run(() async {
      await api.reportCommunityEvent(e.id, reason);
      if (mounted) {
        setState(() => status = tr('Terima kasih, laporan terkirim.'));
      }
    });
  }

  Widget people(String code, String label) {
    final list = guests.where((g) => g.answer == code).toList();
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          Text(list.map((g) => g.displayName).join(', ')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final note = eventNote(e);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Acara'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(e.title, style: t.headlineSmall),
            Text(tr('Diajak oleh {0}', [e.creatorName])),
            if (note != null)
              Text(
                note,
                style: const TextStyle(
                  color: KumpawColors.coralDeep,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule_rounded),
              title: Text(eventWhen(e.startsAt, e.endsAt)),
            ),
            ListTile(
              key: const ValueKey('event-map'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.place_outlined),
              title: Text(e.place),
              subtitle: Text(tr('Buka di Google Maps')),
              onTap: () => launch(placeMapUri(e.place)),
            ),
            if (e.description != null) Text(e.description!),
            const SizedBox(height: 12),
            if (e.open) ...[
              Text(tr('Anda ikut?'), style: t.titleMedium),
              EventAnswers(event: e, onAnswer: busy ? null : answer),
            ],
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty) Text(status),
            people('going', tr('Ikut ({0})', [e.going])),
            people('maybe', tr('Mungkin ({0})', [e.maybe])),
            const SizedBox(height: 16),
            if (e.open) ...[
              OutlinedButton.icon(
                key: const ValueKey('event-google'),
                onPressed: () =>
                    launch(googleCalendarUri(e, widget.community.name)),
                icon: const Icon(Icons.event_rounded),
                label: Text(tr('Simpan ke Google Calendar')),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const ValueKey('event-share'),
                onPressed: () => showInviteSheet(
                  context,
                  title: tr('Bagikan ajakan'),
                  subject: e.title,
                  message: tr(
                    'Yuk ngumpul: {0}\n{1}\nTempat: {2}\nKomunitas "{3}" di Kumpaw: {4}',
                    [
                      e.title,
                      eventWhen(e.startsAt, e.endsAt),
                      e.place,
                      widget.community.name,
                      inviteUrl,
                    ],
                  ),
                ),
                icon: const Icon(Icons.share_rounded),
                label: Text(tr('Bagikan ajakan')),
              ),
              if (e.mine) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('event-edit'),
                  onPressed: busy ? null : edit,
                  icon: const Icon(Icons.edit_rounded),
                  label: Text(tr('Ubah acara')),
                ),
              ],
              if (e.canCancel)
                TextButton.icon(
                  key: const ValueKey('event-cancel'),
                  onPressed: busy ? null : cancel,
                  icon: const Icon(Icons.event_busy_rounded),
                  label: Text(tr('Batalkan acara')),
                ),
            ],
            if (!e.mine)
              TextButton.icon(
                key: const ValueKey('event-report'),
                onPressed: busy ? null : report,
                icon: const Icon(Icons.flag_outlined),
                label: Text(tr('Laporkan acara')),
              ),
          ],
        ),
      ),
    );
  }
}
