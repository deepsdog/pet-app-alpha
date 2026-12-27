// Bug audit 2026-12-27: data that was silently lost or overwritten.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/live_location_screens.dart';
import 'package:kumpaw/screens/pet_posts_screens.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/live_location.dart';
import 'package:kumpaw/services/pet_details.dart';

import 'connected_test.dart' show FakeBackend, fakeGps, fakePicker, tapVisible;
import 'live_inbox_test.dart' show FakeLive;
import 'pet_posts_test.dart' show FakePosts, post;

class _Api extends FakeBackend {
  bool detailsFail = false, petsFail = false;
  Completer<void>? sending;

  @override
  Future<PetDetails> petDetails(String petId) async => detailsFail
      ? throw StateError('offline')
      : const PetDetails(registry: 'PERKIN');

  @override
  Future<List<Map<String, dynamic>>> myPets() async => petsFail
      ? throw StateError('offline')
      : [
          {'id': 'p1', 'name': 'Milo', 'species': 'Dog', 'breed': null},
        ];

  @override
  Future<void> sendMessage(String otherId, String body) async {
    await sending?.future;
    await super.sendMessage(otherId, body);
  }
}

Future<void> _home(WidgetTester t, FakeBackend api) async {
  t.view.physicalSize = const Size(1200, 9000);
  addTearDown(t.view.resetPhysicalSize);
  await t.pumpWidget(
    MaterialApp(
      home: ConnectedHome(
        backend: api,
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('pet details cannot be saved before they are loaded', (t) async {
    final api = _Api()..detailsFail = true;
    await t.pumpWidget(
      MaterialApp(
        home: PetEditorScreen(
          backend: api,
          picker: fakePicker,
          petId: 'p1',
          name: 'Milo',
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.byKey(const Key('pet-details-retry')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Simpan detail'), findsNothing);
    api.detailsFail = false;
    await t.tap(find.byKey(const Key('pet-details-retry')));
    await t.pumpAndSettle();
    expect(find.text('PERKIN'), findsOneWidget);
  });

  testWidgets('adding a pet keeps the bio being typed', (t) async {
    final api = _Api();
    await _home(t, api);
    final bio = find.widgetWithText(TextField, 'Tentang saya');
    await t.ensureVisible(bio);
    await t.enterText(bio, 'Pecinta kucing');
    await t.enterText(find.widgetWithText(TextField, 'Nama pet'), 'Luna');
    await tapVisible(t, find.text('Tambah pet'));
    await t.pumpAndSettle();
    expect(api.calls, contains('addPet'));
    expect(find.text('Pecinta kucing'), findsOneWidget);
  });

  testWidgets('deleting a pet asks first', (t) async {
    final api = _Api();
    await _home(t, api);
    await tapVisible(t, find.byTooltip('Hapus'));
    await t.pumpAndSettle();
    expect(find.text('Hapus Milo?'), findsOneWidget);
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect(api.calls, isNot(contains('deletePet')));
    await tapVisible(t, find.byTooltip('Hapus'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await t.pumpAndSettle();
    expect(api.calls, contains('deletePet'));
  });

  test('a caption can be removed', () {
    final p = post().copyWith(caption: () => 'Lama');
    expect(p.copyWith(likeCount: 3).caption, 'Lama');
    expect(p.copyWith(caption: () => null).caption, isNull);
  });

  testWidgets('text typed while a message is sent is kept', (t) async {
    final api = _Api()..sending = Completer<void>();
    await t.pumpWidget(
      MaterialApp(
        home: ChatScreen(backend: api, otherId: 'b', otherName: 'Budi'),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Halo');
    await t.tap(find.byTooltip('Kirim'));
    await t.pump();
    await t.enterText(find.byType(TextField), 'Halo apa kabar');
    api.sending!.complete();
    await t.pumpAndSettle();
    expect(api.sent, ['Halo']);
    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, ' apa kabar');
  });

  testWidgets('live location goes on when scrolled away or without a fix', (
    t,
  ) async {
    final live = FakeLive()
      ..session = LiveSession(
        startedAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(minutes: 30)),
      );
    var noFix = false;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              LiveLocationCard(
                live: live,
                locator: () async => noFix
                    ? throw TimeoutException('no fix')
                    : (lat: -6.2, lng: 106.8, accuracy: 8.0, error: null),
              ),
              for (var i = 0; i < 40; i++)
                SizedBox(height: 200, key: Key('$i')),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView), const Offset(0, -5000));
    await t.pumpAndSettle();
    live.calls.clear();
    await t.pump(const Duration(seconds: liveUpdateSeconds + 1));
    expect(live.calls, contains('update:-6.2,106.8'));
    noFix = true;
    await t.pump(const Duration(seconds: liveUpdateSeconds + 1));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('upload form: failed pet list can be retried', (t) async {
    final api = _Api()..petsFail = true;
    await t.pumpWidget(
      MaterialApp(
        home: CreatePostScreen(
          backend: api,
          posts: FakePosts([]),
          photoPicker: fakePicker,
        ),
      ),
    );
    await t.pumpAndSettle();
    api.petsFail = false;
    await t.tap(find.byKey(const ValueKey('post-pets-retry')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('post-pet')), findsOneWidget);
  });
}
