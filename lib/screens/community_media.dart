// Photos and videos in community chats (migration 040): signed links, tiles,
// the full-screen view and the page that sends them.
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/community.dart';
import '../services/local_video.dart';
import '../services/pet_posts.dart';
import '../services/video_meta.dart';
import '../services/video_pick.dart';
import '../theme.dart';
import 'media_preview_screen.dart';
import 'social_screens.dart' show BusyMixin, PhotoPicker;

/// Signed links, reused for 50 of their 60 minutes.
class CommunityUrlCache {
  static final _urls = <String, ({String url, DateTime until})>{};
  static Future<String?> get(Backend api, String? path) async {
    if (path == null) return null;
    final hit = _urls[path];
    if (hit != null && hit.until.isAfter(DateTime.now())) return hit.url;
    final url = await api.communityMediaUrl(path);
    if (url != null) {
      _urls[path] = (
        url: url,
        until: DateTime.now().add(const Duration(minutes: 50)),
      );
    }
    return url;
  }
}

/// The photo, or the cover of a video with a play sign.
class CommunityMediaTile extends StatefulWidget {
  final Backend backend;
  final CommunityMessage message;
  final BoxFit fit;
  const CommunityMediaTile({
    super.key,
    required this.backend,
    required this.message,
    this.fit = BoxFit.cover,
  });
  @override
  State<CommunityMediaTile> createState() => _CommunityMediaTileState();
}

class _CommunityMediaTileState extends State<CommunityMediaTile> {
  String? get path => widget.message.isVideo
      ? widget.message.thumbPath
      : widget.message.mediaPath;
  late Future<String?> url = CommunityUrlCache.get(widget.backend, path);

