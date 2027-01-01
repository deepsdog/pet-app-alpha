// "Anabul" tab: friends' feed, my profile grid, upload, post detail with
// likes, comments and reports (0.6.1).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../services/backend.dart';
import '../services/flash.dart';
import '../services/local_video.dart';
import '../services/pet_posts.dart';
import '../services/social.dart';
import '../services/video_meta.dart';
import '../services/video_pick.dart';
import '../theme.dart';
import '../wide_layout.dart';
import 'feed_preferences_screen.dart';
import 'feed_scroll.dart';
import 'flash_screens.dart';
import 'media_preview_screen.dart';
import 'paw.dart';
import 'profile_screens.dart';
import 'search_screen.dart';
import 'social_feed_screens.dart';
import 'social_screens.dart';
import '../l10n/language.dart';
import '../l10n/language_picker.dart';

/// Signed URLs for post media, reused for 50 minutes.
class PostUrlCache {
  static final _urls = <String, ({String url, DateTime until})>{};
  static Future<String?> get(PostsBackend posts, String? path) async {
    if (path == null) return null;
    final hit = _urls[path];
    if (hit != null && hit.until.isAfter(DateTime.now())) return hit.url;
    final url = await posts.postMediaUrl(path);
    if (url != null) {
      _urls[path] = (
        url: url,
        until: DateTime.now().add(const Duration(minutes: 50)),
      );
    }
    return url;
  }

  static void forget(Iterable<String?> paths) {
    for (final p in paths) {
      _urls.remove(p);
    }
  }
}

/// Square image from the pet-posts bucket (photo, or video cover).
class PostImage extends StatefulWidget {
  final PostsBackend posts;
  final String? path;
  final BoxFit fit;
  const PostImage({
    super.key,
    required this.posts,
    required this.path,
    this.fit = BoxFit.cover,
  });
  @override
  State<PostImage> createState() => _PostImageState();
}

class _PostImageState extends State<PostImage> {
  late Future<String?> url;
  @override
  void initState() {
    super.initState();
    url = PostUrlCache.get(widget.posts, widget.path);
  }

  @override
  void didUpdateWidget(PostImage old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      url = PostUrlCache.get(widget.posts, widget.path);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: url,
    builder: (context, snap) => snap.data == null
        ? const ColoredBox(
            color: KumpawColors.mint,
            child: Center(
              child: Icon(Icons.pets, color: KumpawColors.tealDark),
            ),
          )
        : Image.network(
            snap.data!,
            fit: widget.fit,
            gaplessPlayback: true,
            semanticLabel: tr('Foto hewan peliharaan'),
            errorBuilder: (_, _, _) => const ColoredBox(
              color: KumpawColors.mint,
              child: Center(child: Icon(Icons.broken_image_outlined)),
            ),
          ),
  );
}

/// Grid tile: photo, or video cover with a play badge.
class PostTile extends StatelessWidget {
  final PostsBackend posts;
  final PetPost post;
  final VoidCallback onTap;

  /// Double tap = Tos kaki, in the feed.
  final VoidCallback? onDoubleTap;

  /// Globe on public posts; off where it says nothing new (feed, Jelajah).
  final bool showPublic;
  const PostTile({
    super.key,
    required this.posts,
    required this.post,
    required this.onTap,
    this.onDoubleTap,
    this.showPublic = true,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tr('{0} {1}, {2} suka', [
      post.isVideo ? 'Video' : tr('Foto'),
      post.petName,
      post.likeCount,
    ]),
    child: InkWell(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!post.isVideo || post.thumbPath != null)
            PostImage(
              posts: posts,
              path: post.isVideo ? post.thumbPath : post.mediaPath,
            )
          else
            ColoredBox(
              color: KumpawColors.peach,
              child: Center(
                child: Text(
                  post.petName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          if (showPublic && post.isPublic)
            const Positioned(
              left: 4,
              top: 4,
              child: _Badge(icon: Icons.public_rounded, text: ''),
            ),
          if (post.isVideo)
            Positioned(
              right: 4,
              top: 4,
              child: _Badge(
                icon: Icons.play_arrow_rounded,
                text: durationLabel(post.durationS),
              ),
            ),
          if (post.hidden)
            ColoredBox(
              color: Color(0xaa000000),
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(4),
                  child: Text(
                    tr('Disembunyikan\n(ditinjau)'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _Badge extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Badge({required this.icon, required this.text});
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xb3000000),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 16),
          if (text.isNotEmpty)
            Text(
              text,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
        ],
      ),
    ),
  );
}

/// 3-column grid that sits inside a scrolling list.
class PostGrid extends StatelessWidget {
  final PostsBackend posts;
  final List<PetPost> items;
  final void Function(PetPost) onOpen;
  const PostGrid({
    super.key,
    required this.posts,
    required this.items,
    required this.onOpen,
  });
  @override
  Widget build(BuildContext context) => GridView.builder(
    key: const ValueKey('post-grid'),
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    itemCount: items.length,
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      mainAxisSpacing: 2,
      crossAxisSpacing: 2,
    ),
    itemBuilder: (_, i) =>
        PostTile(posts: posts, post: items[i], onTap: () => onOpen(items[i])),
  );
}

class _Stat extends StatelessWidget {
  final int value;
  final String label;
  const _Stat(this.value, this.label);
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text('$value', style: Theme.of(context).textTheme.titleLarge),
      Text(label),
    ],
  );
}

/// Stats + grid of one owner's posts, with "Muat lagi". Used on my own
/// profile and on other owners' profiles.
class ProfilePostsSection extends StatefulWidget {
  final PostsBackend posts;
  final Backend backend;
  final String ownerId;

  /// Grid filters (0.6.5): one pet ("sorotan" circle) and/or 'video'.
  final String? petId, kind;

  /// false when the profile header already shows the numbers.
  final bool showStats;
  const ProfilePostsSection({
    super.key,
    required this.posts,
    required this.backend,
    required this.ownerId,
    this.petId,
    this.kind,
    this.showStats = true,
  });
  @override
  State<ProfilePostsSection> createState() => ProfilePostsSectionState();
}

