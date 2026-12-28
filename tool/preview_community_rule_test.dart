// Previews of the rule for creating communities (migration 039). Run:
// flutter test tool/preview_community_rule_test.dart --update-goldens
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

  testWidgets('open places', (tester) async {
    await preloadMedia(tester);
    final api = MediaBackend()
      ..communityList = const [
        mine,
        Community(id: 'c', name: 'Kelinci Bandung', memberCount: 19),
      ];
    await shoot(tester, app(CommunitiesTab(backend: api)), '50_aturan_daftar');
  });

  testWidgets('friends needed', (tester) async {
    await preloadMedia(tester);
    await shoot(
      tester,
      app(
        CommunityFormScreen(
          backend: MediaBackend()
            ..creation = const CommunityCreation(allowed: false, friends: 12),
        ),
      ),
      '51_aturan_50_teman',
    );
  });
}
