// Chat on a lost-pet announcement (044): text, photo, location, moderation.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/lost_pets_screens.dart';
import 'package:kumpaw/screens/push_screens.dart';
import 'package:kumpaw/services/lost_pets.dart';
import 'package:kumpaw/services/pet_posts.dart' show PostMediaError;
import 'package:kumpaw/services/push.dart';

import 'connected_test.dart' show fakeGps, fakePicker, tapVisible;
import 'lost_pets_test.dart' show FakeLost, pumpScreen, sampleAlert;

LostPetMessage msg(
  String id, {
  String body = 'Halo',
  bool mine = false,
  bool byOwner = false,
  bool canDelete = false,
  double? lat,
  double? lng,
  String? photo,
  int minutesAgo = 5,
}) => LostPetMessage(
  id: id,
  authorId: mine ? 'me' : 'u-$id',
  authorName: mine ? 'Saya' : 'Cici',
  body: body,
  lat: lat,
  lng: lng,
  photoPath: photo,
  createdAt: DateTime.now().subtract(Duration(minutes: minutesAgo)),
  mine: mine,
  byOwner: byOwner,
  canDelete: canDelete,
);

void main() {
  final opened = <Uri>[];
  setUp(opened.clear);

  Widget page(FakeLost lost, {bool openChat = false}) => LostPetDetailScreen(
    lost: lost,
    alert: lost.rows.first,
    locator: fakeGps,
    preciseLocator: () async =>
        (lat: -6.19512, lng: 106.83312, accuracy: 5.0, error: null),
    picker: fakePicker,
    mapsEnabled: false,
    openChat: openChat,
    open: (u) async {
      opened.add(u);
      return true;
    },
  );

  testWidgets('write a message with a photo and a location', (tester) async {
    final lost = FakeLost([sampleAlert()]);
    await pumpScreen(tester, page(lost));
    expect(find.textContaining('Belum ada pesan'), findsOneWidget);

    await tester.tap(find.byKey(const Key('lost-chat-send')));
    await tester.pumpAndSettle();
    expect(lost.calls.where((c) => c.startsWith('send')), isEmpty);

    await tester.tap(find.byKey(const Key('lost-chat-photo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lost-chat-photo-chip')), findsOneWidget);
    await tester.tap(find.byKey(const Key('lost-chat-location')));
    await tester.pumpAndSettle();
    expect(find.textContaining('terlihat oleh semua pengguna'), findsWidgets);
    await tester.tap(find.byKey(const Key('lost-location-mine')));
    await tester.pumpAndSettle();
    expect(find.text('Lokasi ditandai.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lost-location-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lost-chat-location-chip')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('lost-chat-input')), 'Di sini');
    await tester.tap(find.byKey(const Key('lost-chat-send')));
    await tester.pumpAndSettle();

    expect(lost.calls, contains('send:l1:Di sini:true:-6.19512:106.83312'));
    expect(find.byKey(const Key('lost-chat-photo-chip')), findsNothing);
    expect(find.byKey(const Key('lost-chat-location-chip')), findsNothing);
    expect(find.text('Di sini'), findsOneWidget, reason: 'input is empty');
    await tapVisible(tester, find.byKey(const Key('lost-message-map-new0')));
    expect(opened.single.host, 'www.google.com');
    expect(opened.single.queryParameters['query'], '-6.1951,106.8331');
  });

  testWidgets('a failed message stays in the input', (tester) async {
    final lost = FakeLost([sampleAlert()])
      ..sendError = const PostMediaError('Penuh');
    await pumpScreen(tester, page(lost));
    await tester.enterText(find.byKey(const Key('lost-chat-input')), 'Tes');
    await tester.tap(find.byKey(const Key('lost-chat-send')));
    await tester.pumpAndSettle();
    expect(find.text('Penuh'), findsOneWidget);
    expect(find.text('Tes'), findsOneWidget);
  });

  testWidgets('Google Maps links open, other links do not', (tester) async {
    final lost = FakeLost([sampleAlert()])
      ..chat = [
        msg('a', body: 'Lihat https://maps.app.goo.gl/abc123', byOwner: true),
        msg('b', body: 'https://evil.example/google.com/maps'),
      ];
    await pumpScreen(tester, page(lost));
    expect(find.text('Cici (pemilik)'), findsOneWidget);
    expect(find.byKey(const Key('lost-message-map-b')), findsNothing);
    await tapVisible(tester, find.byKey(const Key('lost-message-map-a')));
    expect('${opened.single}', 'https://maps.app.goo.gl/abc123');
  });

  testWidgets('delete, report and block', (tester) async {
    final lost = FakeLost([sampleAlert()])
      ..chat = [msg('a'), msg('b', mine: true, canDelete: true)];
    await pumpScreen(tester, page(lost));
    Future<void> menu(String id) =>
        tapVisible(tester, find.byKey(Key('lost-message-menu-$id')));

    await menu('b');
    expect(find.byKey(const Key('lost-message-report')), findsNothing);
    await tester.tap(find.byKey(const Key('lost-message-delete')));
    await tester.pumpAndSettle();
    expect(lost.calls, contains('deleteMessage:b'));
    expect(find.byKey(const ValueKey('lost-message-b')), findsNothing);

    await menu('a');
    expect(find.byKey(const Key('lost-message-delete')), findsNothing);
    await tester.tap(find.byKey(const Key('lost-message-report')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.flag_outlined).first);
    await tester.pumpAndSettle();
    expect(lost.calls, contains('reportMessage:a'));

    await menu('a');
    await tester.tap(find.byKey(const Key('lost-message-block')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Blokir'));
    await tester.pumpAndSettle();
    expect(lost.calls, contains('block:u-a'));
    expect(find.byKey(const ValueKey('lost-message-a')), findsNothing);
  });

  testWidgets('new messages arrive; older ones on request', (tester) async {
    final lost = FakeLost([sampleAlert()])
      ..chat = [
        for (var i = 0; i < 60; i++)
          msg('m$i', body: 'no $i', minutesAgo: 90 - i),
      ];
    await pumpScreen(tester, page(lost));
    expect(find.text('no 10'), findsOneWidget);
    expect(find.text('no 9'), findsNothing);
    await tapVisible(tester, find.byKey(const Key('lost-chat-older')));
    expect(find.text('no 0'), findsOneWidget);
    expect(find.byKey(const Key('lost-chat-older')), findsNothing);

    lost.chat = [...lost.chat, msg('last', body: 'baru', minutesAgo: 0)];
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
    expect(find.text('baru'), findsOneWidget);
    expect(find.text('no 0'), findsOneWidget, reason: 'older ones stay');
    expect(find.text('no 10'), findsOneWidget, reason: 'no gap');
  });

  testWidgets('closed: read only; no banner for the open chat', (tester) async {
    final lost = FakeLost([sampleAlert(mine: true, status: 'found')])
      ..chat = [msg('a')];
    await pumpScreen(tester, page(lost));
    expect(find.text('Halo'), findsOneWidget);
    expect(find.byKey(const Key('lost-chat-input')), findsNothing);
    PushEvent event(String ref) =>
        PushEvent(kind: 'lost_chat', actorId: 'c', actorName: 'Cici', ref: ref);
    expect(onScreen(event('l1')), isTrue);
    expect(onScreen(event('other')), isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(onScreen(event('l1')), isFalse);
  });
}