class ProfilePostsSectionState extends State<ProfilePostsSection> {
  List<PetPost> items = [];
  PostStats stats = const PostStats();
  bool loading = true, more = false;
  String status = '';

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void didUpdateWidget(ProfilePostsSection old) {
    super.didUpdateWidget(old);
    if (old.petId != widget.petId ||
        old.kind != widget.kind ||
        old.ownerId != widget.ownerId) {
      reload();
    }
  }

  Future<List<PetPost>> _page({DateTime? before}) => widget.posts.profilePosts(
    widget.ownerId,
    before: before,
    petId: widget.petId,
    kind: widget.kind,
  );

  Future<void> reload() async {
    setState(() => loading = true);
    try {
      final r = await Future.wait([
        _page(),
        if (widget.showStats) widget.posts.postStats(widget.ownerId),
      ]);
      if (!mounted) return;
      setState(() {
        items = r[0] as List<PetPost>;
        if (widget.showStats) stats = r[1] as PostStats;
        more = items.length >= 30;
        status = '';
      });
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> loadMore() async {
    if (items.isEmpty) return;
    setState(() => loading = true);
    try {
      final next = await _page(before: items.last.createdAt);
      if (!mounted) return;
      setState(() {
        items = [...items, ...next];
        more = next.length >= 30;
      });
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> open(PetPost p) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PostDetailScreen(
          posts: widget.posts,
          backend: widget.backend,
          post: p,
        ),
      ),
    );
    await reload();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.showStats) ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _Stat(stats.posts, tr('Unggahan')),
            _Stat(stats.likes, tr('Reaksi')),
            if (stats.friends != null) _Stat(stats.friends!, tr('Teman')),
          ],
        ),
        const SizedBox(height: 12),
      ],
      if (loading) const LinearProgressIndicator(),
      if (status.isNotEmpty) Text(status),
      if (!loading && items.isEmpty && status.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Column(
            children: [
              Icon(
                widget.kind == 'video'
                    ? Icons.videocam_outlined
                    : Icons.photo_camera_outlined,
                size: 40,
                color: KumpawColors.inkSoft,
              ),
              const SizedBox(height: 8),
              Text(
                widget.kind == 'video'
                    ? tr('Belum ada video anabul.')
                    : tr('Belum ada foto atau video anabul.'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: KumpawColors.inkSoft),
              ),
            ],
          ),
        ),
      PostGrid(posts: widget.posts, items: items, onOpen: open),
      if (more)
        TextButton(
          onPressed: loading ? null : loadMore,
          child: Text(tr('Muat lagi')),
        ),
    ],
  );
}

/// Bottom-navigation tab "Anabul": Kabar (friends' posts) + Profil saya.
class PetPostsTab extends StatelessWidget {
  final Backend backend;
  final PostsBackend posts;
  final PhotoPicker photoPicker;
  final VideoPicker videoPicker;
  final FlashCamera flashCamera;
  const PetPostsTab({
    super.key,
    required this.backend,
    required this.posts,
    required this.photoPicker,
    this.videoPicker = pickVideo,
    this.flashCamera = takeFlashPhoto,
  });

  Future<void> create(BuildContext context) async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CreatePostScreen(
          backend: backend,
          posts: posts,
          photoPicker: photoPicker,
          videoPicker: videoPicker,
        ),
      ),
    );
    if (created == true && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Unggahan terbit'))));
      _refresh.value++;
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        centerTitle: false,
        title: Image.asset(
          'assets/branding/kumpaw_wordmark.png',
          height: 26,
          semanticLabel: 'Kumpaw',
        ),
        actions: [
          IconButton(
            key: const ValueKey('new-post'),
            tooltip: tr('Unggah'),
            onPressed: () => create(context),
            icon: const Icon(Icons.add_box_outlined),
          ),
          if (backend.search != null)
            IconButton(
              key: const ValueKey('open-search'),
              tooltip: tr('Cari'),
              onPressed: () => openSearch(context, backend, posts),
              icon: const Icon(Icons.search_rounded),
            ),
          ValueListenableBuilder<int>(
            valueListenable: _refresh,
            builder: (_, n, _) => ActivityButton(
              key: ValueKey('activity$n'),
              backend: backend,
              posts: posts,
            ),
          ),
          const LanguageButton(),
        ],
        bottom: TabBar(
          tabs: [
            Tab(text: tr('Kabar teman')),
            Tab(text: tr('Jelajah')),
            Tab(text: tr('Profil saya')),
          ],
        ),
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: _refresh,
        builder: (_, n, _) => TabBarView(
          children: [
            FeedView(
              key: ValueKey('feed$n'),
              backend: backend,
              posts: posts,
              flashCamera: flashCamera,
              onPreferences: () => _refresh.value++,
            ),
            ExploreView(
              key: ValueKey('explore$n'),
              backend: backend,
              posts: posts,
              onPreferences: () => _refresh.value++,
            ),
            MyProfileView(
              key: ValueKey('me$n'),
              backend: backend,
              posts: posts,
              picker: photoPicker,
            ),
          ],
        ),
      ),
    ),
  );

  static final _refresh = ValueNotifier<int>(0);
}

/// My own profile (0.6.5): see [ProfileView].
class MyProfileView extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;
  final PhotoPicker picker;
  const MyProfileView({
    super.key,
    required this.backend,
    required this.posts,
    this.picker = pickPhoto,
  });
  @override
  State<MyProfileView> createState() => _MyProfileViewState();
}

class _MyProfileViewState extends State<MyProfileView> {
  @override
  void initState() {
    super.initState();
    // Leftover files from cancelled uploads (best effort, silent).
    unawaited(widget.posts.cleanOrphanPostMedia().catchError((_) => 0));
  }

  @override
  Widget build(BuildContext context) => ProfileView(
    backend: widget.backend,
    ownerId: widget.posts.myId,
    picker: widget.picker,
  );
}

/// Friends' posts and mine, favourite animals first (migration 029).
class FeedView extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;
  final FlashCamera flashCamera;

  /// The favourite animals changed (null = only this list reloads).
  final VoidCallback? onPreferences;
  const FeedView({
    super.key,
    required this.backend,
    required this.posts,
    this.flashCamera = takeFlashPhoto,
    this.onPreferences,
  });
  @override
  State<FeedView> createState() => _FeedViewState();
}

