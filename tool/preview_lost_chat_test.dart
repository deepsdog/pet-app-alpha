// Previews of the chat on a lost-pet announcement (migration 044). Run:
// flutter test tool/preview_lost_chat_test.dart --update-goldens
// Names are fictional. The photo is drawn as a placeholder (no network).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/lost_pets_screens.dart';
import 'package:kumpaw/services/lost_pets.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show fakeGps, fakePicker;
import '../test/lost_pets_test.dart' show FakeLost, PetsBackend, sampleAlert;
import 'preview_test.dart' show loadFont, shoot;

LostPetMessage _m(
  int minutes,
  String name,
  String body, {
  bool mine = false,
  bool owner = false,
  bool photo = false,
  bool place = false,
}) => LostPetMessage(
  id: '$minutes',
  authorId: name,
  authorName: name,
  body: body,
  mine: mine,
  byOwner: owner,
  photoPath: photo ? 'x' : null,
  lat: place ? -6.1951 : null,
  lng: place ? 106.8332 : null,
  createdAt: DateTime.now().subtract(Duration(minutes: minutes)),
);

Widget app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: kumpawTheme(),
  home: home,
);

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

  final lost = FakeLost([sampleAlert()])
    ..chat = [
      _m(42, 'Cici', 'Tadi pagi lihat yang mirip di dekat warung.', photo: true),
      _m(30, 'Budi', 'Betul itu Bruno! Di sebelah mana?', owner: true),
      _m(12, 'Cici', 'Di sini, lari ke arah taman.', place: true),
      _m(3, 'Saya', 'Saya bantu cari sore ini.', mine: true),
    ];
  Widget detail({bool chat = false}) => app(
    LostPetDetailScreen(
      lost: lost,
      alert: lost.rows.first,
      locator: fakeGps,
      picker: fakePicker,
      mapsEnabled: false,
      openChat: chat,
    ),
  );
  testWidgets('page', (t) => shoot(t, detail(), '64_pet_hilang_halaman'));
  testWidgets('chat', (t) async {
    await shoot(t, detail(chat: true), '65_pet_hilang_chat', then: () async {
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('lost-chat-photo')));
      await t.pumpAndSettle();
    });
  });
  testWidgets('form', (t) async {
    await shoot(
      t,
      app(
        LostPetFormScreen(
          backend: PetsBackend(),
          lost: lost,
          locator: fakeGps,
          picker: fakePicker,
          mapsEnabled: false,
        ),
      ),
      '66_pet_hilang_formulir',
      then: () async {
        await t.drag(find.byType(ListView), const Offset(0, -900));
        await t.pumpAndSettle();
      },
    );
  });
}
