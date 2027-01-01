// Previews of profile links (migration 048). Run:
// flutter test tool/preview_profile_link_test.dart --update-goldens
// Sample people and pets are fictional; photos are the Kumpaw mascot.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/profile_screens.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/social.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show fakePicker;
import '../test/friend_suggestions_test.dart';
import '../test/profile_links_test.dart' show FakeLinks, SelfBackend;
import 'appstore_test.dart' show MediaPosts, mediaHost, preloadMedia;
import 'preview_suggestions_test.dart' show post;
import 'preview_test.dart' show loadFont, shoot;

class _Photo extends ClosedBackend {
  @override
  Future<String?> photoUrl(String? path) async =>
      path == null ? null : '${mediaHost}mochi';
}

class _Linked extends FakeSuggestions {
  _Linked(super.api);
  @override
  Future<OwnerProfile?> closedProfile(String ownerId) async => OwnerProfile(
    ownerId: ownerId,
    displayName: 'Sari',
    connection: 'none',
    avatarPath: 'o2/avatar/1.jpg',
    pets: const [],
  );
}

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

  MediaPosts posts() => MediaPosts([
    for (final (i, m) in ['mochi', 'kiki', 'both'].indexed) post(i, m),
  ]);
  Widget app(Widget home) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: kumpawTheme(),
    home: home,
  );
  Widget mine() => app(
    Scaffold(
      appBar: AppBar(title: const Text('Profil')),
      body: ProfileView(
        backend: SelfBackend()
          ..posts = posts()
          ..profileLinks = FakeLinks(),
        ownerId: 'o2',
      ),
    ),
  );

  testWidgets('own link', (t) async {
    await preloadMedia(t);
    await shoot(t, mine(), '70_link_profil_saya');
  });
  testWidgets('share', (t) async {
    await preloadMedia(t);
    await shoot(
      t,
      mine(),
      '71_bagikan_link_profil',
      then: () => t.tap(find.byKey(const ValueKey('share-profile'))),
    );
  });
  testWidgets('opened', (t) async {
    await preloadMedia(t);
    final api = _Photo()
      ..connection = 'none'
      ..posts = posts();
    api.suggestions = _Linked(api);
    await shoot(
      t,
      app(OwnerProfileScreen(backend: api, ownerId: 'o2', picker: fakePicker)),
      '72_profil_dari_link',
    );
  });
}
