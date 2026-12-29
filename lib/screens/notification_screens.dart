// The notification list (bell on the Anabul tab) and the choice of where news
// arrives: in the app, on the phone, by email.
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/notifications.dart';
import '../services/pet_posts.dart' show PostsBackend;
import '../services/push.dart';
import '../theme.dart';
import 'push_screens.dart';
import 'social_feed_screens.dart';
import 'social_screens.dart';

/// Two tabs: news of friends, communities and lost pets, and the reactions to
/// my own posts.
class NotificationsScreen extends StatelessWidget {
  final Backend backend;
  final NoticesBackend notices;
  final PostsBackend posts;
  const NotificationsScreen({
    super.key,
    required this.backend,
    required this.notices,
    required this.posts,
  });

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: Text(tr('Notifikasi')),
        actions: [
          IconButton(
            key: const Key('notice-settings'),
            tooltip: tr('Atur notifikasi'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => NotificationSettingsScreen(notices: notices),
              ),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
        bottom: TabBar(
          tabs: [
            Tab(text: tr('Kabar baru')),
            Tab(text: tr('Aktivitas')),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: TabBarView(
          children: [
            _NoticeList(backend: backend, notices: notices),
            ActivityScreen(backend: backend, posts: posts, embedded: true),
          ],
        ),
      ),
    ),
  );
}

class _NoticeList extends StatefulWidget {
  final Backend backend;
  final NoticesBackend notices;
  const _NoticeList({required this.backend, required this.notices});
  @override
  State<_NoticeList> createState() => _NoticeListState();
}

class _NoticeListState extends State<_NoticeList>
    with AutomaticKeepAliveClientMixin {
  List<Notice> items = [];
  bool loading = true, more = false;
  String status = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool next = false}) async {
    setState(() => loading = true);
    try {
      final rows = await widget.notices.list(
        before: next && items.isNotEmpty ? items.last.createdAt : null,
      );
      if (!mounted) return;
      setState(() {
        items = next ? [...items, ...rows] : rows;
        more = rows.length >= NoticesBackend.pageSize;
        status = '';
      });
      // Only what was shown; news of this very moment stays unread.
      if (!next && rows.isNotEmpty) {
        await widget.notices.markRead(until: rows.first.createdAt);
      }
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String text(Notice n) {
    final community = n.communityName ?? '', pet = n.petName ?? '';
    return switch (n.kind) {
      'friend_post' =>
        pet.isEmpty
            ? tr('{0} mengunggah kabar baru.', [n.actorName])
            : tr('{0} mengunggah kabar baru tentang {1}.', [n.actorName, pet]),
      'community_post' =>
        n.events > 1
            ? tr('{0} pesan baru di komunitas {1}.', [n.events, community])
            : tr('{0} menulis di komunitas {1}.', [n.actorName, community]),
      'community_announcement' => tr('Pengumuman baru di komunitas {0}.', [
        community,
      ]),
      'community_event' => tr('Kabar acara di komunitas {0}.', [community]),
      'lost_pet' => tr('Pet hilang: {0}. Diumumkan oleh {1}.', [
        pet,
        n.actorName,
      ]),
      'sighting' => tr('{0} melaporkan melihat {1}.', [n.actorName, pet]),
      'lost_chat' =>
        n.events > 1
            ? tr('{0} pesan baru di pengumuman {1}.', [n.events, pet])
            : tr('{0} menulis di pengumuman {1}.', [n.actorName, pet]),
      'friend_request' => tr('{0} ingin berteman dengan Anda.', [n.actorName]),
      _ => tr('{0} menerima permintaan pertemanan Anda.', [n.actorName]),
    };
  }

  Widget row(Notice n) => ListTile(
    onTap: () => openNotification(
      context,
      widget.backend,
      PushEvent(
        kind: n.kind,
        actorId: n.actorId,
        actorName: n.actorName,
        ref: n.ref,
        communityId: n.communityId,
        communityName: n.communityName,
      ),
    ),
    leading: ClipOval(
      child: PhotoBox(backend: widget.backend, path: n.actorAvatar, size: 42),
    ),
    title: Text(text(n), style: Theme.of(context).textTheme.bodyMedium),
    subtitle: Text(
      [
        if (n.detail?.trim().isNotEmpty ?? false) n.detail!.trim(),
        postAge(n.createdAt),
      ].join('\n'),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: KumpawColors.inkSoft, fontSize: 12),
    ),
    trailing: n.isNew
        ? Icon(
            Icons.circle,
            size: 10,
            color: KumpawColors.coralDeep,
            semanticLabel: tr('Baru'),
          )
        : null,
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (loading) const LinearProgressIndicator(),
          if (status.isNotEmpty)
            Padding(padding: const EdgeInsets.all(16), child: Text(status)),
          if (!loading && items.isEmpty && status.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                tr(
                  'Belum ada kabar. Unggahan teman, kabar komunitas, dan pengumuman pet hilang muncul di sini.',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          for (final n in items) row(n),
          if (more)
            TextButton(
              onPressed: loading ? null : () => load(next: true),
              child: Text(tr('Muat lagi')),
            ),
        ],
      ),
    );
  }
}

/// Menu > Notifikasi, and the gear in the list.
class NotificationSettingsScreen extends StatefulWidget {
  final NoticesBackend notices;
  final PushDevice? device;
  final Future<void> Function()? openSettings;
  const NotificationSettingsScreen({
    super.key,
    required this.notices,
    this.device,
    this.openSettings,
  });
  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen>
    with BusyMixin, WidgetsBindingObserver {
  late final PushDevice device = widget.device ?? FirebasePushDevice();
  bool phoneAvailable = true;
  PushPermission? permission;
  NoticeSettings? settings;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the phone's settings: the permission may have changed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) run(load);
  }