class _FeedViewState extends State<FeedView> {
  List<PetPost> items = [];

  /// Public posts of others, shown after the last friends' post.
  List<PetPost> suggested = [];

  /// Suggestions that are not shown (my own posts, or already in the feed).
  final skipped = <PetPost>[];
  bool loading = true, more = false, moreSuggested = false;
  String status = '';

  late final views = PostViewLog(widget.posts);
  late final Timer watch;
  final cards = <String, GlobalKey>{};
  final area = GlobalKey();

  @override
  void initState() {
    super.initState();
    watch = Timer.periodic(const Duration(seconds: 1), (_) => look());
    load();
  }

  @override
  void dispose() {
    watch.cancel();
    views.flush();
    super.dispose();
  }

  /// Once a second: which post is on screen? Counts only while this list is
  /// really visible (not behind another tab or page, app in front).
  void look() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        (state != null && state != AppLifecycleState.resumed) ||
        !Visibility.of(context) ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final list = area.currentContext?.findRenderObject() as RenderBox?;
    if (list == null || !list.hasSize) return;
    final height = list.size.height;
    PetPost? best;
    var most = 0.0;
    for (final p in [...items, ...suggested]) {
      final box = cards[p.id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: list).dy;
      final bottom = top + box.size.height;
      final visible =
          (bottom < height ? bottom : height) - (top > 0 ? top : 0.0);
      // At least half of the card, or half of the screen, and more than any
      // other post.
      if (visible > most &&
          (visible >= box.size.height / 2 || visible >= height / 2)) {
        most = visible;
        best = p;
      }
    }
    if (best != null && best.ownerId != widget.posts.myId) {
      views.add(best.id, 1);
    }
  }

  Future<void> load({bool next = false}) async {
    setState(() => loading = true);
    try {
      if (!next) await views.flush();
      var shown = next ? items : const <PetPost>[];
      var extra = next ? suggested : const <PetPost>[];
      var friendsLeft = !next || more, othersLeft = !next || moreSuggested;
      if (!next) skipped.clear();
      if (friendsLeft) {
        final rows = await widget.posts.feed(loaded: shown);
        final ids = {for (final p in shown) p.id};
        shown = [...shown, ...rows.where((p) => ids.add(p.id))];
        friendsLeft = rows.length >= 20;
      }
      if (!friendsLeft && othersLeft) {
        try {
          final known = [...shown, ...extra, ...skipped];
          final rows = await widget.posts.explore(loaded: known);
          final ids = {for (final p in known) p.id};
          final fresh = rows.where((p) => ids.add(p.id)).toList();
          final mine = fresh.where((p) => p.ownerId == widget.posts.myId);
          skipped.addAll(mine);
          extra = [
            ...extra,
            ...fresh.where((p) => p.ownerId != widget.posts.myId),
          ];
          othersLeft = rows.length >= 20 && fresh.isNotEmpty;
        } catch (_) {
          othersLeft = false; // the friends' feed itself is fine
        }
      }
      if (!mounted) return;
      setState(() {
        items = shown;
        suggested = extra;
        more = friendsLeft;
        moreSuggested = othersLeft;
        status = '';
      });
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void replace(PetPost p) {
    List<PetPost> swap(List<PetPost> l) => [
      for (final x in l) x.id == p.id ? p : x,
    ];
    setState(() {
      items = swap(items);
      suggested = swap(suggested);
    });
  }

  /// Opens a post; the feed keeps its place and only that post is updated.
  Future<void> open(PetPost p) async {
    final time = Stopwatch()..start();
    await openPost(context, widget.backend, widget.posts, p);
    if (p.ownerId != widget.posts.myId) views.add(p.id, time.elapsed.inSeconds);
    final now = await refreshPost(widget.posts, p);
    if (!mounted) return;
    if (now != null) return replace(now);
    setState(() {
      items = items.where((x) => x.id != p.id).toList();
      suggested = suggested.where((x) => x.id != p.id).toList();
    });
  }

  final flashRow = GlobalKey<FlashRowState>();

  Widget card(PetPost p) => KeyedSubtree(
    key: cards[p.id] ??= GlobalKey(),
    child: PostCard(
      key: ValueKey(p.id),
      backend: widget.backend,
      posts: widget.posts,
      post: p,
      onChanged: replace,
      onOpen: () => open(p),
      onDeleted: removed,
    ),
  );

  /// My own post was deleted from its card (shortcut in the feed).
  void removed(PetPost p) => setState(() {
    items = items.where((x) => x.id != p.id).toList();
    suggested = suggested.where((x) => x.id != p.id).toList();
  });

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async {
      await Future.wait([
        load(),
        if (flashRow.currentState != null) flashRow.currentState!.reload(),
      ]);
    },
    child: LoadMoreOnScroll(
      // After an error only the button tries again.
      enabled: (more || moreSuggested) && !loading && status.isEmpty,
      onLoad: () => load(next: true),
      child: ListView(
        key: area,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          // Flash circles above the friends' feed (not in Jelajah).
          if (widget.backend.flash != null)
            FlashRow(
              key: flashRow,
              backend: widget.backend,
              flash: widget.backend.flash!,
              camera: widget.flashCamera,
            ),
          FeedPreferenceBar(
            posts: widget.posts,
            onChanged: widget.onPreferences ?? load,
          ),
          if (loading && items.isEmpty) const LinearProgressIndicator(),
          if (status.isNotEmpty)
            Padding(padding: const EdgeInsets.all(16), child: Text(status)),
          if (!loading && items.isEmpty && status.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                tr(
                  'Belum ada kabar. Unggah foto atau video anabul Anda, atau tambah teman di tab Teman untuk melihat anabul mereka di sini.',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          for (final p in items) card(p),
          if (suggested.isNotEmpty)
            Padding(
              key: const ValueKey('suggested'),
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Disarankan untuk Anda'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    tr('Unggahan publik dari pengguna lain.'),
                    style: const TextStyle(color: KumpawColors.inkSoft),
                  ),
                ],
              ),
            ),
          for (final p in suggested) card(p),
          if (more || moreSuggested)
            loading
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: LinearProgressIndicator(),
                  )
                : TextButton(
                    onPressed: () => load(next: true),
                    child: Text(tr('Muat lagi')),
                  )
          else if (!loading && items.length + suggested.length > 3)
            const FeedEnd(),
        ],
      ),
    ),
  );
}

