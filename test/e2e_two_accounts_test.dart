// End to end: the app's own Supabase client code, used by three accounts
// against a real Supabase stack (Auth, REST, Realtime, Storage).
//
// Skipped unless a LOCAL stack is given; never point it at production:
//   supabase start
//   E2E_URL=http://127.0.0.1:54321 E2E_ANON=... E2E_SERVICE=... \
//     E2E_PHOTO=a_photo_of_an_animal.jpg \
//     flutter test test/e2e_two_accounts_test.dart
// Without E2E_PHOTO the test of a posted photo is skipped: photos without an
// animal are refused (migration 028).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:kumpaw/services/backend.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/services/live_location.dart';
import 'package:kumpaw/services/media.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final url = Platform.environment['E2E_URL'] ?? '';
final anon = Platform.environment['E2E_ANON'] ?? '';
final service = Platform.environment['E2E_SERVICE'] ?? '';
final animalPhoto = Platform.environment['E2E_PHOTO'] ?? '';
bool get local => RegExp(r'^http://(127\.0\.0\.1|localhost)[:/]').hasMatch(url);

const password = 'Uji-Kumpaw-2026';
final run = DateTime.now().millisecondsSinceEpoch;

class Account {
  final SupabaseClient db;
  final SupabaseBackend api;
  final String email;
  Account(this.db, this.api, this.email);
  String get id => api.uid;
}

