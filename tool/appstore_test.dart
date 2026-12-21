// ignore_for_file: invalid_use_of_visible_for_testing_member
// App Store screenshots of the iOS build (0.7.1): raw iPhone 6.9" screens,
// 1290x2796, in Indonesian and English. Captions/frames are added by
// tool/appstore_frames.py. Run:
//   flutter test tool/appstore_test.dart --update-goldens
//   python3 tool/appstore_frames.py
// Sample people and pets are fictional; post photos are the Kumpaw mascot.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/l10n/language.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/services/flash.dart';
import 'package:kumpaw/services/live_location.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:kumpaw/services/social.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show FakeBackend, fakeGps;
import '../test/flash_profile_test.dart' show FakeFlash;
import '../test/live_inbox_test.dart' show FakeLive;
import '../test/pet_posts_test.dart' show FakePosts;
import 'preview_posts_test.dart' show MeBackend, catPicker;
import 'preview_test.dart' show loadFont;

const mediaHost = 'https://media.kumpaw.test/';

/// Posts whose photos come from tool/appstore/media (pre-loaded in the
/// image cache, so no network is used).
class MediaPosts extends FakePosts {
  MediaPosts(super.rows);
  @override
  Future<String?> postMediaUrl(String? path) async =>
      path == null ? null : '$mediaHost${path.split('/').last}';
}

Future<void> preloadMedia(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final f in Directory('tool/appstore/media').listSync()) {
      final name = f.uri.pathSegments.last.replaceAll('.png', '');
      final bytes = (f as File).readAsBytesSync();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final key = NetworkImage('$mediaHost$name');
      PaintingBinding.instance.imageCache.putIfAbsent(
        key,
        () => OneFrameImageStreamCompleter(
          Future.value(ImageInfo(image: frame.image)),
        ),
      );
    }
  });
}