/// One post in the feed, edge to edge. Videos show their cover; they play
/// only after a tap (saves data and storage traffic). Double tap = Tos kaki.
class PostCard extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;
  final PetPost post;
  final void Function(PetPost) onChanged;
  final VoidCallback onOpen;

  /// My own post was deleted with the shortcut on the card.
  final void Function(PetPost)? onDeleted;
  const PostCard({
    super.key,
    required this.backend,
    required this.posts,
    required this.post,
    required this.onChanged,
    required this.onOpen,
    this.onDeleted,
  });
  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  final actions = GlobalKey<_PostActionsState>();
  bool deleting = false;

  bool get mine => widget.post.ownerId == widget.posts.myId;

  /// Shortcut for the owner: delete straight from the feed, after the same
  /// question as on the post page.
  Future<void> delete() async {
    final post = widget.post;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Hapus unggahan?')),
        content: Text(tr('Foto/video, suka dan komentarnya dihapus permanen.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            key: const ValueKey('confirm-delete'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Hapus')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => deleting = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await widget.posts.deletePost(post.id);
      PostUrlCache.forget([post.mediaPath, post.thumbPath]);
      widget.onDeleted?.call(post);
      messenger?.showSnackBar(SnackBar(content: Text(tr('Unggahan dihapus.'))));
    } catch (e) {
      if (mounted) setState(() => deleting = false);
      messenger?.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    const soft = TextStyle(color: KumpawColors.inkSoft);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PostHeader(
            backend: widget.backend,
            post: post,
            menu: mine && widget.onDeleted != null
                ? deleting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : PopupMenuButton<String>(
                          key: ValueKey('post-menu-${post.id}'),
                          tooltip: tr('Pilihan unggahan'),
                          icon: const Icon(Icons.more_vert_rounded, size: 20),
                          onSelected: (v) {
                            if (v == 'delete') delete();
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(tr('Hapus unggahan')),
                            ),
                          ],
                        )
                : null,
          ),
          AspectRatio(
            aspectRatio: 1,
            child: LikeBurst(
              onLike: () => actions.currentState?.pawFive(),
              builder: (like) => PostTile(
                posts: widget.posts,
                post: post,
                onTap: widget.onOpen,
                onDoubleTap: like,
                showPublic: false,
              ),
            ),
          ),
          _PostActions(
            key: actions,
            posts: widget.posts,
            post: post,
            onChanged: widget.onChanged,
            onComments: widget.onOpen,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (post.caption != null)
                  InkWell(
                    onTap: widget.onOpen,
                    child: TaggedText(
                      post.caption!,
                      name: post.ownerName,
                      maxLines: 3,
                      onTag: (t) =>
                          openTag(context, widget.backend, widget.posts, t),
                    ),
                  ),
                if (post.commentCount > 1)
                  InkWell(
                    onTap: widget.onOpen,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        tr('Lihat semua {0} komentar', [post.commentCount]),
                        style: soft,
                      ),
                    ),
                  ),
                if (post.previewBody != null)
                  InkWell(
                    onTap: widget.onOpen,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: TaggedText(
                        post.previewBody!,
                        name: post.previewAuthor,
                        maxLines: 1,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows a paw that pops over the photo after a double tap.
class LikeBurst extends StatefulWidget {
  final VoidCallback onLike;
  final Widget Function(VoidCallback like) builder;
  const LikeBurst({super.key, required this.onLike, required this.builder});
  @override
  State<LikeBurst> createState() => _LikeBurstState();
}

class _LikeBurstState extends State<LikeBurst>
    with SingleTickerProviderStateMixin {
  late final pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  late final scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: .4,
        end: 1.15,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 35,
    ),
    TweenSequenceItem(tween: Tween(begin: 1.15, end: 1.0), weight: 15),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 50),
  ]).animate(pop);

  @override
  void dispose() {
    pop.dispose();
    super.dispose();
  }

  void like() {
    widget.onLike();
    pop.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.builder(like),
      IgnorePointer(
        child: AnimatedBuilder(
          animation: pop,
          builder: (_, _) => pop.isDismissed || pop.isCompleted
              ? const SizedBox.shrink()
              : Opacity(
                  opacity: pop.value < .7 ? 1 : (1 - pop.value) / .3,
                  child: Transform.scale(
                    scale: scale.value,
                    child: const Center(
                      child: PawIcon(
                        filled: true,
                        shadow: true,
                        size: 120,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
        ),
      ),
    ],
  );
}

class _PostHeader extends StatelessWidget {
  final Backend backend;
  final PetPost post;

  /// Owner's menu (delete shortcut), shown after the visibility icon.
  final Widget? menu;
  const _PostHeader({required this.backend, required this.post, this.menu});
  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
    horizontalTitleGap: 10,
    onTap: () => openOwner(context, backend, post.ownerId),
    leading: ClipOval(
      child: PhotoBox(backend: backend, path: post.ownerAvatar, size: 36),
    ),
    title: Text(
      post.ownerName,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
    ),
    subtitle: Text(
      [
        if (post.petId != null) post.petName,
        postAge(post.createdAt),
      ].join(' • '),
      style: const TextStyle(fontSize: 12, color: KumpawColors.inkSoft),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          post.isPublic ? Icons.public_rounded : Icons.people_alt_outlined,
          size: 18,
          color: KumpawColors.inkSoft,
          semanticLabel: post.isPublic ? tr('Publik') : tr('Hanya teman'),
        ),
        if (menu != null) menu!,
      ],
    ),
  );
}

class _PostActions extends StatefulWidget {
  final PostsBackend posts;
  final PetPost post;
  final void Function(PetPost) onChanged;
  final VoidCallback? onComments;
  const _PostActions({
    super.key,
    required this.posts,
    required this.post,
    required this.onChanged,
    this.onComments,
  });
  @override
  State<_PostActions> createState() => _PostActionsState();
}

class _PostActionsState extends State<_PostActions> {
  bool busy = false;

