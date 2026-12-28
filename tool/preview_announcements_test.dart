// Previews of the Pengumuman tab (migration 043). Run:
// flutter test tool/preview_announcements_test.dart --update-goldens
// Names are fictional.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/theme.dart';

import '../test/announcements_tab_test.dart' show news;
import '../test/connected_test.dart' show fakeGps, fakePicker;
import '../test/lost_pets_test.dart' show FakeLost, PetsBackend, sampleAlert;
import '../test/pet_posts_test.dart' show FakePosts;
import 'preview_test.dart' show loadFont, shoot;

Widget app() => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: kumpawTheme(),
  home: ConnectedHome(
    backend: PetsBackend()
      ..posts = FakePosts([])
      ..lostPets = FakeLost([
        sampleAlert(km: 2.5),
        sampleAlert(id: 'l2', km: 38),
        sampleAlert(id: 'l3', km: 670),
      ])
      ..announcements = [
        news('n1', 'Anjing Bekasi', 'Vaksin rabies gratis Minggu pukul 08.00 di taman kota. Bawa buku vaksin.'),
        news('n2', 'Kucing Tebet Raya', 'Kumpul bulan depan pindah ke hari Sabtu.'),
      ],
    locator: fakeGps,
    picker: fakePicker,
    mapsEnabled: false,
  ),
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

  testWidgets('lost pets', (t) async {
    await shoot(t, app(), '62_pengumuman_pet_hilang', then: () async {
      await t.tap(find.text('Info'));
      await t.pumpAndSettle();
    });
  });
  testWidgets('communities', (t) async {
    await shoot(t, app(), '63_pengumuman_komunitas', then: () async {
      await t.tap(find.text('Info'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('news-community')));
      await t.pumpAndSettle();
    });
  });
}