Future<void> shootStore(
  WidgetTester tester,
  Widget home,
  String name, {
  Future<void> Function()? then,
}) async {
  tester.view.physicalSize = const Size(1290, 2796);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  debugDisableShadows = false;
  addTearDown(() => debugDisableShadows = true);
  await preloadMedia(tester);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: kumpawTheme(),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      final w = e.widget as Image;
      if (w.image is! NetworkImage) await precacheImage(w.image, e);
    }
  });
  await tester.pumpAndSettle();
  if (then != null) {
    await then();
    await tester.pumpAndSettle();
  }
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile(
      'appstore/raw/${AppLanguage.instance.lang.name}/$name.png',
    ),
  );
  // Live location cards keep timers: unmount before the test ends.
  await tester.pumpWidget(const SizedBox());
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
  tearDown(() => AppLanguage.instance.debugSet(AppLang.id));

  for (final lang in AppLang.values) {
    final en = lang == AppLang.en;
    String t(String id, String english) => en ? english : id;
    final now = DateTime.now();

    PetPost post(
      String id,
      String owner,
      String name,
      String pet,
      String species,
      String media,
      String cap,
      int likes,
      int comments,
      int hours,
    ) => PetPost(
      id: id,
      ownerId: owner,
      ownerName: name,
      petId: 'x$pet',
      petName: pet,
      petSpecies: species,
      kind: 'photo',
      mediaPath: '$owner/p/$media',
      createdAt: now.subtract(Duration(hours: hours)),
      caption: cap,
      likeCount: likes,
      commentCount: comments,
      likedByMe: likes.isOdd,
    );

    final rows = [
      post(
        'p1',
        'o2',
        'Sari',
        'Mochi',
        'Cat',
        'mochi',
        t(
          'Mochi baru selesai grooming, wangi!',
          'Mochi just got groomed, smells great!',
        ),
        24,
        5,
        1,
      ),
      post(
        'p2',
        'me',
        'Dimas',
        'Bruno',
        'Dog',
        'bruno',
        t(
          'Bruno siap jalan pagi di taman',
          'Bruno is ready for a morning walk',
        ),
        18,
        3,
        3,
      ),
      post(
        'p3',
        'me',
        'Dimas',
        'Kiki',
        'Cat',
        'kiki',
        t('Tidur siang', 'Nap time'),
        9,
        1,
        6,
      ),
      post(
        'p4',
        'me',
        'Dimas',
        'Bruno',
        'Dog',
        'both',
        t('Bestie sejak kecil', 'Best friends forever'),
        31,
        7,
        26,
      ),
      post('p5', 'me', 'Dimas', 'Bruno', 'Dog', 'mochi', '', 4, 0, 50),
      post('p6', 'me', 'Dimas', 'Kiki', 'Cat', 'bruno', '', 6, 0, 70),
    ];

    FakeFlash flash() => FakeFlash(
      trayRows: [
        FlashTrayItem(
          ownerId: 'o2',
          ownerName: 'Sari',
          unseen: 2,
          latestAt: now,
        ),
        FlashTrayItem(
          ownerId: 'o3',
          ownerName: 'Budi',
          unseen: 1,
          latestAt: now,
        ),
        FlashTrayItem(
          ownerId: 'o4',
          ownerName: 'Rina',
          unseen: 1,
          latestAt: now,
        ),
        FlashTrayItem(
          ownerId: 'o5',
          ownerName: 'Cici',
          unseen: 0,
          latestAt: now,
        ),
      ],
    );

    MeBackend me() => StoreMe(en)
      ..posts = MediaPosts(rows)
      ..flash = flash();

    Widget home(FakeBackend api) => ConnectedHome(
      backend: api,
      locator: fakeGps,
      picker: catPicker,
      mapsEnabled: false,
      merchantsLive: false,
      iosVariantOverride: true,
    );

    testWidgets('${lang.name} 1 feed', (tester) async {
      AppLanguage.instance.debugSet(lang);
      await shootStore(
        tester,
        home(me()),
        '1_feed',
        then: () async {
          await tester.tap(find.text(tr('Anabul')).last);
        },
      );
    });

    testWidgets('${lang.name} 2 profile', (tester) async {
      AppLanguage.instance.debugSet(lang);
      await shootStore(
        tester,
        home(me()),
        '2_profile',
        then: () async {
          await tester.tap(find.text(tr('Anabul')).last);
          await tester.pumpAndSettle();
          await tester.tap(find.text(tr('Profil saya')));
        },
      );
    });

    testWidgets('${lang.name} 3 live location', (tester) async {
      AppLanguage.instance.debugSet(lang);
      final live = FakeLive()
        ..session = LiveSession(
          startedAt: now,
          expiresAt: now.add(const Duration(minutes: 30)),
        )
        ..friendRows = [
          LiveFriend(
            ownerId: 'o2',
            name: 'Sari',
            latitude: -6.2,
            longitude: 106.8,
            accuracyM: 8,
            updatedAt: now.subtract(const Duration(minutes: 1)),
            expiresAt: now.add(const Duration(minutes: 20)),
          ),
          LiveFriend(
            ownerId: 'o3',
            name: 'Budi',
            latitude: -6.21,
            longitude: 106.81,
            accuracyM: 12,
            updatedAt: now.subtract(const Duration(minutes: 2)),
            expiresAt: now.add(const Duration(minutes: 40)),
          ),
        ];
      final api = me()..live = live;
      await shootStore(
        tester,
        home(api),
        '3_live',
        then: () async {
          await tester.tap(find.text(tr('Beranda')).last);
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.byKey(const Key('live-card')),
            400,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          final card = find.byKey(const Key('live-card'));
          final st = tester.state<ScrollableState>(
            find.ancestor(of: card, matching: find.byType(Scrollable)).first,
          );
          final top = tester.getTopLeft(card).dy;
          final bar = tester.getBottomLeft(find.byType(AppBar).last).dy;
          st.position.jumpTo(st.position.pixels + top - bar - 12);
        },
      );
    });

    testWidgets('${lang.name} 4 communities', (tester) async {
      AppLanguage.instance.debugSet(lang);
      final api = FakeBackend()
        ..communityList = [
          Community(
            id: 'a',
            name: 'Anabul Jaksel',
            description: t(
              'Pemilik hewan Jakarta Selatan',
              'Pet owners in South Jakarta',
            ),
            memberCount: 128,
            isMember: true,
          ),
          Community(
            id: 'b',
            name: 'Kucing Bekasi',
            description: t(
              'Adopsi, tips, dan kopdar',
              'Adoption, tips and meetups',
            ),
            memberCount: 54,
          ),
          Community(
            id: 'c',
            name: 'Corgi Lovers ID',
            description: t(
              'Si kaki pendek se-Indonesia',
              'Short legs, big hearts',
            ),
            memberCount: 312,
          ),
          Community(
            id: 'd',
            name: 'Kelinci Bandung',
            description: t('Rawat kelinci bareng', 'Rabbit care together'),
            memberCount: 19,
          ),
        ];
      await shootStore(tester, CommunitiesTab(backend: api), '4_communities');
    });

    testWidgets('${lang.name} 5 community chat', (tester) async {
      AppLanguage.instance.debugSet(lang);
      CommunityMessage m(String id, String who, String body, bool mine) =>
          CommunityMessage(
            id: id,
            authorId: mine ? 'me' : who,
            authorName: who,
            body: body,
            createdAt: now,
            mine: mine,
          );
      final api = FakeBackend()
        ..communityPosts = [
          m(
            '1',
            'Rina',
            t(
              'Halo semua! Ada yang mau jalan pagi bareng di GBK hari Minggu?',
              'Hi all! Anyone up for a morning walk at GBK on Sunday?',
            ),
            false,
          ),
          m(
            '2',
            'Budi',
            t('Ikut! Milo sudah tidak sabar', 'Count me in! Milo can\'t wait'),
            false,
          ),
          m(
            '3',
            'Dimas',
            t(
              'Aku bawa Bruno ya, jam 7 di pintu 5?',
              'I\'ll bring Bruno, 7 am at gate 5?',
            ),
            true,
          ),
          m(
            '4',
            'Rina',
            t('Siap, sampai ketemu!', 'Deal, see you there!'),
            false,
          ),
          m(
            '5',
            'Sari',
            t(
              'Mochi ikut juga dong, sekalian kenalan',
              'Mochi wants to join and say hi too',
            ),
            false,
          ),
        ];
      await shootStore(
        tester,
        CommunityChatScreen(
          backend: api,
          community: const Community(
            id: 'a',
            name: 'Anabul Jaksel',
            isMember: true,
          ),
        ),
        '5_community_chat',
      );
    });

    testWidgets('${lang.name} 6 friends', (tester) async {
      AppLanguage.instance.debugSet(lang);
      final api = me()
        ..conns = const [
          Connection(
            otherId: 'o2',
            displayName: 'Sari',
            status: 'accepted',
            unread: 2,
          ),
          Connection(
            otherId: 'o3',
            displayName: 'Budi',
            status: 'accepted',
            unread: 1,
          ),
          Connection(otherId: 'o4', displayName: 'Rina', status: 'accepted'),
          Connection(
            otherId: 'o5',
            displayName: 'Cici',
            status: 'pending_received',
          ),
        ];
      await shootStore(
        tester,
        home(api),
        '6_friends',
        then: () async {
          await tester.tap(find.text(tr('Teman')).last);
        },
      );
    });
  }
}

/// Profile and friends with sample names in the chosen language.
class StoreMe extends MeBackend {
  final bool en;
  StoreMe(this.en);
  @override
  Future<OwnerProfile> ownerProfile(String ownerId) async => OwnerProfile(
    ownerId: 'me',
    displayName: 'Dimas',
    connection: 'self',
    bio: en ? 'Dad of Bruno & Kiki' : 'Papa Bruno & Kiki',
    pets: const [
      ShowcasePet(id: 'xBruno', name: 'Bruno', species: 'Dog'),
      ShowcasePet(id: 'xKiki', name: 'Kiki', species: 'Cat'),
    ],
  );
}