  /// Sends my reaction (null = remove) and updates the post locally.
  Future<void> react(String? code) async {
    final p = widget.post;
    if (busy || code == p.currentReaction) return;
    setState(() => busy = true);
    try {
      final now = await widget.posts.reactPost(p.id, code);
      widget.onChanged(p.withReaction(now));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Double tap on the photo: adds Tos kaki, never removes or changes mine.
  Future<void> pawFive() async {
    if (widget.post.currentReaction == null) await react('paw');
  }

  Future<void> toggleSave() async {
    final p = widget.post;
    if (busy) return;
    setState(() => busy = true);
    final bar = ScaffoldMessenger.of(context);
    try {
      final now = await widget.posts.togglePostSave(p.id);
      widget.onChanged(p.copyWith(saved: now));
      bar
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              now
                  ? tr('Disimpan di profil Anda. Hanya Anda yang melihatnya.')
                  : tr('Dihapus dari simpanan.'),
            ),
          ),
        );
    } catch (e) {
      bar.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pick() async {
    final current = widget.post.currentReaction;
    final code = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => ReactionPicker(current: current),
    );
    if (code == null) return; // closed
    await react(code.isEmpty ? null : code);
  }

  Future<void> showReactors() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ReactorsSheet(posts: widget.posts, post: widget.post),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    final mine = p.currentReaction;
    final top = p.topReactions.take(3).toList();
    final isOwner = p.ownerId == widget.posts.myId;
    return Row(
      children: [
        Semantics(
          button: true,
          label: mine == null
              ? tr('Tos kaki')
              : tr('Batalkan reaksi {0}', [postReactionLabel(mine)]),
          child: InkResponse(
            key: ValueKey('like-${p.id}'),
            radius: 24,
            onTap: busy ? null : () => react(mine == null ? 'paw' : null),
            // Long-press opens all reactions, like other social apps.
            onLongPress: busy ? null : pick,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: ExcludeSemantics(
                  child: mine == null
                      ? const PawIcon()
                      : mine == 'paw'
                      ? const PawIcon(
                          filled: true,
                          color: KumpawColors.coralDeep,
                        )
                      : Text(
                          postReactionEmoji(mine),
                          style: const TextStyle(fontSize: 22),
                        ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          key: ValueKey('react-${p.id}'),
          tooltip: tr('Pilih reaksi'),
          onPressed: busy ? null : pick,
          icon: const Icon(Icons.add_reaction_outlined),
        ),
        Semantics(
          label: tr('{0} reaksi', ['${p.likeCount}']),
          button: isOwner,
          child: InkWell(
            key: ValueKey('reactions-${p.id}'),
            borderRadius: BorderRadius.circular(12),
            onTap: isOwner && p.likeCount > 0 ? showReactors : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Text(
                [
                  for (final e in top) postReactionEmoji(e.key),
                  '${p.likeCount}',
                ].join(' '),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: tr('Komentar'),
          onPressed: widget.onComments,
          icon: const Icon(Icons.mode_comment_outlined),
        ),
        Text('${p.commentCount}'),
        const Spacer(),
        if (p.saved != null)
          IconButton(
            key: ValueKey('save-${p.id}'),
            tooltip: p.saved!
                ? tr('Hapus dari simpanan')
                : tr('Simpan unggahan'),
            onPressed: busy ? null : toggleSave,
            icon: Icon(
              p.saved! ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            ),
          ),
      ],
    );
  }
}

/// Bottom sheet with the six reactions. Returns the chosen code, '' to
/// remove my reaction, or null when closed.
class ReactionPicker extends StatelessWidget {
  final String? current;
  const ReactionPicker({super.key, this.current});

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr('Pilih reaksi'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in postReactions)
                Semantics(
                  selected: r.$1 == current,
                  button: true,
                  label: postReactionLabel(r.$1),
                  child: InkWell(
                    key: ValueKey('reaction-${r.$1}'),
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.pop(context, r.$1),
                    child: Container(
                      width: 88,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: r.$1 == current
                            ? KumpawColors.labelBg
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: r.$1 == current
                              ? KumpawColors.coralDeep
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: Column(
                        children: [
                          ExcludeSemantics(
                            child: Text(
                              r.$2,
                              style: const TextStyle(fontSize: 32),
                            ),
                          ),
                          const SizedBox(height: 4),
                          ExcludeSemantics(
                            child: Text(
                              postReactionLabel(r.$1),
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (current != null)
            TextButton(
              key: const ValueKey('reaction-remove'),
              onPressed: () => Navigator.pop(context, ''),
              child: Text(tr('Hapus reaksi saya')),
            ),
        ],
      ),
    ),
  );
}

/// Owner only: who reacted with what.
class ReactorsSheet extends StatelessWidget {
  final PostsBackend posts;
  final PetPost post;
  const ReactorsSheet({super.key, required this.posts, required this.post});

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FractionallySizedBox(
      heightFactor: 0.6,
      child: FutureBuilder<List<PostReactor>>(
        future: posts.postReactors(post.id),
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text(friendlyError(snap.error!)));
          }
          final rows = snap.data;
          if (rows == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.all(8),
            children: [
              ListTile(
                title: Text(
                  tr('Reaksi ({0})', ['${rows.length}']),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              for (final r in rows)
                ListTile(
                  leading: Text(
                    postReactionEmoji(r.reaction),
                    style: const TextStyle(fontSize: 26),
                  ),
                  title: Text(r.displayName),
                  subtitle: Text(postReactionLabel(r.reaction)),
                ),
            ],
          );
        },
      ),
    ),
  );
}

/// Plays a video from the pet-posts bucket; tap to play/pause; loops.
class PostVideo extends StatefulWidget {
  final PostsBackend posts;
  final PetPost post;
  const PostVideo({super.key, required this.posts, required this.post});
  @override
  State<PostVideo> createState() => _PostVideoState();
}

class _PostVideoState extends State<PostVideo> {
  VideoPlayerController? c;
  String? error;

  @override
  void initState() {
    super.initState();
    start();
  }

  Future<void> start() async {
    final url = await PostUrlCache.get(widget.posts, widget.post.mediaPath);
    if (!mounted) return;
    if (url == null) {
      setState(() => error = tr('Video tidak tersedia'));
      return;
    }
    final ctrl = VideoPlayerController.networkUrl(Uri.parse(url));
    try {
      await ctrl.initialize();
      await ctrl.setLooping(true);
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() => c = ctrl);
    } catch (_) {
      await ctrl.dispose();
      if (mounted) {
        setState(
          () => error = tr('Video tidak bisa diputar di perangkat ini.'),
        );
      }
    }
  }

  @override
  void dispose() {
    c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = c;
    if (ctrl == null) {
      return AspectRatio(
        aspectRatio: 1,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.post.thumbPath != null)
              PostImage(posts: widget.posts, path: widget.post.thumbPath),
            Center(
              child: error == null
                  ? const CircularProgressIndicator()
                  : Text(error!, textAlign: TextAlign.center),
            ),
          ],
        ),
      );
    }
    // Upright videos in the wide layout would be taller than the screen.
    return isWide(context)
        ? ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .7,
            ),
            child: Center(child: VideoSurface(ctrl)),
          )
        : VideoSurface(ctrl);
  }
}

