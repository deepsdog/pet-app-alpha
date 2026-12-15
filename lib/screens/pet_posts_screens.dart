// "Anabul" tab: friends' feed, my profile grid, upload, post detail with
// likes, comments and reports (0.6.1).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../services/backend.dart';
import '../services/flash.dart';
import '../services/community.dart' show chatTime;
import '../services/pet_posts.dart';
import '../services/social.dart';
import '../services/video_meta.dart';
import '../services/video_pick.dart';
import '../theme.dart';
import 'flash_screens.dart';
import 'profile_screens.dart';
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
  const PostTile({
    super.key,
    required this.posts,
    required this.post,
    required this.onTap,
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
          if (post.isPublic)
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
      mainAxisSpacing: 3,
      crossAxisSpacing: 3,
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

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        title: Text(tr('Anabul')),
        actions: const [LanguageButton()],
        bottom: TabBar(
          tabs: [
            Tab(text: tr('Kabar teman')),
            Tab(text: tr('Jelajah')),
            Tab(text: tr('Profil saya')),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null, // several tabs with buttons stay mounted (IndexedStack)
        key: const ValueKey('new-post'),
        onPressed: () async {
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
        },
        icon: const Icon(Icons.add_a_photo_outlined),
        label: Text(tr('Unggah')),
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
            ),
            FeedView(
              key: ValueKey('explore$n'),
              backend: backend,
              posts: posts,
              explore: true,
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

/// My own profile, Instagram style (0.6.5): see [ProfileView].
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

/// Friends' posts and mine, newest first.
class FeedView extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;

  /// true = "Jelajah" (public posts of everyone), false = friends + mine.
  final bool explore;
  final FlashCamera flashCamera;
  const FeedView({
    super.key,
    required this.backend,
    required this.posts,
    this.explore = false,
    this.flashCamera = takeFlashPhoto,
  });
  @override
  State<FeedView> createState() => _FeedViewState();
}

class _FeedViewState extends State<FeedView> {
  List<PetPost> items = [];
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
      final before = next && items.isNotEmpty ? items.last.createdAt : null;
      final rows = widget.explore
          ? await widget.posts.explore(before: before)
          : await widget.posts.feed(before: before);
      if (!mounted) return;
      setState(() {
        items = next ? [...items, ...rows] : rows;
        more = rows.length >= 20;
        status = '';
      });
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void replace(PetPost p) {
    setState(() => items = [for (final x in items) x.id == p.id ? p : x]);
  }

  final flashRow = GlobalKey<FlashRowState>();

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async {
      await Future.wait([
        load(),
        if (flashRow.currentState != null) flashRow.currentState!.reload(),
      ]);
    },
    child: ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        // Flash circles above the friends' feed (not in Jelajah).
        if (!widget.explore && widget.backend.flash != null)
          FlashRow(
            key: flashRow,
            backend: widget.backend,
            flash: widget.backend.flash!,
            camera: widget.flashCamera,
          ),
        if (loading) const LinearProgressIndicator(),
        if (status.isNotEmpty)
          Padding(padding: const EdgeInsets.all(16), child: Text(status)),
        if (!loading && items.isEmpty && status.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              widget.explore
                  ? tr(
                      'Belum ada unggahan publik. Saat mengunggah, nyalakan "Publik" agar semua pengguna Kumpaw bisa melihatnya.',
                    )
                  : tr(
                      'Belum ada kabar. Unggah foto atau video anabul Anda, atau tambah teman di tab Teman untuk melihat anabul mereka di sini.',
                    ),
              textAlign: TextAlign.center,
            ),
          ),
        for (final p in items)
          PostCard(
            key: ValueKey(p.id),
            backend: widget.backend,
            posts: widget.posts,
            post: p,
            onChanged: replace,
            onOpen: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PostDetailScreen(
                    posts: widget.posts,
                    backend: widget.backend,
                    post: p,
                  ),
                ),
              );
              await load();
            },
          ),
        if (more)
          TextButton(
            onPressed: loading ? null : () => load(next: true),
            child: Text(tr('Muat lagi')),
          ),
      ],
    ),
  );
}

