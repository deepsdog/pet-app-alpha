// Previews of the notification list and choices (migration 042). Run:
// flutter test tool/preview_notifications_test.dart --update-goldens
// Names are fictional.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/notification_screens.dart';
import 'package:kumpaw/services/notifications.dart';
import 'package:kumpaw/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/connected_test.dart' show FakeBackend;
import '../test/notifications_test.dart' show FakeNotices;
import '../test/pet_posts_test.dart' show FakePosts;
import '../test/push_test.dart' show FakeDevice;
import 'preview_test.dart' show loadFont, shoot;

Widget app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: kumpawTheme(),
  home: home,
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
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

  testWidgets('list', (tester) async {
    final now = DateTime.now();
    Notice n(
      String kind,
      String actor,
      int minutes, {
      String? community,
      String? pet,
      String? detail,
      int events = 1,
      bool isNew = false,
    }) => Notice(
      kind: kind,
      actorId: actor,
      actorName: actor,
      ref: '$kind$minutes',
      communityName: community,
      petName: pet,
      detail: detail,
      events: events,
      createdAt: now.subtract(Duration(minutes: minutes)),
      isNew: isNew,
    );
    final notices = FakeNotices()
      ..rows = [
        n(
          'lost_pet',
          'Rina',
          4,
          pet: 'Milo',
          detail: 'Tebet Timur',
          isNew: true,
        ),
        n(
          'friend_post',
          'Bagas',
          35,
          pet: 'Coco',
          detail: 'Mandi pertama',
          isNew: true,
        ),
        n(
          'community_announcement',
          'Sari',
          90,
          community: 'Kucing Tebet Raya',
          detail: 'Kumpul Minggu pukul 07.00',
        ),
        n('community_post', 'Sari', 200, community: 'Anjing Kemang', events: 6),
        n('friend_request', 'Dimas', 1500),
      ];
    await shoot(
      tester,
      app(
        NotificationsScreen(
          backend: FakeBackend(),
          notices: notices,
          posts: FakePosts([]),
        ),
      ),
      '60_notifikasi_daftar',
    );
  });

  testWidgets('choices', (tester) async {
    final notices = FakeNotices()
      ..state = const NoticeSettings(
        email: 'nama@contoh.com',
        emailReady: true,
        choices: {
          NoticeCategory.community: NoticeChoice(push: false),
          NoticeCategory.lost: NoticeChoice(email: true),
        },
      );
    await shoot(
      tester,
      app(NotificationSettingsScreen(notices: notices, device: FakeDevice())),
      '61_notifikasi_pilihan',
    );
  });
}