/// One post: media, likes, caption, comments; owner can edit/delete,
/// others can report or block.
class PostDetailScreen extends StatefulWidget {
  final PostsBackend posts;
  final Backend backend;
  final PetPost post;
  const PostDetailScreen({
    super.key,
    required this.posts,
    required this.backend,
    required this.post,
  });
  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  late PetPost post = widget.post;
  List<PostComment> comments = [];
  final comment = TextEditingController();
  bool busy = false;
  String status = '';
  PostComment? replyTo;
  final commentFocus = FocusNode();
  final actions = GlobalKey<_PostActionsState>();
  bool get mine => post.ownerId == widget.posts.myId;

  @override
  void initState() {
    super.initState();
    loadComments();
  }

  @override
  void dispose() {
    comment.dispose();
    commentFocus.dispose();
    super.dispose();
  }

  Future<void> guard(Future<void> Function() f) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> loadComments() => guard(() async {
    final rows = await widget.posts.postComments(post.id);
    if (mounted) {
      setState(() {
        comments = rows;
        post = post.copyWith(commentCount: rows.length);
      });
    }
  });

  Future<void> send() async {
    final err = validateText(comment.text, maxComment, required: true);
    if (err != null) {
      setState(() => status = err);
      return;
    }
    await guard(() async {
      await widget.posts.addPostComment(
        post.id,
        comment.text,
        parentId: replyTo?.id,
      );
      comment.clear();
      replyTo = null;
      status = '';
    });
    await loadComments();
  }

  void startReply(PostComment c) {
    setState(() => replyTo = c);
    commentFocus.requestFocus();
  }

  Future<void> likeComment(PostComment c) async {
    await guard(() => widget.posts.toggleCommentLike(c.id));
    await loadComments();
  }

  Future<void> deleteComment(PostComment c) async {
    if (replyTo?.id == c.id) replyTo = null;
    await guard(() => widget.posts.deletePostComment(c.id));
    await loadComments();
  }

  /// Top-level comments, each followed by its replies.
  List<PostComment> get threads {
    final roots = {
      for (final c in comments)
        if (c.parentId == null) c.id,
    };
    return [
      for (final c in comments)
        if (!roots.contains(c.parentId)) ...[
          c,
          ...comments.where((r) => r.parentId == c.id),
        ],
    ];
  }

