// Unique profile links (048).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/profile_link_host.dart';
import 'package:kumpaw/screens/profile_screens.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/profile_links.dart';
import 'package:kumpaw/services/social.dart';
import 'package:kumpaw/services/social_login.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connected_test.dart' show FakeBackend, fakePicker;
import 'friend_suggestions_test.dart' show ClosedBackend, FakeSuggestions;
import 'pet_posts_test.dart' show FakePosts;

const c1 = '3f9a1c07be42', c2 = '0123456789ab';

class FakeLinks implements ProfileLinkBackend {
  String code = c1;
  String? owner = 'o2';
  bool fail = false;
  final opened = <String>[];
  @override
  Future<String> myCode({bool renew = false}) async {
    if (fail) throw Exception('offline');
    if (renew) code = c2;
    return code;
  }

  @override
  Future<String?> open(String code) async {
    if (fail) throw Exception('offline');
    opened.add(code);
    return owner;
  }
}

class SelfBackend extends FakeBackend {
  @override
  Future<OwnerProfile> ownerProfile(String ownerId) async => OwnerProfile(
    ownerId: ownerId,
    displayName: 'Budi',
    connection: 'self',
    pets: const [],
  );
}

void main() {
  final pending = PendingProfileLink.instance;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await pending.reset();
  });

  test('recognises only profile links', () {
    String? code(String s) => profileLinkCode(Uri.parse(s));
    expect(code('https://kumpaw.id/u/$c1'), c1);
    expect(code('https://kumpaw.id/u/${c1.toUpperCase()}/?fbclid=x#/'), c1);
    expect(code('https://deepsdog.github.io/pet-app-alpha/u/$c1'), c1);
    expect(code('com.qodetech.kumpaw://u/$c1'), c1);
    expect(profileLinkCode(profileAppUri(c1)), c1);
    expect(profileLinkCode(Uri.parse(profileUrl(c1))), c1);
    for (final s in [
      'https://kumpaw.id/',
      'https://kumpaw.id/u/',
      'https://kumpaw.id/u/abc',
      'https://kumpaw.id/x/$c1',
      'com.qodetech.kumpaw://login-callback?code=$c1',
    ]) {
      expect(code(s), isNull, reason: s);
    }
  });

  test('social sign-in returns to the plain address', () {
    expect(
      webAuthReturn(Uri.parse('https://kumpaw.id/u/$c1')),
      'https://kumpaw.id/',
    );
    expect(
      webAuthReturn(Uri.parse('https://x.github.io/pet-app-alpha/u/$c1')),
      'https://x.github.io/pet-app-alpha/',
    );
  });

  test('a tapped link survives a restart, once, for a day', () async {
    final taps = StreamController<Uri>();
    final link = Uri.parse(profileUrl(c1));
    await pending.start(initial: Future.value(link), links: taps.stream);
    expect(pending.code, c1);
    await Future<void>.delayed(Duration.zero);

    // Signed in through Google: the page starts again without the link.
    await pending.reset();
    await pending.start(
      initial: Future.value(Uri.parse('https://kumpaw.id/')),
      links: const Stream.empty(),
    );
    expect(pending.take(), c1);
    expect(pending.take(), isNull);
    await Future<void>.delayed(Duration.zero);
    await pending.reset();
    await pending.start(initial: Future.value(), links: const Stream.empty());
    expect(pending.code, isNull);

    final old = DateTime.now().subtract(const Duration(days: 2));
    SharedPreferences.setMockInitialValues({
      PendingProfileLink.prefsKey: '$c1|${old.toIso8601String()}',
    });
    await pending.reset();
    await pending.start(initial: Future.value(), links: const Stream.empty());
    expect(pending.code, isNull);
    await taps.close();
  });

  test('the starting link reported twice opens once', () {
    expect(pending.handle(Uri.parse(profileUrl(c1))), isTrue);
    expect(pending.take(), c1);
    expect(pending.handle(Uri.parse(profileUrl(c1))), isTrue);
    expect(pending.code, isNull);
    pending.handle(Uri.parse(profileUrl(c2)));
    expect(pending.code, c2);
  });

  Future<(ClosedBackend, FakeLinks)> host(WidgetTester t) async {
    final links = FakeLinks();
    final api = ClosedBackend()
      ..connection = 'none'
      ..posts = FakePosts([])
      ..profileLinks = links;
    api.suggestions = FakeSuggestions(api);
    await t.pumpWidget(
      MaterialApp(
        home: ProfileLinkHost(
          backend: api,
          picker: fakePicker,
          child: const Scaffold(body: Text('Beranda')),
        ),
      ),
    );
    await t.pumpAndSettle();
    return (api, links);
  }

  testWidgets('opens the profile at the start, then add friend', (t) async {
    pending.handle(Uri.parse(profileUrl(c1)));
    final (api, links) = await host(t);
    expect(links.opened, [c1]);
    expect(find.byType(OwnerProfileScreen), findsOneWidget);
    expect(find.text('Sari'), findsWidgets);
    await t.tap(find.text('Tambah teman'));
    await t.pumpAndSettle();
    expect(api.calls, contains('request:o2'));
  });

  testWidgets('opens a link tapped while the app is open', (t) async {
    final (_, links) = await host(t);
    expect(find.byType(OwnerProfileScreen), findsNothing);
    pending.handle(Uri.parse(profileUrl(c2)));
    await t.pumpAndSettle();
    expect(links.opened, [c2]);
    expect(find.byType(OwnerProfileScreen), findsOneWidget);
  });

  testWidgets('replaced link and offline', (t) async {
    final (_, links) = await host(t);
    links.owner = null;
    pending.handle(Uri.parse(profileUrl(c1)));
    await t.pumpAndSettle();
    expect(find.textContaining('tidak berlaku lagi'), findsOneWidget);
    await t.pumpAndSettle(const Duration(seconds: 6));

    links
      ..owner = 'o2'
      ..fail = true;
    pending.handle(Uri.parse(profileUrl(c2)));
    await t.pumpAndSettle();
    links.fail = false;
    await t.tap(find.text('Coba lagi'));
    await t.pumpAndSettle();
    expect(find.byType(OwnerProfileScreen), findsOneWidget);
  });

  testWidgets('sign-in page tells about the waiting profile', (t) async {
    final went = <Uri>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PendingProfileCard(
            offerApp: true,
            open: (u) async {
              went.add(u);
              return true;
            },
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('pending-profile')), findsNothing);
    pending.handle(Uri.parse(profileUrl(c1)));
    await t.pump();
    expect(find.byKey(const ValueKey('pending-profile')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('open-in-app')));
    expect('${went.single}', 'com.qodetech.kumpaw://u/$c1');
  });

  testWidgets('own profile: copy, share and replace the link', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    t.view.physicalSize = const Size(400, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final went = <Uri>[];
    final links = FakeLinks();
    final api = SelfBackend()
      ..posts = FakePosts([])
      ..profileLinks = links;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileView(
            backend: api,
            ownerId: 'me',
            openUrl: (u) async {
              went.add(u);
              return true;
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('kumpaw.id/u/$c1'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('profile-link')));
    await t.pumpAndSettle();
    expect(copied, 'https://kumpaw.id/u/$c1');

    final share = find.byKey(const ValueKey('share-profile'));
    await t.tap(share);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('invite-whatsapp')));
    await t.pumpAndSettle();
    expect(
      went.single.queryParameters['text'],
      allOf(contains('Budi'), contains('https://kumpaw.id/u/$c1')),
    );

    await t.tap(share);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('profile-link-renew')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('profile-link-renew-yes')));
    await t.pumpAndSettle();
    expect(find.text('kumpaw.id/u/$c2'), findsOneWidget);

    await t.tap(share);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('invite-copy')));
    await t.pumpAndSettle();
    expect(copied, 'https://kumpaw.id/u/$c2');
  });

  testWidgets('older server: sharing without a link', (t) async {
    final api = SelfBackend()
      ..posts = FakePosts([])
      ..profileLinks = (FakeLinks()..fail = true);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileView(backend: api, ownerId: 'me'),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('profile-link')), findsNothing);
    await t.tap(find.byKey(const ValueKey('share-profile')));
    await t.pumpAndSettle();
    expect(find.text('Salin pesan undangan'), findsOneWidget);
  });
}
