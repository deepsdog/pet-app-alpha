import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/media_preview_screen.dart';
import 'package:kumpaw/screens/pet_posts_screens.dart';
import 'package:kumpaw/services/local_video.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:kumpaw/services/video_meta.dart';
import 'package:kumpaw/services/video_pick.dart';
import 'package:video_player/video_player.dart';

import 'connected_test.dart' show FakeBackend, fakeGps, fakePicker;

// ---------------------------------------------------------------- MP4 helpers
Uint8List box(String type, List<int> content) {
  final size = 8 + content.length;
  return Uint8List.fromList([
    (size >> 24) & 255,
    (size >> 16) & 255,
    (size >> 8) & 255,
    size & 255,
    ...ascii.encode(type),
    ...content,
  ]);
}

List<int> u32(int v) => [
  (v >> 24) & 255,
  (v >> 16) & 255,
  (v >> 8) & 255,
  v & 255,
];

/// Minimal MP4: ftyp, moov(mvhd, udta with GPS, trak(udta)), mdat.
Uint8List fakeMp4({int seconds = 12, String brand = 'isom', int mdat = 64}) {
  final mvhd = box('mvhd', [
    0, 0, 0, 0, // version 0 + flags
    ...u32(0), ...u32(0), // creation, modification
    ...u32(1000), ...u32(seconds * 1000), // timescale, duration
    ...List.filled(80, 0),
  ]);
  final gps = box(
    'udta',
    box('©xyz'.replaceAll('©', 'X'), ascii.encode('+06.2088+106.8456/')),
  );
  final trak = box('trak', [
    ...box('tkhd', List.filled(84, 0)),
    ...box('udta', ascii.encode('Pixel 9')),
  ]);
  return Uint8List.fromList([
    ...box('ftyp', [
      ...ascii.encode(brand),
      ...u32(0),
      ...ascii.encode('isommp42'),
    ]),
    ...box('moov', [...mvhd, ...gps, ...trak]),
    ...box('mdat', List.filled(mdat, 7)),
  ]);
}

// ---------------------------------------------------------------- fakes
class FakePosts implements PostsBackend {
  final calls = <String>[];
  List<PetPost> rows;
  final comments = <PostComment>[];
  FakePosts(this.rows);

  @override
  String get myId => 'me';
  @override
  Future<List<PetPost>> profilePosts(
    String ownerId, {
    DateTime? before,
    String? petId,
    String? kind,
  }) async {
    calls.add(
      'profilePosts:$ownerId'
      '${petId == null ? '' : ':pet=$petId'}${kind == null ? '' : ':kind=$kind'}',
    );
    return rows
        .where(
          (p) =>
              p.ownerId == ownerId &&
              (petId == null || p.petId == petId) &&
              (kind == null || p.kind == kind),
        )
        .toList();
  }

  @override
  Future<PostStats> postStats(String ownerId) async => PostStats(
    posts: rows.where((p) => p.ownerId == ownerId).length,
    likes: 5,
    friends: 2,
  );
  @override
  Future<List<PetPost>> feed({List<PetPost> loaded = const []}) async {
    calls.add('feed');
    return rows;
  }

  @override
  Future<List<PetPost>> explore({List<PetPost> loaded = const []}) async {
    calls.add('explore');
    return rows.where((p) => p.isPublic).toList();
  }

  Map<String, int> preferences = {};

  /// Older server without migration 029.
  bool noPreferences = false;
  @override
  Future<Map<String, int>> feedPreferences() async =>
      noPreferences ? throw Exception('no function') : preferences;
  @override
  Future<void> setFeedPreferences(Map<String, int> p) async {
    calls.add('preferences');
    preferences = p;
  }

  bool learning = true;
  final views = <String, int>{};
  @override
  Future<bool> feedLearning() async => learning;
  @override
  Future<void> setFeedLearning(bool enabled) async => learning = enabled;
  @override
  Future<void> recordViews(Map<String, int> seconds) async =>
      views.addAll(seconds);

  PreparedMedia? published;
  bool? publishedPublic;
  String? publishedPet, publishedCaption;
  @override
  Future<String> publishPost({
    required String petId,
    required PreparedMedia media,
    String? caption,
    bool public = false,
  }) async {
    published = media;
    publishedPublic = public;
    publishedPet = petId;
    publishedCaption = caption;
    calls.add('publish:${media.kind}');
    return 'new';
  }

