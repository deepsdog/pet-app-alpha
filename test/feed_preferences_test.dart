// Favourite animals (migration 029): choice page, strip above the feed.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/l10n/language.dart';
import 'package:kumpaw/screens/feed_scroll.dart';
import 'package:kumpaw/screens/pet_posts_screens.dart';
import 'package:kumpaw/screens/social_feed_screens.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/discovery_logic.dart';
import 'package:kumpaw/services/pet_posts.dart';

import 'connected_test.dart' show fakePicker;
import 'pet_posts_test.dart' show FakePosts, PetsBackend, post, pumpPage;

/// Records which posts were already shown when the next page is asked.
class PagedPosts extends FakePosts {
  PagedPosts() : super([]);
  final seen = <int>[];
  @override
  Future<List<PetPost>> feed({List<PetPost> loaded = const []}) async {
    seen.add(loaded.length);
    return [
      for (var i = 0; i < (loaded.isEmpty ? 20 : 1); i++)
        post(id: 'n${loaded.length + i}'),
    ];
  }
}

/// One friend's post, then public posts of others (and one of mine).
class SuggestingPosts extends FakePosts {
  SuggestingPosts() : super([]);
  List<String> known = [];
  @override
  Future<List<PetPost>> feed({List<PetPost> loaded = const []}) async => [
    post(id: 'f1'),
  ];
  @override
  Future<List<PetPost>> explore({List<PetPost> loaded = const []}) async {
    known = [for (final p in loaded) p.id];
    return [
      post(id: 'f1'),
      post(id: 'mine', owner: 'me', visibility: 'public'),
      post(id: 's1', owner: 'o9', visibility: 'public'),
    ];
  }
}

