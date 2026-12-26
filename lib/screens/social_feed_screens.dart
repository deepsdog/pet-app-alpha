// Social features around pet posts (migration 027): captions with hashtags,
// Jelajah with search, hashtag pages, and the Activity list.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/community.dart' show chatTime;
import '../services/pet_posts.dart';
import '../theme.dart';
import 'feed_preferences_screen.dart';
import 'feed_scroll.dart';
import 'pet_posts_screens.dart';
import 'social_screens.dart';

/// Short age of a post or comment: "Baru saja", "5 mnt", "3 jam", "2 hari",
/// then the date.
String postAge(DateTime t, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return tr('Baru saja');
  if (d.inHours < 1) return tr('{0} mnt', [d.inMinutes]);
  if (d.inDays < 1) return tr('{0} jam', [d.inHours]);
  if (d.inDays < 7) return tr('{0} hari', [d.inDays]);
  final full = chatTime(t, now: now);
  return full.substring(0, full.lastIndexOf(' ')); // date without the clock
}

void openOwner(BuildContext context, Backend backend, String ownerId) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OwnerProfileScreen(
          backend: backend,
          ownerId: ownerId,
          picker: pickPhoto,
        ),
      ),
    );

/// Caption or comment: optional bold name, text, tappable #hashtags.
class TaggedText extends StatefulWidget {
  final String? name;
  final String text;
  final int? maxLines;
  final void Function(String tag)? onTag;
  const TaggedText(
    this.text, {
    super.key,
    this.name,
    this.maxLines,
    this.onTag,
  });
  @override
  State<TaggedText> createState() => _TaggedTextState();
}

class _TaggedTextState extends State<TaggedText> {
  final taps = <TapGestureRecognizer>[];

  void clear() {
    for (final t in taps) {
      t.dispose();
    }
    taps.clear();
  }

