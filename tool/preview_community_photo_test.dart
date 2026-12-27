// Previews of community profile pictures (migration 036). Run:
// flutter test tool/preview_community_photo_test.dart --update-goldens
// Sample communities are fictional; pictures are the Kumpaw mascot.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show FakeBackend;
import 'appstore_test.dart' show mediaHost, preloadMedia;
import 'preview_test.dart' show loadFont, shoot;

class MediaBackend extends FakeBackend {
  @override
  Future<String?> photoUrl(String? path) async =>
      path == null ? null : '$mediaHost${path.split('/').last}';
}

const mine = Community(
  id: 'a',
  name: 'Kucing Tebet Raya',
  description: 'Kumpul tiap Minggu pagi di taman',
  photoPath: 'me/community/mochi',
  memberCount: 24,
  isMember: true,
  isOwner: true,
);

Widget app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: kumpawTheme(),
  home: home,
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

  testWidgets('list', (tester) async {
    await preloadMedia(tester);
    final api = MediaBackend()
      ..communityList = const [
        mine,
        Community(
          id: 'b',
          name: 'Anjing Kemang',
          description: 'Jalan sore bersama',
          photoPath: 'x/community/bruno',
          memberCount: 41,
        ),
        Community(id: 'c', name: 'Kelinci Bandung', memberCount: 19),
      ];
    await shoot(
      tester,
      app(CommunitiesTab(backend: api)),
      '45_komunitas_gambar',
    );
  });

  testWidgets('form', (tester) async {
    await preloadMedia(tester);
    await shoot(
      tester,
      app(CommunityFormScreen(backend: MediaBackend(), existing: mine)),
      '46_komunitas_ubah_gambar',
    );
  });
}
