// Flash (0.6.5): quick camera photos for friends. Row of circles above the
// feed, camera + send screen, full-screen viewer (opened = gone), and the
// owner's private archive with who saw it and their reactions.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/flash.dart';
import '../services/kata_kasar.dart';
import '../services/social.dart' show validateText;
import '../theme.dart';
import 'connected.dart' show ReportDialog;
import 'social_screens.dart';

/// Round avatar with the Flash ring: coral gradient when there is something
/// new to open, thin grey ring otherwise.
class FlashRing extends StatelessWidget {
  final Backend backend;
  final String? avatarPath;
  final double size;
  final bool active;
  final Widget? badge;
  const FlashRing({
    super.key,
    required this.backend,
    required this.avatarPath,
    this.size = 64,
    this.active = false,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final ring = active ? 3.0 : 1.5;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: active
                  ? const SweepGradient(
                      colors: [
                        KumpawColors.coralDeep,
                        KumpawColors.coral,
                        Color(0xfff6b44b),
                        KumpawColors.coralDeep,
                      ],
                    )
                  : null,
              color: active ? null : const Color(0xffd9ccc4),
            ),
            child: Padding(
              padding: EdgeInsets.all(ring),
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: KumpawColors.cream,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: ClipOval(
                    child: _Avatar(
                      backend: backend,
                      path: avatarPath,
                      size: size - 2 * ring - 4,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (badge != null) Positioned(right: -2, bottom: -2, child: badge!),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final Backend backend;
  final String? path;
  final double size;
  const _Avatar({
    required this.backend,
    required this.path,
    required this.size,
  });
  @override
  Widget build(BuildContext context) => path == null
      ? Container(
          width: size,
          height: size,
          color: KumpawColors.peach,
          child: Icon(
            Icons.person,
            color: KumpawColors.coralDeep,
            size: size / 2,
          ),
        )
      : PhotoBox(backend: backend, path: path, size: size);
}

/// Small coral "+" or count badge on a circle.
class FlashBadge extends StatelessWidget {
  final String text;
  final IconData? icon;
  const FlashBadge({super.key, this.text = '', this.icon});
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: icon == null ? 6 : 2,
      vertical: 2,
    ),
    decoration: BoxDecoration(
      color: KumpawColors.coralDeep,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: KumpawColors.cream, width: 2),
    ),
    child: icon != null
        ? Icon(icon, size: 16, color: Colors.white)
        : Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
  );
}

/// Circles above "Kabar teman": send a Flash, my archive, friends with new
/// Flash. Hidden quietly when the server has no Flash yet (migration 018).
class FlashRow extends StatefulWidget {
  final Backend backend;
  final FlashBackend flash;
  final FlashCamera camera;
  const FlashRow({
    super.key,
    required this.backend,
    required this.flash,
    this.camera = takeFlashPhoto,
  });
  @override
  State<FlashRow> createState() => FlashRowState();
}

class FlashRowState extends State<FlashRow> {
  List<FlashTrayItem> tray = [];
  int myLive = 0;
  bool available = true, loaded = false;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    // Flash sent by friends while the app was in the background.
    lifecycle = AppLifecycleListener(onResume: reload);
    reload();
    unawaited(widget.flash.cleanup().catchError((_) => 0));
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    try {
      final r = await Future.wait([
        widget.flash.tray(),
        widget.flash.myFlashes(),
      ]);
      if (!mounted) return;
      setState(() {
        tray = r[0] as List<FlashTrayItem>;
        myLive = (r[1] as List<MyFlash>).where((f) => f.isLive()).length;
        available = loaded = true;
      });
    } catch (_) {
      // After a first success this is only a lost connection: keep the row.
      if (mounted && !loaded) setState(() => available = false);
    }
  }

