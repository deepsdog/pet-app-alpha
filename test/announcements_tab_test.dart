// "Pengumuman" tab: lost pets for everybody, and joined communities.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/services/community.dart';

import 'connected_test.dart' show fakeGps, fakePicker;
import 'lost_pets_test.dart'
    show FakeLost, PetsBackend, pumpScreen, sampleAlert;

CommunityAnnouncement news(String id, String community, String body) =>
    CommunityAnnouncement(
      communityId: 'c-$community',
      communityName: community,
      message: CommunityMessage(
        id: id,
        authorId: 'o2',
        authorName: 'Sari',
        body: body,
        createdAt: DateTime(2026, 12, 28),
        mine: false,
        announcement: true,
      ),
    );

ConnectedHome home(PetsBackend api) => ConnectedHome(
  backend: api,
  locator: fakeGps,
  picker: fakePicker,
  mapsEnabled: false,
);

void main() {
  testWidgets('strangers\' lost pets are listed; loads on every visit', (
    tester,
  ) async {
    final lost = FakeLost([
      sampleAlert(km: null),
      sampleAlert(id: 'l2', km: 700),
    ]);
    final api = PetsBackend()..lostPets = lost;
    await pumpScreen(tester, home(api));
    expect(find.text('2 pengumuman pet hilang'), findsOneWidget);
    final before = lost.calls.where((c) => c.startsWith('near')).length;
    await tester.tap(find.text('Info'));
    await tester.pumpAndSettle();
    expect(find.text('Pengumuman'), findsOneWidget);
    expect(find.text('Semua pet hilang'), findsOneWidget);
    expect(find.text('Bruno • Anjing'), findsNWidgets(2));
    expect(lost.calls.where((c) => c.startsWith('near')).length, before + 1);
    await tester.tap(find.text('Teman'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Info'));
    await tester.pumpAndSettle();
    expect(lost.calls.where((c) => c.startsWith('near')).length, before + 2);
  });

  testWidgets('near and friends come under their own heading', (tester) async {
    final api = PetsBackend()
      ..lostPets = FakeLost([
        sampleAlert(km: 2),
        sampleAlert(id: 'l2', km: 40),
      ]);
    await pumpScreen(tester, home(api));
    expect(
      find.text('1 pet hilang di sekitar Anda / dari teman'),
      findsOneWidget,
    );
    await tester.tap(find.text('Info'));
    await tester.pumpAndSettle();
    expect(find.text('Di sekitar & dari teman'), findsOneWidget);
    expect(find.text('Daerah lain'), findsOneWidget);
  });

  testWidgets('community announcements open their community', (tester) async {
    final api = PetsBackend()
      ..lostPets = FakeLost([])
      ..announcements = [news('n1', 'Anjing Bekasi', 'Vaksin gratis Minggu')];
    await pumpScreen(tester, home(api));
    await tester.tap(find.text('Info'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('news-community')));
    await tester.pumpAndSettle();
    expect(find.text('Vaksin gratis Minggu'), findsOneWidget);
    await tester.tap(find.text('Anjing Bekasi'));
    await tester.pumpAndSettle();
    expect(find.byType(CommunityChatScreen), findsOneWidget);
  });

  testWidgets('no joined community: says where to join', (tester) async {
    final api = PetsBackend()..lostPets = FakeLost([]);
    await pumpScreen(tester, home(api));
    await tester.tap(find.text('Info'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lost-empty')), findsOneWidget);
    await tester.tap(find.byKey(const Key('news-community')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('community-news-empty')), findsOneWidget);
  });
}
