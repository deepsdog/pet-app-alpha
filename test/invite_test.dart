import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/invite.dart';
import 'package:kumpaw/theme.dart';

void main() {
  test('invite links: WhatsApp and email carry the message and link', () {
    final wa = whatsappInviteUri();
    expect(wa.host, 'wa.me');
    expect(wa.queryParameters['text'], contains('https://kumpaw.pages.dev'));
    final mail = emailInviteUri();
    expect(mail.scheme, 'mailto');
    expect(mail.toString(), contains('subject=Ayo%20gabung%20di%20Kumpaw'));
    expect(mail.toString(), isNot(contains('+')));
    expect(
      communityInviteMessage('Anabul Jaksel'),
      allOf(contains('"Anabul Jaksel"'), contains('tab Komunitas')),
    );
  });

  testWidgets('invite card text stays horizontal with the app theme', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1600); // narrow phone
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        home: const Scaffold(body: InviteCard()),
      ),
    );
    final title = tester.getSize(find.text('Ajak teman ke Kumpaw'));
    expect(title.width, greaterThan(150));
    expect(
      title.height,
      lessThan(60),
    ); // at most two lines, not stacked letters
    expect(tester.takeException(), isNull);
  });

  testWidgets('Undang opens the sheet and WhatsApp gets the message', (
    tester,
  ) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InviteCard(
            open: (u) async {
              opened.add(u);
              return true;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('invite-friends')));
    await tester.pumpAndSettle();
    expect(find.text('Undang teman ke Kumpaw'), findsOneWidget);
    await tester.tap(find.byKey(const Key('invite-whatsapp')));
    await tester.pumpAndSettle();
    expect(opened.single.host, 'wa.me');
    await tester.tap(find.byKey(const Key('invite-friends')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('invite-email')));
    await tester.pumpAndSettle();
    expect(opened.last.scheme, 'mailto');
  });

  testWidgets('if WhatsApp cannot open, the message is copied instead', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: InviteCard(open: (_) async => false)),
      ),
    );
    await tester.tap(find.byKey(const Key('invite-friends')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('invite-whatsapp')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pesan undangan sudah disalin'), findsOneWidget);
    expect(copied, contains('kumpaw.pages.dev'));
  });
}
