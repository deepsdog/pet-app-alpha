// Previews of the 0.6.1 "Anabul" screens and the 0.6.5 profile + Flash. Run:
// flutter test tool/preview_posts_test.dart --update-goldens
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/flash_screens.dart';
import 'package:kumpaw/screens/pet_posts_screens.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/flash.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:kumpaw/services/social.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show fakeGps;
import '../test/flash_profile_test.dart' show FakeFlash;
import '../test/pet_posts_test.dart' show FakePosts, PetsBackend;
import 'preview_test.dart' show shoot, loadFont;

Future<Uint8List?> catPicker() async {
  final im = img.Image(width: 800, height: 800);
  img.fill(im, color: img.ColorRgb8(255, 225, 216));
  img.fillCircle(
    im,
    x: 400,
    y: 430,
    radius: 230,
    color: img.ColorRgb8(239, 111, 94),
  );
  img.fillCircle(
    im,
    x: 320,
    y: 380,
    radius: 30,
    color: img.ColorRgb8(74, 59, 53),
  );
  img.fillCircle(
    im,
    x: 480,
    y: 380,
    radius: 30,
    color: img.ColorRgb8(74, 59, 53),
  );
  return img.encodeJpg(im);
}

PetPost p(
  String id,
  String owner,
  String name,
  String pet,
  String kind,
  String cap,
  int likes,
  int comments,
) => PetPost(
  id: id,
  ownerId: owner,
  ownerName: name,
  petId: 'x$pet',
  petName: pet,
  petSpecies: 'Cat',
  kind: kind,
  mediaPath: '$owner/p/$id',
  createdAt: DateTime.now().subtract(
    Duration(hours: int.parse(id.substring(1))),
  ),
  caption: cap,
  durationS: kind == 'video' ? 14 : null,
  likeCount: likes,
  commentCount: comments,
  likedByMe: likes.isOdd,
);

class MeBackend extends PetsBackend {
  @override
  Future<OwnerProfile> ownerProfile(String ownerId) async => const OwnerProfile(
    ownerId: 'me',
    displayName: 'Pak D',
    connection: 'self',
    bio: 'Papa Bruno & Kiki',
    pets: [
      ShowcasePet(id: 'xBruno', name: 'Bruno', species: 'Dog'),
      ShowcasePet(id: 'xKiki', name: 'Kiki', species: 'Cat'),
    ],
  );
}

class SariBackend extends MeBackend {
  @override
  Future<OwnerProfile> ownerProfile(String ownerId) async => ownerId == 'o2'
      ? const OwnerProfile(
          ownerId: 'o2',
          displayName: 'Sari',
          connection: 'accepted',
          bio: 'Mama Mochi, suka grooming kucing',
          pets: [ShowcasePet(id: 'xMochi', name: 'Mochi', species: 'Cat')],
        )
      : super.ownerProfile(ownerId);
}

