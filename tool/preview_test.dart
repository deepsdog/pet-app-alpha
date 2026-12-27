// Renders design previews (PNG) of the connected app with sample data.
// Run: flutter test tool/preview_test.dart --update-goldens
// Output: tool/preview/*.png. Not part of the normal test suite.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/legal_screens.dart';
import 'package:kumpaw/screens/merchant_listing_screens.dart';
import 'package:kumpaw/screens/policy_consent_screen.dart';
import 'package:kumpaw/screens/services_screens.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/services/policy_consent.dart';
import 'package:kumpaw/services/social.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show FakeBackend, fakePicker;

class _AskConsent implements PolicyConsent {
  @override
  Future<bool> needed() async => true;
  @override
  Future<void> accept() async {}
  @override
  Future<void> refuse() async {}
  @override
  Future<void> signOut() async {}
}

Future<void> loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(
      Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
    );
  }
  await loader.load();
}

Future<void> shoot(
  WidgetTester tester,
  Widget app,
  String name, {
  Future<void> Function()? then,
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  debugDisableShadows = false;
  addTearDown(() => debugDisableShadows = true);
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
  // Asset images (logo, mascot) load outside fake time: decode them first.
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await tester.pumpAndSettle();
  if (then != null) {
    await then();
    await tester.pumpAndSettle();
  }
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('preview/$name.png'),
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

  testWidgets('login', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: const Login(),
      ),
      '1_login',
    );
  });

  testWidgets('consent for a new Google/Facebook account', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: PolicyConsentGate(
          consent: _AskConsent(),
          child: const SizedBox(),
        ),
      ),
      '45_persetujuan',
    );
  });

  testWidgets('friends tab', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: FriendsTab(
          backend: FakeBackend()
            ..conns = const [
              Connection(
                otherId: '1',
                displayName: 'Sari',
                status: 'accepted',
                unread: 2,
              ),
              Connection(otherId: '2', displayName: 'Budi', status: 'accepted'),
              Connection(otherId: '3', displayName: 'Rina', status: 'accepted'),
            ],
          picker: fakePicker,
        ),
      ),
      '46_teman',
    );
  });

  testWidgets('find friends', (tester) async {
    final api = FakeBackend()
      ..contactResults = const [
        ContactMatch(userId: '1', displayName: 'Sari & Mochi', status: 'none'),
        ContactMatch(userId: '2', displayName: 'Budi', status: 'pending_sent'),
        ContactMatch(userId: '3', displayName: 'Rina', status: 'accepted'),
      ];
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: Scaffold(
          appBar: AppBar(title: const Text('Teman & Chat')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              FindFriendsCard(
                backend: api,
                contactsSupported: true,
                contactReader: () async =>
                    (emails: <String>['x@y.co'], phones: <String>[]),
              ),
            ],
          ),
        ),
      ),
      '2_find_friends',
      then: () async {
        await tester.tap(find.byKey(const ValueKey('sync-contacts')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Setuju'));
      },
    );
  });

  testWidgets('contact consent', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: Scaffold(
          appBar: AppBar(title: const Text('Teman & Chat')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              FindFriendsCard(backend: FakeBackend(), contactsSupported: true),
            ],
          ),
        ),
      ),
      '3_contact_consent',
      then: () => tester.tap(find.byKey(const ValueKey('sync-contacts'))),
    );
  });

  testWidgets('communities', (tester) async {
    final api = FakeBackend()
      ..communityList = const [
        Community(
          id: 'a',
          name: 'Anabul Jaksel',
          description: 'Pemilik hewan Jakarta Selatan',
          memberCount: 128,
          isMember: true,
        ),
        Community(
          id: 'b',
          name: 'Kucing Bekasi',
          description: 'Adopsi, tips, dan kopdar',
          memberCount: 54,
        ),
        Community(
          id: 'c',
          name: 'Corgi Lovers ID',
          description: 'Si kaki pendek se-Indonesia',
          memberCount: 312,
        ),
        Community(id: 'd', name: 'Kelinci Bandung', memberCount: 19),
      ];
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: CommunitiesTab(backend: api),
      ),
      '4_communities',
    );
  });

  testWidgets('community chat', (tester) async {
    final now = DateTime.now();
    final api = FakeBackend()
      ..communityPosts = [
        CommunityMessage(
          id: '1',
          authorId: 'r',
          authorName: 'Rina',
          body:
              'Halo semua! Ada yang mau jalan pagi bareng di GBK hari Minggu?',
          createdAt: now,
          mine: false,
        ),
        CommunityMessage(
          id: '2',
          authorId: 'b',
          authorName: 'Budi',
          body: 'Ikut! Milo sudah tidak sabar',
          createdAt: now,
          mine: false,
        ),
        CommunityMessage(
          id: '3',
          authorId: 'me',
          authorName: 'Saya',
          body: 'Aku bawa Mochi ya, jam 7 di pintu 5?',
          createdAt: now,
          mine: true,
        ),
        CommunityMessage(
          id: '4',
          authorId: 'r',
          authorName: 'Rina',
          body: 'Siap, sampai ketemu!',
          createdAt: now,
          mine: false,
        ),
      ];
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: CommunityChatScreen(
          backend: api,
          community: const Community(
            id: 'a',
            name: 'Anabul Jaksel',
            isMember: true,
          ),
        ),
      ),
      '5_community_chat',
    );
  });

  testWidgets('community info', (tester) async {
    final api = FakeBackend()
      ..members = const [
        CommunityMember(userId: 'me', displayName: 'Saya', role: 'owner'),
        CommunityMember(userId: 'r', displayName: 'Rina', role: 'member'),
        CommunityMember(userId: 'b', displayName: 'Budi', role: 'member'),
      ];
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: CommunityInfoScreen(
          backend: api,
          community: const Community(
            id: 'a',
            name: 'Anabul Jaksel',
            description: 'Pemilik hewan Jakarta Selatan',
            isMember: true,
            isOwner: true,
          ),
        ),
      ),
      '6_community_info',
    );
  });

  testWidgets('policy', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: const PolicyScreen(slug: 'privacy'),
      ),
      '7_policy',
    );
  });

  testWidgets('merchant categories', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: ServicesTab(
          backend: FakeBackend(),
          locator: () async => (lat: null, lng: null, error: null),
        ),
      ),
      '8_merchant_categories',
    );
  });

  testWidgets('merchant listing consent', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: MerchantListingScreen(
          backend: FakeBackend(),
          locator: () async => (lat: null, lng: null, error: null),
          applicationId: 'a1',
          businessName: 'Nama usaha',
        ),
      ),
      '11_merchant_listing',
    );
  });

  testWidgets('merchant form', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: MerchantApplicationScreen(backend: FakeBackend()),
      ),
      '9_merchant_form',
    );
  });

  testWidgets('merchant form consent', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: MerchantApplicationScreen(backend: FakeBackend()),
      ),
      '10_merchant_form_consent',
      then: () async {
        await tester.drag(find.byType(ListView), const Offset(0, -1100));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('apply-type-individual')));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -150));
      },
    );
  });
}