  @override
  Future<void> updatePost(
    String postId,
    String caption, {
    String? visibility,
  }) async => calls.add(
    visibility == null
        ? 'caption:$postId:$caption'
        : 'visibility:$postId:$visibility',
  );
  @override
  Future<void> deletePost(String postId) async => calls.add('delete:$postId');
  @override
  Future<bool> togglePostLike(String postId) async {
    calls.add('like:$postId');
    final p = rows.firstWhere((x) => x.id == postId);
    return !p.likedByMe;
  }

  @override
  Future<String?> reactPost(String postId, String? reaction) async {
    calls.add('react:$postId:$reaction');
    return reaction;
  }

  List<PostReactor> reactors = const [];
  @override
  Future<List<PostReactor>> postReactors(String postId) async {
    calls.add('reactors:$postId');
    return reactors;
  }

  @override
  Future<List<PostComment>> postComments(String postId) async => comments;
  @override
  Future<void> addPostComment(
    String postId,
    String body, {
    String? parentId,
  }) async {
    calls.add('comment:$body${parentId == null ? '' : ':to=$parentId'}');
    comments.add(
      PostComment(
        id: 'c${comments.length}',
        authorId: 'me',
        authorName: 'Saya',
        body: body.trim(),
        createdAt: DateTime(2026, 12, 10, 9),
        canDelete: true,
        parentId: parentId,
      ),
    );
  }

  @override
  Future<bool> toggleCommentLike(String commentId) async {
    calls.add('likeComment:$commentId');
    return true;
  }

  final saved = <String>{};
  @override
  Future<bool> togglePostSave(String postId) async {
    calls.add('save:$postId');
    return saved.remove(postId) ? false : saved.add(postId);
  }

  @override
  Future<List<PetPost>> savedPosts({DateTime? before}) async =>
      rows.where((p) => saved.contains(p.id)).toList();
  @override
  Future<List<PetPost>> postsByTag(String tag, {DateTime? before}) async {
    calls.add('tag:$tag');
    return rows.where((p) => p.caption?.contains('#$tag') ?? false).toList();
  }

  List<(String, int)> tags = const [];
  @override
  Future<List<(String, int)>> searchTags([String prefix = '']) async {
    calls.add('searchTags:$prefix');
    return tags.where((t) => t.$1.startsWith(prefix)).toList();
  }

  @override
  Future<PetPost> postById(String postId) async =>
      rows.firstWhere((p) => p.id == postId);
  List<PostActivity> activities = const [];
  int unseen = 0;
  @override
  Future<List<PostActivity>> activity({DateTime? before}) async => activities;
  @override
  Future<int> activityUnseen() async => unseen;
  @override
  Future<void> markActivitySeen() async {
    calls.add('activitySeen');
    unseen = 0;
  }

  @override
  Future<void> deletePostComment(String commentId) async =>
      calls.add('deleteComment:$commentId');
  @override
  Future<void> reportPost(String postId, String category, String? note) async =>
      calls.add('report:$postId:$category');
  @override
  Future<String?> postMediaUrl(String? path) async => null;
  @override
  Future<int> cleanOrphanPostMedia() async {
    calls.add('cleanOrphans');
    return 0;
  }
}

class PetsBackend extends FakeBackend {
  List<Map<String, dynamic>> pets = [
    {'id': 'pet1', 'name': 'Mochi', 'species': 'Cat'},
  ];
  @override
  Future<List<Map<String, dynamic>>> myPets() async => pets;
}

PetPost post({
  String id = 'p1',
  String owner = 'o2',
  String kind = 'photo',
  bool liked = false,
  String visibility = 'friends',
}) => PetPost(
  visibility: visibility,
  id: id,
  ownerId: owner,
  ownerName: owner == 'me' ? 'Saya' : 'Budi',
  petId: 'pet9',
  petName: 'Bruno',
  petSpecies: 'Dog',
  kind: kind,
  mediaPath: '$owner/p/$id.${kind == 'video' ? 'mp4' : 'jpg'}',
  createdAt: DateTime(2026, 12, 10, 8),
  caption: 'Bruno main bola',
  durationS: kind == 'video' ? 12 : null,
  likeCount: 3,
  commentCount: 0,
  likedByMe: liked,
);

