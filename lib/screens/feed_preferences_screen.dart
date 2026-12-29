// "Hewan kesukaan" (migration 029): which animals the feed shows first and
// which it leaves out.
import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/discovery_logic.dart';
import '../services/pet_posts.dart';
import '../theme.dart';

/// Strip above the feed and Jelajah: my choice, or an invitation to choose.
/// Hidden while loading and when the server does not support it yet.
class FeedPreferenceBar extends StatefulWidget {
  final PostsBackend posts;
  final VoidCallback onChanged;
  const FeedPreferenceBar({
    super.key,
    required this.posts,
    required this.onChanged,
  });
  @override
  State<FeedPreferenceBar> createState() => _FeedPreferenceBarState();
}

class _FeedPreferenceBarState extends State<FeedPreferenceBar> {
  Map<String, int>? choice;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final c = await widget.posts.feedPreferences();
      if (mounted) setState(() => choice = c);
    } catch (_) {} // the feed works without it
  }

  Future<void> open() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            FeedPreferencesScreen(posts: widget.posts, initial: choice!),
      ),
    );
    if (saved != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Pilihan tersimpan. Feed Anda disesuaikan.'))),
    );
    await load();
    widget.onChanged();
  }

  String names(int value) => [
    for (final s in backendSpecies)
      if (choice![s] == value) '${speciesEmoji(s)} ${speciesLabel(s)}',
  ].join(', ');

  @override
  Widget build(BuildContext context) {
    final c = choice;
    if (c == null) return const SizedBox.shrink();
    final liked = names(1), hidden = names(-1);
    final (title, subtitle) = c.isEmpty
        ? (
            tr('Pilih hewan kesukaan Anda'),
            tr('Feed akan mendahulukan hewan yang Anda suka.'),
          )
        : (
            tr('Hewan kesukaan'),
            liked.isEmpty && hidden.isEmpty
                ? tr('Semua hewan tampil')
                : [
                    if (liked.isNotEmpty) tr('Suka: {0}', [liked]),
                    if (hidden.isNotEmpty) tr('Disembunyikan: {0}', [hidden]),
                  ].join(' • '),
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Material(
        color: KumpawColors.butter,
        borderRadius: BorderRadius.circular(16),
        child: ListTile(
          key: const ValueKey('feed-preferences'),
          dense: true,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          leading: const Icon(Icons.tune_rounded, color: KumpawColors.tealDark),
          title: Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          subtitle: Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: KumpawColors.inkSoft),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: open,
        ),
      ),
    );
  }
}

/// One row per animal: dislike, normal or like. Pops true after saving.
class FeedPreferencesScreen extends StatefulWidget {
  final PostsBackend posts;
  final Map<String, int> initial;
  const FeedPreferencesScreen({
    super.key,
    required this.posts,
    required this.initial,
  });
  @override
  State<FeedPreferencesScreen> createState() => _FeedPreferencesScreenState();
}

class _FeedPreferencesScreenState extends State<FeedPreferencesScreen> {
  late final choice = {
    for (final s in backendSpecies) s: widget.initial[s] ?? 0,
  };
  bool busy = false;
  String status = '';

  /// null = unknown (older server): no switch.
  bool? learning;
  bool learningChanged = false;

  @override
  void initState() {
    super.initState();
    loadLearning();
  }

  Future<void> loadLearning() async {
    try {
      final on = await widget.posts.feedLearning();
      if (mounted) setState(() => learning = on);
    } catch (_) {}
  }

  Future<void> save() async {
    if (choice.values.every((v) => v == -1)) {
      setState(
        () =>
            status = tr('Sisakan minimal satu hewan yang tidak disembunyikan.'),
      );
      return;
    }
    setState(() {
      busy = true;
      status = '';
    });
    try {
      await widget.posts.setFeedPreferences(choice);
      if (learningChanged) await widget.posts.setFeedLearning(learning!);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget option(String s, int value, IconData icon, String label) {
    final on = choice[s] == value;
    return Semantics(
      button: true,
      selected: on,
      label: '${speciesLabel(s)}, $label',
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: InkWell(
          key: ValueKey('pref-$s-$value'),
          borderRadius: BorderRadius.circular(24),
          onTap: busy ? null : () => setState(() => choice[s] = value),
          child: Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: !on
                  ? null
                  : value == 1
                  ? KumpawColors.sun
                  : value == -1
                  ? KumpawColors.coralDeep
                  : KumpawColors.mint,
            ),
            child: Icon(
              icon,
              size: 22,
              color: on && value == -1
                  ? Colors.white
                  : on
                  ? KumpawColors.ink
                  : KumpawColors.inkSoft,
            ),
          ),
        ),
      ),
    );
  }

  String caption(int v) => switch (v) {
    1 => tr('Suka'),
    -1 => tr('Tidak suka'),
    _ => tr('Biasa'),
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Hewan kesukaan'))),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(
          tr('Hewan apa yang ingin Anda lihat?'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          tr(
            'Hewan yang Anda suka tampil lebih dulu di Kabar teman dan Jelajah. Hewan yang tidak Anda suka tidak ditampilkan di sana. Pilihan ini hanya Anda yang melihatnya, kecuali Anda menampilkannya di Saran teman.',
          ),
        ),
        const SizedBox(height: 12),
        for (final s in backendSpecies)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: KumpawColors.line),
            ),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Text(
                    speciesEmoji(s),
                    style: const TextStyle(fontSize: 26),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        speciesLabel(s),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        caption(choice[s]!),
                        style: const TextStyle(
                          fontSize: 13,
                          color: KumpawColors.inkSoft,
                        ),
                      ),
                    ],
                  ),
                ),
                option(s, -1, Icons.thumb_down_alt_rounded, caption(-1)),
                option(s, 0, Icons.remove_rounded, caption(0)),
                option(s, 1, Icons.thumb_up_alt_rounded, caption(1)),
              ],
            ),
          ),
        if (learning != null)
          SwitchListTile(
            key: const ValueKey('feed-learning'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: Text(tr('Feed belajar dari aktivitas saya')),
            subtitle: Text(
              tr(
                'Memakai jenis hewan Anda, reaksi, komentar, simpanan, dan lama Anda melihat unggahan. Bila dimatikan, riwayat lihat Anda dihapus.',
              ),
            ),
            value: learning!,
            onChanged: busy
                ? null
                : (v) => setState(() {
                    learning = v;
                    learningChanged = true;
                  }),
          ),
        const SizedBox(height: 4),
        Text(
          tr('Unggahan Anda sendiri selalu tampil di Kabar teman.'),
          style: const TextStyle(color: KumpawColors.inkSoft),
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(status, textAlign: TextAlign.center),
              ),
            FilledButton(
              key: const ValueKey('save-preferences'),
              onPressed: busy ? null : save,
              child: Text(tr('Simpan')),
            ),
          ],
        ),
      ),
    ),
  );
}