void main() {
  test('kinds of animals match the database, all have a name', () {
    final sql = File('supabase/migrations/029_feed_preferences.sql')
        .readAsStringSync();
    final list = RegExp(r"select array\[([^\]]+)\]").firstMatch(sql)![1]!;
    expect(
      list.split(',').map((s) => s.trim().replaceAll("'", '')),
      backendSpecies,
    );
    expect(speciesLabel('Hedgehog'), 'Landak');
    expect(speciesLabel('Turtle'), 'Kura-kura');
    expect(speciesLabel('SugarGlider'), 'Sugar glider');
  });

  testWidgets('choose liked and disliked animals from the feed', (t) async {
    final posts = FakePosts([post()]);
    await pumpPage(
      t,
      PetPostsTab(
        backend: PetsBackend()..posts = posts,
        posts: posts,
        photoPicker: fakePicker,
      ),
    );
    expect(find.text('Pilih hewan kesukaan Anda'), findsOneWidget);
    final before = posts.calls.where((c) => c == 'feed').length;
    await t.tap(find.byKey(const ValueKey('feed-preferences')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('pref-Cat-1')));
    await t.tap(find.byKey(const ValueKey('pref-Dog--1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('save-preferences')));
    await t.pumpAndSettle();
    expect(posts.preferences['Cat'], 1);
    expect(posts.preferences['Dog'], -1);
    expect(posts.preferences['Fish'], 0);
    expect(posts.calls.where((c) => c == 'feed').length, greaterThan(before));
    expect(
      find.text('Suka: 🐱 Kucing • Disembunyikan: 🐶 Anjing'),
      findsOneWidget,
    );
  });

  testWidgets('not everything can be disliked', (t) async {
    final posts = FakePosts([])
      ..preferences = {for (final s in backendSpecies) s: -1};
    await pumpPage(
      t,
      Scaffold(
        body: ExploreView(backend: PetsBackend()..posts = posts, posts: posts),
      ),
    );
    await t.tap(find.byKey(const ValueKey('feed-preferences')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('save-preferences')));
    await t.pumpAndSettle();
    expect(posts.calls, isNot(contains('preferences')));
    expect(find.textContaining('Sisakan minimal satu'), findsOneWidget);
  });

  testWidgets('older server: no strip, the feed still loads', (t) async {
    final posts = FakePosts([post()])..noPreferences = true;
    await pumpPage(
      t,
      Scaffold(
        body: FeedView(backend: PetsBackend()..posts = posts, posts: posts),
      ),
    );
    expect(find.byKey(const ValueKey('feed-preferences')), findsNothing);
    expect(find.text('Budi'), findsWidgets);
  });

  testWidgets('next page tells the server what is already shown', (t) async {
    final posts = PagedPosts();
    await pumpPage(
      t,
      Scaffold(
        body: FeedView(backend: PetsBackend()..posts = posts, posts: posts),
      ),
    );
    expect(posts.seen, [0], reason: 'only the first page until I scroll');
    await t.dragUntilVisible(
      find.byKey(const ValueKey('n20')),
      find.byType(ListView).first,
      const Offset(0, -800),
      maxIteration: 100,
    );
    await t.pumpAndSettle();
    expect(posts.seen, [0, 20]);
  });

  testWidgets('the kind of an existing pet can be corrected', (t) async {
    final api = PetsBackend();
    await pumpPage(
      t,
      PetEditorScreen(
        backend: api,
        picker: fakePicker,
        petId: 'pet1',
        name: 'Kuro',
        species: 'Reptile',
      ),
    );
    await t.tap(find.text('Reptil'));
    await t.pumpAndSettle();
    await t.tap(find.text('Kura-kura').last);
    await t.pumpAndSettle();
    expect(api.calls, contains('species:pet1:Turtle'));
    expect(find.text('Kura-kura'), findsOneWidget);
  });

  testWidgets('learning can be switched off', (t) async {
    final posts = FakePosts([]);
    await pumpPage(
      t,
      Scaffold(
        body: ExploreView(backend: PetsBackend()..posts = posts, posts: posts),
      ),
    );
    await t.tap(find.byKey(const ValueKey('feed-preferences')));
    await t.pumpAndSettle();
    final sw = find.byKey(const ValueKey('feed-learning'));
    await t.scrollUntilVisible(
      sw,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await t.tap(sw);
    await t.pumpAndSettle();
    expect(posts.learning, isTrue, reason: 'only after saving');
    await t.tap(find.byKey(const ValueKey('save-preferences')));
    await t.pumpAndSettle();
    expect(posts.learning, isFalse);
  });

  testWidgets('public posts of others follow the friends feed, no repeats', (
    t,
  ) async {
    final posts = SuggestingPosts();
    await pumpPage(
      t,
      Scaffold(
        body: FeedView(backend: PetsBackend()..posts = posts, posts: posts),
      ),
    );
    final titles = find.text('Disarankan untuk Anda');
    await t.scrollUntilVisible(
      titles,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(posts.known, ['f1']);
    expect(find.byKey(const ValueKey('mine')), findsNothing);
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('s1')),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('s1')), findsOneWidget);
  });

  testWidgets('viewing time is reported for others, not for my own', (t) async {
    final posts = FakePosts([post()]);
    Future<void> watch(FakePosts p) async {
      await pumpPage(
        t,
        Scaffold(
          body: FeedView(backend: PetsBackend()..posts = p, posts: p),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await t.pumpWidget(const SizedBox()); // leaving reports the rest
      await t.pumpAndSettle();
    }

    await watch(posts);
    expect(posts.views['p1'], greaterThanOrEqualTo(4));
    final mine = FakePosts([post(owner: 'me')]);
    await watch(mine);
    expect(mine.views, isEmpty);
  });

  testWidgets('nothing is counted behind another page', (t) async {
    final posts = FakePosts([post()]);
    await pumpPage(
      t,
      Scaffold(
        body: FeedView(backend: PetsBackend()..posts = posts, posts: posts),
      ),
    );
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await t.pumpAndSettle();
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    expect(posts.views['p1'] ?? 0, lessThan(4));
  });

  test('a post scrolled past is not a view', () async {
    final posts = FakePosts([]);
    final log = PostViewLog(posts)
      ..add('a', 1)
      ..add('b', 1)
      ..add('b', 1);
    await log.flush();
    expect(posts.views, {'b': 2});
  });

  testWidgets('own post can be deleted straight from the feed', (t) async {
    final posts = FakePosts([post(id: 'm1', owner: 'me'), post(id: 'p1')]);
    await pumpPage(
      t,
      Scaffold(
        body: FeedView(backend: PetsBackend()..posts = posts, posts: posts),
      ),
    );
    expect(find.byKey(const ValueKey('post-menu-m1')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('post-menu-p1')),
      findsNothing,
      reason: 'no delete shortcut on someone else\'s post',
    );
    expect(find.text('Saya'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('post-menu-m1')));
    await t.pumpAndSettle();
    await t.tap(find.text('Hapus unggahan'));
    await t.pumpAndSettle();
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect(posts.calls, isNot(contains('delete:m1')), reason: 'cancelled');
    await t.tap(find.byKey(const ValueKey('post-menu-m1')));
    await t.pumpAndSettle();
    await t.tap(find.text('Hapus unggahan'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('confirm-delete')));
    await t.pumpAndSettle();
    expect(posts.calls, contains('delete:m1'));
    expect(find.byKey(const ValueKey('post-menu-m1')), findsNothing);
    expect(find.text('Saya'), findsNothing, reason: 'card removed');
    expect(find.text('Budi'), findsWidgets);
    expect(find.text('Unggahan dihapus.'), findsOneWidget);
  });
}
