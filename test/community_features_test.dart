// Community chat features (migration 040): media, announcements, calendar,
// attendance, pins, polls, album, admins and rules.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kumpaw/screens/community_events.dart';
import 'package:kumpaw/screens/community_media.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/theme.dart';

import 'connected_test.dart' show FakeBackend;

Community community({bool owner = false, bool admin = false, String? rules}) =>
    Community(
      id: 'c1',
      name: 'Kucing Tebet',
      isMember: true,
      isOwner: owner,
      isAdmin: admin,
      rules: rules,
    );

CommunityMessage message(
  String id, {
  bool mine = false,
  bool pinned = false,
  bool announcement = false,
  String? media,
  String? eventId,
  String? pollId,
}) => CommunityMessage(
  id: id,
  authorId: mine ? 'me' : 'u2',
  authorName: mine ? 'Owner A' : 'Sari',
  body: media == null ? 'Pesan $id' : '',
  createdAt: DateTime.now(),
  mine: mine,
  pinned: pinned,
  announcement: announcement,
  mediaKind: media,
  mediaPath: media == null ? null : 'u2/c/$id.jpg',
  eventId: eventId,
  pollId: pollId,
);

CommunityEvent event({
  String? answer,
  Duration starts = const Duration(hours: 5),
  bool mine = false,
}) => CommunityEvent(
  id: 'e1',
  creatorId: mine ? 'me' : 'u2',
  creatorName: 'Sari',
  title: 'Jalan pagi',
  place: 'Taman Tebet',
  startsAt: DateTime.now().add(starts),
  myAnswer: answer,
  going: 2,
  maybe: 1,
  mine: mine,
  canCancel: mine,
);

const poll = CommunityPoll(
  id: 'p1',
  question: 'Kumpul hari apa?',
  voters: 3,
  options: [
    PollOption(id: 'o1', label: 'Sabtu', votes: 2, mine: true),
    PollOption(id: 'o2', label: 'Minggu', votes: 1),
  ],
);

Future<void> open(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: kumpawTheme(), home: home));
  await tester.pumpAndSettle();
}

