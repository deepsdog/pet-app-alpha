// Add a friend from a closed profile (Jelajah) and friend suggestions (046).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/friend_suggestions_card.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/friend_suggestions.dart';
import 'package:kumpaw/services/social.dart';

import 'connected_test.dart' show FakeBackend, fakePicker;
import 'pet_posts_test.dart' show FakePosts;

class FakeSuggestions implements SuggestionsBackend {
  FakeSuggestions(this.api);
  final FakeBackend api;
  List<FriendSuggestion> rows = [];
  bool on = false, fail = false, askable = true;
  int loads = 0;

  @override
  Future<List<FriendSuggestion>> suggestions() async {
    loads++;
    if (fail) throw Exception('offline');
    return rows;
  }

  @override
  Future<OwnerProfile?> closedProfile(String ownerId) async => askable
      ? OwnerProfile(
          ownerId: ownerId,
          displayName: 'Sari',
          connection: api.connection,
          pets: const [],
        )
      : null;
  @override
  Future<bool> showsMyPets() async => on;
  @override
  Future<void> setShowsMyPets(bool v) async {
    if (fail) throw Exception('offline');
    on = v;
  }
}

/// Everybody's profile is closed.
class ClosedBackend extends FakeBackend {
  @override
  Future<OwnerProfile> ownerProfile(String ownerId) async =>
      throw Exception('Profile not available');
}

void main() {
  late FakeBackend api;
  late FakeSuggestions s;

  setUp(() {
    api = ClosedBackend()
      ..connection = 'none'
      ..posts = FakePosts([]);
    s = FakeSuggestions(api)
      ..rows = [
        const FriendSuggestion(
          userId: 'o2',
          displayName: 'Sari',
          pets: [SuggestedPet(name: 'Mochi', species: 'Cat')],
          shared: ['Cat'],
        ),
        const FriendSuggestion(
          userId: 'o3',
          displayName: 'Budi',
          likes: ['Dog', 'Fish'],
        ),
        for (var i = 4; i < 8; i++)
          FriendSuggestion(
            userId: 'o$i',
            displayName: 'Orang $i',
            pets: const [SuggestedPet(name: 'Rex', species: 'Dog')],
          ),
      ];
    api.suggestions = s;
  });

  Future<void> pump(WidgetTester t, Widget page) async {
    t.view.physicalSize = const Size(400, 2600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: page));
    await t.pumpAndSettle();
  }

  testWidgets('closed profile: name, add friend, then waiting', (t) async {
    await pump(
      t,
      OwnerProfileScreen(backend: api, ownerId: 'o2', picker: fakePicker),
    );
    expect(find.text('Sari'), findsWidgets);
    expect(find.textContaining('hanya untuk teman'), findsOneWidget);
    await t.tap(find.text('Tambah teman'));
    await t.pumpAndSettle();
    expect(api.calls, contains('request:o2'));
    expect(find.text('Permintaan terkirim'), findsOneWidget);
    expect(find.text('Tambah teman'), findsNothing);
  });

  testWidgets('closed profile without public posts has no button', (t) async {
    s.askable = false;
    await pump(
      t,
      OwnerProfileScreen(backend: api, ownerId: 'o2', picker: fakePicker),
    );
    expect(find.text('Tambah teman'), findsNothing);
    expect(find.textContaining('hanya untuk teman'), findsOneWidget);
  });

  testWidgets('suggestions show pets, likes and what matches', (t) async {
    await pump(t, FriendsTab(backend: api, picker: fakePicker));
    expect(find.text('Mochi (Kucing)'), findsOneWidget);
    expect(find.text('Cocok dengan Anda: Kucing'), findsOneWidget);
    expect(find.text('Suka: Anjing, Ikan'), findsOneWidget);
    expect(find.text('Orang 6'), findsNothing);
    await t.tap(find.byKey(const ValueKey('suggestions-more')));
    await t.pumpAndSettle();
    expect(find.text('Orang 7'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('suggestion-add-o2')));
    await t.pumpAndSettle();
    expect(api.calls, contains('request:o2'));
    expect(find.byKey(const ValueKey('suggestion-add-o2')), findsNothing);
    expect(find.text('Menunggu'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('suggestion-o3')));
    await t.pumpAndSettle();
    expect(find.byType(OwnerProfileScreen), findsOneWidget);
  });

  testWidgets('showing my pets is off until switched on', (t) async {
    await pump(t, FriendsTab(backend: api, picker: fakePicker));
    final sw = find.byKey(const ValueKey('suggest-my-pets'));
    expect(t.widget<SwitchListTile>(sw).value, isFalse);
    await t.tap(sw);
    await t.pumpAndSettle();
    expect(s.on, isTrue);
    s.fail = true;
    await t.tap(sw);
    await t.pumpAndSettle();
    expect(t.widget<SwitchListTile>(sw).value, isTrue, reason: 'not saved');
  });

  testWidgets('reloads when the tab opens, not with the 20 s poll', (t) async {
    Future<void> show(bool active) => t.pumpWidget(
      MaterialApp(
        home: FriendsTab(backend: api, picker: fakePicker, active: active),
      ),
    );
    await show(false);
    await t.pumpAndSettle();
    expect(s.loads, 1);
    await show(true);
    await t.pump(const Duration(seconds: 61));
    expect(s.loads, 2);
  });

  testWidgets('older server: no card', (t) async {
    s.fail = true;
    await pump(t, FriendsTab(backend: api, picker: fakePicker));
    expect(find.byType(FriendSuggestionsCard), findsOneWidget);
    expect(find.byKey(const ValueKey('friend-suggestions')), findsNothing);
    expect(find.text('Cari teman'), findsOneWidget);
  });

  test('row from the server', () {
    final f = FriendSuggestion.fromRow({
      'user_id': 'o2',
      'display_name': 'Sari',
      'avatar_path': null,
      'pets': [
        {'name': 'Mochi', 'species': 'Cat', 'cover_path': 'o2/p/1.jpg'},
      ],
      'likes': ['Cat'],
      'shared': <String>[],
    });
    expect(f.pets.single.coverPath, 'o2/p/1.jpg');
    expect(f.pets.single.photoPath, isNull);
    expect(f.likes, ['Cat']);
  });
}
