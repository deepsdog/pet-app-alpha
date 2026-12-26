// Helpers of the feed (migration 032): next page while scrolling, what I
// viewed, and the end of the list.
import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/pet_posts.dart';
import '../theme.dart';

/// Collects how long posts were on screen and reports them in batches.
/// Best effort: errors (offline, older server) never disturb the feed.
class PostViewLog {
  final PostsBackend posts;
  PostViewLog(this.posts);
  final _seconds = <String, int>{};
  int _ticks = 0;

  void add(String postId, int seconds) {
    if (seconds < 1) return;
    _seconds[postId] = (_seconds[postId] ?? 0) + seconds;
    if (++_ticks >= 20 || _seconds.length >= 40) flush();
  }

  /// Posts seen for less than two seconds were only scrolled past.
  Future<void> flush() async {
    _ticks = 0;
    final batch = {
      for (final e in _seconds.entries)
        if (e.value >= 2) e.key: e.value,
    };
    _seconds.clear();
    if (batch.isEmpty) return;
    try {
      await posts.recordViews(batch);
    } catch (_) {}
  }
}

/// The post as it is now, [p] itself when that is unknown (offline), or null
/// when it is gone.
Future<PetPost?> refreshPost(PostsBackend posts, PetPost p) async {
  try {
    return await posts.postById(p.id);
  } catch (e) {
    return '$e'.contains('Post not found') ? null : p;
  }
}

/// Calls [onLoad] when the list below is scrolled close to its end.
class LoadMoreOnScroll extends StatelessWidget {
  final bool enabled;
  final VoidCallback onLoad;
  final Widget child;
  const LoadMoreOnScroll({
    super.key,
    this.enabled = true,
    required this.onLoad,
    required this.child,
  });
  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          if (enabled &&
              n.depth == 0 &&
              n.metrics.axis == Axis.vertical &&
              n.metrics.extentAfter < 1200) {
            onLoad();
          }
          return false;
        },
        child: child,
      );
}

/// Honest end of the feed instead of repeating old posts.
class FeedEnd extends StatelessWidget {
  const FeedEnd({super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      children: [
        const Icon(Icons.pets_rounded, size: 32, color: KumpawColors.coral),
        const SizedBox(height: 8),
        Text(
          tr('Anda sudah melihat semuanya. Tarik ke bawah untuk kabar baru.'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: KumpawColors.inkSoft),
        ),
      ],
    ),
  );
}