  @override
  void dispose() {
    clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    clear();
    final spans = <InlineSpan>[
      if (widget.name != null)
        TextSpan(
          text: '${widget.name} ',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
    ];
    var end = 0;
    if (widget.onTag != null) {
      for (final m in hashtagPattern.allMatches(widget.text)) {
        final tap = TapGestureRecognizer()
          ..onTap = () => widget.onTag!(m[1]!.toLowerCase());
        taps.add(tap);
        spans
          ..add(TextSpan(text: widget.text.substring(end, m.start)))
          ..add(
            TextSpan(
              text: m[0],
              recognizer: tap,
              style: const TextStyle(
                color: KumpawColors.coralDeep,
                fontWeight: FontWeight.w700,
              ),
            ),
          );
        end = m.end;
      }
    }
    spans.add(TextSpan(text: widget.text.substring(end)));
    return Text.rich(
      TextSpan(children: spans),
      maxLines: widget.maxLines,
      overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
}

/// A loading grid of posts with "Muat lagi"; [mosaic] adds large tiles like
/// an explore page.
class PagedPostGrid extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;

  /// Next page after the posts [loaded] so far (none = first page).
  final Future<List<PetPost>> Function(List<PetPost> loaded) load;
  final int pageSize;
  final String emptyText;
  final IconData emptyIcon;
  final bool mosaic;

  /// Jelajah: opening a post teaches the feed (migration 032).
  final bool countViews;

  /// Whether a post still belongs here after it was opened (saved list).
  final bool Function(PetPost)? keep;
  const PagedPostGrid({
    super.key,
    required this.backend,
    required this.posts,
    required this.load,
    required this.emptyText,
    this.emptyIcon = Icons.photo_camera_outlined,
    this.pageSize = 30,
    this.mosaic = false,
    this.countViews = false,
    this.keep,
  });
  @override
  State<PagedPostGrid> createState() => PagedPostGridState();
}

class PagedPostGridState extends State<PagedPostGrid> {
  List<PetPost> items = [];
  bool loading = true, more = false;
  String status = '';

  @override
  void initState() {
    super.initState();
    reload();
  }

  /// Next page while scrolling; after an error only the button tries again.
  Future<void> loadMore() async {
    if (more && !loading && status.isEmpty) await reload(next: true);
  }

  Future<void> reload({bool next = false}) async {
    setState(() => loading = true);
    try {
      final rows = await widget.load(next ? items : const []);
      if (!mounted) return;
      setState(() {
        final ids = {
          if (next)
            for (final p in items) p.id,
        };
        items = [if (next) ...items, ...rows.where((p) => ids.add(p.id))];
        more = rows.length >= widget.pageSize;
        status = '';
      });
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// The grid keeps its order and place; only the opened post is updated.
  Future<void> open(PetPost p) async {
    final time = Stopwatch()..start();
    await openPost(context, widget.backend, widget.posts, p);
    if (widget.countViews && p.ownerId != widget.posts.myId) {
      final log = PostViewLog(widget.posts)..add(p.id, time.elapsed.inSeconds);
      await log.flush();
    }
    final now = await refreshPost(widget.posts, p);
    // A post I no longer see, or no longer save, leaves the list.
    final keep = now != null && (widget.keep?.call(now) ?? true);
    if (!mounted) return;
    setState(
      () => items = [
        for (final x in items)
          if (x.id != p.id) x else if (keep) now,
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (loading) const LinearProgressIndicator(),
      if (status.isNotEmpty)
        Padding(padding: const EdgeInsets.all(16), child: Text(status)),
      if (!loading && items.isEmpty && status.isEmpty)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            children: [
              Icon(widget.emptyIcon, size: 40, color: KumpawColors.inkSoft),
              const SizedBox(height: 8),
              Text(
                widget.emptyText,
                textAlign: TextAlign.center,
                style: const TextStyle(color: KumpawColors.inkSoft),
              ),
            ],
          ),
        ),
      if (widget.mosaic)
        MosaicGrid(posts: widget.posts, items: items, onOpen: open)
      else
        PostGrid(posts: widget.posts, items: items, onOpen: open),
      if (more)
        TextButton(
          onPressed: loading ? null : () => reload(next: true),
          child: Text(tr('Muat lagi')),
        ),
    ],
  );
}

/// Blocks of six: one large tile with two small ones beside it (left and
/// right in turn), then a row of three.
class MosaicGrid extends StatelessWidget {
  final PostsBackend posts;
  final List<PetPost> items;
  final void Function(PetPost) onOpen;
  const MosaicGrid({
    super.key,
    required this.posts,
    required this.items,
    required this.onOpen,
  });

  static const gap = 2.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final small = (box.maxWidth - 2 * gap) / 3, big = 2 * small + gap;
      Widget tile(int i, double size) => SizedBox.square(
        dimension: size,
        child: i < items.length
            ? PostTile(
                key: ValueKey('explore-${items[i].id}'),
                posts: posts,
                post: items[i],
                onTap: () => onOpen(items[i]),
                showPublic: false,
              )
            : null,
      );
      final rows = <Widget>[];
      var i = 0, left = true;
      while (i < items.length) {
        if (items.length - i >= 3) {
          final large = tile(i, big);
          final pair = Column(
            children: [
              tile(i + 1, small),
              const SizedBox(height: gap),
              tile(i + 2, small),
            ],
          );
          rows.add(
            Row(
              children: [
                left ? large : pair,
                const SizedBox(width: gap),
                left ? pair : large,
              ],
            ),
          );
          left = !left;
          i += 3;
        }
        if (i < items.length) {
          rows.add(
            Row(
              children: [
                for (var k = 0; k < 3; k++) ...[
                  if (k > 0) const SizedBox(width: gap),
                  tile(i + k, small),
                ],
              ],
            ),
          );
          i += 3;
        }
      }
      return Column(
        children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: gap),
              child: r,
            ),
        ],
      );
    },
  );
}

/// "Jelajah": hashtag search, popular hashtags and public posts.
class ExploreView extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;

  /// The favourite animals changed (null = only this list reloads).
  final VoidCallback? onPreferences;
  const ExploreView({
    super.key,
    required this.backend,
    required this.posts,
    this.onPreferences,
  });
  @override
  State<ExploreView> createState() => _ExploreViewState();
}

