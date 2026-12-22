// Notifications: permission question, settings, and what a tap opens.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/push.dart';
import 'connected.dart' show Locator;
import 'flash_screens.dart';
import 'lost_pets_screens.dart';
import 'pet_posts_screens.dart';
import 'social_screens.dart';

/// Wraps the signed-in app: registers the phone, asks for permission once,
/// shows a banner while the app is open and opens the right screen on a tap.
/// Does nothing when push is not available.
class PushHost extends StatefulWidget {
  final Backend backend;
  final PhotoPicker picker;
  final Locator locator;
  final PushDevice? device;
  final Widget child;
  const PushHost({
    super.key,
    required this.backend,
    required this.picker,
    required this.locator,
    required this.child,
    this.device,
  });
  @override
  State<PushHost> createState() => _PushHostState();
}

class _PushHostState extends State<PushHost> {
  PushSession? session;
  final subs = <StreamSubscription<PushEvent>>[];

  @override
  void initState() {
    super.initState();
    final push = widget.backend.push;
    if (push == null) return;
    final device = widget.device ?? FirebasePushDevice();
    session = PushSession(
      backend: push,
      device: device,
      locale: () => AppLanguage.instance.lang.name,
    );
    AppLanguage.instance.addListener(languageChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => start(device));
  }

  @override
  void dispose() {
    AppLanguage.instance.removeListener(languageChanged);
    for (final s in subs) {
      s.cancel();
    }
    session?.dispose();
    super.dispose();
  }

  void languageChanged() => unawaited(session?.refreshLocale());

  Future<void> start(PushDevice device) async {
    try {
      final ask = await session!.start();
      if (!mounted || PushSession.current != session) return;
      subs.add(device.received.listen(showBanner));
      subs.add(device.opened.listen(open));
      final first = await device.openedAtLaunch();
      if (!mounted) return;
      if (first != null) {
        await open(first);
        return;
      }
      if (ask) await askPermission();
    } catch (_) {
      // Notifications are optional; the app keeps working without them.
    }
  }

