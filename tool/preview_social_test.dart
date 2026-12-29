// Previews of the social feed (migration 027). Run:
// flutter test tool/preview_social_test.dart --update-goldens
// Sample people and pets are fictional; photos are the Kumpaw mascot.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/services/flash.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:kumpaw/services/search.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show fakeGps;
import '../test/flash_profile_test.dart' show FakeFlash;
import '../test/search_test.dart' show FakeSearch;
import 'appstore_test.dart' show MediaPosts, preloadMedia;
import 'preview_posts_test.dart' show MeBackend, catPicker;
import 'preview_test.dart' show loadFont, shoot;

final now = DateTime.now();

PetPost sample(
  int n,
  String owner,
  String name,
  String pet,
  String media,
  String caption, {
  int likes = 12,
  int comments = 4,
  String? by,
  String? body,
}) => PetPost(
  id: 'p$n',
  ownerId: owner,
  ownerName: name,
  petId: 'x$pet',
  petName: pet,
  petSpecies: 'Cat',
  kind: 'photo',
  mediaPath: '$owner/p/$media',
  createdAt: now.subtract(Duration(hours: n * 3)),
  caption: caption,
  visibility: 'public',
  likeCount: likes,
  commentCount: comments,
  myReaction: n == 1 ? 'paw' : null,
  likedByMe: n == 1,
  reactions: const {'paw': 8, 'cute': 4},
  saved: n == 1,
  previewAuthor: by,
  previewBody: body,
);

/// Two posts from friends, the rest only as public suggestions.
class SplitPosts extends MediaPosts {
  SplitPosts(super.rows);
  @override
  Future<List<PetPost>> feed({List<PetPost> loaded = const []}) async =>
      rows.take(2).toList();
}

final rows = [
  sample(
    1,
    'o2',
    'Sari',
    'Mochi',
    'mochi',
    'Mochi baru selesai grooming, wangi! #kucinglucu #grooming',
    likes: 24,
    by: 'Budi',
    body: 'Gemas sekali, salon di mana?',
  ),
  sample(2, 'me', 'Pak D', 'Bruno', 'bruno', 'Siap jalan pagi #anjinglucu'),
  sample(3, 'me', 'Pak D', 'Kiki', 'kiki', 'Tidur siang'),
  sample(4, 'o3', 'Budi', 'Oyen', 'both', 'Bestie sejak kecil'),
  sample(5, 'o3', 'Budi', 'Oyen', 'kiki', 'Pagi'),
  sample(6, 'o4', 'Rina', 'Miko', 'mochi', 'Halo'),
  sample(7, 'o4', 'Rina', 'Miko', 'bruno', 'Main'),
  sample(8, 'o2', 'Sari', 'Mochi', 'both', 'Sore'),
  sample(9, 'o2', 'Sari', 'Mochi', 'kiki', 'Malam'),
];

PostActivity act(String kind, String name, int hours, {String? body}) =>
    PostActivity(
      kind: kind,
      actorId: 'o2',
      actorName: name,
      postId: 'p2',
      coverPath: 'me/p/bruno',
      reaction: 'wow',
      body: body,
      createdAt: now.subtract(Duration(hours: hours)),
      isNew: hours < 5,
    );

