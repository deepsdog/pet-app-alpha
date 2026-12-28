// Previews of the community chat features (migration 040). Run:
// flutter test tool/preview_community_features_test.dart --update-goldens
// Sample communities and people are fictional; pictures are the mascot.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_events.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show FakeBackend;
import 'appstore_test.dart' show mediaHost, preloadMedia;
import 'preview_test.dart' show loadFont, shoot;

class MediaBackend extends FakeBackend {
  @override
  Future<String?> photoUrl(String? path) async =>
      path == null ? null : '$mediaHost${path.split('/').last}';
  @override
  Future<String?> communityMediaUrl(String? path) => photoUrl(path);
}

const community = Community(
  id: 'a',
  name: 'Kucing Tebet Raya',
  description: 'Kumpul tiap Minggu pagi di taman',
  photoPath: 'me/community/mochi',
  memberCount: 24,
  isMember: true,
  isOwner: true,
  rules: '1. Saling menghormati.\n2. Dilarang jual beli hewan.\n3. Bawa hewan yang sehat dan sudah divaksin.',
);

final now = DateTime.now();
final saturday = DateTime(
  now.year,
  now.month,
  now.day + (DateTime.saturday - now.weekday + 6) % 7 + 1,
  8,
);
final meetUp = CommunityEvent(
  id: 'e1',
  creatorId: 'u2',
  creatorName: 'Sari',
  title: 'Jalan pagi bareng anabul',
  place: 'Taman Tebet, pintu utara',
  description: 'Bawa tali, air minum, dan buku vaksin.',
  startsAt: saturday,
  endsAt: saturday.add(const Duration(hours: 2)),
  going: 8,
  maybe: 3,
  myAnswer: 'going',
);

CommunityMessage post(
  int minutesAgo,
  String author,
  String body, {
  bool announcement = false,
  bool pinned = false,
  String? kind,
  String? path,
  String? eventId,
  String? pollId,
}) => CommunityMessage(
  id: 'm$minutesAgo',
  authorId: author,
  authorName: author,
  body: body,
  createdAt: now.subtract(Duration(minutes: minutesAgo)),
  mine: author == 'Dimas',
  announcement: announcement,
  pinned: pinned,
  mediaKind: kind,
  mediaPath: path,
  thumbPath: path,
  durationS: kind == 'video' ? 12 : null,
  eventId: eventId,
  pollId: pollId,
);

MediaBackend backend() => MediaBackend()
  ..eventList = [
    meetUp,
    CommunityEvent(
      id: 'e2',
      creatorId: 'u3',
      creatorName: 'Rina',
      title: 'Vaksin bersama',
      place: 'Klinik hewan Tebet',
      startsAt: saturday.add(const Duration(days: 5, hours: 2)),
      going: 5,
      maybe: 1,
    ),
  ]
  ..guests = const [
    EventGuest(userId: '1', displayName: 'Dimas', answer: 'going'),
    EventGuest(userId: '2', displayName: 'Sari', answer: 'going'),
    EventGuest(userId: '3', displayName: 'Rina', answer: 'going'),
    EventGuest(userId: '4', displayName: 'Joko', answer: 'maybe'),
  ]
  ..pollList = const [
    CommunityPoll(
      id: 'p1',
      question: 'Kumpul berikutnya di mana?',
      voters: 12,
      options: [
        PollOption(id: '1', label: 'Taman Tebet', votes: 8, mine: true),
        PollOption(id: '2', label: 'Taman Langsat', votes: 4),
      ],
    ),
  ]
  ..members = const [
    CommunityMember(userId: 'me', displayName: 'Dimas', role: 'owner'),
    CommunityMember(userId: '2', displayName: 'Sari', role: 'admin'),
    CommunityMember(userId: '3', displayName: 'Rina', role: 'member'),
    CommunityMember(userId: '4', displayName: 'Joko', role: 'member'),
  ]
  ..communityPosts = [
    post(
      50,
      'Dimas',
      'Mulai Januari, kumpul rutin pindah ke Sabtu pagi.',
      announcement: true,
      pinned: true,
    ),
    post(30, 'Rina', 'Kiki habis mandi', kind: 'photo', path: 'x/c/kiki'),
    post(20, 'Sari', '📅', eventId: 'e1'),
    post(5, 'Dimas', '📊', pollId: 'p1'),
  ];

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

  for (final (name, tab) in [
    ('50_komunitas_obrolan', 'Obrolan'),
    ('51_komunitas_pengumuman', 'Pengumuman'),
    ('52_komunitas_kalender', 'Kalender'),
    ('53_komunitas_album', 'Album'),
  ]) {
    testWidgets(tab, (tester) async {
      await preloadMedia(tester);
      final api = backend();
      if (tab == 'Album') {
        api.communityPosts = [
          for (final (i, (kind, pic)) in const [
            ('photo', 'bruno'),
            ('video', 'mochi'),
            ('photo', 'both'),
            ('photo', 'mochi'),
            ('photo', 'kiki'),
          ].indexed)
            post(90 - i, 'Sari', '', kind: kind, path: 'x/c/$pic'),
        ];
      }
      await shoot(
        tester,
        app(CommunityChatScreen(backend: api, community: community)),
        name,
        then: () => tester.tap(find.text(tab).first),
      );
    });
  }

  testWidgets('attach menu', (tester) async {
    await preloadMedia(tester);
    await shoot(
      tester,
      app(CommunityChatScreen(backend: backend(), community: community)),
      '54_komunitas_menu_tambah',
      then: () => tester.tap(find.byKey(const ValueKey('community-attach'))),
    );
  });

  testWidgets('meet-up', (tester) async {
    await shoot(
      tester,
      app(
        EventDetailScreen(
          backend: backend(),
          community: community,
          event: meetUp,
        ),
      ),
      '55_komunitas_acara',
    );
  });

  testWidgets('info', (tester) async {
    await preloadMedia(tester);
    await shoot(
      tester,
      app(CommunityInfoScreen(backend: backend(), community: community)),
      '56_komunitas_admin_aturan',
    );
  });
}