  Future<void> create() async {
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            CreateFlashScreen(flash: widget.flash, camera: widget.camera),
      ),
    );
    if (sent == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Flash terkirim ke semua teman'))),
      );
      await reload();
    }
  }

  Future<void> openFriend(FlashTrayItem t) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FlashViewerScreen(
          backend: widget.backend,
          flash: widget.flash,
          ownerId: t.ownerId,
          ownerName: t.ownerName,
          ownerAvatar: t.ownerAvatar,
        ),
      ),
    );
    await reload();
  }

  Future<void> openArchive() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            MyFlashScreen(backend: widget.backend, flash: widget.flash),
      ),
    );
    await reload();
  }

  Widget circle({
    required Key key,
    required Widget child,
    required String label,
    required String semantics,
    required VoidCallback onTap,
  }) => Semantics(
    button: true,
    label: semantics,
    excludeSemantics: true,
    child: InkWell(
      key: key,
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: SizedBox(
          width: 72,
          child: Column(
            children: [
              child,
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!available) return const SizedBox.shrink();
    return SizedBox(
      height: 116,
      child: ListView(
        key: const ValueKey('flash-row'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: [
          circle(
            key: const ValueKey('flash-new'),
            label: tr('Flash'),
            semantics: tr('Ambil Flash: foto kilat untuk semua teman'),
            onTap: create,
            child: Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: KumpawColors.coralDeep,
              ),
              child: const Icon(
                Icons.flash_on_rounded,
                color: Colors.white,
                size: 32,
              ),
            ),
          ),
          circle(
            key: const ValueKey('flash-mine'),
            label: tr('Flash saya'),
            semantics: myLive == 0
                ? tr('Arsip Flash saya')
                : tr('Arsip Flash saya, {0} masih aktif', [myLive]),
            onTap: openArchive,
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: KumpawColors.butter,
                border: Border.all(
                  color: myLive > 0
                      ? KumpawColors.coralDeep
                      : const Color(0xffd9ccc4),
                  width: myLive > 0 ? 3 : 1.5,
                ),
              ),
              child: const Icon(
                Icons.history_rounded,
                color: KumpawColors.ink,
                size: 28,
              ),
            ),
          ),
          for (final t in tray)
            circle(
              key: ValueKey('flash-${t.ownerId}'),
              label: t.ownerName,
              semantics: tr('{0} Flash baru dari {1}', [t.unseen, t.ownerName]),
              onTap: () => openFriend(t),
              child: FlashRing(
                backend: widget.backend,
                avatarPath: t.ownerAvatar,
                active: true,
                badge: t.unseen > 1 ? FlashBadge(text: '${t.unseen}') : null,
              ),
            ),
        ],
      ),
    );
  }
}

/// Opens the camera at once; preview, optional caption, send to all friends.
class CreateFlashScreen extends StatefulWidget {
  final FlashBackend flash;
  final FlashCamera camera;
  const CreateFlashScreen({
    super.key,
    required this.flash,
    this.camera = takeFlashPhoto,
  });
  @override
  State<CreateFlashScreen> createState() => _CreateFlashScreenState();
}

class _CreateFlashScreenState extends State<CreateFlashScreen> {
  Uint8List? photo;
  final caption = TextEditingController();
  bool busy = false;
  String status = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => shoot());
  }

  @override
  void dispose() {
    caption.dispose();
    super.dispose();
  }

  Future<void> shoot() async {
    setState(() => status = '');
    try {
      final raw = await widget.camera();
      if (raw == null || !mounted) return;
      final jpeg = prepareFlashPhoto(raw);
      setState(() => photo = jpeg);
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    }
  }

  Future<void> send() async {
    final p = photo;
    if (p == null || busy) return;
    final err = validateText(caption.text, maxFlashCaption);
    if (err != null) {
      setState(() => status = err);
      return;
    }
    if (mengandungKataKasar(caption.text)) {
      setState(() => status = pesanTeksKasar);
      return;
    }
    setState(() => busy = true);
    try {
      await widget.flash.send(p, caption: caption.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Flash'))),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          tr(
            'Foto kilat dari kamera untuk semua teman. Flash hilang setelah dilihat, atau setelah 24 jam. Hanya Anda yang menyimpan arsipnya (7 hari).',
          ),
        ),
        const SizedBox(height: 12),
        AspectRatio(
          aspectRatio: 3 / 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: photo == null
                ? ColoredBox(
                    color: KumpawColors.peach,
                    child: Center(
                      child: FilledButton.icon(
                        key: const ValueKey('flash-shoot'),
                        onPressed: busy ? null : shoot,
                        icon: const Icon(Icons.photo_camera_rounded),
                        label: Text(tr('Buka kamera')),
                      ),
                    ),
                  )
                : Image.memory(
                    photo!,
                    fit: BoxFit.cover,
                    semanticLabel: tr('Pratinjau Flash'),
                  ),
          ),
        ),
        if (photo != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: busy ? null : shoot,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr('Ambil ulang')),
            ),
          ),
        TextField(
          key: const ValueKey('flash-caption'),
          controller: caption,
          maxLength: maxFlashCaption,
          decoration: InputDecoration(
            labelText: tr('Keterangan singkat (opsional)'),
          ),
        ),
        if (status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              status,
              style: const TextStyle(color: KumpawColors.coralDeep),
            ),
          ),
        if (busy) const LinearProgressIndicator(),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('flash-send'),
          onPressed: photo == null || busy ? null : send,
          icon: const Icon(Icons.send_rounded),
          label: Text(tr('Kirim ke semua teman')),
        ),
      ],
    ),
  );
}