  Future<void> askPermission() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('push-ask'),
        title: Text(tr('Aktifkan notifikasi?')),
        content: Text(
          tr(
            'Dapatkan pemberitahuan saat ada pesan, permintaan pertemanan, Flash, atau kabar tentang anabul Anda. Isi pesan tidak ditampilkan di notifikasi. Dapat diatur kapan saja di Beranda > Menu > Notifikasi.',
          ),
        ),
        actions: [
          TextButton(
            key: const Key('push-later'),
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Nanti')),
          ),
          FilledButton(
            key: const Key('push-enable'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Aktifkan')),
          ),
        ],
      ),
    );
    if (yes == true) {
      await session?.enable();
    } else {
      await session?.later();
    }
  }

  void showBanner(PushEvent e) {
    if (!mounted) return;
    // The open conversation already shows the new message.
    if (e.kind == 'message' && ChatScreen.openWith == e.actorId) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('push-banner'),
          content: Text(
            [e.actorName, e.text ?? ''].where((s) => s.isNotEmpty).join(': '),
          ),
          action: SnackBarAction(label: tr('Buka'), onPressed: () => open(e)),
        ),
      );
  }

  Future<void> open(PushEvent e) async {
    if (e.kind == 'message' && ChatScreen.openWith == e.actorId) return;
    Widget? screen;
    try {
      screen = await screenFor(e);
    } catch (_) {
      screen = null; // deleted or closed in the meantime
    }
    if (!mounted) return;
    if (screen == null) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(tr('Sudah tidak tersedia'))));
      return;
    }
    final s = screen;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => s));
  }

  Future<Widget?> screenFor(PushEvent e) async {
    final api = widget.backend;
    final profile = OwnerProfileScreen(
      backend: api,
      ownerId: e.actorId,
      picker: widget.picker,
    );
    switch (e.kind) {
      case 'message':
        return ChatScreen(
          backend: api,
          otherId: e.actorId,
          otherName: e.actorName,
        );
      case 'friend_request' || 'friend_accepted':
        return profile;
      case 'flash':
        final flash = api.flash;
        return flash == null
            ? profile
            : FlashViewerScreen(
                backend: api,
                flash: flash,
                ownerId: e.actorId,
                ownerName: e.actorName,
              );
      case 'comment':
        final posts = api.posts;
        if (posts == null || e.ref == null) return null;
        final mine = await posts.profilePosts(api.myId);
        final post = mine.where((p) => p.id == e.ref).firstOrNull;
        return post == null
            ? OwnerProfileScreen(
                backend: api,
                ownerId: api.myId,
                picker: widget.picker,
              )
            : PostDetailScreen(posts: posts, backend: api, post: post);
      case 'sighting':
        final lost = api.lostPets;
        if (lost == null || e.ref == null) return null;
        return LostPetDetailScreen(
          lost: lost,
          alert: await lost.alert(e.ref!),
          locator: widget.locator,
        );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Menu > Notifikasi.
class PushSettingsScreen extends StatefulWidget {
  final PushBackend push;
  final PushDevice? device;
  final Future<void> Function()? openSettings;
  const PushSettingsScreen({
    super.key,
    required this.push,
    this.device,
    this.openSettings,
  });
  @override
  State<PushSettingsScreen> createState() => _PushSettingsScreenState();
}

class _PushSettingsScreenState extends State<PushSettingsScreen>
    with BusyMixin, WidgetsBindingObserver {
  late final PushDevice device = widget.device ?? FirebasePushDevice();
  bool available = true;
  PushPermission? permission;
  PushPreferences? prefs;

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
    final r = await widget.push.preferences();
    if (!mounted) return;
    setState(() {
      available = ok;
      permission = p;
      prefs = r;
    });
  }

  Future<void> enable() async {
    final session = PushSession.current;
    final p = session != null
        ? await session.enable()
        : await device.askPermission();
    if (mounted) setState(() => permission = p);
  }

  Future<void> save(PushPreferences p) async {
    final old = prefs;
    setState(() => prefs = p);
    try {
      await widget.push.savePreferences(p);
    } catch (_) {
      if (mounted) setState(() => prefs = old);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = prefs;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Notifikasi'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(status),
            ),
          if (!available)
            Card(
              child: ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text(tr('Notifikasi belum tersedia di perangkat ini.')),
              ),
            ),
          if (permission == PushPermission.notAsked)
            Card(
              child: ListTile(
                leading: const Icon(Icons.notifications_none_rounded),
                title: Text(tr('Notifikasi belum aktif di ponsel ini.')),
                trailing: TextButton(
                  key: const Key('push-settings-enable'),
                  onPressed: busy ? null : () => run(enable),
                  child: Text(tr('Aktifkan')),
                ),
              ),
            ),
          if (permission == PushPermission.denied)
            Card(
              child: ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text(
                  tr('Notifikasi Kumpaw dimatikan di pengaturan ponsel.'),
                ),
                trailing: TextButton(
                  key: const Key('push-open-settings'),
                  onPressed: () => run(
                    widget.openSettings ??
                        () async => Geolocator.openAppSettings(),
                  ),
                  child: Text(tr('Pengaturan')),
                ),
              ),
            ),
          if (p != null) ...[
            SwitchListTile(
              key: const Key('push-chat'),
              title: Text(tr('Pesan baru')),
              value: p.chat,
              onChanged: busy
                  ? null
                  : (v) => run(() => save(p.copyWith(chat: v))),
            ),
            SwitchListTile(
              key: const Key('push-friends'),
              title: Text(tr('Permintaan pertemanan')),
              value: p.friends,
              onChanged: busy
                  ? null
                  : (v) => run(() => save(p.copyWith(friends: v))),
            ),
            SwitchListTile(
              key: const Key('push-flash'),
              title: Text(tr('Flash dari teman')),
              value: p.flash,
              onChanged: busy
                  ? null
                  : (v) => run(() => save(p.copyWith(flash: v))),
            ),
            SwitchListTile(
              key: const Key('push-activity'),
              title: Text(tr('Komentar dan laporan pet hilang')),
              value: p.activity,
              onChanged: busy
                  ? null
                  : (v) => run(() => save(p.copyWith(activity: v))),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                tr(
                  'Notifikasi hanya memuat nama pengirim dan jenis kabarnya, bukan isi pesan.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