/// One post in the feed. Videos show their cover; they play only after a
/// tap (saves data and storage traffic).
class PostCard extends StatelessWidget {
  final Backend backend;
  final PostsBackend posts;
  final PetPost post;
  final void Function(PetPost) onChanged;
  final VoidCallback onOpen;
  const PostCard({
    super.key,
    required this.backend,
    required this.posts,
    required this.post,
    required this.onChanged,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PostHeader(backend: backend, post: post),
        InkWell(
          onTap: onOpen,
          child: AspectRatio(
            aspectRatio: 1,
            child: PostTile(posts: posts, post: post, onTap: onOpen),
          ),
        ),
        _PostActions(
          posts: posts,
          post: post,
          onChanged: onChanged,
          onComments: onOpen,
        ),
        if (post.caption != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Text(post.caption!),
          ),
      ],
    ),
  );
}

class _PostHeader extends StatelessWidget {
  final Backend backend;
  final PetPost post;
  const _PostHeader({required this.backend, required this.post});
  @override
  Widget build(BuildContext context) => ListTile(
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OwnerProfileScreen(
          backend: backend,
          ownerId: post.ownerId,
          picker: pickPhoto,
        ),
      ),
    ),
    leading: ClipOval(
      child: PhotoBox(backend: backend, path: post.ownerAvatar, size: 40),
    ),
    title: Text(post.ownerName),
    subtitle: Text(
      '${post.petName} • ${chatTime(post.createdAt)} • '
      '${post.isPublic ? tr('Publik') : tr('Teman')}',
    ),
    trailing: Icon(
      post.isPublic ? Icons.public_rounded : Icons.people_alt_outlined,
      size: 20,
      semanticLabel: post.isPublic ? tr('Publik') : tr('Hanya teman'),
    ),
  );
}

