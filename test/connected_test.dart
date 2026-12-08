import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petaround/screens/connected.dart';
import 'package:petaround/services/backend.dart';
import 'package:petaround/services/discovery_logic.dart';

/// In-memory stand-in for Supabase that records every call.
class FakeBackend implements Backend {
  final calls = <String>[];
  String? name = 'Owner A';
  bool visible = false;
  ({double lat, double lng})? published;

  @override
  Future<String?> displayName() async => name;
  @override
  Future<void> saveProfile(String n) async => calls.add('saveProfile');
  @override
  Future<List<Map<String, dynamic>>> myPets() async => [];
  @override
  Future<void> addPet(String n, String s, String b) async =>
      calls.add('addPet');
  @override
  Future<void> deletePet(String id) async => calls.add('deletePet');
  @override
  Future<DiscoveryStatus> status() async => visible
      ? DiscoveryStatus(true, DateTime.now().add(const Duration(hours: 24)))
      : DiscoveryStatus.hidden;
  @override
  Future<void> publish(double lat, double lng) async {
    calls.add('publish');
    published = snapPosition(lat, lng);
    visible = true;
  }

  @override
  Future<void> hide() async {
    calls.add('hide');
    visible = false;
  }

  @override
  Future<List<NearbyPet>> nearby(double r, String? s) async {
    calls.add('nearby');
    return const [
      NearbyPet(
        petId: 'p1',
        ownerId: 'o1',
        petName: 'Luna',
        ownerName: 'Owner B',
        species: 'Cat',
        breed: null,
        latitude: -6.205,
        longitude: 106.845,
        distanceKm: 1.2,
      ),
    ];
  }

  @override
  Future<void> block(String id) async => calls.add('block:$id');
  @override
  Future<void> report(String id, String reason) async =>
      calls.add('report:$id');
  @override
  Future<void> deleteAccount() async => calls.add('deleteAccount');
  @override
  Future<void> signOut() async => calls.add('signOut');
}

Future<LocateResult> fakeGps() async =>
    (lat: -6.20881, lng: 106.84561, error: null);
Future<LocateResult> deniedGps() async =>
    (lat: null, lng: null, error: 'Izin lokasi ditolak');

Future<FakeBackend> pumpHome(
  WidgetTester tester, {
  Locator locator = fakeGps,
}) async {
  final api = FakeBackend();
  tester.view.physicalSize = const Size(1200, 4000);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      home: ConnectedHome(backend: api, locator: locator, mapsEnabled: false),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('starts invisible and searching requires explicit consent', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    expect(find.textContaining('Tidak terlihat'), findsOneWidget);
    await tester.tap(find.text('Bagikan area & cari / Share area & search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Batal / Cancel'));
    await tester.pumpAndSettle();
    expect(api.calls, isNot(contains('publish')));
  });

  testWidgets('sharing sends only the snapped cell centre and shows expiry', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    await tester.tap(find.text('Bagikan area & cari / Share area & search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bagikan / Share'));
    await tester.pumpAndSettle();
    expect(api.published, (lat: -6.205, lng: 106.845));
    expect(
      find.textContaining('Terlihat (area perkiraan) sampai'),
      findsOneWidget,
    );
    expect(find.text('Luna • Cat'), findsOneWidget);
  });

  testWidgets('GPS denial shows a message and publishes nothing', (
    tester,
  ) async {
    final api = await pumpHome(tester, locator: deniedGps);
    await tester.tap(find.text('Bagikan area & cari / Share area & search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bagikan / Share'));
    await tester.pumpAndSettle();
    expect(find.text('Izin lokasi ditolak'), findsOneWidget);
    expect(api.calls, isNot(contains('publish')));
  });

  testWidgets('sign-out hides the shared area first', (tester) async {
    final api = await pumpHome(tester);
    await tester.tap(find.byTooltip('Keluar / Sign out'));
    await tester.pumpAndSettle();
    expect(api.calls, containsAllInOrder(['hide', 'signOut']));
  });

  testWidgets('block and report call the server RPCs', (tester) async {
    final api = await pumpHome(tester);
    await tester.tap(find.text('Bagikan area & cari / Share area & search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bagikan / Share'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Laporkan / Report'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Alasan / Reason'),
      'spam',
    );
    await tester.tap(find.text('Kirim / Send'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Blokir / Block'));
    await tester.pumpAndSettle();
    expect(api.calls, containsAllInOrder(['report:o1', 'block:o1']));
  });

  testWidgets('account deletion requires confirmation, then signs out', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    await tester.tap(find.text('Hapus akun / Delete account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus / Delete'));
    await tester.pumpAndSettle();
    expect(api.calls, containsAllInOrder(['deleteAccount', 'signOut']));
  });

  testWidgets('invalid pet name is rejected before reaching the server', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    await tester.tap(find.text('Tambah pet / Add pet'));
    await tester.pumpAndSettle();
    expect(api.calls, isNot(contains('addPet')));
    expect(find.text('Wajib diisi / Required'), findsOneWidget);
  });
}
