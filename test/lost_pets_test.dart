import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/lost_pets_screens.dart';
import 'package:kumpaw/services/lost_pets.dart';

import 'connected_test.dart' show FakeBackend, fakeGps, fakePicker, tapVisible;

class PetsBackend extends FakeBackend {
  @override
  Future<List<Map<String, dynamic>>> myPets() async => [
    {'id': 'pet1', 'name': 'Mochi', 'species': 'Cat'},
  ];
}

LostPetAlert sampleAlert({
  String id = 'l1',
  bool mine = false,
  String status = 'active',
  String? phone = '081234567890',
  double? km = 2.5,
  int sightings = 0,
  bool friend = false,
}) => LostPetAlert(
  id: id,
  ownerId: mine ? 'me' : 'o2',
  ownerName: mine ? 'Saya' : 'Budi',
  petId: 'pet-$id',
  petName: mine ? 'Mochi' : 'Bruno',
  species: mine ? 'Cat' : 'Dog',
  breed: mine ? null : 'Golden',
  areaText: 'Dekat Taman Suropati',
  areaLat: -6.195,
  areaLng: 106.833,
  lastSeenAt: DateTime.now().subtract(const Duration(hours: 3)),
  expiresAt: DateTime.now().add(const Duration(days: 20)),
  createdAt: DateTime.now().subtract(const Duration(hours: 2)),
  status: status,
  description: 'Kalung merah',
  contactPhone: phone,
  distanceKm: km,
  isMine: mine,
  isFriend: friend,
  sightingCount: sightings,
);

class FakeLost implements LostPetsBackend {
  final calls = <String>[];
  List<LostPetAlert> rows;
  List<LostPetSighting> sightingRows = [];
  LostPetForm? created;
  FakeLost(this.rows);

  @override
  String get myId => 'me';
  @override
  Future<List<LostPetAlert>> near({double? lat, double? lng}) async {
    calls.add('near:$lat:$lng');
    return rows;
  }

  @override
  Future<LostPetAlert> alert(String id) async =>
      rows.firstWhere((r) => r.id == id);
  @override
  Future<String> create(LostPetForm form) async {
    created = form;
    calls.add('create');
    return 'new';
  }

  @override
  Future<void> update(
    String id, {
    required String areaText,
    String? description,
    String? contactPhone,
  }) async => calls.add('update:$id');
  @override
  Future<void> resolve(String id, String outcome) async {
    calls.add('resolve:$id:$outcome');
    rows = [
      for (final r in rows)
        r.id == id
            ? sampleAlert(
                id: id,
                mine: r.isMine,
                status: outcome,
                km: r.distanceKm,
              )
            : r,
    ];
  }

  @override
  Future<void> extend(String id) async => calls.add('extend:$id');
  @override
  Future<void> delete(String id) async => calls.add('delete:$id');
  @override
  Future<List<LostPetSighting>> sightings(String id) async {
    calls.add('sightings:$id');
    return sightingRows;
  }

  @override
  Future<void> addSighting(
    String id,
    String note, {
    double? lat,
    double? lng,
    String? contactPhone,
  }) async => calls.add('sighting:$id:$note:$lat:$lng:$contactPhone');
  @override
  Future<void> report(String id, String category, String? note) async =>
      calls.add('report:$id:$category');
  @override
  Future<String?> photoUrl(String? path) async => null;
  @override
  Future<int> cleanOrphans() async {
    calls.add('clean');
    return 0;
  }
}

Future<void> pumpScreen(WidgetTester tester, Widget w) async {
  tester.view.physicalSize = const Size(1200, 3000);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(MaterialApp(home: w));
  await tester.pumpAndSettle();
}