void main() {
  final png = Uint8List.fromList(
    img.encodePng(img.Image(width: 60, height: 60)),
  );

  Future<void> chat(
    WidgetTester tester,
    FakeBackend api, {
    bool owner = false,
    bool admin = false,
  }) => open(
    tester,
    CommunityChatScreen(
      backend: api,
      community: community(owner: owner, admin: admin),
      photoPicker: () async => png,
    ),
  );

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('a photo is shown before it is sent', (tester) async {
    final api = FakeBackend();
    await chat(tester, api);
    await tapKey(tester, 'community-attach');
    expect(find.byKey(const ValueKey('attach-video')), findsOneWidget);
    await tapKey(tester, 'attach-photo');
    expect(find.byKey(const ValueKey('compose-preview')), findsOneWidget);
    expect(api.sentMedia, isNull, reason: 'nothing is uploaded yet');
    await tester.enterText(find.byKey(const ValueKey('compose-text')), 'Mochi');
    await tapKey(tester, 'compose-send');
    expect(api.calls, contains('post:Mochi'));
    expect(api.sentMedia!.kind, 'photo');
    expect(find.byKey(const ValueKey('media-m0')), findsOneWidget);
    await tester.tap(find.text('Album'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('album-m0')), findsOneWidget);
  });

  testWidgets('leaving the gallery without a photo closes the page', (
    tester,
  ) async {
    await open(
      tester,
      CommunityChatScreen(
        backend: FakeBackend(),
        community: community(),
        photoPicker: () async => null,
      ),
    );
    await tapKey(tester, 'community-attach');
    await tapKey(tester, 'attach-photo');
    expect(find.byType(CommunityComposeScreen), findsNothing);
  });

  testWidgets('only the owner and admins can announce and pin', (tester) async {
    final api = FakeBackend()..communityPosts = [message('a')];
    await chat(tester, api);
    await tapKey(tester, 'community-attach');
    expect(find.byKey(const ValueKey('attach-announcement')), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tapKey(tester, 'message-a');
    expect(find.text('Sematkan pesan'), findsNothing);
    expect(find.text('Hapus pesan'), findsNothing);
    expect(find.text('Laporkan pesan'), findsOneWidget);
  });

  testWidgets('an admin announces, pinned by default', (tester) async {
    final api = FakeBackend();
    await chat(tester, api, admin: true);
    await tester.tap(find.text('Pengumuman'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'create-announcement');
    await tapKey(tester, 'compose-send');
    expect(find.text('Tulis isi pengumuman.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('compose-text')),
      'Libur Senin',
    );
    await tapKey(tester, 'compose-send');
    expect(api.communityPosts.single.announcement, isTrue);
    expect(api.communityPosts.single.pinned, isTrue);
    expect(find.text('Libur Senin'), findsOneWidget);
    await tester.tap(find.text('Obrolan'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pinned-strip')), findsOneWidget);
  });

  testWidgets('unpin from the list of pinned messages', (tester) async {
    final api = FakeBackend()
      ..communityPosts = [message('a', pinned: true), message('b')];
    await chat(tester, api, owner: true);
    await tapKey(tester, 'pinned-strip');
    expect(find.text('Pesan tersemat'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('message-a')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lepas sematan'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('pin:a:false'));
  });

  testWidgets('answer an invitation in the chat', (tester) async {
    final api = FakeBackend()
      ..eventList = [event()]
      ..communityPosts = [message('a', eventId: 'e1')];
    await chat(tester, api);
    expect(find.text('Jalan pagi'), findsOneWidget);
    expect(find.text('2 ikut, 1 mungkin'), findsOneWidget);
    expect(find.byKey(const ValueKey('soon-e1')), findsNothing);
    await tapKey(tester, 'answer-going-e1');
    expect(api.calls, contains('answer:e1:going'));
  });

  testWidgets('a meet-up within a day shows a reminder', (tester) async {
    await chat(tester, FakeBackend()..eventList = [event(answer: 'going')]);
    expect(find.byKey(const ValueKey('soon-e1')), findsOneWidget);
  });

  testWidgets('calendar: create, then the form checks what is missing', (
    tester,
  ) async {
    final api = FakeBackend()
      ..eventList = [event(starts: const Duration(days: 2))];
    await chat(tester, api);
    await tester.tap(find.text('Kalender'));
    await tester.pumpAndSettle();
    expect(find.text('Jalan pagi'), findsOneWidget);
    await tapKey(tester, 'create-event');
    await tapKey(tester, 'event-save');
    expect(find.textContaining('minimal 3 karakter'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('event-title')), 'Kopdar');
    await tester.enterText(
      find.byKey(const ValueKey('event-place')),
      'Taman Langsat',
    );
    await tapKey(tester, 'event-save');
    expect(api.calls, contains('saveEvent:null'));
    expect(api.savedEvent!.title, 'Kopdar');
    expect(api.savedEvent!.startsAt.isAfter(DateTime.now()), isTrue);
    expect(find.byType(EventFormScreen), findsNothing);
  });

  testWidgets('calendar shows the meet-ups of the chosen day', (tester) async {
    await open(
      tester,
      Scaffold(
        body: CommunityCalendar(
          now: DateTime(2027, 1, 5),
          events: [
            CommunityEvent(
              id: 'e1',
              creatorId: 'u2',
              creatorName: 'Sari',
              title: 'Vaksin bersama',
              place: 'Klinik',
              startsAt: DateTime(2027, 1, 16, 9),
            ),
          ],
          onOpen: (_) {},
        ),
      ),
    );
    expect(find.text('Jan 2027'), findsOneWidget);
    expect(find.text('Vaksin bersama'), findsOneWidget);
    await tapKey(tester, 'day-2027-1-15');
    expect(find.text('Vaksin bersama'), findsNothing);
    await tapKey(tester, 'day-2027-1-16');
    expect(find.text('Vaksin bersama'), findsOneWidget);
    await tapKey(tester, 'month-next');
    expect(find.text('Vaksin bersama'), findsNothing);
  });

  testWidgets('meet-up page: guests, Google Calendar, cancel', (tester) async {
    final opened = <Uri>[];
    final e = event(mine: true);
    final api = FakeBackend()
      ..eventList = [e]
      ..guests = const [
        EventGuest(userId: 'u3', displayName: 'Rina', answer: 'going'),
        EventGuest(userId: 'u4', displayName: 'Joko', answer: 'maybe'),
      ];
    await open(
      tester,
      EventDetailScreen(
        backend: api,
        community: community(),
        event: e,
        open: (u) async {
          opened.add(u);
          return true;
        },
      ),
    );
    expect(find.text('Rina'), findsOneWidget);
    expect(find.text('Joko'), findsOneWidget);
    await tapKey(tester, 'event-google');
    expect(opened.single.host, 'calendar.google.com');
    expect(opened.single.queryParameters['text'], 'Jalan pagi');
    await tapKey(tester, 'event-cancel');
    expect(api.calls, isNot(contains('cancelEvent:e1')));
    await tapKey(tester, 'confirm-cancel-event');
    expect(api.calls, contains('cancelEvent:e1'));
  });

  testWidgets('vote, change the vote, take it back', (tester) async {
    final api = FakeBackend()
      ..pollList = [poll]
      ..communityPosts = [message('a', pollId: 'p1')];
    await chat(tester, api);
    expect(find.text('Kumpul hari apa?'), findsOneWidget);
    await tapKey(tester, 'poll-option-o2');
    expect(api.calls, contains('vote:p1:o2'));
    await tapKey(tester, 'poll-option-o1');
    expect(api.calls, contains('vote:p1:'));
  });

  testWidgets('create a poll', (tester) async {
    final api = FakeBackend();
    await chat(tester, api);
    await tapKey(tester, 'community-attach');
    await tapKey(tester, 'attach-poll');
    Future<void> type(String key, String text) =>
        tester.enterText(find.byKey(ValueKey(key)), text);
    await type('poll-question', 'Bawa apa?');
    await type('poll-choice-0', 'Snack');
    await type('poll-choice-1', 'snack');
    await tapKey(tester, 'poll-send');
    expect(find.textContaining('dua pilihan yang berbeda'), findsOneWidget);
    await type('poll-choice-1', 'Mainan');
    await tapKey(tester, 'poll-send');
    expect(api.calls, contains('poll:Bawa apa?:Snack|Mainan:false'));
  });

  group('members and rules', () {
    FakeBackend api() => FakeBackend()
      ..members = const [
        CommunityMember(userId: 'o', displayName: 'Bos', role: 'owner'),
        CommunityMember(userId: 'a', displayName: 'Ayu', role: 'admin'),
        CommunityMember(userId: 'm', displayName: 'Budi', role: 'member'),
      ];

    testWidgets('the owner makes a member admin', (tester) async {
      final b = api();
      await open(
        tester,
        CommunityInfoScreen(backend: b, community: community(owner: true)),
      );
      await tapKey(tester, 'admin-m');
      await tapKey(tester, 'confirm-admin');
      expect(b.calls, contains('admin:m:true'));
      expect(find.text('Admin'), findsNWidgets(2));
    });

    testWidgets('an admin removes members only, and edits the rules', (
      tester,
    ) async {
      final b = api();
      await open(
        tester,
        CommunityInfoScreen(backend: b, community: community(admin: true)),
      );
      expect(find.byKey(const ValueKey('remove-m')), findsOneWidget);
      expect(find.byKey(const ValueKey('remove-a')), findsNothing);
      expect(find.byKey(const ValueKey('remove-o')), findsNothing);
      expect(find.byKey(const ValueKey('admin-m')), findsNothing);
      await tapKey(tester, 'edit-rules');
      await tester.enterText(
        find.byKey(const ValueKey('rules-text')),
        'Saling sopan.',
      );
      await tapKey(tester, 'rules-save');
      expect(b.calls, contains('rules:Saling sopan.'));
      expect(find.text('Saling sopan.'), findsOneWidget);
    });

    testWidgets('rules are read before joining', (tester) async {
      final b = FakeBackend()
        ..communityList = [
          const Community(
            id: 'x',
            name: 'Kucing Bekasi',
            rules: 'Dilarang jual beli.',
          ),
        ];
      await open(tester, CommunitiesTab(backend: b));
      await tester.tap(find.text('Gabung'));
      await tester.pumpAndSettle();
      expect(find.text('Dilarang jual beli.'), findsOneWidget);
      expect(b.calls, isNot(contains('join:x')));
      await tapKey(tester, 'accept-rules');
      expect(b.calls, contains('join:x'));
    });
  });
}