  Future<void> load() async {
    final ok = await device.start();
    final p = ok ? await device.permission() : null;
    if (p == PushPermission.granted &&
        permission != null &&
        permission != PushPermission.granted) {
      await PushSession.current?.enable();
    }
    final r = await widget.notices.settings();
    if (!mounted) return;
    setState(() {
      phoneAvailable = ok;
      permission = p;
      settings = r;
      status = '';
    });
  }

  Future<void> enablePhone() async {
    final session = PushSession.current;
    final p = session != null
        ? await session.enable()
        : await device.askPermission();
    if (mounted) setState(() => permission = p);
  }

  Future<void> save(NoticeCategory c, NoticeChoice v) async {
    final old = settings!;
    setState(() {
      settings = old.change(c, v);
      status = '';
    });
    try {
      await widget.notices.choose(c, v, AppLanguage.instance.lang.name);
    } catch (_) {
      if (mounted) setState(() => settings = old);
      rethrow;
    }
  }

  Widget card(IconData icon, String text, {Widget? action}) => Card(
    child: ListTile(leading: Icon(icon), title: Text(text), trailing: action),
  );

  Widget targets(
    NoticeCategory c,
    IconData icon,
    String title,
    String subtitle,
  ) {
    final s = settings!, v = s.of(c);
    final emailPossible = s.emailReady && s.email != null;
    Widget chip(
      String name,
      String label,
      bool on,
      bool possible,
      NoticeChoice Function(bool) change,
    ) => FilterChip(
      key: Key('notice-${c.name}-$name'),
      label: Text(label),
      selected: on,
      // What is on can always be switched off.
      onSelected: busy || !(possible || on)
          ? null
          : (x) => run(() => save(c, change(x))),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(subtitle),
          ),
          Wrap(
            spacing: 8,
            children: [
              chip('app', tr('Di aplikasi'), v.app, true, v.withApp),
              chip('push', tr('Ponsel'), v.push, phoneAvailable, v.withPush),
              chip('email', tr('Email'), v.email, emailPossible, v.withEmail),
            ],
          ),
        ],
      ),
    );
  }

  Widget phoneOnly(NoticeCategory c, String title) {
    final v = settings!.of(c);
    return SwitchListTile(
      key: Key('notice-${c.name}'),
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      value: v.push,
      onChanged: busy ? null : (x) => run(() => save(c, v.withPush(x))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final small = Theme.of(context).textTheme.bodySmall;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Atur notifikasi'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(status),
              ),
            if (!phoneAvailable)
              card(
                Icons.notifications_off_outlined,
                tr('Notifikasi ponsel belum tersedia di perangkat ini.'),
              ),
            if (permission == PushPermission.notAsked)
              card(
                Icons.notifications_none_rounded,
                tr('Notifikasi belum aktif di ponsel ini.'),
                action: TextButton(
                  key: const Key('push-settings-enable'),
                  onPressed: busy ? null : () => run(enablePhone),
                  child: Text(tr('Aktifkan')),
                ),
              ),
            if (permission == PushPermission.denied)
              card(
                Icons.notifications_off_outlined,
                tr('Notifikasi Kumpaw dimatikan di pengaturan ponsel.'),
                action: TextButton(
                  key: const Key('push-open-settings'),
                  onPressed: () => run(
                    widget.openSettings ??
                        () async => Geolocator.openAppSettings(),
                  ),
                  child: Text(tr('Pengaturan')),
                ),
              ),
            if (s != null) ...[
              Text(tr('Pilih ke mana setiap kabar dikirim.')),
              targets(
                NoticeCategory.posts,
                Icons.pets_rounded,
                tr('Unggahan baru teman'),
                tr('Foto dan video anabul yang baru diunggah teman Anda.'),
              ),
              targets(
                NoticeCategory.community,
                Icons.groups_rounded,
                tr('Komunitas'),
                tr('Pesan dan pengumuman baru di komunitas yang Anda ikuti.'),
              ),
              targets(
                NoticeCategory.lost,
                Icons.campaign_outlined,
                tr('Pet hilang'),
                tr(
                  'Pengumuman dari teman dan dari sekitar area yang Anda bagikan di peta, serta laporan tentang pet Anda yang hilang.',
                ),
              ),
              Text(
                !s.emailReady
                    ? tr('Pengiriman lewat email belum dibuka.')
                    : s.email == null
                    ? tr('Akun Anda belum punya alamat email terkonfirmasi.')
                    : tr(
                        'Email dikirim ke {0}: pet hilang langsung, kabar lainnya dalam satu ringkasan sekitar pukul 18.00 WIB. Kabar yang sudah Anda buka di aplikasi tidak dikirim lagi.',
                        [s.email!],
                      ),
                style: small,
              ),
              const Divider(height: 32),
              Text(
                tr('Hanya di ponsel'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              phoneOnly(NoticeCategory.chat, tr('Pesan baru')),
              phoneOnly(NoticeCategory.friends, tr('Permintaan pertemanan')),
              phoneOnly(NoticeCategory.flash, tr('Flash dari teman')),
              phoneOnly(
                NoticeCategory.activity,
                tr('Komentar di unggahan saya'),
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'Notifikasi ponsel dan email hanya memuat nama dan jenis kabarnya, bukan isi pesan atau keterangan unggahan.',
                ),
                style: small,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
