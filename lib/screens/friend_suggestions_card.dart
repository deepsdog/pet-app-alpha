// "Mungkin cocok dengan Anda" on the friends page (migration 046).
import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/friend_suggestions.dart';
import '../services/pet_posts.dart';
import '../theme.dart';
import 'pet_posts_screens.dart' show PostImage;
import 'social_feed_screens.dart' show openOwner;
import 'social_screens.dart' show PhotoBox;

class FriendSuggestionsCard extends StatefulWidget {
  final Backend backend;
  final SuggestionsBackend suggestions;
  final VoidCallback? onRequested;
  const FriendSuggestionsCard({
    super.key,
    required this.backend,
    required this.suggestions,
    this.onRequested,
  });
  @override
  State<FriendSuggestionsCard> createState() => FriendSuggestionsCardState();
}

class FriendSuggestionsCardState extends State<FriendSuggestionsCard> {
  static const _short = 4;

  /// null = not loaded (or an older server): the card is not shown.
  List<FriendSuggestion>? rows;
  bool? showsMine;
  bool all = false;
  final asking = <String>{}, asked = <String>{};
  SuggestionsBackend get api => widget.suggestions;

  @override
  void initState() {
    super.initState();
    load();
  }

  /// Quiet: when it fails, the last answer stays.
  Future<void> load() async {
    try {
      final (list, mine) = await (api.suggestions(), api.showsMyPets()).wait;
      if (!mounted) return;
      setState(() {
        rows = list;
        showsMine = mine;
        asked.clear();
      });
    } catch (_) {}
  }

  void say(Object e) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> add(FriendSuggestion s) async {
    setState(() => asking.add(s.userId));
    try {
      await widget.backend.requestConnection(s.userId);
      if (mounted) setState(() => asked.add(s.userId));
      widget.onRequested?.call();
    } catch (e) {
      say(e);
    } finally {
      if (mounted) setState(() => asking.remove(s.userId));
    }
  }

  Future<void> setShowsMine(bool v) async {
    setState(() => showsMine = v);
    try {
      await api.setShowsMyPets(v);
    } catch (e) {
      if (mounted) setState(() => showsMine = !v);
      say(e);
    }
  }

  Widget picture(FriendSuggestion s) {
    final posts = widget.backend.posts;
    final pet = s.pets.firstOrNull;
    if (pet?.photoPath == null && pet?.coverPath != null && posts != null) {
      return SizedBox.square(
        dimension: 56,
        child: PostImage(posts: posts, path: pet!.coverPath),
      );
    }
    final path = pet?.photoPath ?? s.avatarPath;
    if (path != null) {
      return PhotoBox(backend: widget.backend, path: path, size: 56);
    }
    final species = pet?.species ?? s.likes.firstOrNull ?? 'Other';
    return Container(
      width: 56,
      height: 56,
      color: KumpawColors.butter,
      alignment: Alignment.center,
      child: ExcludeSemantics(
        child: Text(
          speciesEmoji(species),
          style: const TextStyle(fontSize: 26),
        ),
      ),
    );
  }

  String names(List<String> species) => species.map(speciesLabel).join(', ');

  Widget row(FriendSuggestion s) => InkWell(
    key: ValueKey('suggestion-${s.userId}'),
    borderRadius: BorderRadius.circular(12),
    onTap: () async {
      await openOwner(context, widget.backend, s.userId);
      // A request may have been sent there.
      if (mounted) {
        widget.onRequested?.call();
        await load();
      }
    },
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          ClipRRect(borderRadius: BorderRadius.circular(12), child: picture(s)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                if (s.pets.isNotEmpty)
                  Text(
                    s.pets
                        .map((p) => '${p.name} (${speciesLabel(p.species)})')
                        .join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                if (s.likes.isNotEmpty)
                  Text(
                    tr('Suka: {0}', [names(s.likes)]),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: KumpawColors.inkSoft),
                  ),
                if (s.shared.isNotEmpty)
                  Text(
                    tr('Cocok dengan Anda: {0}', [names(s.shared)]),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: KumpawColors.tealDark,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (asked.contains(s.userId))
            Chip(label: Text(tr('Menunggu')))
          else
            FilledButton(
              key: ValueKey('suggestion-add-${s.userId}'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: asking.contains(s.userId) ? null : () => add(s),
              child: Text(tr('Tambah')),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final list = rows;
    if (list == null) return const SizedBox.shrink();
    return Card(
      key: const ValueKey('friend-suggestions'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Saran teman'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            if (list.isEmpty)
              Text(
                tr(
                  'Belum ada saran. Pengguna yang punya unggahan publik akan muncul di sini.',
                ),
              ),
            for (final s in all ? list : list.take(_short)) row(s),
            if (!all && list.length > _short)
              TextButton(
                key: const ValueKey('suggestions-more'),
                onPressed: () => setState(() => all = true),
                child: Text(tr('Lihat semua')),
              ),
            const Divider(),
            SwitchListTile(
              key: const ValueKey('suggest-my-pets'),
              contentPadding: EdgeInsets.zero,
              value: showsMine ?? false,
              onChanged: setShowsMine,
              title: Text(tr('Tampilkan hewan saya di saran teman')),
              subtitle: Text(
                tr(
                  'Nama dan foto profil Anda, semua hewan Anda beserta fotonya, dan hewan kesukaan Anda terlihat oleh pengguna Kumpaw lain. Bila mati, hanya nama Anda dan hewan di unggahan publik Anda yang bisa muncul.',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