class _PostActions extends StatefulWidget {
  final PostsBackend posts;
  final PetPost post;
  final void Function(PetPost) onChanged;
  final VoidCallback? onComments;
  const _PostActions({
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
              ? tr('Suka')
              : tr('Batalkan reaksi {0}', [postReactionLabel(mine)]),
          child: InkResponse(
            key: ValueKey('like-${p.id}'),
            radius: 24,
            onTap: busy ? null : () => react(mine == null ? 'love' : null),
            // Long-press opens all reactions, like other social apps.
            onLongPress: busy ? null : pick,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: ExcludeSemantics(
                  child: mine == null
                      ? const Icon(Icons.favorite_border_rounded)
                      : mine == 'love'
                      ? const Icon(
                          Icons.favorite_rounded,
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
    return AspectRatio(
      aspectRatio: ctrl.value.aspectRatio == 0 ? 1 : ctrl.value.aspectRatio,
      child: GestureDetector(
        onTap: () =>
            setState(() => ctrl.value.isPlaying ? ctrl.pause() : ctrl.play()),
        child: Stack(
          fit: StackFit.expand,
          children: [
            VideoPlayer(ctrl),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: ctrl,
              builder: (_, v, _) => v.isPlaying
                  ? const SizedBox.shrink()
                  : Center(
                      child: Icon(
                        Icons.play_circle_fill_rounded,
                        size: 72,
                        color: Colors.white,
                        semanticLabel: tr('Putar video'),
                      ),
                    ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: VideoProgressIndicator(ctrl, allowScrubbing: true),
            ),
          ],
        ),
      ),
    );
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
  bool get mine => post.ownerId == widget.posts.myId;

  @override
  void initState() {
    super.initState();
    loadComments();
  }

  @override
  void dispose() {
    comment.dispose();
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
      await widget.posts.addPostComment(post.id, comment.text);
      comment.clear();
      status = '';
    });
    await loadComments();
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
                        'Unggahan ini disembunyikan karena dilaporkan beberapa pengguna dan sedang ditinjau. Hanya Anda yang melihatnya.',
                      ),
                      style: TextStyle(color: KumpawColors.labelText),
                    ),
                  ),
                if (post.isVideo)
                  PostVideo(posts: widget.posts, post: post)
                else
                  AspectRatio(
                    aspectRatio: 1,
                    child: InteractiveViewer(
                      child: PostImage(
                        posts: widget.posts,
                        path: post.mediaPath,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                _PostActions(
                  posts: widget.posts,
                  post: post,
                  onChanged: (p) => setState(() => post = p),
                ),
                if (post.caption != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(post.caption!),
                  ),
                if (busy) const LinearProgressIndicator(),
                if (status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(status),
                  ),
                const Divider(),
                for (final c in comments)
                  ListTile(
                    leading: ClipOval(
                      child: PhotoBox(
                        backend: widget.backend,
                        path: c.authorAvatar,
                        size: 36,
                      ),
                    ),
                    title: Text(c.authorName),
                    subtitle: Text('${c.body}\n${chatTime(c.createdAt)}'),
                    isThreeLine: true,
                    trailing: c.canDelete
                        ? IconButton(
                            tooltip: tr('Hapus komentar'),
                            icon: const Icon(Icons.delete_outline),
                            onPressed: busy
                                ? null
                                : () async {
                                    await guard(
                                      () =>
                                          widget.posts.deletePostComment(c.id),
                                    );
                                    await loadComments();
                                  },
                          )
                        : null,
                  ),
                if (comments.isEmpty)
                  Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(tr('Belum ada komentar.')),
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
  const CreatePostScreen({
    super.key,
    required this.backend,
    required this.posts,
    required this.photoPicker,
    this.videoPicker = pickVideo,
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
    if (petId == null) {
      setState(
        () => status = tr('Pilih hewan peliharaan yang ada di foto/video.'),
      );
      return;
    }
    final err = validateText(caption.text, maxCaption);
    if (err != null) {
      setState(() => status = err);
      return;
    }
    setState(() => status = tr('Mengunggah {0}…', [sizeLabel(m.bytes.length)]));
    await widget.posts.publishPost(
      petId: petId!,
      media: m,
      caption: caption.text,
      public: public,
    );
    if (mounted) Navigator.of(context).pop(true);
  });

  Widget preview(PreparedMedia m) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: AspectRatio(
      aspectRatio: 1,
      child: m.isVideo
          ? Stack(
              fit: StackFit.expand,
              children: [
                if (m.thumb != null)
                  Image.memory(m.thumb!, fit: BoxFit.cover)
                else
                  const ColoredBox(color: KumpawColors.peach),
                Center(
                  child: _Badge(
                    icon: Icons.videocam_rounded,
                    text:
                        ' ${durationLabel(m.durationS)}  ${sizeLabel(m.bytes.length)}',
                  ),
                ),
              ],
            )
          : Image.memory(m.bytes, fit: BoxFit.cover),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final list = pets;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Unggah foto/video anabul'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: KumpawColors.labelBg,
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                tr(
                  'Khusus foto dan video hewan peliharaan. Unggahan yang bukan hewan peliharaan, berisi kekerasan terhadap hewan, atau konten tidak pantas akan disembunyikan dan dapat dihapus. Lokasi dan data kamera dihapus otomatis sebelum diunggah. Video maks. {0} detik dan 20 MB.',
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
                border: Border.all(color: const Color(0xfff2d6c6), width: 1.5),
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
          if (list == null)
            const LinearProgressIndicator()
          else if (list.isEmpty)
            Text(
              tr(
                'Tambahkan hewan peliharaan dulu di tab Beranda (bagian "Peliharaan saya"), lalu kembali ke sini.',
              ),
            )
          else
            DropdownButton<String>(
              key: const ValueKey('post-pet'),
              isExpanded: true,
              hint: Text(tr('Hewan di foto/video ini')),
              value: petId,
              items: [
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
            decoration: InputDecoration(labelText: tr('Keterangan (opsional)')),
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
                  : tr('Mati: hanya teman Anda (dan orang di sekitar ±100 m).'),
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
            onPressed: busy || list == null || list.isEmpty ? null : publish,
            icon: const Icon(Icons.send_rounded),
            label: Text(tr('Terbitkan')),
          ),
        ],
      ),
    );
  }
}
