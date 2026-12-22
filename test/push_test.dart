// Push notifications: permission, registration, taps, banner, settings.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/push_screens.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/push.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connected_test.dart' show FakeBackend, fakeGps, fakePicker;

class FakePush implements PushBackend {
  final calls = <String>[];
  PushPreferences prefs = const PushPreferences();
  bool fail = false;
  @override
  Future<void> register(String id, String platform, String locale) async =>
      calls.add('register:$id:$platform:$locale');
  @override
  Future<void> unregister(String id) async {
    calls.add('unregister:$id');
    if (fail) throw StateError('offline');
  }

  @override
  Future<PushPreferences> preferences() async => prefs;
  @override
  Future<void> savePreferences(PushPreferences p) async {
    if (fail) throw StateError('offline');
    prefs = p;
  }
}

class FakeDevice implements PushDevice {
  bool available = true;
  PushPermission state, answer;
  PushEvent? launch;
  int registrations = 0;
  final ids = StreamController<String>.broadcast();
  final inbox = StreamController<PushEvent>.broadcast();
  final taps = StreamController<PushEvent>.broadcast();
  FakeDevice({
    this.state = PushPermission.granted,
    this.answer = PushPermission.granted,
  });
  @override
  String get platform => 'android';
  @override
  Future<bool> start() async => available;
  @override
  Future<PushPermission> permission() async => state;
  @override
  Future<PushPermission> askPermission() async => state = answer;
  @override
  Future<void> register() async {
    registrations++;
    ids.add('device-1234567');
  }

  @override
  Stream<String> get deviceIds => ids.stream;
  @override
  Stream<PushEvent> get received => inbox.stream;
  @override
  Stream<PushEvent> get opened => taps.stream;
  @override
  Future<PushEvent?> openedAtLaunch() async => launch;
}

const chat = PushEvent(
  kind: 'message',
  actorId: 'o2',
  actorName: 'Ani',
  text: 'Mengirim pesan baru',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<FakePush> pump(WidgetTester tester, FakeDevice device) async {
    final push = FakePush();
    final backend = FakeBackend()..push = push;
    await tester.pumpWidget(
      MaterialApp(
        home: PushHost(
          backend: backend,
          picker: fakePicker,
          locator: fakeGps,
          device: device,
          child: const Scaffold(body: Text('app')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return push;
  }

  test('event data is checked', () {
    expect(PushEvent.fromData({}), isNull);
    expect(PushEvent.fromData({'kind': 'message'}), isNull);
    final e = PushEvent.fromData({
      'kind': 'comment',
      'actor_id': 'a',
      'actor_name': 'Ani',
      'ref': 'p1',
    })!;
    expect(
      (e.kind, e.actorId, e.actorName, e.ref),
      ('comment', 'a', 'Ani', 'p1'),
    );
  });

  test('builds without Firebase values have no push setup', () {
    expect(FirebasePushDevice.optionsFor(TargetPlatform.linux), isNull);
  });

  testWidgets('permission already given: registers without asking', (t) async {
    final device = FakeDevice();
    final push = await pump(t, device);
    expect(find.byKey(const Key('push-ask')), findsNothing);
    expect(push.calls, ['register:device-1234567:android:id']);
  });

  testWidgets('asks once; "Aktifkan" asks the phone and registers', (t) async {
    final device = FakeDevice(state: PushPermission.notAsked);
    final push = await pump(t, device);
    expect(push.calls, isEmpty);
    await t.tap(find.byKey(const Key('push-enable')));
    await t.pumpAndSettle();
    expect(push.calls, ['register:device-1234567:android:id']);
  });

  testWidgets('"Nanti" is remembered', (t) async {
    final push = await pump(t, FakeDevice(state: PushPermission.notAsked));
    await t.tap(find.byKey(const Key('push-later')));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await pump(t, FakeDevice(state: PushPermission.notAsked));
    expect(find.byKey(const Key('push-ask')), findsNothing);
    expect(push.calls, isEmpty);
  });

  testWidgets('no push setup: nothing happens', (t) async {
    final device = FakeDevice(state: PushPermission.notAsked)
      ..available = false;
    final push = await pump(t, device);
    expect(find.byKey(const Key('push-ask')), findsNothing);
    expect(push.calls, isEmpty);
    expect(PushSession.current, isNull);
  });

  testWidgets('tap opens the chat, and no banner for the open chat', (t) async {
    final device = FakeDevice();
    await pump(t, device);
    device.taps.add(chat);
    await t.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.text('Ani'), findsOneWidget);
    device.inbox.add(chat);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('push-banner')), findsNothing);
  });

  testWidgets('tap that started the app opens the profile', (t) async {
    final device = FakeDevice()
      ..launch = const PushEvent(
        kind: 'friend_request',
        actorId: 'o2',
        actorName: 'Ani',
      );
    await pump(t, device);
    expect(find.byType(OwnerProfileScreen), findsOneWidget);
  });

  testWidgets('banner while the app is open', (t) async {
    final device = FakeDevice();
    await pump(t, device);
    device.inbox.add(chat);
    await t.pumpAndSettle();
    expect(find.text('Ani: Mengirim pesan baru'), findsOneWidget);
    await t.tap(find.text('Buka'));
    await t.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
  });

  testWidgets('event about something deleted says so', (t) async {
    final device = FakeDevice();
    await pump(t, device);
    device.taps.add(
      const PushEvent(
        kind: 'sighting',
        actorId: 'o2',
        actorName: 'Ani',
        ref: 'x',
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Sudah tidak tersedia'), findsOneWidget);
  });

  testWidgets('sign-out removes the phone, also when offline', (t) async {
    final push = await pump(t, FakeDevice());
    push.fail = true;
    await PushSession.current!.signOut();
    expect(push.calls.last, 'unregister:device-1234567');
    expect(PushSession.current, isNull);
  });

  testWidgets('settings: switches are saved, a failure is undone', (t) async {
    final push = FakePush();
    await t.pumpWidget(
      MaterialApp(
        home: PushSettingsScreen(push: push, device: FakeDevice()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('push-flash')));
    await t.pumpAndSettle();
    expect(push.prefs.flash, isFalse);
    expect(push.prefs.chat, isTrue);
    push.fail = true;
    await t.tap(find.byKey(const Key('push-chat')));
    await t.pumpAndSettle();
    final chatSwitch = t.widget<SwitchListTile>(
      find.byKey(const Key('push-chat')),
    );
    expect(chatSwitch.value, isTrue);
  });

  testWidgets('settings: blocked in the phone settings', (t) async {
    var opened = false;
    await t.pumpWidget(
      MaterialApp(
        home: PushSettingsScreen(
          push: FakePush(),
          device: FakeDevice(state: PushPermission.denied),
          openSettings: () async => opened = true,
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('push-open-settings')));
    await t.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('menu shows Notifikasi only when push exists', (t) async {
    for (final has in [true, false]) {
      final backend = FakeBackend()..push = has ? FakePush() : null;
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