final admin = SupabaseClient(
  url,
  service,
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

Future<Account> signUp(String name) async {
  final email = '${name.toLowerCase()}.$run@example.test';
  await admin.auth.admin.createUser(
    AdminUserAttributes(
      email: email,
      password: password,
      emailConfirm: true,
      userMetadata: {'full_name': '$name Uji'},
    ),
  );
  final db = SupabaseClient(
    url,
    anon,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  final res = await db.auth.signInWithPassword(
    email: email,
    password: password,
  );
  return Account(db, SupabaseBackend(db, res.user!.id), email);
}

Uint8List photo() => preparePhoto(
  img.encodePng(
    img.fill(
      img.Image(width: 320, height: 240),
      color: img.ColorRgb8(230, 120, 90),
    ),
  ),
)!;

Future<int> fetch(String? u) async =>
    u == null ? 0 : (await http.get(Uri.parse(u))).statusCode;

Matcher get refused => throwsA(isA<PostgrestException>());

void main() {
  if (!local) {
    test('two accounts, end to end', () {}, skip: 'Needs a local stack');
    return;
  }

  late Account a, b, c;
  setUpAll(() async {
    a = await signUp('Ani');
    b = await signUp('Budi');
    c = await signUp('Citra');
  });

  Future<void> befriend(Account x, Account y) async {
    await y.api.setContactDiscoverable(true);
    final hit = await x.api.findContact([contactHash(y.email)]);
    expect(hit.single.userId, y.id);
    await x.api.requestConnection(y.id);
    await y.api.respondConnection(x.id, true);
  }

  Future<String> link(Account x, Account y) async => (await x.api.connections())
      .where((k) => k.otherId == y.id)
      .map((k) => k.status)
      .join();

  test('new accounts have a profile and can add a pet at once', () async {
    for (final u in [a, b, c]) {
      expect(await u.api.displayName(), isNotEmpty);
      await u.api.addPet('Mochi', 'Cat', '');
      expect(await u.api.myPets(), hasLength(1));
    }
  });

  test('strangers cannot chat', () async {
    await expectLater(a.api.sendMessage(b.id, 'Halo'), refused);
    expect(await b.api.conversation(a.id), isEmpty);
  });

  test('friend request: find, send, accept', () async {
    await b.api.setContactDiscoverable(true);
    final hit = await a.api.findContact([contactHash(b.email)]);
    expect(hit.single.userId, b.id);
    await a.api.requestConnection(b.id);
    expect(await link(a, b), 'pending_sent');
    expect(await link(b, a), 'pending_received');
    await b.api.respondConnection(a.id, true);
    expect(await link(a, b), 'accepted');
    expect(await link(b, a), 'accepted');
    expect((await a.api.ownerProfile(b.id)).connection, 'accepted');
  });

  test('chat: delivered live, unread count, read receipt, privacy', () async {
    final got = Completer<void>();
    final leaked = <void>[];
    final sub = b.api.messageEvents().listen((_) {
      if (!got.isCompleted) got.complete();
    });
    final subC = c.api.messageEvents().listen(leaked.add);
    await Future<void>.delayed(const Duration(seconds: 3));
    await a.api.sendMessage(b.id, 'Halo Budi');
    await got.future.timeout(const Duration(seconds: 10));
    expect((await b.api.connections()).single.unread, 1);
    expect((await b.api.conversation(a.id)).single.body, 'Halo Budi');
    final receipt = Completer<void>();
    final subA = a.api.messageEvents().listen((_) {
      if (!receipt.isCompleted) receipt.complete();
    });
    await Future<void>.delayed(const Duration(seconds: 3));
    await b.api.markRead(a.id);
    await receipt.future.timeout(const Duration(seconds: 10));
    await subA.cancel();
    expect((await b.api.connections()).single.unread, 0);
    expect((await a.api.conversation(b.id)).single.read, isTrue);
    await b.api.sendMessage(a.id, 'Halo Ani');
    expect(await a.api.conversation(b.id), hasLength(2));
    expect(leaked, isEmpty, reason: 'a third account got the event');
    expect(await c.db.from('messages').select(), isEmpty);
    await sub.cancel();
    await subC.cancel();
  });

  test('chat: friends list stays live after a chat screen closes', () async {
    // FriendsTab listens for the whole session; ChatScreen listens on top.
    var list = 0, chat = 0;
    final tab = b.api.messageEvents().listen((_) => list++);
    await Future<void>.delayed(const Duration(seconds: 2));
    final screen = b.api.messageEvents().listen((_) => chat++);
    await Future<void>.delayed(const Duration(seconds: 3));
    list = chat = 0; // late events of the previous test
    await a.api.sendMessage(b.id, 'Dua layar');
    await Future<void>.delayed(const Duration(seconds: 3));
    final both = (list, chat);
    await screen.cancel();
    await Future<void>.delayed(const Duration(seconds: 2));
    await a.api.sendMessage(b.id, 'Satu layar');
    await Future<void>.delayed(const Duration(seconds: 3));
    await tab.cancel();
    expect(both, (1, 1), reason: 'both screens open (list, chat)');
    expect(list, 2, reason: 'list after the chat closed');
  });

  test('Flash: friend sees it once and reacts, stranger does not', () async {
    final id = await a.api.flash.send(photo(), caption: 'Halo');
    final tray = await b.api.flash.tray();
    expect(tray.single.ownerId, a.id);
    expect((await b.api.flash.friendFlashes(a.id)).single.id, id);
    expect(await c.api.flash.tray(), isEmpty);
    await expectLater(c.api.flash.open(id), refused);
    expect(await fetch(await b.api.flash.open(id)), 200);
    await b.api.flash.react(id, 'love');
    expect(await b.api.flash.tray(), isEmpty);
    final v = (await a.api.flash.viewers(id)).single;
    expect((v.viewerId, v.reaction), (b.id, 'love'));
    final mine = (await a.api.flash.myFlashes()).single;
    expect(await fetch(await c.api.flash.mediaUrl(mine.mediaPath)), 0);
    await a.api.flash.delete(id);
    expect(await a.api.flash.myFlashes(), isEmpty);
  });

  test('live location: friend sees it, stranger not, stop ends it', () async {
    await a.api.live.start(15);
    expect(await a.api.live.update(-6.2, 106.8, 8), isTrue);
    final seen = (await b.api.live.friends()).single;
    expect((seen.ownerId, seen.latitude, seen.longitude), (a.id, -6.2, 106.8));
    expect(await c.api.live.friends(), isEmpty);
    await Future<void>.delayed(const Duration(seconds: 6));
    expect(await a.api.live.update(-6.21, 106.81, 8), isTrue);
    expect((await b.api.live.friends()).single.latitude, -6.21);
    await a.api.live.stop();
    expect(await b.api.live.friends(), isEmpty);
    expect(await a.api.live.update(-6.2, 106.8, 8), isFalse);
  });

  test('photo without an animal is refused and its file removed', () async {
    final pet = '${(await a.api.myPets()).single['id']}';
    await expectLater(
      a.api.posts.publishPost(
        petId: pet,
        media: PreparedMedia(
          kind: 'photo',
          bytes: photo(),
          contentType: 'image/jpeg',
          extension: 'jpg',
        ),
      ),
      throwsA(isA<PostMediaError>()),
    );
    expect(await a.db.storage.from(postsBucket).list(path: '${a.id}/p'), []);
  });

  test('posts: friends-only photo, comment, reaction', () async {
    final pet = '${(await a.api.myPets()).single['id']}';
    final post = await a.api.posts.publishPost(
      petId: pet,
      media: PreparedMedia(
        kind: 'photo',
        bytes: preparePhoto(File(animalPhoto).readAsBytesSync())!,
        contentType: 'image/jpeg',
        extension: 'jpg',
      ),
      caption: 'Mochi',
    );
    final seen = (await b.api.posts.feed()).where((p) => p.id == post).single;
    expect(await fetch(await b.api.posts.postMediaUrl(seen.mediaPath)), 200);
    await b.api.posts.reactPost(post, 'wow');
    await b.api.posts.addPostComment(post, 'Lucu');
    expect(await a.api.posts.postComments(post), hasLength(1));
    expect((await c.api.posts.explore()).where((p) => p.id == post), isEmpty);
    expect(await fetch(await c.api.posts.postMediaUrl(seen.mediaPath)), 0);
  }, skip: animalPhoto.isEmpty ? 'E2E_PHOTO not set' : false);

  test('report is stored', () async {
    await b.api.report(a.id, 'Uji laporan');
    final rows = await admin.from('reports').select().eq('reporter', b.id);
    expect(rows, hasLength(1));
  });

  test('block ends friendship, chat, Flash and live location', () async {
    await a.api.flash.send(photo());
    await a.api.live.start(15);
    await a.api.live.update(-6.2, 106.8, 8);
    await b.api.block(a.id);
    expect(await link(a, b), isEmpty);
    expect(await link(b, a), isEmpty);
    expect(await b.api.flash.tray(), isEmpty);
    expect(await b.api.live.friends(), isEmpty);
    await expectLater(a.api.sendMessage(b.id, 'Masih bisa?'), refused);
    await expectLater(a.api.ownerProfile(b.id), refused);
    await expectLater(a.api.requestConnection(b.id), refused);
  });

  test('delete account removes the person for the friend too', () async {
    await befriend(a, c);
    await c.api.sendMessage(a.id, 'Sampai jumpa');
    await a.api.deleteAccount();
    expect(await link(c, a), isEmpty);
    expect(await c.api.conversation(a.id), isEmpty);
    final gone = await admin.auth.admin
        .getUserById(a.id)
        .then((_) => false, onError: (_) => true);
    expect(gone, isTrue);
  });

  test('live durations offered are accepted by the server', () async {
    for (final m in liveDurations) {
      await c.api.live.start(m);
    }
    await c.api.live.stop();
  });

  test('community: media, meet-up, poll, pins, admin and rules', () async {
    // Own accounts: a test above deletes one of the shared ones.
    final a = await signUp('Dewi'), b = await signUp('Eko');
    final id = await a.api.createCommunity('Fitur $run', '');
    await b.api.joinCommunity(id);
    await a.api.setCommunityRules(id, 'Saling sopan.');
    final seen = (await b.api.communities('Fitur $run')).single;
    expect(seen.rules, 'Saling sopan.');

    // Photo: members open it, outsiders do not.
    await b.api.sendCommunityMessage(
      id,
      'Mochi',
      media: preparePhotoPost(photo()),
    );
    final pic = (await a.api.communityMessages(id, kind: 'media')).single;
    expect(pic.body, 'Mochi');
    expect(await fetch(await a.api.communityMediaUrl(pic.mediaPath)), 200);
    await expectLater(
      c.db.storage.from('community-media').createSignedUrl(pic.mediaPath!, 60),
      throwsA(isA<StorageException>()),
    );

    // Announcements: managers only.
    await expectLater(
      b.api.sendCommunityMessage(id, 'Halo', announcement: true),
      refused,
    );
    await a.api.setCommunityAdmin(id, b.id, true);
    await b.api.sendCommunityMessage(id, 'Halo', announcement: true, pin: true);
    expect(
      (await a.api.communityMessages(id, kind: 'pinned')).single.announcement,
      isTrue,
    );

    // Meet-up with an answer.
    final starts = DateTime.now().add(const Duration(days: 2));
    await a.api.saveCommunityEvent(
      id,
      EventDraft(title: 'Kopdar', place: 'Taman Tebet', startsAt: starts),
    );
    var e = (await b.api.communityEventList(id)).single;
    expect(e.startsAt.difference(starts).inSeconds.abs(), lessThan(2));
    await b.api.answerCommunityEvent(e.id, 'going');
    e = (await b.api.communityEventList(id)).single;
    // An admin cannot cancel the owner's meet-up.
    expect((e.myAnswer, e.canCancel), ('going', false));
    expect(
      (await a.api.communityEventGuests(e.id)).map((g) => g.userId),
      contains(b.id),
    );
    await a.api.saveCommunityEvent(
      id,
      EventDraft(title: 'Kopdar', place: 'Taman Langsat', startsAt: starts),
      eventId: e.id,
    );
    await a.api.cancelCommunityEvent(e.id);
    expect((await b.api.communityEventList(id)).single.cancelled, isTrue);

    // Poll: vote and close.
    await b.api.createCommunityPoll(id, 'Hari apa?', ['Sabtu', 'Minggu']);
    final pollId = (await a.api.communityMessages(id))
        .map((m) => m.pollId)
        .nonNulls
        .single;
    var p = (await a.api.communityPolls([pollId])).single;
    await a.api.voteCommunityPoll(p.id, [p.options.first.id]);
    p = (await b.api.communityPolls([pollId])).single;
    expect((p.voters, p.options.first.votes), (1, 1));
    await b.api.closeCommunityPoll(p.id);
    expect((await a.api.communityPolls([pollId])).single.closed, isTrue);

    // Deleting the message removes the file too.
    final mine = (await b.api.communityMessages(id, kind: 'media')).single;
    await b.api.deleteCommunityMessage(mine);
    expect(await a.api.communityMessages(id, kind: 'media'), isEmpty);
    expect(
      await admin.storage.from('community-media').list(path: '${b.id}/c'),
      isEmpty,
    );
  });
}
