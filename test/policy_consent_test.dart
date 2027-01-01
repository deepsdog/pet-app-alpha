import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/policy_consent_screen.dart';
import 'package:kumpaw/screens/social_button.dart';
import 'package:kumpaw/services/policy_consent.dart';
import 'package:kumpaw/services/social.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show OAuthProvider;

import 'dart:convert';
import 'dart:io';

import 'connected_test.dart' show FakeBackend, fakePicker;

class _Consent implements PolicyConsent {
  bool ask;
  int fail;
  final log = <String>[];
  _Consent({this.ask = true, this.fail = 0});
  @override
  Future<bool> needed() async {
    if (fail-- > 0) throw Exception('offline');
    return ask;
  }

  @override
  Future<void> accept() async => log.add('accept');
  @override
  Future<void> refuse() async => log.add('refuse');
  @override
  Future<void> signOut() async => log.add('signout');
}

void main() {
  Future<void> show(WidgetTester t, _Consent c) async {
    await t.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: PolicyConsentGate(consent: c, child: const Text('APP')),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('new account must tick the box before the app opens', (t) async {
    final c = _Consent();
    await show(t, c);
    expect(find.text('APP'), findsNothing);
    final box = find.byKey(const ValueKey('consent-box'));
    expect(t.widget<CheckboxListTile>(box).value, isFalse);
    final next = find.byKey(const ValueKey('consent-continue'));
    await t.tap(next);
    await t.pumpAndSettle();
    expect(c.log, isEmpty);
    await t.tap(box);
    await t.pump();
    await t.tap(next);
    await t.pumpAndSettle();
    expect(c.log, ['accept']);
    expect(find.text('APP'), findsOneWidget);
  });

  testWidgets('existing account goes straight in', (t) async {
    await show(t, _Consent(ask: false));
    expect(find.text('APP'), findsOneWidget);
  });

  testWidgets('a failed check keeps the app closed and can be retried', (
    t,
  ) async {
    await show(t, _Consent(fail: 1));
    expect(find.text('APP'), findsNothing);
    expect(find.byKey(const ValueKey('consent-box')), findsNothing);
    await t.tap(find.byKey(const ValueKey('consent-retry')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('consent-box')), findsOneWidget);
  });

  testWidgets('refusing deletes the account only after confirmation', (
    t,
  ) async {
    final c = _Consent();
    // Room for the whole page in the narrower middle column.
    t.view.physicalSize = const Size(1200, 3000);
    addTearDown(t.view.reset);
    await show(t, c);
    await t.tap(find.byKey(const ValueKey('consent-refuse')));
    await t.pumpAndSettle();
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect(c.log, isEmpty);
    await t.tap(find.byKey(const ValueKey('consent-refuse')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('confirm-refuse')));
    await t.pumpAndSettle();
    expect(c.log, ['refuse']);
  });

  test('consent version follows the published policy version', () {
    final v = jsonDecode(File('legal/entity.json').readAsStringSync())['VERSI'];
    expect(policyConsentVersion, 'terms-privacy-$v');
  });

  testWidgets('Facebook button is blue', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: Scaffold(
          body: SocialButton(
            provider: OAuthProvider.facebook,
            onPressed: () {},
          ),
        ),
      ),
    );
    final b = t.widget<ButtonStyleButton>(
      find.byWidgetPredicate((w) => w is FilledButton),
    );
    expect(b.style!.backgroundColor!.resolve({}), const Color(0xff1877f2));
    expect(find.text('Masuk dengan Facebook'), findsOneWidget);
  });

  testWidgets('find and invite sit below the friends list, 80% size', (
    t,
  ) async {
    t.view.physicalSize = const Size(400, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = FakeBackend()
      ..conns = const [
        Connection(otherId: 'x', displayName: 'Sari', status: 'accepted'),
      ];
    await t.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: FriendsTab(backend: api, picker: fakePicker),
      ),
    );
    await t.pumpAndSettle();
    final invite = find.byKey(const Key('invite-friends'));
    final friend = t.getBottomLeft(find.text('Sari')).dy;
    expect(t.getTopLeft(find.text('Cari teman')).dy, greaterThan(friend));
    expect(t.getTopLeft(invite).dy, greaterThan(friend));
    final button = find.descendant(of: invite, matching: find.byType(Material));
    expect(t.getSize(button.first).height, 38);
  });
}
