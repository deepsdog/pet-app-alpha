import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/screens/pet_posts_screens.dart';
import 'package:kumpaw/screens/search_screen.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:kumpaw/services/search.dart';

import 'connected_test.dart' show FakeBackend, fakePicker;
import 'pet_posts_test.dart' show FakePosts;

class FakeSearch implements SearchBackend {
  final calls = <String>[];
  List<FoundPerson> personRows = [];
  List<FoundPet> petRows = [];
  List<PetPost> postRows = [];
  bool on = false, fail = false;

  List<T> _answer<T>(String call, List<T> rows) {
    calls.add(call);
    if (fail) throw Exception('offline');
    return rows;
  }

  @override
  Future<List<FoundPerson>> people(String q) async =>
      _answer('people:$q', personRows);
  @override
  Future<List<FoundPet>> pets(String q) async => _answer('pets:$q', petRows);
  @override
  Future<List<PetPost>> posts(String q, {DateTime? before}) async =>
      _answer('posts:$q', postRows);
  @override
  Future<bool> nameSearchable() async => on;
  @override
  Future<void> setNameSearchable(bool v) async {
    if (fail) throw Exception('offline');
    calls.add('searchable:$v');
    on = v;
  }
}

PetPost foundPost(int i) => PetPost(
  id: 'p$i',
  ownerId: 'o2',
  ownerName: 'Sari',
  petId: 'x1',
  petName: 'Mochi',
  petSpecies: 'Cat',
  kind: 'photo',
  mediaPath: 'o2/p/$i.jpg',
  createdAt: DateTime(2026, 12, 1, i),
  visibility: 'public',
);

void main() {
  late FakeSearch search;
  late FakePosts posts;
  late FakeBackend api;

  setUp(() {
    search = FakeSearch()
      ..postRows = [for (var i = 0; i < 8; i++) foundPost(i)]
      ..petRows = [
        for (var i = 0; i < 5; i++)
          FoundPet(
            petId: 'x$i',
            petName: 'Mochi $i',
            species: 'Cat',
            ownerId: 'o2',
            ownerName: 'Sari',
          ),
      ]
      ..personRows = const [
        FoundPerson(userId: 'u1', displayName: 'Mona'),
        FoundPerson(userId: 'u2', displayName: 'Momo', status: 'accepted'),
      ];
    posts = FakePosts([])..tags = const [('kucinglucu', 5)];
    api = FakeBackend()
      ..posts = posts
      ..search = search
      ..communityList = const [Community(id: 'c1', name: 'Mochi Club')]
      ..mapMerchantRows = const [
        Merchant(id: 'm1', name: 'Mochi Grooming', category: 'grooming'),
      ];
  });

  Future<void> pump(WidgetTester tester, [Widget? page]) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: page ?? SearchScreen(backend: api, posts: posts),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String q) async {
    await tester.enterText(find.byKey(const ValueKey('search-field')), q);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  testWidgets('opens from the app bar and from Jelajah', (tester) async {
    await pump(
      tester,
      PetPostsTab(backend: api, posts: posts, photoPicker: fakePicker),
    );
    await tester.tap(find.byKey(const ValueKey('open-search')));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jelajah'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('explore-search')));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
  });

  testWidgets('one word shows every kind, chips show one kind', (tester) async {
    await pump(tester);
    expect(find.text('#kucinglucu  5'), findsOneWidget);
    await type(tester, 'm');
    expect(search.calls, isEmpty, reason: 'one letter is too short');
    await type(tester, ' mochi ');
    expect(search.calls, ['posts:mochi', 'pets:mochi', 'people:mochi']);
    expect(find.byType(PostTile), findsNWidgets(6));
    expect(find.byKey(const ValueKey('found-pet-x2')), findsOneWidget);
    expect(find.byKey(const ValueKey('found-pet-x3')), findsNothing);
    expect(find.byKey(const ValueKey('found-person-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('found-community-c1')), findsOneWidget);
    expect(find.byKey(const ValueKey('found-merchant-m1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-kind-pets')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('found-pet-x4')), findsOneWidget);
    expect(find.byType(PostTile), findsNothing);
    await tester.tap(find.byKey(const ValueKey('search-kind-posts')));
    await tester.pumpAndSettle();
    expect(find.byType(PostTile), findsNWidgets(8));
  });

  testWidgets('add a person, join a community', (tester) async {
    await pump(tester);
    await type(tester, 'mo');
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('found-person-u1')),
        matching: find.text('Tambah'),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.calls, contains('request:u1'));
    expect(find.text('Menunggu'), findsOneWidget);
    await tester.tap(find.text('Gabung'));
    await tester.pumpAndSettle();
    expect(find.byType(CommunityChatScreen), findsOneWidget);
  });

  testWidgets('a category word also finds merchants by category', (
    tester,
  ) async {
    await pump(tester);
    await type(tester, 'salon');
    expect(api.calls, contains('mapMerchants:null:salon'));
    expect(api.calls, contains('mapMerchants:grooming:null'));
    expect(find.byKey(const ValueKey('found-merchant-m1')), findsOneWidget);
  });

  testWidgets('no results, and part of the server missing', (tester) async {
    search
      ..petRows = []
      ..personRows = []
      ..postRows = [];
    await pump(tester);
    await type(tester, 'zzz');
    expect(find.text('Tidak ada hasil untuk "zzz".'), findsOneWidget);
    search.fail = true;
    await type(tester, 'mochi');
    expect(find.textContaining('Sebagian hasil'), findsOneWidget);
    expect(find.byKey(const ValueKey('found-community-c1')), findsOneWidget);
  });

  testWidgets('findable by name is off until switched on', (tester) async {
    await pump(tester);
    final sw = find.byKey(const ValueKey('name-searchable'));
    expect(tester.widget<SwitchListTile>(sw).value, isFalse);
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(search.calls, ['searchable:true']);
    search.fail = true;
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(sw).value, isTrue);
  });
}
