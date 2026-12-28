// One search for posts, pets, people, communities and merchants (migration
// 033). Opened from the Anabul app bar and from the box on top of Jelajah.
import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/commerce.dart'
    show Merchant, mapCategoryForQuery, mapCategoryLabels;
import '../services/community.dart';
import '../services/discovery_logic.dart' show backendSpecies;
import '../services/pet_posts.dart';
import '../services/search.dart';
import '../theme.dart';
import 'area_map.dart' show mapMerchantIcons;
import 'community_screens.dart'
    show CommunityAvatar, CommunityChatScreen, acceptCommunityRules;
import 'merchant_listing_screens.dart' show showMerchantSheet;
import 'pet_posts_screens.dart';
import 'social_feed_screens.dart';
import 'social_screens.dart';

void openSearch(BuildContext context, Backend backend, PostsBackend posts) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SearchScreen(backend: backend, posts: posts),
      ),
    );

enum SearchKind { all, posts, pets, people, communities, merchants }

String _label(SearchKind k) => switch (k) {
  SearchKind.all => tr('Semua'),
  SearchKind.posts => tr('Unggahan'),
  SearchKind.pets => tr('Hewan'),
  SearchKind.people => tr('Orang'),
  SearchKind.communities => tr('Komunitas'),
  SearchKind.merchants => tr('Usaha'),
};

class SearchScreen extends StatefulWidget {
  final Backend backend;
  final PostsBackend posts;
  const SearchScreen({super.key, required this.backend, required this.posts});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final text = TextEditingController();
  Timer? wait;
  int request = 0;
  SearchKind kind = SearchKind.all;

  /// The text the results below belong to ('' = nothing searched yet).
  String shown = '';
  bool loading = false;

  /// At least one part could not be loaded; [error] when all of them failed.
  bool incomplete = false;
  String error = '';

  List<(String, int)> popular = [], tags = [];
  List<PetPost> found = [];
  List<FoundPet> pets = [];
  List<FoundPerson> people = [];
  List<Community> communities = [];
  List<Merchant> merchants = [];

  /// null = not known (still loading, or an older server).
  bool? searchable;
  final asking = <String>{};

  Backend get api => widget.backend;
  SearchBackend get search => api.search!;

  @override
  void initState() {
    super.initState();
    unawaited(loadStart());
  }

  @override
  void dispose() {
    wait?.cancel();
    text.dispose();
    super.dispose();
  }

  Future<void> loadStart() async {
    await Future.wait([
      widget.posts
          .searchTags()
          .then<void>((t) {
            if (mounted) setState(() => popular = t);
          })
          .catchError((_) {}),
      search
          .nameSearchable()
          .then<void>((v) {
            if (mounted) setState(() => searchable = v);
          })
          .catchError((_) {}),
    ]);
  }

  String get query => text.text.trim();

  void typed(String _) {
    wait?.cancel();
    if (query.length < minSearch) {
      request++; // forget answers that are still on their way
      setState(() {
        shown = '';
        loading = false;
      });
      return;
    }
    setState(() {});
    wait = Timer(const Duration(milliseconds: 500), run);
  }

  void look(String q) {
    text.text = q;
    FocusScope.of(context).unfocus();
    run();
  }

  /// Merchants by name or city, and by category for words such as "grooming".
  Future<List<Merchant>> findMerchants(String q) async {
    final category = mapCategoryForQuery(q);
    final rows = await Future.wait([
      api.mapMerchants(null, q),
      if (category != null) api.mapMerchants(category, null),
    ]);
    return {
      for (final r in rows)
        for (final m in r)
          if (!m.isDemo) m.id: m,
    }.values.toList();
  }

  Future<void> run() async {
    wait?.cancel();
    final q = query;
    if (q.length < minSearch) return;
    final mine = ++request;
    setState(() => loading = true);
    final errors = <Object>[];
    Future<List<T>> part<T>(Future<List<T>> Function() load) async {
      try {
        return await load();
      } catch (e) {
        errors.add(e);
        return <T>[];
      }
    }

    // Tags have no spaces: look up the first word only.
    final (posts, tagRows, petRows, personRows, groups, shops) = await (
      part(() => search.posts(q)),
      part(() => widget.posts.searchTags(q.split(RegExp(r'\s+')).first)),
      part(() => search.pets(q)),
      part(() => search.people(q)),
      part(() => api.communities(q)),
      part(() => findMerchants(q)),
    ).wait;
    if (!mounted || mine != request) return;
    setState(() {
      shown = q;
      loading = false;
      found = posts;
      tags = tagRows;
      pets = petRows;
      people = personRows;
      communities = groups;
      merchants = shops;
      incomplete = errors.isNotEmpty;
      error = errors.length == 6 ? friendlyError(errors.first) : '';
    });
  }

  bool get nothing =>
      found.isEmpty &&
      tags.isEmpty &&
      pets.isEmpty &&
      people.isEmpty &&
      communities.isEmpty &&
      merchants.isEmpty;

