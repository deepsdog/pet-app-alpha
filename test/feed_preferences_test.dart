// Favourite animals (migration 029): choice page, strip above the feed.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/l10n/language.dart';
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
    await t.scrollUntilVisible(
      find.text('Muat lagi'),
      800,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 100,
    );
    await t.tap(find.text('Muat lagi'));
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
}
