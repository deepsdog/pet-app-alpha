// Notification list, and the choice between app, phone and email.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/notification_screens.dart';
import 'package:kumpaw/screens/social_feed_screens.dart';
import 'package:kumpaw/services/notifications.dart';
import 'package:kumpaw/services/push.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connected_test.dart' show FakeBackend, fakeGps, fakePicker;
import 'pet_posts_test.dart' show FakePosts;
import 'push_test.dart' show FakeDevice;

class FakeNotices implements NoticesBackend {
  List<Notice> rows = [];
  NoticeSettings state = const NoticeSettings(
    email: 'ani@example.com',
    emailReady: true,
  );
  bool fail = false;
  final calls = <String>[];

  @override
  Future<List<Notice>> list({DateTime? before}) async =>
      before == null ? rows : [];
  @override
  Future<int> unread() async => rows.where((n) => n.isNew).length;
  @override
  Future<void> markRead({DateTime? until, String? communityId}) async =>
      calls.add('read:${until?.toIso8601String()}:$communityId');
  @override
  Future<NoticeSettings> settings() async => state;
  @override
  Future<void> choose(NoticeCategory c, NoticeChoice v, String locale) async {
    if (fail) throw StateError('offline');
    calls.add('${c.name}:${v.app}:${v.push}:${v.email}:$locale');
    state = state.change(c, v);
  }
}

final at = DateTime(2026, 12, 28, 14);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> settings(
    WidgetTester t,
    FakeNotices notices, {
    FakeDevice? device,
    Future<void> Function()? openSettings,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        home: NotificationSettingsScreen(
          notices: notices,
          device: device ?? FakeDevice(),
          openSettings: openSettings,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  bool selected(WidgetTester t, String key) =>
      t.widget<FilterChip>(find.byKey(Key(key))).selected;
  bool enabled(WidgetTester t, String key) =>
      t.widget<FilterChip>(find.byKey(Key(key))).onSelected != null;

  test('phone and email need the app; without the app all is off', () {
    const c = NoticeChoice(app: false, push: false);
    expect(c.withEmail(true).app, isTrue);
    expect(c.withPush(true).app, isTrue);
    final off = const NoticeChoice(email: true).withApp(false);
    expect((off.app, off.push, off.email), (false, false, false));
  });

  test('settings from the server', () {
    final s = NoticeSettings.fromJson({
      'email': null,
      'email_ready': false,
      'categories': {
        'lost': {'app': true, 'push': false, 'email': true},
      },
    });
    expect(s.of(NoticeCategory.lost).push, isFalse);
    expect(s.of(NoticeCategory.lost).email, isTrue);
    expect(s.of(NoticeCategory.posts).push, isTrue);
  });

  testWidgets('choice per kind is saved, a failure is undone', (t) async {
    final n = FakeNotices();
    await settings(t, n);
    expect(selected(t, 'notice-posts-app'), isTrue);
    expect(selected(t, 'notice-posts-email'), isFalse);
    await t.tap(find.byKey(const Key('notice-posts-email')));
    await t.pumpAndSettle();
    expect(n.calls.last, 'posts:true:true:true:id');
    await t.tap(find.byKey(const Key('notice-posts-app')));
    await t.pumpAndSettle();
    expect(n.calls.last, 'posts:false:false:false:id');
    n.fail = true;
    await t.tap(find.byKey(const Key('notice-posts-push')));
    await t.pumpAndSettle();
    expect(selected(t, 'notice-posts-push'), isFalse);
  });

  testWidgets('email cannot be chosen before it is open', (t) async {
    final n = FakeNotices()
      ..state = const NoticeSettings(email: 'ani@example.com');
    await settings(t, n);
    expect(enabled(t, 'notice-lost-email'), isFalse);
    expect(enabled(t, 'notice-lost-push'), isTrue);
    await t.scrollUntilVisible(
      find.text('Pengiriman lewat email belum dibuka.'),
      200,
    );
  });

  testWidgets('no phone notifications on this device', (t) async {
    await settings(t, FakeNotices(), device: FakeDevice()..available = false);
    // On by default for the other phones of the account: can be switched off.
    await t.tap(find.byKey(const Key('notice-posts-push')));
    await t.pumpAndSettle();
    expect(enabled(t, 'notice-posts-push'), isFalse);
    expect(
      find.text('Notifikasi ponsel belum tersedia di perangkat ini.'),
      findsOneWidget,
    );
  });

  testWidgets('blocked in the phone settings', (t) async {
    var opened = false;
    await settings(
      t,
      FakeNotices(),
      device: FakeDevice(state: PushPermission.denied),
      openSettings: () async => opened = true,
    );
    await t.tap(find.byKey(const Key('push-open-settings')));
    await t.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('bell counts, list is shown, read and opens', (t) async {
    final posts = FakePosts([]);
    final n = FakeNotices()
      ..rows = [
        Notice(
          kind: 'community_post',
          actorId: 'o2',
          actorName: 'Ani',
          ref: 'c9',
          communityId: 'c9',
          communityName: 'Pecinta Kucing',
          events: 3,
          createdAt: at,
          isNew: true,
        ),
        Notice(
          kind: 'lost_pet',
          actorId: 'o2',
          actorName: 'Ani',
          ref: 'a1',
          petName: 'Milo',
          detail: 'Tebet',
          createdAt: at,
        ),
      ];
    final backend = FakeBackend()
      ..posts = posts
      ..notices = n;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [ActivityButton(backend: backend, posts: posts)],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final unseen = await posts.activityUnseen() + 1;
    expect(find.text('$unseen'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('activity')));
    await t.pumpAndSettle();
    expect(n.calls, ['read:${at.toIso8601String()}:null']);
    expect(find.text('Pet hilang: Milo. Diumumkan oleh Ani.'), findsOneWidget);
    await t.tap(find.text('3 pesan baru di komunitas Pecinta Kucing.'));
    await t.pumpAndSettle();
    expect(find.byType(CommunityChatScreen), findsOneWidget);
    expect(n.calls.last, 'read:null:c9');
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.text('Aktivitas'));
    await t.pumpAndSettle();
    expect(find.byType(ActivityScreen), findsOneWidget);
  });

  testWidgets('menu shows Notifikasi only when it exists', (t) async {
    for (final has in [true, false]) {
      final backend = FakeBackend()..notices = has ? FakeNotices() : null;
      await t.pumpWidget(
        MaterialApp(
          key: ValueKey(has),
          home: ConnectedHome(
            backend: backend,
            locator: fakeGps,
            picker: fakePicker,
            mapsEnabled: false,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('home-menu')));
      await t.pumpAndSettle();
      expect(find.text('Notifikasi'), has ? findsOneWidget : findsNothing);
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
    }
  });
}
