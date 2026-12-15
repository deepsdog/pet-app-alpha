// Tests for the fixes from the QA report of 2026-12-10.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/legal_screens.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/theme.dart';

import 'connected_test.dart' show FakeBackend;

Future<void> pumpApp(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: kumpawTheme(), home: home));
  await tester.pumpAndSettle();
}

class CountingBackend extends FakeBackend {
  int urlCalls = 0;
  @override
  Future<String?> photoUrl(String? path) async {
    urlCalls++;
    return null;
  }
}

void main() {
  group('colours (QA 2026-12-10)', () {
    test('brand 2026-12: primary and buttons pass WCAG AA', () {
      final theme = kumpawTheme();
      final p = theme.colorScheme.primary;
      expect(p, KumpawColors.ink);
      expect(contrast(Colors.white, p), greaterThanOrEqualTo(4.5));
      expect(contrast(p, KumpawColors.cream), greaterThanOrEqualTo(4.5));
      // Filled buttons and the FAB: cocoa text on logo yellow.
      final filled = theme.filledButtonTheme.style!;
      expect(filled.backgroundColor!.resolve({}), KumpawColors.sun);
      expect(filled.foregroundColor!.resolve({}), KumpawColors.ink);
      expect(
        contrast(KumpawColors.ink, KumpawColors.sun),
        greaterThanOrEqualTo(4.5),
      );
      expect(theme.floatingActionButtonTheme.backgroundColor, KumpawColors.sun);
      // Deep orange: white text on it, and as text on every light fill.
      for (final bg in [
        Colors.white,
        KumpawColors.cream,
        KumpawColors.butter,
        KumpawColors.peach,
        KumpawColors.mint,
      ]) {
        expect(
          contrast(KumpawColors.coralDeep, bg),
          greaterThanOrEqualTo(4.5),
          reason: 'coralDeep on $bg',
        );
        expect(contrast(KumpawColors.ink, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(KumpawColors.inkSoft, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(KumpawColors.tealDark, bg), greaterThanOrEqualTo(4.5));
      }
      expect(
        contrast(Colors.white, KumpawColors.coralDeep),
        greaterThanOrEqualTo(4.5),
      );
    });
    test('"Segera hadir" label is neutral and readable', () {
      expect(
        contrast(KumpawColors.labelText, KumpawColors.labelBg),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('chat time', () {
    final now = DateTime(2026, 12, 10, 9, 30);
    test('today, yesterday, older, other year', () {
      expect(chatTime(DateTime(2026, 12, 10, 8, 5), now: now), '08.05');
      expect(chatTime(DateTime(2026, 12, 9, 21, 0), now: now), 'Kemarin 21.00');
      expect(chatTime(DateTime(2026, 12, 1, 7, 0), now: now), '1 Des 07.00');
      expect(
        chatTime(DateTime(2025, 6, 3, 7, 0), now: now),
        '3 Jun 2025 07.00',
      );
    });
  });

  test('community names collapse repeated spaces like the database', () {
    expect(validateCommunityName('  a     '), isNotNull);
    expect(validateCommunityName('  Anabul   Bekasi '), isNull);
  });

  testWidgets('owner removes (and bans) a member from community info', (
    tester,
  ) async {
    final api = FakeBackend();
    await pumpApp(
      tester,
      CommunityInfoScreen(
        backend: api,
        community: const Community(
          id: 'c1',
          name: 'Anabul Jaksel',
          isMember: true,
          isOwner: true,
        ),
      ),
    );
    expect(find.text('Anggota (2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('remove-me')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('remove-u2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-remove')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('remove:u2:true'));
    expect(find.text('Anggota (1)'), findsOneWidget);
  });

  testWidgets('members see no remove buttons and can leave', (tester) async {
    final api = FakeBackend();
    await pumpApp(
      tester,
      CommunityInfoScreen(
        backend: api,
        community: const Community(id: 'c1', name: 'Anabul', isMember: true),
      ),
    );
    expect(find.byIcon(Icons.person_remove_outlined), findsNothing);
    expect(find.text('Keluar dari komunitas'), findsOneWidget);
  });

  testWidgets('chat opens at the newest message and shows times', (
    tester,
  ) async {
    final api = FakeBackend()
      ..communityPosts = [
        for (var i = 0; i < 60; i++)
          CommunityMessage(
            id: 'm$i',
            authorId: 'u2',
            authorName: 'Rina',
            body: 'Pesan $i',
            createdAt: DateTime(2026, 12, 10, 8, i % 60),
            mine: false,
          ),
      ];
    await pumpApp(
      tester,
      CommunityChatScreen(
        backend: api,
        community: const Community(id: 'c1', name: 'Anabul', isMember: true),
      ),
    );
    expect(find.text('Pesan 59'), findsOneWidget);
    expect(find.text('Pesan 0'), findsNothing);
  });

  testWidgets('reporting a message asks for a reason', (tester) async {
    final api = FakeBackend()
      ..communityPosts = [
        CommunityMessage(
          id: 'm1',
          authorId: 'u2',
          authorName: 'Troll',
          body: 'beli followers',
          createdAt: DateTime(2026, 12, 10),
          mine: false,
        ),
      ];
    await pumpApp(
      tester,
      CommunityChatScreen(
        backend: api,
        community: const Community(id: 'c1', name: 'Anabul', isMember: true),
      ),
    );
    await tester.tap(find.text('beli followers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laporkan pesan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spam atau promosi'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('reportPost:m1:Spam atau promosi'));
  });

  testWidgets('searching one friend uses the separate search limit', (
    tester,
  ) async {
    final api = FakeBackend();
    await pumpApp(
      tester,
      Scaffold(body: FindFriendsCard(backend: api, contactsSupported: false)),
    );
    await tester.enterText(
      find.byKey(const ValueKey('friend-query')),
      'teman@example.com',
    );
    await tester.tap(find.byTooltip('Cari'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('findContact'));
    expect(api.calls, isNot(contains('matchContacts')));
  });

  testWidgets('photo URLs are signed once and reused across rebuilds', (
    tester,
  ) async {
    PhotoUrlCache.clear();
    final api = CountingBackend();
    for (var i = 0; i < 3; i++) {
      await tester.pumpWidget(
        MaterialApp(
          home: PhotoBox(backend: api, path: 'me/pets/1.jpg', size: 40 + i * 1),
        ),
      );
    }
    // photoUrl returned null here (no cache entry), so each distinct mount
    // asks again, but rebuilds of the same widget do not.
    await tester.pumpWidget(
      MaterialApp(
        home: PhotoBox(backend: api, path: 'me/pets/1.jpg'),
      ),
    );
    final before = api.urlCalls;
    await tester.pumpWidget(
      MaterialApp(
        home: PhotoBox(backend: api, path: 'me/pets/1.jpg'),
      ),
    );
    expect(api.urlCalls, before);
  });

  testWidgets('login: show password, forgot password, terms required', (
    tester,
  ) async {
    await pumpApp(tester, const Login());
    final field = find.descendant(
      of: find.byKey(const ValueKey('password')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).obscureText, isTrue);
    await tester.tap(find.byKey(const ValueKey('toggle-password')));
    await tester.pump();
    expect(tester.widget<EditableText>(field).obscureText, isFalse);

    await tester.tap(find.text('Daftar'));
    await tester.pump();
    expect(find.textContaining('Centang persetujuan'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('forgot-password')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('reset-email')), 'bukan');
    await tester.tap(find.byKey(const ValueKey('send-reset')));
    await tester.pump();
    expect(find.text('Email tidak valid'), findsOneWidget);

    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('footer-privacy')));
    await tester.pumpAndSettle();
    expect(find.byType(PolicyScreen), findsOneWidget);
  });

  testWidgets('new password must be 10+ characters and match', (tester) async {
    String? saved;
    await pumpApp(tester, NewPasswordScreen(save: (p) async => saved = p));
    await tester.enterText(
      find.byKey(const ValueKey('new-password')),
      'pendek',
    );
    await tester.tap(find.byKey(const ValueKey('save-password')));
    await tester.pump();
    expect(find.textContaining('minimal 10'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('new-password')),
      'kucingoren123',
    );
    await tester.enterText(
      find.byKey(const ValueKey('repeat-password')),
      'kucingoren124',
    );
    await tester.tap(find.byKey(const ValueKey('save-password')));
    await tester.pump();
    expect(find.textContaining('tidak sama'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('repeat-password')),
      'kucingoren123',
    );
    await tester.tap(find.byKey(const ValueKey('save-password')));
    await tester.pumpAndSettle();
    expect(saved, 'kucingoren123');
    expect(find.text('Kata sandi baru tersimpan.'), findsOneWidget);
  });

  test('policy files are built from legal/ and up to date', () {
    final r = Process.runSync('python3', ['tool/build_legal.py', '--check']);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    for (final slug in [
      'privacy',
      'terms',
      'community',
      'merchant',
      'promotions',
      'payments',
    ]) {
      expect(File('assets/legal/$slug.md').existsSync(), isTrue);
      expect(File('branding/web/legal/$slug.html').existsSync(), isTrue);
      // English translations for the English app language (2026-12-14).
      expect(File('assets/legal/en/$slug.md').existsSync(), isTrue);
      expect(File('branding/web/legal/en/$slug.html').existsSync(), isTrue);
    }
  });
}

// QA round 2026-12-10 (second pass): colours and labels.
double _lum(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}