  void say(Object e) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> connect(FoundPerson p) async {
    setState(() => asking.add(p.userId));
    try {
      final st = await api.requestConnection(p.userId);
      if (!mounted) return;
      setState(
        () => people = [
          for (final x in people)
            x.userId == p.userId
                ? x.withStatus(st == 'accepted' ? st : 'pending_sent')
                : x,
        ],
      );
    } catch (e) {
      say(e);
    } finally {
      if (mounted) setState(() => asking.remove(p.userId));
    }
  }

  Future<void> openCommunity(Community c) async {
    if (!asking.add(c.id)) return;
    setState(() {});
    try {
      if (!c.isMember) {
        if (!await acceptCommunityRules(context, c)) return;
        await api.joinCommunity(c.id);
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CommunityChatScreen(backend: api, community: c),
        ),
      );
      final rows = await api.communities(shown);
      if (mounted) setState(() => communities = rows);
    } catch (e) {
      say(e);
    } finally {
      if (mounted) setState(() => asking.remove(c.id));
    }
  }

  Future<void> setSearchable(bool v) async {
    setState(() => searchable = v);
    try {
      await search.setNameSearchable(v);
    } catch (e) {
      if (mounted) setState(() => searchable = !v);
      say(e);
    }
  }

  // ---------------------------------------------------------------- rows

  Widget petRow(FoundPet p) => ListTile(
    key: ValueKey('found-pet-${p.petId}'),
    onTap: () => openOwner(context, api, p.ownerId),
    leading: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox.square(
        dimension: 46,
        child: p.photoPath == null && p.coverPath != null
            ? PostImage(posts: widget.posts, path: p.coverPath)
            : PhotoBox(backend: api, path: p.photoPath, size: 46),
      ),
    ),
    title: Text(p.petName),
    subtitle: Text(
      '${speciesLabel(p.species)} • ${tr('milik {0}', [p.ownerName])}',
    ),
  );

  Widget personRow(FoundPerson p) => ListTile(
    key: ValueKey('found-person-${p.userId}'),
    onTap: () => openOwner(context, api, p.userId),
    leading: ClipOval(
      child: PhotoBox(backend: api, path: p.avatarPath, size: 46),
    ),
    title: Text(p.displayName),
    trailing: switch (p.status) {
      'accepted' => Chip(label: Text(tr('Teman'))),
      'pending_sent' => Chip(label: Text(tr('Menunggu'))),
      _ => FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
        onPressed: asking.contains(p.userId) ? null : () => connect(p),
        child: Text(
          p.status == 'pending_received' ? tr('Terima') : tr('Tambah'),
        ),
      ),
    },
  );

  Widget communityRow(Community c) => ListTile(
    key: ValueKey('found-community-${c.id}'),
    onTap: c.isMember ? () => openCommunity(c) : null,
    leading: CommunityAvatar(backend: api, community: c),
    title: Text(c.name),
    subtitle: Text(
      [
        tr('{0} anggota', [c.memberCount]),
        if ((c.description ?? '').isNotEmpty) c.description!,
      ].join(' • '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: c.isMember
        ? const Icon(Icons.chevron_right_rounded)
        : OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: asking.contains(c.id) ? null : () => openCommunity(c),
            child: Text(tr('Gabung')),
          ),
  );

  Widget merchantRow(Merchant m) => ListTile(
    key: ValueKey('found-merchant-${m.id}'),
    onTap: () => showMerchantSheet(context, m, backend: api),
    leading: CircleAvatar(
      backgroundColor: KumpawColors.mint,
      child: Icon(
        mapMerchantIcons[m.category] ?? Icons.storefront_rounded,
        color: KumpawColors.tealDark,
      ),
    ),
    title: Text(m.name),
    subtitle: Text(
      [
        mapCategoryLabels[m.category] ?? m.category,
        if (m.isFeatured) tr('Bersponsor'),
        if (m.city != null) m.city!,
        if (m.distanceKm > 0) '±${m.distanceKm} km',
      ].join(' • '),
    ),
    trailing: const Icon(Icons.chevron_right_rounded),
  );

  Widget tagChips(List<(String, int)> rows) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Wrap(
      spacing: 6,
      children: [
        for (final t in rows)
          ActionChip(
            label: Text('#${t.$1}  ${t.$2}'),
            onPressed: () => openTag(context, api, widget.posts, t.$1),
          ),
      ],
    ),
  );

  // ------------------------------------------------------------- sections

  Widget heading(String s, {VoidCallback? all}) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(s, style: Theme.of(context).textTheme.titleMedium),
        ),
        if (all != null)
          TextButton(onPressed: all, child: Text(tr('Lihat semua'))),
      ],
    ),
  );

  /// One kind of result: three rows under "Semua", everything otherwise.
  List<Widget> section<T>(SearchKind k, List<T> rows, Widget Function(T) row) {
    if (kind == k) {
      return [if (rows.isEmpty) none(), for (final r in rows) row(r)];
    }
    if (kind != SearchKind.all || rows.isEmpty) return const [];
    return [
      heading(
        _label(k),
        all: rows.length > 3 ? () => setState(() => kind = k) : null,
      ),
      for (final r in rows.take(3)) row(r),
    ];
  }

  Widget none() => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      children: [
        const Icon(
          Icons.search_off_rounded,
          size: 40,
          color: KumpawColors.inkSoft,
        ),
        const SizedBox(height: 8),
        Text(
          tr('Tidak ada hasil untuk "{0}".', [shown]),
          textAlign: TextAlign.center,
        ),
        if (kind == SearchKind.people) ...[
          const SizedBox(height: 4),
          Text(
            tr(
              'Hanya teman dan orang yang mengizinkan dirinya ditemukan yang muncul di sini.',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(color: KumpawColors.inkSoft),
          ),
        ],
      ],
    ),
  );

  List<Widget> results() => [
    if (error.isNotEmpty)
      Padding(padding: const EdgeInsets.all(16), child: Text(error))
    else ...[
      if (incomplete)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            tr('Sebagian hasil belum bisa dimuat. Coba lagi sebentar lagi.'),
          ),
        ),
      if (kind == SearchKind.all && nothing) none(),
      if (kind == SearchKind.all && tags.isNotEmpty) ...[
        heading(tr('Tagar')),
        tagChips(tags.take(6).toList()),
      ],
      if (kind == SearchKind.all && found.isNotEmpty) ...[
        heading(
          tr('Unggahan'),
          all: found.length > 6
              ? () => setState(() => kind = SearchKind.posts)
              : null,
        ),
        PostGrid(
          posts: widget.posts,
          items: found.take(6).toList(),
          onOpen: (p) => openPost(context, api, widget.posts, p),
        ),
      ],
      if (kind == SearchKind.posts)
        PagedPostGrid(
          key: ValueKey('found-posts-$shown'),
          backend: api,
          posts: widget.posts,
          load: (loaded) =>
              search.posts(shown, before: loaded.lastOrNull?.createdAt),
          emptyIcon: Icons.search_off_rounded,
          emptyText: tr('Tidak ada hasil untuk "{0}".', [shown]),
        ),
      ...section(SearchKind.pets, pets, petRow),
      ...section(SearchKind.people, people, personRow),
      ...section(SearchKind.communities, communities, communityRow),
      ...section(SearchKind.merchants, merchants, merchantRow),
      if (kind == SearchKind.people) consentCard(),
    ],
  ];

  Widget consentCard() => searchable == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
          child: Card(
            color: KumpawColors.mint,
            child: SwitchListTile(
              key: const ValueKey('name-searchable'),
              value: searchable!,
              onChanged: setSearchable,
              title: Text(tr('Orang lain bisa menemukan saya lewat nama')),
              subtitle: Text(
                tr(
                  'Bila dinyalakan, nama dan foto profil Anda muncul di pencarian dan pengguna Kumpaw lain bisa mengirim permintaan pertemanan. Profil Anda tetap tertutup sampai Anda menerimanya.',
                ),
              ),
            ),
          ),
        );

  List<Widget> start() => [
    heading(tr('Jenis hewan')),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 6,
        children: [
          for (final s in backendSpecies)
            if (s != 'Other')
              ActionChip(
                key: ValueKey('search-species-$s'),
                label: Text(speciesLabel(s)),
                onPressed: () => look(speciesLabel(s)),
              ),
        ],
      ),
    ),
    if (popular.isNotEmpty) ...[
      heading(tr('Tagar populer')),
      tagChips(popular),
    ],
    consentCard(),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      titleSpacing: 0,
      title: Padding(
        padding: const EdgeInsets.only(right: 12),
        child: TextField(
          key: const ValueKey('search-field'),
          controller: text,
          autofocus: true,
          onChanged: typed,
          onSubmitted: (_) => run(),
          textInputAction: TextInputAction.search,
          maxLength: maxSearch,
          decoration: InputDecoration(
            isDense: true,
            counterText: '',
            hintText: tr('Cari hewan, orang, unggahan...'),
            prefixIcon: const Icon(Icons.search_rounded, size: 22),
            suffixIcon: text.text.isEmpty
                ? null
                : IconButton(
                    tooltip: tr('Hapus pencarian'),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () {
                      text.clear();
                      typed('');
                    },
                  ),
          ),
        ),
      ),
    ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          if (shown.isNotEmpty)
            SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final k in SearchKind.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        key: ValueKey('search-kind-${k.name}'),
                        label: Text(_label(k)),
                        selected: kind == k,
                        onSelected: (_) => setState(() => kind = k),
                      ),
                    ),
                ],
              ),
            ),
          if (loading) const LinearProgressIndicator(),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.only(bottom: 24),
              children: shown.isEmpty ? start() : results(),
            ),
          ),
        ],
      ),
    ),
  );
}