class _ExploreViewState extends State<ExploreView> {
  final search = TextEditingController();
  final grid = GlobalKey<PagedPostGridState>();
  List<(String, int)> tags = [];
  Timer? wait;
  int request = 0;

  @override
  void initState() {
    super.initState();
    loadTags();
  }

  @override
  void dispose() {
    wait?.cancel();
    search.dispose();
    super.dispose();
  }

  String get query => search.text.trim().replaceFirst('#', '').toLowerCase();

  Future<void> loadTags() async {
    final mine = ++request;
    try {
      final rows = await widget.posts.searchTags(query);
      if (mounted && mine == request) setState(() => tags = rows);
    } catch (_) {
      // Search is an extra: the posts below still load.
      if (mounted && mine == request) setState(() => tags = []);
    }
  }

  void typed(String _) {
    setState(() {});
    wait?.cancel();
    wait = Timer(const Duration(milliseconds: 350), loadTags);
  }

  void submit(String _) {
    final m = hashtagPattern.firstMatch('#$query');
    if (m != null) openTag(context, widget.backend, widget.posts, m[1]!);
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async {
      await Future.wait([loadTags(), ?grid.currentState?.reload()]);
    },
    child: LoadMoreOnScroll(
      onLoad: () => grid.currentState?.loadMore(),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: TextField(
              key: const ValueKey('tag-search'),
              controller: search,
              onChanged: typed,
              onSubmitted: submit,
              textInputAction: TextInputAction.search,
              maxLength: 31,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: tr('Cari tagar, misalnya #kucinglucu'),
                prefixIcon: const Icon(Icons.search_rounded, size: 22),
                suffixIcon: search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: tr('Hapus pencarian'),
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: () {
                          search.clear();
                          typed('');
                        },
                      ),
              ),
            ),
          ),
          if (tags.isNotEmpty)
            SizedBox(
              height: 48,
              child: ListView.separated(
                key: const ValueKey('tag-chips'),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: tags.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, i) => ActionChip(
                  label: Text('#${tags[i].$1}  ${tags[i].$2}'),
                  onPressed: () => openTag(
                    context,
                    widget.backend,
                    widget.posts,
                    tags[i].$1,
                  ),
                ),
              ),
            )
          else if (query.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(tr('Belum ada tagar publik yang cocok.')),
            ),
          FeedPreferenceBar(
            posts: widget.posts,
            onChanged:
                widget.onPreferences ?? () => grid.currentState?.reload(),
          ),
          const SizedBox(height: 6),
          PagedPostGrid(
            key: grid,
            backend: widget.backend,
            posts: widget.posts,
            mosaic: true,
            countViews: true,
            pageSize: 20,
            load: (loaded) => widget.posts.explore(loaded: loaded),
            emptyIcon: Icons.public_rounded,
            emptyText: tr(
              'Belum ada unggahan publik. Saat mengunggah, nyalakan "Publik" agar semua pengguna Kumpaw bisa melihatnya.',
            ),
          ),
        ],
      ),
    ),
  );
}

void openTag(
  BuildContext context,
  Backend backend,
  PostsBackend posts,
  String tag,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => TagScreen(backend: backend, posts: posts, tag: tag),
  ),
);

Future<void> openPost(
  BuildContext context,
  Backend backend,
  PostsBackend posts,
  PetPost post,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        PostDetailScreen(posts: posts, backend: backend, post: post),
  ),
);

/// All posts with one hashtag that I may see.
class TagScreen extends StatelessWidget {
  final Backend backend;
  final PostsBackend posts;
  final String tag;
  const TagScreen({
    super.key,
    required this.backend,
    required this.posts,
    required this.tag,
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('#$tag')),
    body: ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        PagedPostGrid(
          backend: backend,
          posts: posts,
          load: (loaded) =>
              posts.postsByTag(tag, before: loaded.lastOrNull?.createdAt),
          emptyIcon: Icons.tag_rounded,
          emptyText: tr('Belum ada unggahan dengan tagar ini.'),
        ),
      ],
    ),
  );
}