/// A friend's unopened Flash, one after another. Opening one marks it as
/// seen: it will not come back.
class FlashViewerScreen extends StatefulWidget {
  final Backend backend;
  final FlashBackend flash;
  final String ownerId, ownerName;
  final String? ownerAvatar;
  const FlashViewerScreen({
    super.key,
    required this.backend,
    required this.flash,
    required this.ownerId,
    required this.ownerName,
    this.ownerAvatar,
  });
  @override
  State<FlashViewerScreen> createState() => _FlashViewerScreenState();
}

class _FlashViewerScreenState extends State<FlashViewerScreen> {
  List<FriendFlash> items = [];
  int index = 0;
  String? url;
  String? reaction;
  bool loading = true, muted = false;
  String status = '';

  /// Short confirmation shown under the header (a snackbar would cover the
  /// reply box).
  String notice = '';
  final reply = TextEditingController();

  FriendFlash? get current => index < items.length ? items[index] : null;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    reply.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final r = await Future.wait([
        widget.flash.friendFlashes(widget.ownerId),
        widget.flash.status(widget.ownerId),
      ]);
      if (!mounted) return;
      items = r[0] as List<FriendFlash>;
      muted = (r[1] as FlashStatus).muted;
      await show();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> show() async {
    final f = current;
    if (f == null) return;
    setState(() {
      url = null;
      reaction = null;
      status = '';
      notice = '';
      loading = true;
    });
    try {
      final u = await widget.flash.open(f.id);
      if (mounted) setState(() => url = u);
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> next() async {
    if (index + 1 >= items.length) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => index++);
    await show();
  }

  Future<void> react(String code) async {
    final f = current;
    if (f == null) return;
    final value = reaction == code ? null : code;
    try {
      await widget.flash.react(f.id, value);
      if (mounted) setState(() => reaction = value);
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    }
  }

  Future<void> sendReply() async {
    final text = reply.text.trim();
    final f = current;
    if (text.isEmpty || f == null) return;
    try {
      await widget.backend.sendMessage(
        widget.ownerId,
        f.caption == null
            ? tr('⚡ Balasan Flash: {0}', [text])
            : tr('⚡ Balasan Flash "{0}": {1}', [f.caption, text]),
      );
      reply.clear();
      if (mounted) {
        setState(
          () => notice = tr('Balasan terkirim ke chat {0}', [widget.ownerName]),
        );
      }
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    }
  }

  /// Report goes to the admin queue with the Flash id; the owner's archive
  /// keeps the photo for 7 days, so it can still be reviewed.
  Future<void> report() async {
    final f = current;
    if (f == null) return;
    final text = await showDialog<String>(
      context: context,
      builder: (_) => ReportDialog(ownerName: widget.ownerName),
    );
    if (text == null || text.trim().isEmpty) return;
    try {
      await widget.backend.report(
        widget.ownerId,
        '[flash ${f.id}] ${text.trim()}',
      );
      if (mounted)
        setState(() => notice = tr('Laporan terkirim. Terima kasih.'));
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    }
  }

  Future<void> toggleMute() async {
    try {
      await widget.flash.setMute(widget.ownerId, !muted);
      if (!mounted) return;
      setState(() {
        muted = !muted;
        notice = muted
            ? tr('Flash dari {0} dibisukan', [widget.ownerName])
            : tr('Flash dari {0} tampil lagi', [widget.ownerName]);
      });
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = current;
    const white = TextStyle(color: Colors.white);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            // One bar per Flash, filled up to the current one.
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: i <= index ? Colors.white : Colors.white38,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ListTile(
              leading: ClipOval(
                child: _Avatar(
                  backend: widget.backend,
                  path: widget.ownerAvatar,
                  size: 40,
                ),
              ),
              title: Text(widget.ownerName, style: white),
              subtitle: Text(
                f == null ? '' : tr('Flash • {0}', [flashAgo(f.createdAt)]),
                style: const TextStyle(color: Colors.white70),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PopupMenuButton<String>(
                    tooltip: tr('Menu lainnya'),
                    iconColor: Colors.white,
                    onSelected: (v) => v == 'report' ? report() : toggleMute(),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'mute',
                        child: Text(
                          muted
                              ? tr('Tampilkan lagi Flash-nya')
                              : tr('Bisukan Flash'),
                        ),
                      ),
                      if (f != null)
                        PopupMenuItem(
                          value: 'report',
                          child: Text(tr('Laporkan Flash')),
                        ),
                    ],
                  ),
                  IconButton(
                    tooltip: tr('Tutup'),
                    color: Colors.white,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  notice,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            Expanded(
              child: GestureDetector(
                onTap: next,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (url != null)
                      Image.network(
                        url!,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        semanticLabel: tr('Flash dari {0}', [widget.ownerName]),
                        errorBuilder: (_, _, _) => Center(
                          child: Text(
                            tr('Foto tidak bisa dimuat'),
                            style: white,
                          ),
                        ),
                      ),
                    if (loading)
                      const Center(child: CircularProgressIndicator()),
                    if (!loading && f == null && status.isEmpty)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            tr(
                              'Tidak ada Flash baru. Flash hilang setelah dilihat.',
                            ),
                            style: white,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    if (status.isNotEmpty)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            status,
                            style: white,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    if (f?.caption != null)
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 16,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0xb3000000),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Text(
                              f!.caption!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (f != null) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final r in flashReactions)
                    Semantics(
                      selected: reaction == r.$1,
                      button: true,
                      label: reactionLabel(r.$1),
                      excludeSemantics: true,
                      child: InkWell(
                        key: ValueKey('react-${r.$1}'),
                        borderRadius: BorderRadius.circular(24),
                        onTap: () => react(r.$1),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: reaction == r.$1 ? Colors.white24 : null,
                          ),
                          child: Text(
                            r.$2,
                            style: const TextStyle(fontSize: 28),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('flash-reply'),
                        controller: reply,
                        maxLength: 300,
                        style: white,
                        cursorColor: Colors.white,
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: tr('Balas lewat chat…'),
                          hintStyle: const TextStyle(color: Colors.white70),
                          filled: true,
                          fillColor: const Color(0x33ffffff),
                        ),
                        onSubmitted: (_) => sendReply(),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('Kirim balasan'),
                      color: Colors.white,
                      onPressed: sendReply,
                      icon: const Icon(Icons.send_rounded),
                    ),
                    TextButton(
                      key: const ValueKey('flash-next'),
                      onPressed: next,
                      child: Text(
                        index + 1 >= items.length
                            ? tr('Selesai')
                            : tr('Berikutnya'),
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// My Flash archive (7 days): status, views, reactions; delete = unsend.
class MyFlashScreen extends StatefulWidget {
  final Backend backend;
  final FlashBackend flash;
  const MyFlashScreen({super.key, required this.backend, required this.flash});
  @override
  State<MyFlashScreen> createState() => _MyFlashScreenState();
}

class _MyFlashScreenState extends State<MyFlashScreen> {
  List<MyFlash> items = [];
  bool loading = true;
  String status = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => loading = true);
    try {
      final rows = await widget.flash.myFlashes();
      if (mounted) setState(() => items = rows);
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Flash saya'))),
    body: RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text(
            tr(
              'Hanya Anda yang melihat arsip ini. Flash dihapus otomatis setelah 7 hari.',
            ),
            style: const TextStyle(color: KumpawColors.inkSoft),
          ),
          const SizedBox(height: 8),
          if (loading) const LinearProgressIndicator(),
          if (status.isNotEmpty) Text(status),
          if (!loading && items.isEmpty && status.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                tr(
                  'Belum ada Flash. Ketuk ⚡ Flash untuk memotret anabul dan mengirimnya ke semua teman.',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: items.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: 3 / 4,
            ),
            itemBuilder: (_, i) {
              final f = items[i];
              final live = f.isLive();
              return Semantics(
                button: true,
                label: live
                    ? tr('Flash {0} lalu, aktif, dilihat {1}', [
                        flashAgo(f.createdAt),
                        f.views,
                      ])
                    : tr('Flash {0} lalu, berakhir, dilihat {1}', [
                        flashAgo(f.createdAt),
                        f.views,
                      ]),
                excludeSemantics: true,
                child: InkWell(
                  key: ValueKey('my-flash-${f.id}'),
                  onTap: () async {
                    final deleted = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => MyFlashDetailScreen(
                          backend: widget.backend,
                          flash: widget.flash,
                          item: f,
                        ),
                      ),
                    );
                    if (deleted == true) await load();
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _FlashImage(flash: widget.flash, path: f.mediaPath),
                        Positioned(
                          left: 4,
                          right: 4,
                          bottom: 4,
                          child: _Pill(
                            tr('{0} {1} dilihat', [live ? '⚡' : '⏱', f.views]),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    ),
  );
}

class _Pill extends StatelessWidget {
  final String text;
  const _Pill(this.text);
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xb3000000),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    ),
  );
}

class _FlashImage extends StatefulWidget {
  final FlashBackend flash;
  final String path;
  const _FlashImage({required this.flash, required this.path});
  @override
  State<_FlashImage> createState() => _FlashImageState();
}

class _FlashImageState extends State<_FlashImage> {
  late final Future<String?> url = widget.flash.mediaUrl(widget.path);
  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: url,
    builder: (_, snap) => snap.data == null
        ? const ColoredBox(
            color: KumpawColors.peach,
            child: Center(
              child: Icon(
                Icons.flash_on_rounded,
                color: KumpawColors.coralDeep,
              ),
            ),
          )
        : Image.network(
            snap.data!,
            fit: BoxFit.cover,
            semanticLabel: tr('Flash'),
          ),
  );
}

class MyFlashDetailScreen extends StatefulWidget {
  final Backend backend;
  final FlashBackend flash;
  final MyFlash item;
  const MyFlashDetailScreen({
    super.key,
    required this.backend,
    required this.flash,
    required this.item,
  });
  @override
  State<MyFlashDetailScreen> createState() => _MyFlashDetailScreenState();
}

class _MyFlashDetailScreenState extends State<MyFlashDetailScreen> {
  List<FlashViewer> viewers = [];
  bool busy = true;
  String status = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final rows = await widget.flash.viewers(widget.item.id);
      if (mounted) setState(() => viewers = rows);
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Hapus Flash?')),
        content: Text(
          tr(
            'Teman yang belum membukanya tidak akan melihatnya lagi. Tidak bisa dibatalkan.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Hapus')),
          ),
        ],
      ),
    );
    if (yes != true) return;
    setState(() => busy = true);
    try {
      await widget.flash.delete(widget.item.id);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.item;
    final live = f.isLive();
    final left = f.expiresAt.difference(DateTime.now());
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Flash')),
        actions: [
          IconButton(
            key: const ValueKey('flash-delete'),
            tooltip: tr('Hapus Flash'),
            onPressed: busy ? null : delete,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AspectRatio(
            aspectRatio: 3 / 4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: _FlashImage(flash: widget.flash, path: f.mediaPath),
            ),
          ),
          if (f.caption != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                f.caption!,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          const SizedBox(height: 4),
          Text(
            live
                ? tr('Aktif • hilang untuk teman dalam {0}', [
                    left.inHours > 0
                        ? tr('{0} jam', [left.inHours])
                        : tr('{0} mnt', [left.inMinutes]),
                  ])
                : tr('Berakhir • dikirim {0} lalu', [flashAgo(f.createdAt)]),
            style: const TextStyle(color: KumpawColors.inkSoft),
          ),
          const Divider(),
          Text(
            tr('Dilihat {0} teman', [viewers.length]),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty) Text(status),
          for (final v in viewers)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: ClipOval(
                child: _Avatar(
                  backend: widget.backend,
                  path: v.avatarPath,
                  size: 40,
                ),
              ),
              title: Text(v.name),
              subtitle: Text(flashAgo(v.viewedAt)),
              trailing: v.reaction == null
                  ? null
                  : Text(
                      reactionEmoji(v.reaction) ?? '',
                      style: const TextStyle(fontSize: 24),
                      semanticsLabel: tr('Reaksi'),
                    ),
            ),
        ],
      ),
    );
  }
}
