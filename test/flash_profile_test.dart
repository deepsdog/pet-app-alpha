// 0.6.5: Flash (quick camera photos for friends) and the Instagram-style
// profile (stats, pet circles that filter the grid, tabs, edit profile).
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kumpaw/l10n/language.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/flash_screens.dart';
import 'package:kumpaw/screens/pet_posts_screens.dart' show PostTile;
import 'package:kumpaw/screens/profile_screens.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/flash.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:kumpaw/services/social.dart';

import 'connected_test.dart' show FakeBackend, fakeGps, fakePicker;
import 'pet_posts_test.dart' show FakePosts;

class FakeFlash implements FlashBackend {
  final calls = <String>[];
  List<FlashTrayItem> trayRows;
  Map<String, List<FriendFlash>> friends;
  List<MyFlash> mine;
  List<FlashViewer> viewerRows;
  FlashStatus statusRow;
  bool broken;
  Uint8List? sentJpeg;
  FakeFlash({
    this.trayRows = const [],
    this.friends = const {},
    this.mine = const [],
    this.viewerRows = const [],
    this.statusRow = const FlashStatus(),
    this.broken = false,
  });

  @override
  String get myId => 'me';
  @override
  Future<List<FlashTrayItem>> tray() async {
    if (broken) throw StateError('function flash_tray does not exist');
    calls.add('tray');
    return trayRows;
  }

  @override
  Future<List<FriendFlash>> friendFlashes(String ownerId) async =>
      friends[ownerId] ?? const [];
  @override
  Future<String?> open(String flashId) async {
    calls.add('open:$flashId');
    return null; // no network images in tests
  }

  @override
  Future<void> react(String flashId, String? reaction) async =>
      calls.add('react:$flashId:$reaction');
  @override
  Future<List<MyFlash>> myFlashes() async {
    if (broken) throw StateError('missing');
    return mine;
  }

  @override
  Future<List<FlashViewer>> viewers(String flashId) async => viewerRows;
  @override
  Future<FlashStatus> status(String ownerId) async => statusRow;
  @override
  Future<void> setMute(String ownerId, bool mute) async =>
      calls.add('mute:$ownerId:$mute');
  @override
  Future<String> send(Uint8List jpeg, {String? caption}) async {
    sentJpeg = jpeg;
    calls.add('send:${caption ?? ''}');
    return 'f-new';
  }

  @override
  Future<void> delete(String flashId) async => calls.add('delete:$flashId');
  @override
  Future<String?> mediaUrl(String path) async => null;
  @override
  Future<int> cleanup() async {
    calls.add('cleanup');
    return 0;
  }
}

/// Backend whose own profile and a friend's profile are known.
class ProfileBackend extends FakeBackend {
  String connectionOf = 'accepted';
  final saved = <String>[];
  String myName = 'Pak D';
  String? myBio = 'Papa Bruno & Kiki';
  @override
  Future<OwnerProfile> ownerProfile(String ownerId) async => ownerId == 'me'
      ? OwnerProfile(
          ownerId: 'me',
          displayName: myName,
          connection: 'self',
          bio: myBio,
          pets: const [
            ShowcasePet(id: 'b', name: 'Bruno', species: 'Dog'),
            ShowcasePet(id: 'k', name: 'Kiki', species: 'Cat'),
          ],
        )
      : OwnerProfile(
          ownerId: ownerId,
          displayName: 'Sari',
          connection: connectionOf,
          pets: const [ShowcasePet(id: 'm', name: 'Mochi', species: 'Cat')],
        );
  @override
  Future<void> saveProfile(String n) async {
    saved.add('name:$n');
    myName = n;
  }

  @override
  Future<void> saveBio(String bio) async {
    saved.add('bio:$bio');
    myBio = bio;
  }
}

PetPost pp(
  String id,
  String pet, {
  String kind = 'photo',
  String owner = 'me',
}) => PetPost(
  id: id,
  ownerId: owner,
  ownerName: 'Pak D',
  petId: pet,
  petName: pet == 'b' ? 'Bruno' : 'Kiki',
  petSpecies: 'Dog',
  kind: kind,
  mediaPath: '$owner/p/$id',
  createdAt: DateTime(2026, 12, 12),
);