class FakeLocalVideo extends VideoPlayerController {
  bool disposed = false;
  FakeLocalVideo() : super.asset('none');
  @override
  Future<void> initialize() async => value = const VideoPlayerValue(
    duration: Duration(seconds: 8),
    size: Size(540, 960),
    isInitialized: true,
  );
  @override
  Future<void> setLooping(bool looping) async {}
  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);
  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
  @override
  // ignore: must_call_super
  Future<void> dispose() async => disposed = true;
}

Future<void> pumpPage(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1200, 4000);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(MaterialApp(home: page));
  await tester.pumpAndSettle();
}

void main() {
  group('MP4 metadata', () {
    test('reads duration and type', () {
      final info = inspectMp4(fakeMp4(seconds: 12))!;
      expect(info.durationS, 12);
      expect(info.contentType, 'video/mp4');
      expect(
        inspectMp4(fakeMp4(brand: 'qt  '))!.contentType,
        'video/quicktime',
      );
      expect(inspectMp4(Uint8List.fromList(List.filled(40, 1))), isNull);
    });

    test('blanks location/device boxes without changing the size', () {
      final raw = fakeMp4();
      var removed = 0;
      final clean = stripMp4Metadata(raw, removed: (n) => removed = n);
      expect(removed, 2); // moov/udta (GPS) + trak/udta (phone model)
      expect(clean.length, raw.length);
      final text = latin1.decode(clean);
      expect(text, isNot(contains('+06.2088')));
      expect(text, isNot(contains('Pixel 9')));
      expect(inspectMp4(clean)!.durationS, 12, reason: 'still a valid MP4');
      // Media data untouched.
      expect(clean.sublist(clean.length - 64), everyElement(7));
    });

    test('labels', () {
      expect(durationLabel(12.4), '0:12');
      expect(durationLabel(75), '1:15');
      expect(sizeLabel(6500000), '6,2 MB');
    });
  });

  group('preparing uploads', () {
    test('photo is re-encoded without EXIF', () async {
      final m = preparePhotoPost((await fakePicker())!);
      expect(m.kind, 'photo');
      expect(m.contentType, 'image/jpeg');
      final decoded = img.decodeJpg(m.bytes)!;
      expect(decoded.width, 1280);
      expect(decoded.exif.gpsIfd.isEmpty, isTrue);
    });

    test('not a photo', () {
      expect(
        () => preparePhotoPost(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<PostMediaError>()),
      );
    });

    test('video limits: format, 30 s, 20 MB', () {
      final ok = prepareVideoPost(fakeMp4(seconds: 30));
      expect(ok.kind, 'video');
      expect(ok.durationS, 30);
      expect(latin1.decode(ok.bytes), isNot(contains('+06.2088')));
      expect(
        () => prepareVideoPost(fakeMp4(seconds: 45)),
        throwsA(
          isA<PostMediaError>().having(
            (e) => e.message,
            'msg',
            contains('0:45'),
          ),
        ),
      );
      expect(
        () => prepareVideoPost(fakeMp4(mdat: 21 * 1024 * 1024)),
        throwsA(
          isA<PostMediaError>().having(
            (e) => e.message,
            'msg',
            contains('20 MB'),
          ),
        ),
      );
      expect(
        () => prepareVideoPost(Uint8List.fromList(List.filled(100, 0))),
        throwsA(isA<PostMediaError>()),
      );
    });

    test('reactions: change, remove, counts and summary', () {
      final p = post(); // 3 reactions, none mine
      final wow = p.withReaction('wow');
      expect(wow.likeCount, 4);
      expect(wow.currentReaction, 'wow');
      expect(wow.reactions, {'wow': 1});
      final cute = wow.withReaction('cute');
      expect(cute.likeCount, 4, reason: 'changing is not a new reaction');
      expect(cute.reactions, {'cute': 1});
      final none = cute.withReaction(null);
      expect(none.likeCount, 3);
      expect(none.likedByMe, isFalse);
      expect(none.reactions, isEmpty);
      final merged = applyReactionSummary(
        [p, post(id: 'p2')],
        [
          {'post_id': 'p1', 'reaction': 'wow', 'n': 2, 'mine': false},
          {'post_id': 'p1', 'reaction': 'haha', 'n': 1, 'mine': true},
        ],
      );
      expect(merged[0].myReaction, 'haha');
      expect(merged[0].likedByMe, isTrue);
      expect(merged[0].topReactions.first.key, 'wow');
      expect(merged[1].reactions, isEmpty);
      expect(postReactions.map((r) => r.$1), [
        'paw',
        'love',
        'cute',
        'haha',
        'wow',
        'sad',
      ]);
      expect(postReactionLabel('wow'), 'Kagum');
    });

    test('like toggle updates count', () {
      final p = post();
      expect(p.withLike(true).likeCount, 4);
      expect(p.withLike(true).likedByMe, isTrue);
      expect(p.withLike(false), same(p));
    });
  });

  testWidgets('home has an "Anabul" tab with feed and my profile', (
    tester,
  ) async {
    final api = PetsBackend()
      ..posts = FakePosts([
        post(),
        post(id: 'p2', owner: 'me', kind: 'video'),
        PetPost(
          id: 'p3',
          ownerId: 'o3',
          ownerName: 'Cici',
          petId: 'x',
          petName: 'Kiki',
          petSpecies: 'Cat',
          kind: 'photo',
          mediaPath: 'o3/p/p3.jpg',
          createdAt: DateTime(2026, 12, 9),
          caption: 'Publik Bruno',
          visibility: 'public',
        ),
      ]);
    tester.view.physicalSize = const Size(1200, 4400);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: ConnectedHome(
          backend: api,
          locator: fakeGps,
          picker: fakePicker,
          mapsEnabled: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Anabul'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kabar teman'), findsOneWidget);
    expect(find.textContaining('Bruno main bola'), findsNWidgets(2));
    expect(find.textContaining('Publik Bruno'), findsOneWidget);
    await tester.tap(find.text('Jelajah'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('explore-p3')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('explore-p1')),
      findsNothing,
      reason: 'friends-only not in Jelajah',
    );
    await tester.tap(find.text('Profil saya'));
    await tester.pumpAndSettle();
    expect(find.text('Unggahan'), findsOneWidget);
    expect(find.byType(PostTile), findsWidgets);
    expect((api.posts! as FakePosts).calls, contains('cleanOrphans'));
  });

  testWidgets('without a posts backend the tab is not shown', (tester) async {
    await pumpPage(
      tester,
      ConnectedHome(
        backend: PetsBackend(),
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    );
    expect(find.text('Anabul'), findsNothing);
  });

  testWidgets('Anabul is the leftmost and start tab; Beranda is rightmost', (
    tester,
  ) async {
    final api = PetsBackend()..posts = FakePosts([post()]);
    await pumpPage(
      tester,
      ConnectedHome(
        backend: api,
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    );
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    final labels = bar.destinations
        .map((d) => (d as NavigationDestination).label)
        .toList();
    expect(labels, [
      'Anabul',
      'Teman',
      'Komunitas',
      'Info',
      'Layanan',
      'Beranda',
    ]);
    expect(bar.selectedIndex, 0, reason: 'app opens on Anabul');
    expect(find.text('Kabar teman'), findsOneWidget);
  });

  testWidgets('without Anabul the app opens on Beranda (rightmost)', (
    tester,
  ) async {
    await pumpPage(
      tester,
      ConnectedHome(
        backend: PetsBackend(),
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    );
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.destinations.length, 5);
    expect(bar.selectedIndex, 4);
  });

  testWidgets('upload a photo: pet required, caption sent', (tester) async {
    final posts = FakePosts([]);
    final api = PetsBackend()
      ..pets = [
        {'id': 'pet1', 'name': 'Mochi', 'species': 'Cat'},
        {'id': 'pet2', 'name': 'Bruno', 'species': 'Dog'},
      ];
    await pumpPage(
      tester,
      CreatePostScreen(backend: api, posts: posts, photoPicker: fakePicker),
    );
    expect(
      find.textContaining('Khusus foto dan video hewan peliharaan'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('pick-photo')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('post-caption')),
      'Tidur siang',
    );
    await tester.tap(find.byKey(const ValueKey('publish-post')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pilih hewan peliharaan'), findsOneWidget);
    expect(posts.published, isNull);
    await tester.tap(find.byKey(const ValueKey('post-pet')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bruno (Anjing)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('publish-post')));
    await tester.pumpAndSettle();
    expect(posts.published!.kind, 'photo');
    expect(posts.publishedPet, 'pet2');
    expect(posts.publishedCaption, 'Tidur siang');
    expect(posts.publishedPublic, isFalse, reason: 'friends-only by default');
  });

  testWidgets('upload can be made public', (tester) async {
    final posts = FakePosts([]);
    await pumpPage(
      tester,
      CreatePostScreen(
        backend: PetsBackend(),
        posts: posts,
        photoPicker: fakePicker,
      ),
    );
    expect(find.textContaining('Mati: hanya teman'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pick-photo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('post-public')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('semua pengguna Kumpaw di tab Jelajah'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('publish-post')));
    await tester.pumpAndSettle();
    expect(posts.publishedPublic, isTrue);
  });

  testWidgets('upload a video; too long is refused with a clear message', (
    tester,
  ) async {
    final posts = FakePosts([]);
    var long = false;
    Future<PickedVideo?> picker({
      VideoProgress? onStatus,
      int maxSeconds = 30,
    }) async {
      onStatus?.call('Mengompres video…');
      if (long) throw const TooLongVideo(95);
      return PickedVideo(fakeMp4(seconds: 8));
    }

    await pumpPage(
      tester,
      CreatePostScreen(
        backend: PetsBackend(),
        posts: posts,
        photoPicker: fakePicker,
        videoPicker: picker,
      ),
    );
    long = true;
    await tester.tap(find.byKey(const ValueKey('pick-video')));
    await tester.pumpAndSettle();
    expect(find.textContaining('1:35 terlalu panjang'), findsOneWidget);
    long = false;
    await tester.tap(find.byKey(const ValueKey('pick-video')));
    await tester.pumpAndSettle();
    expect(find.textContaining('0:08'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('publish-post')));
    await tester.pumpAndSettle();
    expect(posts.published!.kind, 'video');
    expect(posts.publishedPet, 'pet1', reason: 'only pet is preselected');
  });

  testWidgets('preview: plays the chosen video, uploads nothing', (
    tester,
  ) async {
    final posts = FakePosts([]);
    final video = FakeLocalVideo();
    var released = 0;
    Uint8List? played;
    await pumpPage(
      tester,
      CreatePostScreen(
        backend: PetsBackend(),
        posts: posts,
        photoPicker: fakePicker,
        videoPicker: ({onStatus, maxSeconds = 30}) async =>
            PickedVideo(fakeMp4(seconds: 8)),
        openVideo: (bytes, {required extension, required contentType}) async {
          played = bytes;
          expect(extension, 'mp4');
          return LocalVideo(video, () async => released++);
        },
      ),
    );
    final button = find.byKey(const ValueKey('preview-post'));
    expect(button, findsNothing, reason: 'nothing chosen yet');
    await tester.tap(find.byKey(const ValueKey('pick-video')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('post-caption')),
      'Main bola',
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(video.value.isPlaying, isTrue);
    expect(find.text('Main bola'), findsOneWidget);
    await tester.tap(find.byType(VideoSurface));
    await tester.pumpAndSettle();
    expect(video.value.isPlaying, isFalse);
    expect(find.byIcon(Icons.play_circle_fill_rounded), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect((video.disposed, released), (true, 1));
    expect(posts.published, isNull);
    await tester.tap(find.byKey(const ValueKey('publish-post')));
    await tester.pumpAndSettle();
    expect(posts.published!.bytes, played, reason: 'same file as previewed');
  });

  testWidgets('preview: a photo, and a video that cannot be played', (
    tester,
  ) async {
    await pumpPage(
      tester,
      CreatePostScreen(
        backend: PetsBackend(),
        posts: FakePosts([]),
        photoPicker: fakePicker,
        videoPicker: ({onStatus, maxSeconds = 30}) async =>
            PickedVideo(fakeMp4(seconds: 8)),
        openVideo: (_, {required extension, required contentType}) async =>
            throw Exception('no codec'),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('pick-photo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('preview-post')));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pick-video')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('preview-post')));
    await tester.pumpAndSettle();
    expect(find.textContaining('tetap bisa menerbitkannya'), findsOneWidget);
  });

  testWidgets('no pets yet: cannot publish, told where to add one', (
    tester,
  ) async {
    await pumpPage(
      tester,
      CreatePostScreen(
        backend: PetsBackend()..pets = [],
        posts: FakePosts([]),
        photoPicker: fakePicker,
      ),
    );
    expect(
      find.textContaining('Tambahkan hewan peliharaan dulu'),
      findsOneWidget,
    );
    final button = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('Terbitkan'),
        matching: find.bySubtype<ButtonStyleButton>(),
      ),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('post detail: like, comment, report as not a pet', (
    tester,
  ) async {
    final posts = FakePosts([post()]);
    await pumpPage(
      tester,
      PostDetailScreen(posts: posts, backend: PetsBackend(), post: post()),
    );
    await tester.tap(find.byKey(const ValueKey('like-p1')));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('react:p1:paw'));
    expect(find.text('🐾 4'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('comment-field')),
      ' Lucu! ',
    );
    await tester.tap(find.byTooltip('Kirim komentar'));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('comment: Lucu! '));
    expect(find.textContaining('Lucu!'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('post-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Hapus unggahan'), findsNothing, reason: 'not my post');
    await tester.tap(find.text('Laporkan'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reason-not_pet')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kirim laporan'));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('report:p1:not_pet'));
    expect(find.textContaining('Laporan terkirim'), findsOneWidget);
  });

  testWidgets('own post: edit caption and delete', (tester) async {
    final mine = post(id: 'm1', owner: 'me');
    final posts = FakePosts([mine]);
    await pumpPage(
      tester,
      PostDetailScreen(posts: posts, backend: PetsBackend(), post: mine),
    );
    await tester.tap(find.byKey(const ValueKey('post-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Laporkan'), findsNothing);
    await tester.tap(find.text('Ubah keterangan'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Baru');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('caption:m1:Baru'));
    expect(find.text('Saya Baru'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('post-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jadikan publik'));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('visibility:m1:public'));
    expect(find.textContaining('kini Publik'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('post-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus unggahan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('delete:m1'));
  });

  testWidgets('hidden own post is marked in the grid', (tester) async {
    final hidden = PetPost(
      id: 'h1',
      ownerId: 'me',
      ownerName: 'Saya',
      petId: 'pet1',
      petName: 'Mochi',
      petSpecies: 'Cat',
      kind: 'photo',
      mediaPath: 'me/p/h1.jpg',
      createdAt: DateTime(2026, 12, 10),
      hidden: true,
    );
    await pumpPage(
      tester,
      Scaffold(
        body: ProfilePostsSection(
          posts: FakePosts([hidden]),
          backend: PetsBackend(),
          ownerId: 'me',
        ),
      ),
    );
    expect(find.textContaining('Disembunyikan'), findsOneWidget);
  });

  testWidgets('reaction picker: choose Kagum, change, remove', (tester) async {
    final posts = FakePosts([post()]);
    await pumpPage(
      tester,
      PostDetailScreen(posts: posts, backend: PetsBackend(), post: post()),
    );
    await tester.tap(find.byKey(const ValueKey('react-p1')));
    await tester.pumpAndSettle();
    for (final label in [
      'Suka',
      'Gemas',
      'Lucu',
      'Kagum',
      'Sedih',
      'Tos kaki',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('reaction-remove')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reaction-wow')));
    await tester.pumpAndSettle();
    expect(posts.calls, contains('react:p1:wow'));
    expect(find.text('🤩 4'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Batalkan reaksi Kagum',
      ),
      findsOneWidget,
    );
    // Long-press the main button also opens the picker.
    await tester.longPress(find.byKey(const ValueKey('like-p1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reaction-cute')));
    await tester.pumpAndSettle();
    expect(find.text('🥰 4'), findsOneWidget);
    // Tapping the main button removes my reaction.
    await tester.tap(find.byKey(const ValueKey('like-p1')));
    await tester.pumpAndSettle();
    expect(posts.calls.last, 'react:p1:null');
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('owner sees who reacted', (tester) async {
    final mine = post(id: 'm1', owner: 'me');
    final posts = FakePosts([mine])
      ..reactors = const [
        PostReactor(userId: 'u1', displayName: 'Budi', reaction: 'wow'),
        PostReactor(userId: 'u2', displayName: 'Sari', reaction: 'cute'),
      ];
    await pumpPage(
      tester,
      PostDetailScreen(posts: posts, backend: PetsBackend(), post: mine),
    );
    await tester.tap(find.byKey(const ValueKey('reactions-m1')));
    await tester.pumpAndSettle();
    expect(find.text('Reaksi (2)'), findsOneWidget);
    expect(find.text('Budi'), findsOneWidget);
    expect(find.text('Kagum'), findsOneWidget);
  });

  testWidgets('others cannot open the list of who reacted', (tester) async {
    final other = FakePosts([post()]);
    await pumpPage(
      tester,
      PostDetailScreen(posts: other, backend: PetsBackend(), post: post()),
    );
    await tester.tap(find.byKey(const ValueKey('reactions-p1')));
    await tester.pumpAndSettle();
    expect(other.calls, isNot(contains('reactors:p1')));
  });
}