void main() {
  setUpAll(() async {
    // Fonts are loaded by preview_test.dart's setUpAll only when run there.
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
  final rows = [
    p(
      'p1',
      'o2',
      'Sari',
      'Mochi',
      'photo',
      'Mochi baru selesai grooming, wangi!',
      12,
      3,
    ),
    p('p2', 'me', 'Pak D', 'Bruno', 'video', 'Bruno main bola di taman', 8, 1),
    p('p3', 'me', 'Pak D', 'Bruno', 'photo', 'Tidur siang', 5, 0),
    p('p4', 'me', 'Pak D', 'Kiki', 'photo', '', 2, 0),
  ];

  testWidgets('anabul feed', (tester) async {
    final api = MeBackend()..posts = FakePosts(rows);
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: ConnectedHome(
          backend: api,
          locator: fakeGps,
          picker: catPicker,
          mapsEnabled: false,
        ),
      ),
      '11_anabul_feed',
      then: () async {
        await tester.tap(find.text('Anabul'));
      },
    );
  });

  testWidgets('anabul my profile', (tester) async {
    final api = MeBackend()..posts = FakePosts(rows);
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: ConnectedHome(
          backend: api,
          locator: fakeGps,
          picker: catPicker,
          mapsEnabled: false,
        ),
      ),
      '12_anabul_profil',
      then: () async {
        await tester.tap(find.text('Anabul'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Profil saya'));
      },
    );
  });

  testWidgets('create post', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: CreatePostScreen(
          backend: PetsBackend(),
          posts: FakePosts([]),
          photoPicker: catPicker,
        ),
      ),
      '13_unggah',
      then: () async {
        await tester.tap(find.byKey(const ValueKey('pick-photo')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('post-caption')),
          'Mochi pagi ini',
        );
      },
    );
  });

  testWidgets('report', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: PostDetailScreen(
          posts: FakePosts(rows),
          backend: PetsBackend(),
          post: rows.first,
        ),
      ),
      '14_laporkan',
      then: () async {
        await tester.tap(find.byKey(const ValueKey('post-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Laporkan'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('reason-not_pet')));
      },
    );
  });

  final now = DateTime.now();
  FakeFlash flash() => FakeFlash(
    trayRows: [
      FlashTrayItem(ownerId: 'o2', ownerName: 'Sari', unseen: 2, latestAt: now),
      FlashTrayItem(ownerId: 'o3', ownerName: 'Budi', unseen: 1, latestAt: now),
      FlashTrayItem(ownerId: 'o4', ownerName: 'Cici', unseen: 1, latestAt: now),
    ],
    friends: {
      'o2': [
        FriendFlash(
          id: 'f1',
          caption: 'Mochi baru bangun 😴',
          createdAt: now.subtract(const Duration(minutes: 12)),
          expiresAt: now.add(const Duration(hours: 23)),
        ),
        FriendFlash(
          id: 'f2',
          createdAt: now,
          expiresAt: now.add(const Duration(hours: 24)),
        ),
      ],
    },
    mine: [
      MyFlash(
        id: 'm1',
        mediaPath: 'me/f/1.jpg',
        caption: 'Bruno siap jalan pagi',
        createdAt: now.subtract(const Duration(hours: 2)),
        expiresAt: now.add(const Duration(hours: 22)),
        views: 3,
        reactions: 2,
      ),
    ],
    viewerRows: [
      FlashViewer(
        viewerId: 'o2',
        name: 'Sari',
        viewedAt: now,
        reaction: 'love',
      ),
      FlashViewer(
        viewerId: 'o3',
        name: 'Budi',
        viewedAt: now.subtract(const Duration(minutes: 40)),
        reaction: 'paw',
      ),
      FlashViewer(
        viewerId: 'o4',
        name: 'Cici',
        viewedAt: now.subtract(const Duration(hours: 1)),
      ),
    ],
  );

  Widget home(MeBackend api) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: kumpawTheme(),
    home: ConnectedHome(
      backend: api,
      locator: fakeGps,
      picker: catPicker,
      mapsEnabled: false,
    ),
  );

  testWidgets('profile instagram style', (tester) async {
    final api = MeBackend()
      ..posts = FakePosts(rows)
      ..flash = flash();
    await shoot(
      tester,
      home(api),
      '15_profil_baru',
      then: () async {
        await tester.tap(find.text('Anabul'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Profil saya'));
      },
    );
  });

  testWidgets('profile filtered by pet', (tester) async {
    final api = MeBackend()
      ..posts = FakePosts(rows)
      ..flash = flash();
    await shoot(
      tester,
      home(api),
      '16_profil_sorotan_bruno',
      then: () async {
        await tester.tap(find.text('Anabul'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Profil saya'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('highlight-xBruno')));
      },
    );
  });

  testWidgets('feed with Flash row', (tester) async {
    final api = MeBackend()
      ..posts = FakePosts(rows)
      ..flash = flash();
    await shoot(
      tester,
      home(api),
      '17_flash_di_kabar',
      then: () async {
        await tester.tap(find.text('Anabul'));
      },
    );
  });

  testWidgets('take a Flash', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: CreateFlashScreen(flash: flash(), camera: catPicker),
      ),
      '18_flash_kirim',
      then: () async {
        await tester.enterText(
          find.byKey(const ValueKey('flash-caption')),
          'Bruno siap jalan pagi',
        );
      },
    );
  });

  testWidgets('view a Flash', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: FlashViewerScreen(
          backend: MeBackend(),
          flash: flash(),
          ownerId: 'o2',
          ownerName: 'Sari',
        ),
      ),
      '19_flash_lihat',
      then: () async {
        await tester.tap(find.byKey(const ValueKey('react-love')));
      },
    );
  });

  testWidgets('my Flash: who saw it', (tester) async {
    final api = MeBackend();
    final f = flash();
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: MyFlashDetailScreen(backend: api, flash: f, item: f.mine.first),
      ),
      '20_flash_arsip',
    );
  });

  testWidgets("friend's profile with new Flash", (tester) async {
    final api = SariBackend()
      ..posts = FakePosts(rows)
      ..flash = FakeFlash(statusRow: const FlashStatus(unseen: 2));
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: OwnerProfileScreen(
          backend: api,
          ownerId: 'o2',
          picker: catPicker,
        ),
      ),
      '21_profil_teman',
    );
  });
}
