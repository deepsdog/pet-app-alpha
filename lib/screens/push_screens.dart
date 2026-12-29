// Push notifications: permission question, banner, and what a tap on a
// notification (or on a row of the list) opens.
import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../wide_layout.dart';
import '../services/backend.dart';
import '../services/community.dart';
import '../services/push.dart';
import 'community_screens.dart';
import 'connected.dart' show Locator, deviceLocator;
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
    if (onScreen(e)) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('push-banner'),
          content: Text(
            [
              e.communityName ?? e.actorName,
              e.text ?? '',
            ].where((s) => s.isNotEmpty).join(': '),
          ),
          action: SnackBarAction(label: tr('Buka'), onPressed: () => open(e)),
        ),
      );
  }

  Future<void> open(PushEvent e) async {
    if (onScreen(e)) return;
    await openNotification(
      context,
      widget.backend,
      e,
      picker: widget.picker,
      locator: widget.locator,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

bool onScreen(PushEvent e) =>
    (e.kind == 'message' && ChatScreen.openWith == e.actorId) ||
    (e.communityId != null && CommunityChatScreen.openId == e.communityId) ||
    (e.kind == 'lost_chat' && LostPetDetailScreen.openId == e.ref);

/// Opens what the notification is about, or says that it is gone.
Future<void> openNotification(
  BuildContext context,
  Backend api,
  PushEvent e, {
  PhotoPicker picker = pickPhoto,
  Locator locator = deviceLocator,
}) async {
  Widget? screen;
  try {
    screen = await _screenFor(api, e, picker, locator);
  } catch (_) {
    screen = null; // deleted or closed in the meantime
  }
  if (!context.mounted) return;
  if (screen == null) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(tr('Sudah tidak tersedia'))));
    return;
  }
  final s = screen;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: s is FlashViewerScreen ? darkSides : null,
      builder: (_) => s,
    ),
  );
}

Future<Widget?> _screenFor(
  Backend api,
  PushEvent e,
  PhotoPicker picker,
  Locator locator,
) async {
  final profile = OwnerProfileScreen(
    backend: api,
    ownerId: e.actorId,
    picker: picker,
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
          ? OwnerProfileScreen(backend: api, ownerId: api.myId, picker: picker)
          : PostDetailScreen(posts: posts, backend: api, post: post);
    case 'friend_post':
      final posts = api.posts;
      if (posts == null || e.ref == null) return null;
      return PostDetailScreen(
        posts: posts,
        backend: api,
        post: await posts.postById(e.ref!),
      );
    case 'community_post' || 'community_announcement' || 'community_event':
      final id = e.communityId;
      if (id == null) return null;
      final mine = await api.communities('');
      return CommunityChatScreen(
        backend: api,
        community:
            mine.where((c) => c.id == id).firstOrNull ??
            Community(id: id, name: e.communityName ?? '', isMember: true),
      );
    case 'sighting' || 'lost_pet' || 'lost_chat':
      final lost = api.lostPets;
      if (lost == null || e.ref == null) return null;
      return LostPetDetailScreen(
        lost: lost,
        alert: await lost.alert(e.ref!),
        locator: locator,
        picker: picker,
        openChat: e.kind == 'lost_chat',
      );
  }
  return null;
}