/// Bell in the app bar with the number of new activities.
class ActivityButton extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;
  const ActivityButton({super.key, required this.backend, required this.posts});
  @override
  State<ActivityButton> createState() => _ActivityButtonState();
}

class _ActivityButtonState extends State<ActivityButton> {
  int unseen = 0;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: reload);
    reload();
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    try {
      final n = await widget.posts.activityUnseen();
      if (mounted) setState(() => unseen = n);
    } catch (_) {} // no badge while offline
  }

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('activity'),
    tooltip: unseen == 0
        ? tr('Aktivitas')
        : tr('Aktivitas, {0} baru', [unseen]),
    onPressed: () async {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              ActivityScreen(backend: widget.backend, posts: widget.posts),
        ),
      );
      await reload();
    },
    icon: Badge(
      isLabelVisible: unseen > 0,
      backgroundColor: KumpawColors.coralDeep,
      label: Text(unseen > 99 ? '99+' : '$unseen'),
      child: const Icon(Icons.notifications_none_rounded),
    ),
  );
}

/// Reactions, comments and replies on my posts and comments.
class ActivityScreen extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;
  const ActivityScreen({super.key, required this.backend, required this.posts});
  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  List<PostActivity> items = [];
  bool loading = true, more = false;
  String status = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool next = false}) async {
    setState(() => loading = true);
    try {
      final rows = await widget.posts.activity(
        before: next && items.isNotEmpty ? items.last.createdAt : null,
      );
      if (!mounted) return;
      setState(() {
        items = next ? [...items, ...rows] : rows;
        more = rows.length >= 40;
        status = '';
      });
      if (!next) await widget.posts.markActivitySeen();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> open(PostActivity a) async {
    try {
      final p = await widget.posts.postById(a.postId);
      if (mounted) await openPost(context, widget.backend, widget.posts, p);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }

  String text(PostActivity a) => switch (a.kind) {
    'reaction' => tr('memberi reaksi {0} pada unggahan Anda.', [
      postReactionEmoji(a.reaction ?? 'love'),
    ]),
    'comment' => tr('mengomentari: {0}', [a.body ?? '']),
    'reply' => tr('membalas komentar Anda: {0}', [a.body ?? '']),
    _ => tr('menyukai komentar Anda: {0}', [a.body ?? '']),
  };

  Widget row(PostActivity a) => ListTile(
    onTap: () => open(a),
    leading: InkWell(
      customBorder: const CircleBorder(),
      onTap: () => openOwner(context, widget.backend, a.actorId),
      child: ClipOval(
        child: PhotoBox(backend: widget.backend, path: a.actorAvatar, size: 42),
      ),
    ),
    title: DefaultTextStyle.merge(
      style: Theme.of(context).textTheme.bodyMedium,
      child: TaggedText(text(a), name: a.actorName, maxLines: 3),
    ),
    subtitle: Text(
      postAge(a.createdAt),
      style: const TextStyle(color: KumpawColors.inkSoft, fontSize: 12),
    ),
    trailing: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: 44,
        child: PostImage(posts: widget.posts, path: a.coverPath),
      ),
    ),
  );

  Widget heading(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Text(s, style: Theme.of(context).textTheme.titleMedium),
  );

  @override
  Widget build(BuildContext context) {
    final fresh = items.where((a) => a.isNew).toList();
    final old = items.where((a) => !a.isNew).toList();
    return Scaffold(
      appBar: AppBar(title: Text(tr('Aktivitas'))),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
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
                    'Belum ada aktivitas. Reaksi, komentar, dan balasan dari pengguna lain muncul di sini.',
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            if (fresh.isNotEmpty) heading(tr('Baru')),
            for (final a in fresh) row(a),
            if (old.isNotEmpty && fresh.isNotEmpty) heading(tr('Sebelumnya')),
            for (final a in old) row(a),
            if (more)
              TextButton(
                onPressed: loading ? null : () => load(next: true),
                child: Text(tr('Muat lagi')),
              ),
          ],
        ),
      ),
    );
  }
}
