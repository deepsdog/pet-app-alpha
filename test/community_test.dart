import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/theme.dart';

import 'connected_test.dart' show FakeBackend;

Widget host(Widget child) => MaterialApp(
  theme: kumpawTheme(),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  group('contact normalisation and hashing', () {
    test('Indonesian phone formats normalise to one value', () {
      for (final v in [
        '0812-3456-7890',
        '+62 812 3456 7890',
        '62812 34567890',
        '812-3456-7890',
        '0062 812 3456 7890',
      ]) {
        expect(normalizePhone(v), '6281234567890', reason: v);
      }
      expect(normalizePhone('123'), isNull);
    });
    test('emails are trimmed and lower-cased; invalid ignored', () {
      expect(normalizeEmail('  Budi.S@Mail.COM '), 'budi.s@mail.com');
      expect(normalizeEmail('not-an-email'), isNull);
    });
    test('only SHA-256 hashes leave the device', () {
      final h = contactHashes(['a@b.co', 'A@B.co '], ['0812 3456 7890', 'x']);
      expect(h, hasLength(2));
      expect(h.every((x) => RegExp(r'^[0-9a-f]{64}$').hasMatch(x)), isTrue);
      expect(h.contains(contactHash('6281234567890')), isTrue);
      expect(h.any((x) => x.contains('0812') || x.contains('@')), isFalse);
    });
    test('hash list is capped', () {
      final phones = [
        for (var i = 0; i < 3000; i++) '0812${i.toString().padLeft(7, '0')}',
      ];
      expect(contactHashes(const [], phones), hasLength(2000));
    });
    test('community name validation mirrors the database', () {
      expect(validateCommunityName('ab'), isNotNull);
      expect(validateCommunityName('Anabul Jaksel'), isNull);
    });
  });

  testWidgets('contact sync asks consent, sends hashes, can add a friend', (
    tester,
  ) async {
    final api = FakeBackend()
      ..contactResults = [
        const ContactMatch(userId: 'u2', displayName: 'Sari', status: 'none'),
      ];
    var read = 0;
    await tester.pumpWidget(
      host(
        FindFriendsCard(
          backend: api,
          contactsSupported: true,
          contactReader: () async {
            read++;
            return (emails: ['sari@mail.com'], phones: ['0812 3456 7890']);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sync-contacts')));
    await tester.pumpAndSettle();
    expect(find.text('Sambungkan kontak?'), findsOneWidget);
    expect(read, 0, reason: 'contacts are not read before consent');
    await tester.tap(find.text('Setuju'));
    await tester.pumpAndSettle();
    expect(read, 1);
    expect(api.lastHashes, hasLength(2));
    expect(api.lastHashes.contains(contactHash('6281234567890')), isTrue);
    expect(find.text('Sari'), findsOneWidget);
    await tester.tap(find.text('Tambah'));
    await tester.pumpAndSettle();
    expect(find.text('Menunggu'), findsOneWidget);
  });

  testWidgets('declining consent reads nothing; web hides contact button', (
    tester,
  ) async {
    final api = FakeBackend();
    var read = 0;
    await tester.pumpWidget(
      host(
        FindFriendsCard(
          backend: api,
          contactsSupported: true,
          contactReader: () async {
            read++;
            return null;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sync-contacts')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(read, 0);
    expect(api.calls.contains('matchContacts'), isFalse);

    await tester.pumpWidget(
      host(FindFriendsCard(backend: api, contactsSupported: false)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sync-contacts')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('friend-query')),
      '0812 3456 7890',
    );
    await tester.tap(find.byTooltip('Cari'));
    await tester.pumpAndSettle();
    expect(api.lastHashes, [contactHash('6281234567890')]);
  });

  testWidgets('discoverability switch is off by default and can be enabled', (
    tester,
  ) async {
    final api = FakeBackend();
    await tester.pumpWidget(
      host(FindFriendsCard(backend: api, contactsSupported: false)),
    );
    await tester.pumpAndSettle();
    final sw = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('discoverable')),
    );
    expect(sw.value, isFalse);
    await tester.tap(find.byKey(const ValueKey('discoverable')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('discoverable:true'));
  });

  testWidgets('create a community, then chat in it', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final api = FakeBackend()
      ..communityList = [
        const Community(id: 'x', name: 'Kucing Bekasi', memberCount: 4),
      ];
    await tester.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: CommunitiesTab(backend: api),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kucing Bekasi'), findsOneWidget);
    await tester.tap(find.text('Gabung'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('join:x'));

    await tester.tap(find.byKey(const ValueKey('create-community')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('community-name')), 'ab');
    await tester.tap(find.byKey(const ValueKey('community-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('3-60'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('community-name')),
      'Anabul Jaksel',
    );
    // A server error (e.g. daily limit) is shown inside the form.
    api.communityError = 'Batas komunitas tercapai';
    await tester.tap(find.byKey(const ValueKey('community-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('community-form-error')), findsOneWidget);
    api.communityError = null;
    await tester.tap(find.byKey(const ValueKey('community-save')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('createCommunity:Anabul Jaksel'));
    // After creating: offer to share the community.
    expect(find.text('Komunitas dibuat! 🎉'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('share-new-community')));
    await tester.pumpAndSettle();
    expect(find.text('Bagikan komunitas'), findsOneWidget);
    expect(find.byKey(const Key('invite-whatsapp')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10)); // close the sheet
    await tester.pumpAndSettle();
    expect(find.byType(CommunityChatScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('community-share')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('community-input')),
      'Halo semua!',
    );
    await tester.tap(find.byTooltip('Kirim'));
    await tester.pumpAndSettle();
    expect(find.text('Halo semua!'), findsOneWidget);
  });

  Future<void> pumpTab(WidgetTester tester, FakeBackend api) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: CommunitiesTab(backend: api),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the rule is explained in the list and the form', (tester) async {
    final api = FakeBackend()
      ..creation = const CommunityCreation(
        allowed: true,
        friends: 2,
        slotsLeft: 7,
      );
    await pumpTab(tester, api);
    expect(find.textContaining('7 pengguna lagi'), findsOneWidget);
    expect(find.textContaining('minimal 50 teman'), findsOneWidget);
    expect(find.textContaining('Premium selalu bisa'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('create-community')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('community-rule')), findsOneWidget);
    expect(find.text('Anda bisa membuat komunitas sekarang.'), findsOneWidget);
  });

  testWidgets('too few friends: form closed, with the current numbers', (
    tester,
  ) async {
    final api = FakeBackend()
      ..creation = const CommunityCreation(
        allowed: false,
        friends: 12,
        minFriends: 100,
      );
    await pumpTab(tester, api);
    await tester.tap(find.byKey(const ValueKey('create-community')));
    await tester.pumpAndSettle();
    expect(find.text('Teman Anda sekarang 12 dari 100.'), findsOneWidget);
    expect(find.textContaining('pengguna lagi'), findsNothing);
    final save = tester.widget<FilledButton>(
      find.byKey(const ValueKey('community-save')),
    );
    expect(save.onPressed, isNull);
  });

  testWidgets('the last place is taken while the form is open', (tester) async {
    final api = FakeBackend();
    await pumpTab(tester, api);
    await tester.tap(find.byKey(const ValueKey('create-community')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('community-name')),
      'Anabul Jaksel',
    );
    api
      ..communityError = 'Perlu minimal 50 teman'
      ..creation = const CommunityCreation(allowed: false, friends: 3);
    await tester.tap(find.byKey(const ValueKey('community-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('community-form-error')), findsOneWidget);
    expect(find.text('Teman Anda sekarang 3 dari 50.'), findsOneWidget);
  });

  testWidgets('older server: no rule shown, creating still works', (
    tester,
  ) async {
    final api = FakeBackend()..creationFails = true;
    await pumpTab(tester, api);
    expect(find.byKey(const ValueKey('community-rule')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('create-community')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('community-name')),
      'Anabul Jaksel',
    );
    await tester.tap(find.byKey(const ValueKey('community-save')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('createCommunity:Anabul Jaksel'));
  });

  testWidgets('iOS names Premium only to its members', (tester) async {
    await tester.pumpWidget(
      host(
        CommunityRuleCard(
          rule: const CommunityCreation(allowed: true, slotsLeft: 3),
          hidePremium: true,
        ),
      ),
    );
    expect(find.textContaining('Premium'), findsNothing);
    await tester.pumpWidget(
      host(
        CommunityRuleCard(
          rule: const CommunityCreation(allowed: true, premium: true),
          hidePremium: true,
        ),
      ),
    );
    expect(find.textContaining('Premium'), findsWidgets);
  });

  testWidgets('tablet landscape: create form fits with the keyboard open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(2560, 900); // landscape + keyboard
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final api = FakeBackend();
    await tester.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: CommunitiesTab(backend: api),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-community')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('community-name')),
      'Anjing Kemang',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('community-save')));
    await tester.tap(find.byKey(const ValueKey('community-save')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('createCommunity:Anjing Kemang'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('owner edits community name and description', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final api = FakeBackend()
      ..communityList = [
        const Community(
          id: 'c1',
          name: 'Kucing Tebet',
          description: 'Lama',
          memberCount: 3,
          isMember: true,
          isOwner: true,
        ),
      ];
    await tester.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: CommunityChatScreen(
          backend: api,
          community: api.communityList[0],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Info komunitas'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edit-community')));
    await tester.pumpAndSettle();
    expect(find.text('Ubah info komunitas'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('community-name')),
      'Kucing Tebet Raya',
    );
    await tester.enterText(
      find.byKey(const ValueKey('community-description')),
      'Kumpul tiap Minggu',
    );
    await tester.tap(find.byKey(const ValueKey('community-save')));
    await tester.pumpAndSettle();
    expect(
      api.calls,
      contains('updateCommunity:c1:Kucing Tebet Raya:Kumpul tiap Minggu'),
    );
    expect(find.text('Kucing Tebet Raya'), findsWidgets);
    expect(find.text('Kumpul tiap Minggu'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    // The chat header shows the new name too.
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Kucing Tebet Raya'),
      ),
      findsOneWidget,
    );
  });

  final png = Uint8List.fromList(
    img.encodePng(img.Image(width: 900, height: 900, numChannels: 4)),
  );
  const owned = Community(
    id: 'c1',
    name: 'Kucing Tebet',
    photoPath: 'me/community/old.jpg',
    isMember: true,
    isOwner: true,
  );

  Future<Object?> openForm(
    WidgetTester tester,
    FakeBackend api, {
    Community? existing,
    Future<Uint8List?> Function()? picker,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    Object? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => result = await Navigator.push<Object?>(
                context,
                MaterialPageRoute(
                  builder: (_) => CommunityFormScreen(
                    backend: api,
                    existing: existing,
                    picker: picker ?? () async => png,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('create a community with a profile picture', (tester) async {
    final api = FakeBackend();
    await openForm(tester, api);
    await tapKey(tester, 'community-photo');
    expect(find.byKey(const ValueKey('community-photo-picked')), findsOne);
    expect(api.uploaded, isNull, reason: 'uploaded on save only');
    await tester.enterText(
      find.byKey(const ValueKey('community-name')),
      'Anabul Jaksel',
    );
    await tapKey(tester, 'community-save');
    final sent = img.decodeJpg(api.uploaded!)!;
    expect(sent.width, 640);
    expect(sent.getPixel(5, 5).r, greaterThan(250), reason: 'white, not black');
    expect(
      api.calls.any(
        (c) =>
            c.startsWith('setCommunityPhoto:') &&
            c.endsWith(':me/community/1.jpg'),
      ),
      isTrue,
    );
  });

  testWidgets('picture fails after creating: form closes with a notice', (
    tester,
  ) async {
    final api = FakeBackend()..communityPhotoFails = true;
    await openForm(tester, api);
    await tapKey(tester, 'community-photo');
    await tester.enterText(
      find.byKey(const ValueKey('community-name')),
      'Anabul Jaksel',
    );
    await tapKey(tester, 'community-save');
    expect(find.byType(CommunityFormScreen), findsNothing);
    expect(find.textContaining('gambarnya belum tersimpan'), findsOneWidget);
  });

  testWidgets('owner removes the picture; unchanged picture is not sent', (
    tester,
  ) async {
    final api = FakeBackend()..communityList = [owned];
    await openForm(tester, api, existing: owned);
    await tapKey(tester, 'community-save');
    expect(api.calls.where((c) => c.startsWith('setCommunityPhoto')), isEmpty);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'community-photo-remove');
    await tapKey(tester, 'community-save');
    expect(api.calls, contains('setCommunityPhoto:c1:null'));
  });

  testWidgets('unreadable picture shows an error', (tester) async {
    await openForm(
      tester,
      FakeBackend(),
      picker: () async => Uint8List.fromList([1, 2, 3]),
    );
    await tapKey(tester, 'community-photo');
    expect(find.byKey(const ValueKey('community-form-error')), findsOneWidget);
  });

  testWidgets('a member can report the picture but not edit it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final api = FakeBackend();
    await tester.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: CommunityInfoScreen(
          backend: api,
          community: const Community(
            id: 'c1',
            name: 'Kucing Tebet',
            photoPath: 'x/community/1.jpg',
            isMember: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edit-community')), findsNothing);
    await tapKey(tester, 'report-community-photo');
    await tester.tap(find.text('Konten tidak pantas'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('reportCommunityPhoto:c1:Konten tidak pantas'));
  });
}