void main() {
  group('helpers', () {
    test('cleanPhone keeps digits and a leading +', () {
      expect(cleanPhone(' 0812-3456 7890 '), '081234567890');
      expect(cleanPhone('+62 (811) 222.333'), '+62811222333');
      expect(cleanPhone('   '), isNull);
      expect(() => cleanPhone('call me'), throwsFormatException);
      expect(() => cleanPhone('123'), throwsFormatException);
    });

    test('WhatsApp link uses the international number', () {
      expect(
        whatsappUri('081234567890').toString(),
        'https://wa.me/6281234567890',
      );
      expect(whatsappUri('+62811222333').path, '/62811222333');
      expect(whatsappUri('0811', 'Halo').queryParameters['text'], 'Halo');
    });

    test('distance label rounds like the server', () {
      expect(distanceLabel(2.5), '±2,5 km');
      expect(distanceLabel(3), '±3 km');
      expect(distanceLabel(null), '');
    });

    test('share text has the announcement but no coordinates', () {
      final m = lostShareMessage(sampleAlert());
      expect(m, contains('ANJING HILANG'));
      expect(m, contains('Bruno'));
      expect(m, contains('Dekat Taman Suropati'));
      expect(m, contains('081234567890'));
      expect(m, isNot(contains('-6.19')));
      expect(m, isNot(contains('106.83')));
      expect(
        lostShareMessage(sampleAlert(phone: null)),
        isNot(contains('Hubungi')),
      );
    });

    test('row parsing and status', () {
      final a = LostPetAlert.fromRow({
        'id': 'x',
        'owner_id': 'o',
        'owner_name': 'Ana',
        'pet_id': 'p',
        'pet_name': 'Mochi',
        'species': 'Cat',
        'breed': null,
        'photo_path': 'o/l/1.jpg',
        'area_lat': -6.195,
        'area_lng': 106.833,
        'area_text': 'Menteng',
        'last_seen_at': '2026-12-11T01:00:00Z',
        'description': null,
        'contact_phone': null,
        'status': 'active',
        'expires_at': '2026-12-01T00:00:00Z',
        'created_at': '2026-11-01T00:00:00Z',
        'distance_km': 3,
        'is_mine': false,
        'is_friend': true,
        'sighting_count': 0,
        'hidden': false,
      });
      expect(a.distanceKm, 3.0);
      expect(a.isFriend, isTrue);
      expect(a.live(DateTime.utc(2026, 12, 11)), isFalse, reason: 'expired');
      expect(statusText(a), 'Kedaluwarsa');
      expect(statusText(sampleAlert(status: 'found')), 'Sudah ditemukan');
    });
  });

  testWidgets('home banner counts nearby announcements and opens the list', (
    tester,
  ) async {
    final lost = FakeLost([
      sampleAlert(),
      sampleAlert(id: 'l2', friend: true, km: null),
    ]);
    final api = PetsBackend()..lostPets = lost;
    await pumpScreen(
      tester,
      ConnectedHome(
        backend: api,
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    );
    expect(
      find.text('2 pet hilang di sekitar Anda / dari teman'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('lost-banner')));
    await tester.pumpAndSettle();
    expect(find.text('Pet hilang'), findsOneWidget);
    expect(find.text('Bruno • Anjing'), findsNWidgets(2));
    expect(lost.calls, contains('clean'));
  });

  testWidgets('without a lost-pets backend there is no banner', (tester) async {
    await pumpScreen(
      tester,
      ConnectedHome(
        backend: PetsBackend(),
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    );
    expect(find.byKey(const Key('lost-banner')), findsNothing);
  });

  testWidgets('search near me asks first, then sends the location once', (
    tester,
  ) async {
    final lost = FakeLost([]);
    await pumpScreen(
      tester,
      LostPetsScreen(
        backend: PetsBackend(),
        lost: lost,
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    );
    expect(lost.calls, contains('near:null:null'));
    expect(find.byKey(const Key('lost-empty')), findsOneWidget);
    await tester.tap(find.byKey(const Key('lost-use-location')));
    await tester.pumpAndSettle();
    expect(find.text('Tampilkan yang terdekat dulu?'), findsOneWidget);
    await tester.tap(find.text('Izinkan'));
    await tester.pumpAndSettle();
    expect(lost.calls.last, 'near:-6.20881:106.84561');
    expect(
      find.textContaining('Tidak ada pengumuman pet hilang'),
      findsOneWidget,
    );
  });

  testWidgets('form: checks, then announces with the chosen fields', (
    tester,
  ) async {
    final lost = FakeLost([]);
    String? result;
    await pumpScreen(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<String>(
                MaterialPageRoute(
                  builder: (_) => LostPetFormScreen(
                    backend: PetsBackend(),
                    lost: lost,
                    locator: fakeGps,
                    picker: fakePicker,
                    mapsEnabled: false,
                  ),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lost-privacy-note')), findsOneWidget);

    await tapVisible(tester, find.byKey(const Key('lost-submit')));
    expect(
      find.textContaining('Tentukan lokasi terakhir terlihat'),
      findsOneWidget,
    );
    expect(lost.calls, isNot(contains('create')));

    await tapVisible(tester, find.byKey(const Key('lost-form-location')));
    expect(find.byKey(const Key('lost-point-set')), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('lost-submit')));
    expect(find.textContaining('Tulis nama area'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('lost-area')),
      'Dekat Taman Suropati',
    );
    await tester.enterText(
      find.byKey(const Key('lost-description')),
      'Kalung merah',
    );
    await tapVisible(tester, find.byKey(const Key('lost-show-phone')));
    await tester.enterText(find.byKey(const Key('lost-phone')), 'abc');
    await tapVisible(tester, find.byKey(const Key('lost-submit')));
    expect(find.textContaining('Nomor telepon tidak valid'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('lost-phone')),
      '0812-3456-7890',
    );
    await tapVisible(tester, find.byKey(const Key('lost-photo')));
    await tapVisible(tester, find.byKey(const Key('lost-submit')));

    expect(lost.calls, contains('create'));
    final f = lost.created!;
    expect(f.petId, 'pet1', reason: 'the only pet is preselected');
    expect(f.areaText, 'Dekat Taman Suropati');
    expect(f.description, 'Kalung merah');
    expect(f.contactPhone, '081234567890');
    expect(f.lat, -6.20881);
    expect(f.photoJpeg, isNotNull);
    expect(f.photoJpeg!.length, lessThan(200000), reason: 're-encoded');
    expect(result, 'new');
  });

  testWidgets('form: phone is not sent unless switched on', (tester) async {
    final lost = FakeLost([]);
    await pumpScreen(
      tester,
      LostPetFormScreen(
        backend: PetsBackend(),
        lost: lost,
        locator: fakeGps,
        picker: fakePicker,
        mapsEnabled: false,
      ),
    );
    await tapVisible(tester, find.byKey(const Key('lost-form-location')));
    await tester.enterText(find.byKey(const Key('lost-area')), 'Cikini');
    await tapVisible(tester, find.byKey(const Key('lost-submit')));
    expect(lost.created!.contactPhone, isNull);
    expect(lost.created!.photoJpeg, isNull);
  });

  testWidgets('someone else\'s announcement: sighting, WhatsApp, report', (
    tester,
  ) async {
    final lost = FakeLost([sampleAlert()]);
    final opened = <Uri>[];
    await pumpScreen(
      tester,
      LostPetDetailScreen(
        lost: lost,
        alert: lost.rows.first,
        locator: fakeGps,
        mapsEnabled: false,
        open: (u) async {
          opened.add(u);
          return true;
        },
      ),
    );
    expect(find.byKey(const Key('lost-found')), findsNothing);
    expect(lost.calls, isNot(contains('sightings:l1')), reason: 'owner only');
    expect(find.textContaining('±2,5 km dari Anda'), findsOneWidget);

    await tapVisible(tester, find.byKey(const Key('lost-whatsapp')));
    expect(opened.single.host, 'wa.me');
    expect(opened.single.path, '/6281234567890');

    await tapVisible(tester, find.byKey(const Key('lost-sighting')));
    await tester.tap(find.byKey(const Key('sighting-send')));
    await tester.pumpAndSettle();
    expect(
      find.text('Tulis di mana dan kapan Anda melihatnya.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('sighting-note')),
      'Di depan warung',
    );
    await tester.tap(find.byKey(const Key('sighting-location')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sighting-send')));
    await tester.pumpAndSettle();
    expect(
      lost.calls,
      contains('sighting:l1:Di depan warung:-6.20881:106.84561:null'),
    );
    expect(find.textContaining('Laporan Anda terkirim'), findsOneWidget);

    await tester.tap(find.byKey(const Key('lost-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laporkan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(lostReportReasons.first.$2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    expect(lost.calls, contains('report:l1:fake'));
  });

  testWidgets('own announcement: sightings listed, mark as found', (
    tester,
  ) async {
    final lost = FakeLost([sampleAlert(mine: true, sightings: 1)])
      ..sightingRows = [
        LostPetSighting(
          id: 's1',
          reporterId: 'c',
          reporterName: 'Cici',
          note: 'Lihat di warung',
          lat: -6.1925,
          lng: 106.8345,
          contactPhone: '+62811222333',
          seenAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];
    await pumpScreen(
      tester,
      LostPetDetailScreen(
        lost: lost,
        alert: lost.rows.first,
        locator: fakeGps,
        mapsEnabled: false,
        open: (_) async => true,
      ),
    );
    expect(find.byKey(const Key('lost-sighting')), findsNothing);
    expect(find.text('Lihat di warung'), findsOneWidget);
    expect(find.text('Laporan "saya melihatnya" (1)'), findsOneWidget);

    await tapVisible(tester, find.byKey(const Key('lost-found')));
    await tester.tap(find.text('Ya, sudah ditemukan'));
    await tester.pumpAndSettle();
    expect(lost.calls, contains('resolve:l1:found'));
    expect(find.text('Sudah ditemukan'), findsOneWidget);
    expect(find.byKey(const Key('lost-found')), findsNothing);
  });
}