  Widget commentRow(PostComment c) {
    const soft = TextStyle(
      color: KumpawColors.inkSoft,
      fontSize: 12,
      fontWeight: FontWeight.w700,
    );
    final small = TextButton.styleFrom(
      foregroundColor: KumpawColors.inkSoft,
      textStyle: soft.copyWith(fontFamily: 'Nunito'),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(48, 36),
    );
    return Padding(
      key: ValueKey('comment-${c.id}'),
      padding: EdgeInsets.fromLTRB(c.parentId == null ? 14 : 56, 8, 4, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => openOwner(context, widget.backend, c.authorId),
            child: ClipOval(
              child: PhotoBox(
                backend: widget.backend,
                path: c.authorAvatar,
                size: c.parentId == null ? 34 : 26,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TaggedText(c.body, name: c.authorName),
                // Wraps: a date of an earlier year is longer.
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(postAge(c.createdAt), style: soft),
                    if (c.likeCount > 0) ...[
                      const SizedBox(width: 12),
                      Text(tr('{0} suka', [c.likeCount]), style: soft),
                    ],
                    const SizedBox(width: 4),
                    TextButton(
                      key: ValueKey('reply-${c.id}'),
                      style: small,
                      onPressed: busy ? null : () => startReply(c),
                      child: Text(tr('Balas')),
                    ),
                    if (c.canDelete)
                      IconButton(
                        tooltip: tr('Hapus komentar'),
                        iconSize: 18,
                        color: KumpawColors.inkSoft,
                        icon: const Icon(Icons.delete_outline),
                        onPressed: busy ? null : () => deleteComment(c),
                      ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            key: ValueKey('like-comment-${c.id}'),
            tooltip: c.likedByMe
                ? tr('Batal suka komentar')
                : tr('Suka komentar'),
            iconSize: 18,
            color: c.likedByMe ? KumpawColors.coralDeep : KumpawColors.inkSoft,
            icon: PawIcon(filled: c.likedByMe),
            onPressed: busy ? null : () => likeComment(c),
          ),
        ],
      ),
    );
  }

  Future<void> editCaption() async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(
        title: tr('Ubah keterangan'),
        initial: post.caption ?? '',
        max: maxCaption,
      ),
    );
    if (text == null) return;
    await guard(() async {
      await widget.posts.updatePost(post.id, text);
      setState(
        () => post = post.copyWith(
          caption: text.trim().isEmpty ? null : text.trim(),
        ),
      );
    });
  }

  Future<void> toggleVisibility() => guard(() async {
    final next = post.isPublic ? 'friends' : 'public';
    await widget.posts.updatePost(
      post.id,
      post.caption ?? '',
      visibility: next,
    );
    setState(() {
      post = post.copyWith(visibility: next);
      status = next == 'public'
          ? tr('Unggahan kini Publik: terlihat oleh semua pengguna Kumpaw.')
          : tr('Unggahan kini hanya untuk teman.');
    });
  });

  Future<void> delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Hapus unggahan?')),
        content: Text(tr('Foto/video, suka dan komentarnya dihapus permanen.')),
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
    await guard(() async {
      await widget.posts.deletePost(post.id);
      PostUrlCache.forget([post.mediaPath, post.thumbPath]);
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> report() async {
    final r = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const ReportPostDialog(),
    );
    if (r == null) return;
    await guard(() async {
      await widget.posts.reportPost(post.id, r.$1, r.$2);
      if (mounted) {
        setState(
          () => status = tr(
            'Laporan terkirim. Terima kasih, tim Kumpaw akan meninjaunya.',
          ),
        );
      }
    });
  }

  Future<void> block() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Blokir {0}?', [post.ownerName])),
        content: Text(
          tr('Anda tidak akan saling melihat profil, unggahan dan pesan.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Blokir')),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await guard(() async {
      await widget.backend.block(post.ownerId);
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(post.petName),
      actions: [
        PopupMenuButton<String>(
          key: const ValueKey('post-menu'),
          tooltip: 'Menu',
          onSelected: (v) => switch (v) {
            'edit' => editCaption(),
            'visibility' => toggleVisibility(),
            'delete' => delete(),
            'report' => report(),
            _ => block(),
          },
          itemBuilder: (_) => mine
              ? [
                  PopupMenuItem(
                    value: 'edit',
                    child: Text(tr('Ubah keterangan')),
                  ),
                  PopupMenuItem(
                    value: 'visibility',
                    child: Text(
                      post.isPublic
                          ? tr('Jadikan hanya teman')
                          : tr('Jadikan publik'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(tr('Hapus unggahan')),
                  ),
                ]
              : [
                  PopupMenuItem(value: 'report', child: Text(tr('Laporkan'))),
                  PopupMenuItem(
                    value: 'block',
                    child: Text(tr('Blokir pemilik')),
                  ),
                ],
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: ListView(
              children: [
                _PostHeader(backend: widget.backend, post: post),
                if (post.hidden)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Text(
                      tr(
                        'Hanya Anda yang melihat unggahan ini. Fotonya masih diperiksa, tidak memperlihatkan hewan, atau unggahannya dilaporkan beberapa pengguna dan sedang ditinjau.',
                      ),
                      style: TextStyle(color: KumpawColors.labelText),
                    ),
                  ),
                if (post.isVideo)
                  PostVideo(posts: widget.posts, post: post)
                else
                  AspectRatio(
                    aspectRatio: 1,
                    child: LikeBurst(
                      onLike: () => actions.currentState?.pawFive(),
                      builder: (like) => GestureDetector(
                        onDoubleTap: like,
                        child: InteractiveViewer(
                          child: PostImage(
                            posts: widget.posts,
                            path: post.mediaPath,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                  ),
                _PostActions(
                  key: actions,
                  posts: widget.posts,
                  post: post,
                  onComments: commentFocus.requestFocus,
                  onChanged: (p) => setState(() => post = p),
                ),
                if (post.caption != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: TaggedText(
                      post.caption!,
                      name: post.ownerName,
                      onTag: (t) =>
                          openTag(context, widget.backend, widget.posts, t),
                    ),
                  ),
                if (busy) const LinearProgressIndicator(),
                if (status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(status),
                  ),
                const Divider(),
                for (final c in threads) commentRow(c),
                if (comments.isEmpty)
                  Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(tr('Belum ada komentar.')),
                  ),
              ],
            ),
          ),
          if (replyTo case final r?)
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('Membalas {0}', [r.authorName]),
                      style: const TextStyle(color: KumpawColors.inkSoft),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('cancel-reply'),
                    tooltip: tr('Batal membalas'),
                    iconSize: 20,
                    onPressed: () => setState(() => replyTo = null),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('comment-field'),
                    controller: comment,
                    focusNode: commentFocus,
                    maxLength: maxComment,
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                      hintText: tr('Tulis komentar…'),
                      counterText: '',
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Kirim komentar'),
                  onPressed: busy ? null : send,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Report reason chooser; returns (category, note).
class ReportPostDialog extends StatefulWidget {
  const ReportPostDialog({super.key});
  @override
  State<ReportPostDialog> createState() => _ReportPostDialogState();
}

class _ReportPostDialogState extends State<ReportPostDialog> {
  String? reason;
  final note = TextEditingController();
  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Laporkan unggahan')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Kenapa unggahan ini tidak pantas?')),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final r in postReportReasons)
                ChoiceChip(
                  key: ValueKey('reason-${r.$1}'),
                  label: Text(r.$2),
                  selected: reason == r.$1,
                  onSelected: (_) => setState(() => reason = r.$1),
                ),
            ],
          ),
          TextField(
            controller: note,
            maxLength: 500,
            decoration: InputDecoration(labelText: tr('Catatan (opsional)')),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Batal')),
      ),
      FilledButton(
        onPressed: reason == null
            ? null
            : () => Navigator.pop(context, (reason!, note.text)),
        child: Text(tr('Kirim laporan')),
      ),
    ],
  );
}

class _TextDialog extends StatefulWidget {
  final String title, initial;
  final int max;
  const _TextDialog({
    required this.title,
    required this.initial,
    required this.max,
  });
  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final c = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: c,
      maxLength: widget.max,
      maxLines: 4,
      minLines: 1,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Batal')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, c.text),
        child: Text(tr('Simpan')),
      ),
    ],
  );
}