  @override
  void didUpdateWidget(CommunityMediaTile old) {
    super.didUpdateWidget(old);
    if (old.message.mediaPath != widget.message.mediaPath) {
      url = CommunityUrlCache.get(widget.backend, path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    return Stack(
      fit: StackFit.expand,
      children: [
        FutureBuilder<String?>(
          future: url,
          builder: (_, snap) => snap.data == null
              ? const ColoredBox(color: KumpawColors.mint)
              : Image.network(
                  snap.data!,
                  fit: widget.fit,
                  gaplessPlayback: true,
                  semanticLabel: m.isVideo
                      ? tr('Video dari {0}', [m.authorName])
                      : tr('Foto dari {0}', [m.authorName]),
                  errorBuilder: (_, _, _) => const ColoredBox(
                    color: KumpawColors.mint,
                    child: Center(child: Icon(Icons.broken_image_outlined)),
                  ),
                ),
        ),
        if (m.isVideo) ...[
          const Center(
            child: Icon(
              Icons.play_circle_fill_rounded,
              size: 48,
              color: Colors.white,
              shadows: [Shadow(blurRadius: 8)],
            ),
          ),
          if (m.durationS != null)
            Positioned(
              right: 6,
              bottom: 6,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Text(
                    durationLabel(m.durationS),
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// One photo (pinch to zoom) or video, full screen.
class CommunityMediaScreen extends StatefulWidget {
  final Backend backend;
  final CommunityMessage message;
  const CommunityMediaScreen({
    super.key,
    required this.backend,
    required this.message,
  });
  @override
  State<CommunityMediaScreen> createState() => _CommunityMediaScreenState();
}

class _CommunityMediaScreenState extends State<CommunityMediaScreen> {
  VideoPlayerController? video;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.message.isVideo) start();
  }

  Future<void> start() async {
    VideoPlayerController? v;
    try {
      final url = await CommunityUrlCache.get(
        widget.backend,
        widget.message.mediaPath,
      );
      if (!mounted) return;
      v = VideoPlayerController.networkUrl(Uri.parse(url!));
      await v.initialize();
      if (!mounted) return await v.dispose();
      setState(() => video = v);
    } catch (_) {
      await v?.dispose();
      if (mounted) setState(() => failed = true);
      return;
    }
    try {
      await v.play();
    } catch (_) {} // A browser may refuse autoplay; the play button remains.
  }

  @override
  void dispose() {
    video?.dispose();
    super.dispose();
  }

  Widget content() {
    if (!widget.message.isVideo) {
      return InteractiveViewer(
        child: CommunityMediaTile(
          backend: widget.backend,
          message: widget.message,
          fit: BoxFit.contain,
        ),
      );
    }
    final v = video;
    if (v != null) return Center(child: VideoSurface(v));
    return Center(
      child: failed
          ? Text(tr('Video tidak bisa diputar di perangkat ini.'))
          : const CircularProgressIndicator(),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.message.authorName)),
    body: SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: content()),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              [
                if (widget.message.body.isNotEmpty) widget.message.body,
                chatTime(widget.message.createdAt),
              ].join('\n'),
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ),
  );
}

/// All photos and videos of a community, newest first, 60 at a time.
class CommunityAlbum extends StatefulWidget {
  final Backend backend;
  final String communityId;

  /// Loads again when this changes.
  final int version;
  final ValueChanged<CommunityMessage> onOpen, onMenu;
  const CommunityAlbum({
    super.key,
    required this.backend,
    required this.communityId,
    required this.version,
    required this.onOpen,
    required this.onMenu,
  });
  @override
  State<CommunityAlbum> createState() => _CommunityAlbumState();
}

class _CommunityAlbumState extends State<CommunityAlbum> {
  List<CommunityMessage>? items;
  bool more = false, loading = false;
  String error = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(CommunityAlbum old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version) load();
  }

  Future<void> load({bool next = false}) async {
    if (next && loading) return;
    loading = true;
    final version = widget.version;
    final old = next ? items ?? const <CommunityMessage>[] : null;
    try {
      final rows = await widget.backend.communityMessages(
        widget.communityId,
        kind: 'media',
        before: old == null || old.isEmpty ? null : old.last.createdAt,
      );
      if (!mounted || version != widget.version) return;
      setState(() {
        items = [...?old, ...rows.reversed];
        more = rows.length >= 60;
        error = '';
      });
    } catch (e) {
      if (mounted) setState(() => error = friendlyError(e));
    } finally {
      loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = items;
    if (list == null) {
      return Center(
        child: error.isEmpty ? const CircularProgressIndicator() : Text(error),
      );
    }
    if (list.isEmpty) {
      return Center(child: Text(tr('Belum ada foto atau video.')));
    }
    return CustomScrollView(
      key: const ValueKey('community-album'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(4),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 160,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
            ),
            itemCount: list.length,
            itemBuilder: (_, i) => InkWell(
              key: ValueKey('album-${list[i].id}'),
              onTap: () => widget.onOpen(list[i]),
              onLongPress: () => widget.onMenu(list[i]),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: CommunityMediaTile(
                  backend: widget.backend,
                  message: list[i],
                ),
              ),
            ),
          ),
        ),
        if (more)
          SliverToBoxAdapter(
            child: TextButton(
              onPressed: () => load(next: true),
              child: Text(tr('Muat lebih banyak')),
            ),
          ),
      ],
    );
  }
}

enum ComposeKind { photo, video, announcement }

/// See the photo or video before sending it, add a caption; or write an
/// announcement, with or without one. Pops true once sent.
class CommunityComposeScreen extends StatefulWidget {
  final Backend backend;
  final Community community;
  final ComposeKind kind;
  final PhotoPicker photoPicker;
  final VideoPicker videoPicker;
  final LocalVideoOpener openVideo;
  const CommunityComposeScreen({
    super.key,
    required this.backend,
    required this.community,
    required this.kind,
    required this.photoPicker,
    this.videoPicker = pickVideo,
    this.openVideo = openLocalVideo,
  });
  @override
  State<CommunityComposeScreen> createState() => _CommunityComposeScreenState();
}

