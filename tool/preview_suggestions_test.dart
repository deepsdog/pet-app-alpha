// Previews of friend suggestions and a closed profile (migration 046). Run:
// flutter test tool/preview_suggestions_test.dart --update-goldens
// Sample people and pets are fictional; photos are the Kumpaw mascot.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/friend_suggestions.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:kumpaw/services/social.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show fakePicker;
import '../test/friend_suggestions_test.dart';
import 'appstore_test.dart' show MediaPosts, preloadMedia;
import 'preview_test.dart' show loadFont, shoot;

PetPost post(int n, String media) => PetPost(
  id: 'p$n',
  ownerId: 'o2',
  ownerName: 'Sari',
  petId: 'x1',
  petName: 'Mochi',
  petSpecies: 'Cat',
  kind: 'photo',
  mediaPath: 'o2/p/$media',
  createdAt: DateTime(2026, 12, 20, n),
  visibility: 'public',
);

void main() {
  setUpAll(() async {
    await loadFont('Nunito', [
      for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
    ]);
    await loadFont('Fredoka', [
      for (final w in [500, 600, 700]) 'assets/fonts/Fredoka-$w.ttf',
    ]);
    await loadFont('MaterialIcons', [
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });

  ClosedBackend backend() {
    final api = ClosedBackend()
      ..connection = 'none'
      ..posts = MediaPosts([
        for (final (i, m) in ['mochi', 'kiki', 'both'].indexed) post(i, m),
      ])
      ..conns = const [
        Connection(otherId: '1', displayName: 'Dewi', status: 'accepted'),
      ];
    return api
      ..suggestions = (FakeSuggestions(api)
        ..rows = const [
          FriendSuggestion(
            userId: 'o2',
            displayName: 'Sari',
            pets: [
              SuggestedPet(
                name: 'Mochi',
                species: 'Cat',
                coverPath: 'o2/p/mochi',
              ),
            ],
            likes: ['Cat', 'Rabbit'],
            shared: ['Cat'],
          ),
          FriendSuggestion(
            userId: 'o3',
            displayName: 'Budi',
            pets: [
              SuggestedPet(
                name: 'Rocky',
                species: 'Dog',
                coverPath: 'o3/p/bruno',
              ),
            ],
            shared: ['Dog'],
          ),
          FriendSuggestion(
            userId: 'o4',
            displayName: 'Rina',
            pets: [
              SuggestedPet(
                name: 'Miko',
                species: 'Cat',
                coverPath: 'o4/p/kiki',
              ),
            ],
            shared: ['Cat'],
          ),
        ]);
  }

  Widget app(Widget home) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: kumpawTheme(),
    home: home,
  );

  testWidgets('suggestions', (t) async {
    await preloadMedia(t);
    await shoot(
      t,
      app(FriendsTab(backend: backend(), picker: fakePicker)),
      '67_saran_teman',
    );
  });
  testWidgets('closed profile', (t) async {
    await preloadMedia(t);
    await shoot(
      t,
      app(
        OwnerProfileScreen(
          backend: backend(),
          ownerId: 'o2',
          picker: fakePicker,
        ),
      ),
      '68_tambah_dari_jelajah',
    );
  });
}