/// Upload a photo or a video of one of my pets.
class CreatePostScreen extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;
  final PhotoPicker photoPicker;
  final VideoPicker videoPicker;
  final LocalVideoOpener openVideo;
  const CreatePostScreen({
    super.key,
    required this.backend,
    required this.posts,
    required this.photoPicker,
    this.videoPicker = pickVideo,
    this.openVideo = openLocalVideo,
  });
  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  List<Map<String, dynamic>>? pets;
  String? petId;
  PreparedMedia? media;
  bool public = false;
  final caption = TextEditingController();
  bool busy = false;
  String status = '';

  @override
  void initState() {
    super.initState();
    widget.backend
        .myPets()
        .then((rows) {
          if (!mounted) return;
          setState(() {
            pets = rows;
            if (rows.length == 1) petId = '${rows.first['id']}';
          });
        })
        .catchError((Object e) {
          if (mounted) setState(() => status = friendlyError(e));
        });
  }

  @override
  void dispose() {
    caption.dispose();
    super.dispose();
  }

  Future<void> guard(Future<void> Function() f) async {
    if (busy) return;
    setState(() {
      busy = true;
      status = '';
    });
    try {
      await f();
    } on PostMediaError catch (e) {
      if (mounted) setState(() => status = e.message);
    } on TooLongVideo catch (e) {
      if (mounted) {
        setState(
          () => status = tr(
            'Video {0} terlalu panjang. Maksimal {1} detik; potong dulu di galeri ponsel.',
            [durationLabel(e.seconds), maxVideoSeconds],
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choosePhoto() => guard(() async {
    final raw = await widget.photoPicker();
    if (raw == null) return;
    final m = preparePhotoPost(raw);
    setState(() => media = m);
  });

  Future<void> chooseVideo() => guard(() async {
    final v = await widget.videoPicker(
      onStatus: (s) {
        if (mounted) setState(() => status = s);
      },
      maxSeconds: maxVideoSeconds,
    );
    if (v == null) {
      setState(() => status = '');
      return;
    }
    final m = prepareVideoPost(v.bytes, thumb: v.thumb);
    setState(() {
      media = m;
      status = '';
    });
  });

  Future<void> publish() => guard(() async {
    final m = media;
    if (m == null) {
      setState(() => status = tr('Pilih foto atau video dulu.'));
      return;
    }
    final err = validateText(caption.text, maxCaption);
    if (err != null) {
      setState(() => status = err);
      return;
    }
    setState(() => status = tr('Mengunggah {0}…', [sizeLabel(m.bytes.length)]));
    await widget.posts.publishPost(
      petId: petId,
      media: m,
      caption: caption.text,
      public: public,
    );
    if (mounted) Navigator.of(context).pop(true);
  });

  void openPreview(PreparedMedia m) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MediaPreviewScreen(
          media: m,
          caption: caption.text,
          openVideo: widget.openVideo,
        ),
      ),
    );
  }

  Widget preview(PreparedMedia m) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: AspectRatio(
      aspectRatio: 1,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!m.isVideo)
            Image.memory(m.bytes, fit: BoxFit.cover)
          else if (m.thumb != null)
            Image.memory(m.thumb!, fit: BoxFit.cover)
          else
            const ColoredBox(color: KumpawColors.peach),
          if (m.isVideo)
            Positioned(
              top: 12,
              left: 12,
              child: _Badge(
                icon: Icons.videocam_rounded,
                text:
                    ' ${durationLabel(m.durationS)}  ${sizeLabel(m.bytes.length)}',
              ),
            ),
          // On the picture, so that Terbitkan does not move further down.
          Align(
            alignment: const Alignment(0, .9),
            child: FilledButton.icon(
              key: const ValueKey('preview-post'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: busy ? null : () => openPreview(m),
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
  Widget build(BuildContext context) {
    final list = pets;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Unggah foto/video anabul'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: KumpawColors.labelBg,
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  tr(
                    'Bagikan foto atau video apa saja; menandai hewan peliharaan tidak wajib. Kekerasan terhadap hewan dan konten tidak pantas akan disembunyikan dan dapat dihapus. Lokasi dan data kamera dihapus otomatis sebelum diunggah. Video maks. {0} detik dan 20 MB.',
                    [maxVideoSeconds],
                  ),
                  style: TextStyle(color: KumpawColors.labelText),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (media != null)
              preview(media!)
            else
              Container(
                key: const ValueKey('post-media-placeholder'),
                height: 160,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: KumpawColors.labelBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xfff2d6c6),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_a_photo_outlined,
                      color: KumpawColors.labelText,
                      size: 36,
                    ),
                    SizedBox(height: 8),
                    Text(
                      tr('Pilih foto atau video anabul Anda di bawah'),
                      style: TextStyle(color: KumpawColors.labelText),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('pick-photo'),
                  onPressed: busy ? null : choosePhoto,
                  icon: const Icon(Icons.photo_outlined),
                  label: Text(tr('Pilih foto')),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('pick-video'),
                  onPressed: busy ? null : chooseVideo,
                  icon: const Icon(Icons.videocam_outlined),
                  label: Text(tr('Pilih video')),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Optional: a post does not need a pet (migration 045).
            if (list != null && list.isNotEmpty)
              DropdownButton<String?>(
                key: const ValueKey('post-pet'),
                isExpanded: true,
                value: petId,
                items: [
                  DropdownMenuItem(child: Text(tr('Tanpa menandai hewan'))),
                  for (final p in list)
                    DropdownMenuItem(
                      value: '${p['id']}',
                      child: Text(
                        '${p['name']} (${speciesLabel('${p['species']}')})',
                      ),
                    ),
                ],
                onChanged: busy ? null : (v) => setState(() => petId = v),
              ),
            TextField(
              key: const ValueKey('post-caption'),
              controller: caption,
              maxLength: maxCaption,
              maxLines: 4,
              minLines: 1,
              decoration: InputDecoration(
                labelText: tr('Keterangan (opsional)'),
                helperText: tr(
                  'Tambahkan tagar agar mudah ditemukan, misalnya #kucinglucu',
                ),
                helperMaxLines: 2,
              ),
            ),
            SwitchListTile(
              key: const ValueKey('post-public'),
              contentPadding: EdgeInsets.zero,
              value: public,
              onChanged: busy ? null : (v) => setState(() => public = v),
              secondary: Icon(
                public ? Icons.public_rounded : Icons.people_alt_outlined,
              ),
              title: Text(tr('Publik')),
              subtitle: Text(
                public
                    ? tr('Terlihat oleh semua pengguna Kumpaw di tab Jelajah.')
                    : tr(
                        'Mati: hanya teman Anda (dan orang di sekitar ±100 m).',
                      ),
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(status),
              ),
            FilledButton.icon(
              key: const ValueKey('publish-post'),
              onPressed: busy ? null : publish,
              icon: const Icon(Icons.send_rounded),
              label: Text(tr('Terbitkan')),
            ),
          ],
        ),
      ),
    );
  }
}