class _CommunityComposeScreenState extends State<CommunityComposeScreen>
    with BusyMixin {
  final text = TextEditingController();
  PreparedMedia? media;
  bool pin = true;
  bool get announcing => widget.kind == ComposeKind.announcement;

  @override
  void initState() {
    super.initState();
    if (announcing) return;
    // Straight to the gallery; cancelling there closes this page.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await choose(video: widget.kind == ComposeKind.video);
      if (mounted && media == null && status.isEmpty) Navigator.pop(context);
    });
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  void say(String s) {
    if (mounted) setState(() => status = s);
  }

  Future<void> choose({required bool video}) => run(() async {
    say('');
    final PreparedMedia m;
    if (video) {
      final PickedVideo? v;
      try {
        v = await widget.videoPicker(
          onStatus: say,
          maxSeconds: maxVideoSeconds,
        );
      } on TooLongVideo catch (e) {
        throw PostMediaError(
          tr(
            'Video {0} terlalu panjang. Maksimal {1} detik; potong dulu di galeri ponsel.',
            [durationLabel(e.seconds), maxVideoSeconds],
          ),
        );
      }
      say('');
      if (v == null) return;
      m = prepareVideoPost(v.bytes, thumb: v.thumb);
    } else {
      final raw = await widget.photoPicker();
      if (raw == null) return;
      m = preparePhotoPost(raw);
    }
    if (mounted) setState(() => media = m);
  });

  Future<void> send() => run(() async {
    if (announcing && text.text.trim().isEmpty) {
      return say(tr('Tulis isi pengumuman.'));
    }
    say(
      media == null
          ? ''
          : tr('Mengunggah {0}…', [sizeLabel(media!.bytes.length)]),
    );
    await widget.backend.sendCommunityMessage(
      widget.community.id,
      text.text,
      media: media,
      announcement: announcing,
      pin: announcing && pin,
    );
    if (mounted) Navigator.pop(context, true);
  });

  Widget preview(PreparedMedia m) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: SizedBox(
      height: 260,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: KumpawColors.peach,
            child: m.isVideo && m.thumb == null
                ? null
                : Image.memory(m.thumb ?? m.bytes, fit: BoxFit.contain),
          ),
          Align(
            alignment: const Alignment(0, .9),
            child: FilledButton.icon(
              key: const ValueKey('compose-preview'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: busy
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MediaPreviewScreen(
                          media: m,
                          caption: text.text,
                          openVideo: widget.openVideo,
                        ),
                      ),
                    ),
              icon: Icon(
                m.isVideo
                    ? Icons.play_arrow_rounded
                    : Icons.visibility_outlined,
              ),
              label: Text(tr('Pratinjau')),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(switch (widget.kind) {
        ComposeKind.photo => tr('Kirim foto'),
        ComposeKind.video => tr('Kirim video'),
        ComposeKind.announcement => tr('Buat pengumuman'),
      }),
    ),
    body: SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Untuk anggota {0}', [widget.community.name]),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            if (media != null) preview(media!),
            Wrap(
              spacing: 8,
              children: [
                if (widget.kind != ComposeKind.video)
                  TextButton.icon(
                    key: const ValueKey('compose-photo'),
                    onPressed: busy ? null : () => choose(video: false),
                    icon: const Icon(Icons.photo_outlined),
                    label: Text(
                      media != null && !media!.isVideo
                          ? tr('Ganti foto')
                          : tr('Pilih foto'),
                    ),
                  ),
                if (widget.kind != ComposeKind.photo)
                  TextButton.icon(
                    key: const ValueKey('compose-video'),
                    onPressed: busy ? null : () => choose(video: true),
                    icon: const Icon(Icons.videocam_outlined),
                    label: Text(tr('Pilih video')),
                  ),
                if (announcing && media != null)
                  TextButton.icon(
                    onPressed: busy ? null : () => setState(() => media = null),
                    icon: const Icon(Icons.close_rounded),
                    label: Text(tr('Hapus')),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('compose-text'),
              controller: text,
              maxLength: 2000,
              minLines: announcing ? 4 : 1,
              maxLines: 8,
              decoration: InputDecoration(
                labelText: announcing
                    ? tr('Isi pengumuman')
                    : tr('Keterangan (opsional)'),
              ),
            ),
            if (announcing)
              SwitchListTile(
                key: const ValueKey('compose-pin'),
                contentPadding: EdgeInsets.zero,
                value: pin,
                onChanged: busy ? null : (v) => setState(() => pin = v),
                title: Text(tr('Sematkan di atas obrolan')),
                subtitle: Text(
                  tr('Paling banyak 3 sematan; yang terlama dilepas.'),
                ),
              ),
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(status, key: const ValueKey('compose-status')),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('compose-send'),
              onPressed: busy || (!announcing && media == null) ? null : send,
              icon: const Icon(Icons.send_rounded),
              label: Text(announcing ? tr('Umumkan') : tr('Kirim')),
            ),
          ],
        ),
      ),
    ),
  );
}
