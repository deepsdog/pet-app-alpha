// Previews of the tablet and web layout. Run:
// flutter test tool/preview_wide_test.dart --update-goldens
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/pet_posts_screens.dart' show PostTile;
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/theme.dart';
import 'package:kumpaw/wide_layout.dart';

import '../test/connected_test.dart' show fakeGps;
import 'appstore_test.dart' show MediaPosts, preloadMedia;
import 'preview_posts_test.dart' show MeBackend, catPicker;
import 'preview_social_test.dart' show loadPreviewFonts, rows;

void main() {
  setUpAll(loadPreviewFonts);

  Future<void> shot(
    WidgetTester t,
    String name,
    Size size, {
    Widget? page,
    Future<void> Function()? then,
  }) async {
    t.view.physicalSize = size * 1.5;
    t.view.devicePixelRatio = 1.5;
    addTearDown(t.view.reset);
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = true);
    await preloadMedia(t);
    final theme = kumpawTheme();
    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamilyFallback: const ['Emoji']),
        ),
        home:
            page ??
            ConnectedHome(
              backend: MeBackend()
                ..posts = MediaPosts(rows)
                ..communityList = const [
                  Community(
                    id: 'c1',
                    name: 'Kucing Jaksel',
                    memberCount: 24,
                    isMember: true,
                  ),
                  Community(id: 'c2', name: 'Golden Jakarta', memberCount: 61),
                ],
              locator: fakeGps,
              picker: catPicker,
              mapsEnabled: false,
            ),
      ),
    );
    await t.pumpAndSettle();
    await t.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await t.pumpAndSettle();
    if (then != null) {
      await then();
      await t.pumpAndSettle();
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('preview/$name.png'),
    );
  }

  const tablet = Size(1200, 800), upright = Size(800, 1200);
  const laptop = Size(1366, 660);

  testWidgets('feed', (t) async {
    await shot(t, '80_tablet_kabar', tablet);
  });
  testWidgets('feed upright', (t) async {
    await shot(t, '81_tablet_tegak_kabar', upright);
  });
  testWidgets('feed laptop', (t) async {
    await shot(t, '82_web_kabar', laptop);
  });
  testWidgets('explore', (t) async {
    await shot(
      t,
      '83_web_jelajah',
      laptop,
      then: () => t.tap(find.text('Jelajah')),
    );
  });
  testWidgets('communities', (t) async {
    await shot(
      t,
      '84_tablet_komunitas',
      tablet,
      then: () => t.tap(find.text('Komunitas').last),
    );
  });
  testWidgets('login', (t) async {
    await shot(t, '85_web_masuk', laptop, page: const WidePage(child: Login()));
  });
  testWidgets('post', (t) async {
    await shot(
      t,
      '86_tablet_unggahan',
      tablet,
      then: () async {
        await t.tap(find.byType(PostTile).first);
        // A second tap would be a like.
        await t.pump(const Duration(milliseconds: 400));
      },
    );
  });
}