Future<void> loadPreviewFonts() async {
  await loadFont('Nunito', [
    for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
  ]);
  await loadFont('Fredoka', [
    for (final w in [500, 600, 700]) 'assets/fonts/Fredoka-$w.ttf',
  ]);
  await loadFont('MaterialIcons', [
    '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ]);
  const emoji = '/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf';
  if (File(emoji).existsSync()) await loadFont('Emoji', [emoji]);
}

void main() {
  setUpAll(loadPreviewFonts);

  Widget app(bool suggestions) {
    final theme = kumpawTheme();
    final posts = (suggestions ? SplitPosts(rows) : MediaPosts(rows))
      ..unseen = 3
      ..saved.add('p1')
      ..tags = const [('kucinglucu', 18), ('grooming', 9), ('anjinglucu', 7)]
      ..activities = [
        act('reaction', 'Sari', 1),
        act('comment', 'Budi', 2, body: 'Lucu sekali!'),
        act('reply', 'Rina', 3, body: 'Iya, di taman dekat rumah'),
        act('comment_like', 'Sari', 30, body: 'Terima kasih'),
        act('reaction', 'Rina', 50),
      ];
    PostComment c(
      String id,
      String who,
      String body, {
      String? to,
      int n = 0,
    }) => PostComment(
      id: id,
      authorId: 'o3',
      authorName: who,
      body: body,
      parentId: to,
      likeCount: n,
      likedByMe: n > 2,
      canDelete: who == 'Pak D',
      createdAt: now.subtract(const Duration(minutes: 40)),
    );
    posts.comments.addAll([
      c('a', 'Budi', 'Gemas sekali, salon di mana?', n: 3),
      c('b', 'Sari', 'Di dekat rumah, Budi', to: 'a', n: 1),
      c('d', 'Pak D', 'Bruno iri lihatnya'),
    ]);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamilyFallback: const ['Emoji']),
      ),
      home: ConnectedHome(
        backend: MeBackend()
          ..posts = posts
          ..search = (FakeSearch()
            ..postRows = [rows[0], rows[7], rows[8]]
            ..petRows = const [
              FoundPet(
                petId: 'xMochi',
                petName: 'Mochi',
                species: 'Cat',
                ownerId: 'o2',
                ownerName: 'Sari',
                coverPath: 'o2/p/mochi',
              ),
            ]
            ..personRows = const [
              FoundPerson(userId: 'o9', displayName: 'Mochi Lovers Rina'),
            ])
          ..communityList = const [
            Community(id: 'c1', name: 'Mochi & Friends', memberCount: 24),
          ]
          ..mapMerchantRows = const [
            Merchant(
              id: 'm1',
              name: 'Mochi Pet Salon',
              category: 'grooming',
              city: 'Jakarta Selatan',
            ),
          ]
          ..flash = FakeFlash(
            trayRows: [
              for (final (i, n) in ['Sari', 'Budi', 'Rina'].indexed)
                FlashTrayItem(
                  ownerId: 'o${i + 2}',
                  ownerName: n,
                  unseen: i < 2 ? 1 : 0,
                  latestAt: now,
                ),
            ],
          ),
        locator: fakeGps,
        picker: catPicker,
        mapsEnabled: false,
      ),
    );
  }

  Future<void> scene(
    WidgetTester tester,
    String name,
    Future<void> Function() then, {
    bool suggestions = false,
  }) async {
    await preloadMedia(tester);
    await shoot(tester, app(suggestions), name, then: then);
  }

  testWidgets(
    'search start',
    (t) => scene(
      t,
      '38_cari',
      () => t.tap(find.byKey(const ValueKey('open-search'))),
    ),
  );
  testWidgets(
    'search results',
    (t) => scene(t, '39_hasil_cari', () async {
      await t.tap(find.byKey(const ValueKey('open-search')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('search-field')), 'mochi');
      await t.pump(const Duration(seconds: 1));
    }),
  );
  testWidgets(
    'favourite animals',
    (t) => scene(t, '36_hewan_kesukaan', () async {
      await t.tap(find.byKey(const ValueKey('feed-preferences')));
      await t.pumpAndSettle();
      for (final k in ['Cat-1', 'Hedgehog-1', 'Dog--1']) {
        await t.tap(find.byKey(ValueKey('pref-$k')));
      }
    }),
  );
  testWidgets(
    'learning switch',
    (t) => scene(t, '38_feed_belajar', () async {
      await t.tap(find.byKey(const ValueKey('feed-preferences')));
      await t.pumpAndSettle();
      await t.drag(find.byType(ListView).last, const Offset(0, -900));
    }),
  );
  testWidgets(
    'suggestions after the friends feed',
    (t) => scene(t, '39_disarankan', () async {
      await t.dragUntilVisible(
        find.byKey(const ValueKey('suggested')),
        find.byType(ListView).first,
        const Offset(0, -300),
        maxIteration: 60,
      );
      await t.pumpAndSettle();
      await t.drag(find.byType(ListView).first, const Offset(0, 250));
    }, suggestions: true),
  );
  testWidgets(
    'feed with favourite animals',
    (t) => scene(t, '37_feed_disesuaikan', () async {
      await t.tap(find.byKey(const ValueKey('feed-preferences')));
      await t.pumpAndSettle();
      for (final k in ['Cat-1', 'Hedgehog-1', 'Dog--1']) {
        await t.tap(find.byKey(ValueKey('pref-$k')));
      }
      await t.tap(find.byKey(const ValueKey('save-preferences')));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 6));
    }),
  );
  testWidgets('feed', (t) => scene(t, '30_feed_baru', () async {}));
  testWidgets(
    'explore',
    (t) => scene(t, '31_jelajah_baru', () => t.tap(find.text('Jelajah'))),
  );
  testWidgets(
    'activity',
    (t) => scene(
      t,
      '32_aktivitas',
      () => t.tap(find.byKey(const ValueKey('activity'))),
    ),
  );
  testWidgets(
    'comments',
    (t) => scene(t, '33_komentar', () async {
      final link = find.text('Lihat semua 4 komentar').first;
      await t.ensureVisible(link);
      await t.pumpAndSettle();
      await t.tap(link);
      await t.pumpAndSettle();
      await t.drag(find.byType(Scrollable).last, const Offset(0, -600));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('reply-a')));
    }),
  );
  testWidgets(
    'saved',
    (t) => scene(t, '34_tersimpan', () async {
      await t.tap(find.text('Profil saya'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('profile-tab-3')));
    }),
  );
  testWidgets(
    'home tab with the smaller type',
    (t) => scene(t, '35_beranda_font', () => t.tap(find.text('Beranda'))),
  );
}