Future<Uint8List?> camera() async {
  final im = img.Image(width: 2400, height: 3200);
  im.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational(6, 1);
  return img.encodeJpg(im);
}

Future<void> pump(WidgetTester tester, Widget w) async {
  tester.view.physicalSize = const Size(1200, 4000);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(MaterialApp(home: w));
  await tester.pumpAndSettle();
}

void main() {
  test('compact numbers', () {
    expect(compactCount(999), '999');
    expect(compactCount(1200), '1,2 rb');
    expect(compactCount(1000), '1 rb');
    expect(compactCount(12500), '12 rb');
    expect(compactCount(1500000), '1,5 jt');
  });

  test('Flash photo: shrunk to 1080 px and location removed', () async {
    final out = img.decodeJpg(prepareFlashPhoto((await camera())!))!;
    expect(out.height, maxFlashEdge);
    expect(out.exif.gpsIfd.isEmpty, isTrue);
    expect(() => prepareFlashPhoto(Uint8List(10)), throwsA(isA<FlashError>()));
  });

  test('reactions and time labels', () {
    expect(reactionEmoji('paw'), '🐾');
    expect(reactionEmoji('nope'), isNull);
    final now = DateTime(2026, 12, 13, 12);
    expect(
      flashAgo(now.subtract(const Duration(seconds: 20)), now),
      'baru saja',
    );
    expect(flashAgo(now.subtract(const Duration(minutes: 5)), now), '5 mnt');
    expect(flashAgo(now.subtract(const Duration(hours: 3)), now), '3 jam');
    final f = MyFlash(
      id: 'x',
      mediaPath: 'me/f/x.jpg',
      createdAt: now.subtract(const Duration(hours: 25)),
      expiresAt: now.subtract(const Duration(hours: 1)),
    );
    expect(f.isLive(now), isFalse);
  });

  testWidgets('feed shows Flash circles; open, react, reply, mute', (
    tester,
  ) async {
    final flash = FakeFlash(
      trayRows: [
        FlashTrayItem(
          ownerId: 'o2',
          ownerName: 'Sari',
          unseen: 2,
          latestAt: DateTime(2026, 12, 13),
        ),
      ],
      friends: {
        'o2': [
          FriendFlash(
            id: 'f1',
            caption: 'Mochi bangun tidur',
            createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
            expiresAt: DateTime.now().add(const Duration(hours: 23)),
          ),
          FriendFlash(
            id: 'f2',
            createdAt: DateTime.now(),
            expiresAt: DateTime.now().add(const Duration(hours: 24)),
          ),
        ],
      },
    );
    final api = ProfileBackend()
      ..posts = FakePosts([])
      ..flash = flash;
    await pump(
      tester,
      ConnectedHome(
        backend: api,
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Anabul'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('flash-row')), findsOneWidget);
    expect(flash.calls, contains('cleanup'));
    expect(find.text('2'), findsOneWidget, reason: 'unseen count badge');
    await tester.tap(find.byKey(const ValueKey('flash-o2')));
    await tester.pumpAndSettle();
    expect(flash.calls, contains('open:f1'));
    expect(find.text('Mochi bangun tidur'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('react-love')));
    await tester.pumpAndSettle();
    expect(flash.calls, contains('react:f1:love'));
    await tester.enterText(find.byKey(const ValueKey('flash-reply')), 'Lucu!');
    await tester.tap(find.byTooltip('Kirim balasan'));
    await tester.pumpAndSettle();
    expect(api.sent.single, contains('Lucu!'));
    expect(api.sent.single, contains('Flash'));
    await tester.tap(find.byTooltip('Menu lainnya'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bisukan Flash'));
    await tester.pumpAndSettle();
    expect(flash.calls, contains('mute:o2:true'));
    await tester.tap(find.byTooltip('Menu lainnya'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laporkan Flash'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Bukan hewan');
    await tester.pump();
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('report:o2'));
    expect(find.text('Laporan terkirim. Terima kasih.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('flash-next')));
    await tester.pumpAndSettle();
    expect(flash.calls, contains('open:f2'));
    expect(find.text('Selesai'), findsOneWidget);
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();
    expect(find.byType(FlashViewerScreen), findsNothing);
  });

  testWidgets('Flash row is hidden when the server has no Flash yet', (
    tester,
  ) async {
    final api = ProfileBackend()
      ..posts = FakePosts([])
      ..flash = FakeFlash(broken: true);
    await pump(
      tester,
      ConnectedHome(
        backend: api,
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Anabul'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('flash-row')), findsNothing);
    expect(find.byType(FlashRow, skipOffstage: false), findsWidgets);
    expect(find.text('Kabar teman'), findsOneWidget);
  });

  testWidgets('take and send a Flash; offensive caption refused', (
    tester,
  ) async {
    final flash = FakeFlash();
    await pump(tester, CreateFlashScreen(flash: flash, camera: camera));
    expect(find.text('Ambil ulang'), findsOneWidget, reason: 'camera opened');
    await tester.enterText(
      find.byKey(const ValueKey('flash-caption')),
      'dasar anjing',
    );
    await tester.tap(find.byKey(const ValueKey('flash-send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('kata kasar'), findsOneWidget);
    expect(flash.sentJpeg, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('flash-caption')),
      'Bruno siap jalan pagi',
    );
    await tester.tap(find.byKey(const ValueKey('flash-send')));
    await tester.pumpAndSettle();
    expect(flash.calls, contains('send:Bruno siap jalan pagi'));
    final sent = img.decodeJpg(flash.sentJpeg!)!;
    expect(sent.height, 1080);
    expect(sent.exif.gpsIfd.isEmpty, isTrue);
  });

  testWidgets('camera cancelled: nothing to send', (tester) async {
    final flash = FakeFlash();
    await pump(
      tester,
      CreateFlashScreen(flash: flash, camera: () async => null),
    );
    final send = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Kirim ke semua teman'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(send.onPressed, isNull);
    expect(find.byKey(const ValueKey('flash-shoot')), findsOneWidget);
  });

  testWidgets('my Flash archive: viewers with reactions, delete', (
    tester,
  ) async {
    final now = DateTime.now();
    final flash = FakeFlash(
      mine: [
        MyFlash(
          id: 'm1',
          mediaPath: 'me/f/1.jpg',
          caption: 'Pagi',
          createdAt: now.subtract(const Duration(hours: 2)),
          expiresAt: now.add(const Duration(hours: 22)),
          views: 1,
          reactions: 1,
        ),
      ],
      viewerRows: [
        FlashViewer(
          viewerId: 'o2',
          name: 'Sari',
          viewedAt: now,
          reaction: 'haha',
        ),
      ],
    );
    await pump(tester, MyFlashScreen(backend: FakeBackend(), flash: flash));
    await tester.tap(find.byKey(const ValueKey('my-flash-m1')));
    await tester.pumpAndSettle();
    expect(find.text('Sari'), findsOneWidget);
    expect(find.text('😂'), findsOneWidget);
    expect(find.textContaining('Aktif'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('flash-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    expect(flash.calls, contains('delete:m1'));
  });

  testWidgets('my profile: stats, pet circles filter, video tab, pets tab', (
    tester,
  ) async {
    final posts = FakePosts([
      pp('1', 'b'),
      pp('2', 'b', kind: 'video'),
      pp('3', 'k'),
    ]);
    final api = ProfileBackend()
      ..posts = posts
      ..flash = FakeFlash(
        mine: [
          MyFlash(
            id: 'm1',
            mediaPath: 'me/f/1.jpg',
            createdAt: DateTime.now(),
            expiresAt: DateTime.now().add(const Duration(hours: 24)),
          ),
        ],
      );
    await pump(
      tester,
      Scaffold(
        body: ProfileView(backend: api, ownerId: 'me'),
      ),
    );
    expect(find.text('Pak D'), findsOneWidget);
    expect(find.text('Unggahan'), findsOneWidget);
    expect(find.text('Teman'), findsOneWidget);
    expect(find.text('Reaksi'), findsOneWidget);
    expect(find.text('Papa Bruno & Kiki'), findsOneWidget);
    expect(find.textContaining('Bruno (Anjing)'), findsOneWidget);
    expect(find.byType(FlashBadge), findsOneWidget, reason: 'live Flash ring');
    expect(find.byType(PostTile), findsNWidgets(3));
    await tester.tap(find.byKey(const ValueKey('highlight-b')));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('profilePosts:me:pet=b'));
    expect(find.byType(PostTile), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('profile-tab-1')));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('profilePosts:me:pet=b:kind=video'));
    expect(find.byType(PostTile), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('highlight-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('profile-tab-2')));
    await tester.pumpAndSettle();
    expect(find.byType(PetShowcaseCard), findsNWidgets(2));
    // Avatar opens my Flash archive.
    await tester.tap(find.byKey(const ValueKey('profile-avatar')));
    await tester.pumpAndSettle();
    expect(find.byType(MyFlashScreen), findsOneWidget);
  });

  testWidgets('edit profile: name and bio saved, bad name refused', (
    tester,
  ) async {
    final api = ProfileBackend()..posts = FakePosts([]);
    await pump(
      tester,
      Scaffold(
        body: ProfileView(backend: api, ownerId: 'me'),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('edit-profile')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('edit-name')), 'Kontol');
    await tester.tap(find.byKey(const ValueKey('edit-save')));
    await tester.pumpAndSettle();
    expect(api.saved, isEmpty, reason: 'offensive name not saved');
    expect(find.textContaining('kata kasar'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('edit-name')),
      'Pak Dendy',
    );
    await tester.enterText(
      find.byKey(const ValueKey('edit-bio')),
      'Papa 2 anabul',
    );
    await tester.tap(find.byKey(const ValueKey('edit-save')));
    await tester.pumpAndSettle();
    expect(api.saved, ['name:Pak Dendy', 'bio:Papa 2 anabul']);
    expect(find.text('Pak Dendy'), findsOneWidget);
    expect(find.text('Papa 2 anabul'), findsOneWidget);
  });

  testWidgets("friend's profile: unseen Flash ring opens the viewer; mute", (
    tester,
  ) async {
    final flash = FakeFlash(
      statusRow: const FlashStatus(unseen: 1),
      friends: {
        'o2': [
          FriendFlash(
            id: 'f9',
            createdAt: DateTime.now(),
            expiresAt: DateTime.now().add(const Duration(hours: 24)),
          ),
        ],
      },
    );
    final api = ProfileBackend()
      ..posts = FakePosts([])
      ..flash = flash;
    await pump(
      tester,
      OwnerProfileScreen(backend: api, ownerId: 'o2', picker: fakePicker),
    );
    expect(find.text('Chat'), findsOneWidget);
    expect(find.byType(FlashBadge), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('profile-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bisukan Flash'));
    await tester.pumpAndSettle();
    expect(flash.calls, contains('mute:o2:true'));
    await tester.tap(find.byKey(const ValueKey('profile-avatar')));
    await tester.pumpAndSettle();
    expect(flash.calls, contains('open:f9'));
  });

  testWidgets('not a friend: add-friend button, no Flash menu', (tester) async {
    final api = ProfileBackend()
      ..connectionOf = 'none'
      ..posts = FakePosts([])
      ..flash = FakeFlash();
    await pump(
      tester,
      OwnerProfileScreen(backend: api, ownerId: 'o2', picker: fakePicker),
    );
    expect(find.text('Tambah teman'), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-menu')), findsNothing);
    expect(find.byType(FlashBadge), findsNothing);
    await tester.tap(find.text('Tambah teman'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('request:o2'));
  });

  testWidgets('profile and Flash follow the English setting', (tester) async {
    addTearDown(() => AppLanguage.instance.debugSet(AppLang.id));
    AppLanguage.instance.debugSet(AppLang.en);
    final api = ProfileBackend()
      ..posts = FakePosts([])
      ..flash = FakeFlash();
    await pump(
      tester,
      Scaffold(
        body: ProfileView(backend: api, ownerId: 'me'),
      ),
    );
    expect(find.text('Edit profile'), findsOneWidget);
    expect(find.text('Share profile'), findsOneWidget);
    expect(find.text('Posts'), findsOneWidget);
    expect(find.textContaining('Bruno (Dog)'), findsOneWidget);
    expect(compactCount(1200), '1.2K');
    await pump(tester, CreateFlashScreen(flash: FakeFlash(), camera: camera));
    expect(find.text('Send to all friends'), findsOneWidget);
  });
}
