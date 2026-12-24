// Social features of migration 027: double tap, save, replies, hashtags,
// Jelajah search and Activity.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/pet_posts_screens.dart';
import 'package:kumpaw/screens/profile_screens.dart';
import 'package:kumpaw/screens/social_feed_screens.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:kumpaw/theme.dart';

import 'connected_test.dart' show fakePicker;
import 'flash_profile_test.dart' show ProfileBackend;
import 'pet_posts_test.dart' show FakePosts, PetsBackend, post, pumpPage;

PetPost tagged({bool? saved = false}) => PetPost(
  id: 't1',
  ownerId: 'o2',
  ownerName: 'Budi',
  petId: 'pet9',
  petName: 'Bruno',
  petSpecies: 'Dog',
  kind: 'photo',
  mediaPath: 'o2/p/t1.jpg',
  createdAt: DateTime(2026, 12, 10, 8),
  caption: 'Main bola #Taman seru',
  likeCount: 3,
  commentCount: 4,
  visibility: 'public',
  saved: saved,
  previewAuthor: 'Sari',
  previewBody: 'Gemas sekali',
);

Widget tab(FakePosts posts) => PetPostsTab(
  backend: PetsBackend()..posts = posts,
  posts: posts,
  photoPicker: fakePicker,
);

void main() {
  test('rows: extras, comments, activity', () {
    final list = applyPostExtras(
      [post(), post(id: 'p2')],
      [
        {
          'post_id': 'p1',
          'saved': true,
          'comment_author': 'Sari',
          'comment_body': 'Lucu',
        },
      ],
    );
    expect(list[0].saved, isTrue);
    expect(list[0].previewBody, 'Lucu');
    expect(list[1].saved, isNull, reason: 'unknown: no save button');
    final c = PostComment.fromRow({
      'id': 'c1',
      'author_id': 'a',
      'author_name': 'A',
      'body': 'x',
      'created_at': '2026-12-10T08:00:00Z',
      'can_delete': false,
    });
    expect(c.parentId, isNull, reason: 'older server without the columns');
    expect(c.likeCount, 0);
    Map<String, dynamic> row(String kind) => {
      'kind': 'reaction',
      'actor_id': 'a',
      'actor_name': 'A',
      'post_id': 'p',
      'post_kind': kind,
      'media_path': 'm',
      'thumb_path': 't',
      'created_at': '2026-12-10T08:00:00Z',
    };
    expect(PostActivity.fromRow(row('photo')).coverPath, 'm');
    expect(PostActivity.fromRow(row('video')).coverPath, 't');
  });

  test('hashtags and ages', () {
    List<String> tags(String s) =>
        hashtagPattern.allMatches(s).map((m) => m[1]!).toList();
    expect(tags('Pagi #Kucing_Lucu, #x #anjing2!'), ['Kucing_Lucu', 'anjing2']);
    final now = DateTime(2026, 12, 24, 12);
    String age(Duration d) => postAge(now.subtract(d), now: now);
    expect(age(const Duration(seconds: 5)), 'Baru saja');
    expect(age(const Duration(minutes: 5)), '5 mnt');
    expect(age(const Duration(hours: 3)), '3 jam');
    expect(age(const Duration(days: 2)), '2 hari');
    expect(age(const Duration(days: 20)), '4 Des');
  });

  testWidgets('double tap likes once and never removes a reaction', (
    tester,
  ) async {
    final posts = FakePosts([tagged()]);
    await pumpPage(tester, tab(posts));
    Future<void> doubleTap() async {
      await tester.tap(find.byType(PostTile));
      await tester.pump(kDoubleTapMinTime);
      await tester.tap(find.byType(PostTile));
      await tester.pumpAndSettle();
    }

    await doubleTap();
    expect(posts.calls, contains('react:t1:love'));
    expect(find.text('❤️ 4'), findsOneWidget);
    await doubleTap();
    expect(posts.calls.where((c) => c.startsWith('react:')).length, 1);
    expect(find.byType(PostDetailScreen), findsNothing);
  });

  testWidgets('save and unsave; hidden when the server does not support it', (
    tester,
  ) async {
    final posts = FakePosts([tagged()]);
    await pumpPage(tester, tab(posts));
    await tester.tap(find.byKey(const ValueKey('save-t1')));
    await tester.pumpAndSettle();
    expect(posts.saved, {'t1'});
    expect(find.byTooltip('Hapus dari simpanan'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('save-t1')));
    await tester.pumpAndSettle();
    expect(posts.saved, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await pumpPage(tester, tab(FakePosts([tagged(saved: null)])));
    expect(find.byKey(const ValueKey('save-t1')), findsNothing);
  });

  testWidgets('saved posts are listed on my own profile only', (tester) async {
    final posts = FakePosts([tagged(saved: true)])..saved.add('t1');
    final api = ProfileBackend()..posts = posts;
    await pumpPage(
      tester,
      Scaffold(
        body: ProfileView(backend: api, ownerId: 'me'),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('profile-tab-3')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hanya Anda yang melihat'), findsOneWidget);
    expect(find.byType(PostTile), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pumpPage(
      tester,
      Scaffold(
        body: ProfileView(backend: api, ownerId: 'o2'),
      ),
    );
    expect(find.byKey(const ValueKey('profile-tab-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-tab-3')), findsNothing);
  });

  testWidgets('feed shows the newest comment and opens a hashtag', (
    tester,
  ) async {
    final posts = FakePosts([tagged()]);
    await pumpPage(tester, tab(posts));
    expect(find.text('Lihat semua 4 komentar'), findsOneWidget);
    expect(find.text('Sari Gemas sekali'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('#Taman'));
    await tester.pumpAndSettle();
    expect(find.byType(TagScreen), findsOneWidget);
    expect(posts.calls, contains('tag:taman'));
  });

  testWidgets('Jelajah: popular tags, search by prefix, submit', (
    tester,
  ) async {
    final posts = FakePosts([
      for (var i = 0; i < 8; i++) post(id: 'x$i', visibility: 'public'),
    ])..tags = const [('kucinglucu', 5), ('grooming', 2)];
    await pumpPage(tester, tab(posts));
    await tester.tap(find.text('Jelajah'));
    await tester.pumpAndSettle();
    expect(find.byType(PostTile), findsNWidgets(8));
    final big = tester.getSize(find.byKey(const ValueKey('explore-x0')));
    final small = tester.getSize(find.byKey(const ValueKey('explore-x1')));
    expect(big.width, greaterThan(small.width * 1.9));
    expect(find.text('#kucinglucu  5'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('tag-search')), '#Groo');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('#kucinglucu  5'), findsNothing);
    await tester.tap(find.text('#grooming  2'));
    await tester.pumpAndSettle();
    expect(find.text('#grooming'), findsOneWidget);
    expect(posts.calls, contains('tag:grooming'));
    expect(find.text('Belum ada unggahan dengan tagar ini.'), findsOneWidget);
  });

  testWidgets('reply to a comment, like it, cancel a reply', (tester) async {
    final posts = FakePosts([tagged()]);
    final t = DateTime(2026, 12, 10, 9);
    posts.comments.addAll([
      PostComment(
        id: 'a',
        authorId: 'o3',
        authorName: 'Sari',
        body: 'Lucu',
        createdAt: t,
        likeCount: 2,
      ),
      PostComment(
        id: 'b',
        authorId: 'o4',
        authorName: 'Rina',
        body: 'Halo',
        createdAt: t.add(const Duration(minutes: 1)),
      ),
      PostComment(
        id: 'a1',
        authorId: 'o4',
        authorName: 'Rina',
        body: 'Setuju',
        parentId: 'a',
        createdAt: t.add(const Duration(minutes: 2)),
      ),
    ]);
    await pumpPage(
      tester,
      PostDetailScreen(posts: posts, backend: PetsBackend(), post: tagged()),
    );
    double y(String id) => tester.getTopLeft(find.byKey(ValueKey(id))).dy;
    expect(y('comment-a1'), greaterThan(y('comment-a')));
    expect(y('comment-a1'), lessThan(y('comment-b')), reason: 'below its root');
    expect(find.text('2 suka'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('like-comment-a')));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('likeComment:a'));
    await tester.tap(find.byKey(const ValueKey('reply-b')));
    await tester.pumpAndSettle();
    expect(find.text('Membalas Rina'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cancel-reply')));
    await tester.pumpAndSettle();
    expect(find.text('Membalas Rina'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reply-a')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('comment-field')), 'Ya');
    await tester.tap(find.byTooltip('Kirim komentar'));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('comment:Ya:to=a'));
    expect(find.text('Membalas Sari'), findsNothing);
  });

  testWidgets('Activity: badge, new and earlier, opens the post', (
    tester,
  ) async {
    PostActivity act(String kind, String name, bool isNew) => PostActivity(
      kind: kind,
      actorId: 'o3',
      actorName: name,
      postId: 't1',
      reaction: kind == 'reaction' ? 'wow' : null,
      body: kind == 'reaction' ? null : 'Lucu',
      createdAt: DateTime(2026, 12, 10),
      isNew: isNew,
    );
    final posts = FakePosts([tagged()])
      ..unseen = 2
      ..activities = [
        act('reaction', 'Sari', true),
        act('reply', 'Rina', true),
        act('comment', 'Cici', false),
      ];
    await pumpPage(tester, tab(posts));
    expect(find.byTooltip('Aktivitas, 2 baru'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('activity')));
    await tester.pumpAndSettle();
    expect(find.text('Baru'), findsOneWidget);
    expect(find.text('Sebelumnya'), findsOneWidget);
    expect(
      find.text('Sari memberi reaksi 🤩 pada unggahan Anda.'),
      findsOneWidget,
    );
    expect(posts.calls, contains('activitySeen'));
    await tester.tap(find.text('Rina membalas komentar Anda: Lucu'));
    await tester.pumpAndSettle();
    expect(find.byType(PostDetailScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Aktivitas'), findsOneWidget, reason: 'badge gone');
  });

  testWidgets('feed fits a small phone with large system text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final posts = FakePosts([tagged()]);
    await tester.pumpWidget(
      MaterialApp(
        theme: kumpawTheme(),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: tab(posts),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
