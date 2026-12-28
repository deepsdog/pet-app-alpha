// 0.7.1: live location for friends, merchant applicant inbox for admins,
// and the iOS (App Store) variant without demo / "segera hadir" parts.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/live_location_screens.dart';
import 'package:kumpaw/screens/merchant_inbox_screen.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/live_location.dart';
import 'package:kumpaw/services/merchant_inbox.dart';

import 'connected_test.dart' show FakeBackend, fakeGps, fakePicker, tapVisible;

class FakeLive implements LiveLocationBackend {
  LiveSession? session;
  List<LiveFriend> friendRows = [];
  final calls = <String>[];
  bool acceptUpdates = true;

  @override
  Future<LiveSession?> mine() async {
    calls.add('mine');
    return session;
  }

  @override
  Future<DateTime> start(int minutes) async {
    calls.add('start:$minutes');
    final until = DateTime.now().add(Duration(minutes: minutes));
    session = LiveSession(startedAt: DateTime.now(), expiresAt: until);
    return until;
  }

  @override
  Future<bool> update(double lat, double lng, double? accuracy) async {
    calls.add('update:$lat,$lng');
    return acceptUpdates && session != null;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    session = null;
  }

  @override
  Future<List<LiveFriend>> friends() async => friendRows;
}

Future<PreciseFix> precise() async =>
    (lat: -6.2001, lng: 106.8166, accuracy: 8.0, error: null);
Future<PreciseFix> refused() async =>
    (lat: null, lng: null, accuracy: null, error: 'Izin lokasi ditolak');

class FakeInbox implements MerchantInboxBackend {
  bool admin = true;
  final calls = <String>[];
  List<AdminApplication> rows = [
    AdminApplication(
      id: 'a1',
      businessName: 'Groom Ceria',
      contactName: 'Budi',
      phone: '0812-3456-7890',
      city: 'Jakarta Selatan',
      area: 'Cilandak',
      status: 'new',
      categories: const ['grooming'],
      createdAt: DateTime.utc(2026, 12, 20, 3),
      email: 'budi@example.com',
      documentPath: 'u1/akta.pdf',
      documentType: 'akta',
    ),
  ];

  @override
  Future<bool> isAdmin() async => admin;
  @override
  Future<int> newCount() async => rows.where((r) => r.status == 'new').length;
  @override
  Future<List<AdminApplication>> applications({String? status}) async {
    calls.add('list:$status');
    return rows.where((r) => status == null || r.status == status).toList();
  }

  @override
  Future<void> setStatus(String id, String status, {String? note}) async =>
      calls.add('set:$id:$status:$note');
  @override
  Future<String> documentUrl(String path) async {
    calls.add('doc:$path');
    return 'https://example.com/signed/$path';
  }
}

void main() {
  group('live location', () {
    Future<FakeLive> pumpCard(
      WidgetTester tester, {
      PreciseLocator locator = precise,
      FakeLive? live,
    }) async {
      final api = live ?? FakeLive();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LiveLocationCard(live: api, locator: locator),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return api;
    }

    Future<void> unmount(WidgetTester tester) =>
        tester.pumpWidget(const SizedBox());

    testWidgets('consent, start 30 min, sends position, stop', (tester) async {
      final api = await pumpCard(tester);
      expect(api.calls, ['mine']);
      await tester.tap(find.byKey(const Key('live-start')));
      await tester.pumpAndSettle();
      expect(find.text('Bagikan lokasi live ke teman?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('live-start-30')));
      await tester.pumpAndSettle();
      expect(
        api.calls,
        containsAllInOrder(['start:30', 'update:-6.2001,106.8166']),
      );
      expect(find.byKey(const Key('live-active')), findsOneWidget);
      expect(find.textContaining('sisa 30 menit'), findsOneWidget);

      // Every tick sends the position again.
      final before = api.calls.where((c) => c.startsWith('update')).length;
      await tester.pump(const Duration(seconds: liveUpdateSeconds));
      await tester.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('update')).length, before + 1);

      await tester.tap(find.byKey(const Key('live-stop')));
      await tester.pumpAndSettle();
      expect(api.calls.last, 'stop');
      expect(find.byKey(const Key('live-start')), findsOneWidget);
      expect(find.text('Lokasi live dihentikan'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('cancel in the dialog starts nothing', (tester) async {
      final api = await pumpCard(tester);
      await tester.tap(find.byKey(const Key('live-start')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('start')), isEmpty);
      await unmount(tester);
    });

    testWidgets('refused permission: no session is started', (tester) async {
      final api = await pumpCard(tester, locator: refused);
      await tester.tap(find.byKey(const Key('live-start')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('live-start-15')));
      await tester.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('start')), isEmpty);
      expect(find.text('Izin lokasi ditolak'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('server ends the session: card goes back to start', (
      tester,
    ) async {
      final live = FakeLive()
        ..session = LiveSession(
          startedAt: DateTime.now(),
          expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        );
      final api = await pumpCard(tester, live: live);
      expect(find.byKey(const Key('live-active')), findsOneWidget);
      api.acceptUpdates = false;
      await tester.pump(const Duration(seconds: liveUpdateSeconds));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('live-start')), findsOneWidget);
      expect(find.text('Lokasi live selesai'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('live friends are listed and open a map with route', (
      tester,
    ) async {
      final live = FakeLive()
        ..friendRows = [
          LiveFriend(
            ownerId: 'f1',
            name: 'Rina',
            latitude: -6.2,
            longitude: 106.8,
            accuracyM: 12,
            updatedAt: DateTime.now().subtract(const Duration(minutes: 2)),
            expiresAt: DateTime.now().add(const Duration(minutes: 20)),
          ),
        ];
      await pumpCard(tester, live: live);
      expect(find.text('Teman yang sedang live'), findsOneWidget);
      expect(find.text('Live • diperbarui 2 menit lalu'), findsOneWidget);
      await tester.tap(find.byKey(const Key('live-friend-f1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Rina • live'), findsOneWidget);
      expect(find.byKey(const Key('live-route')), findsOneWidget);
      expect(
        find.text('Diperbarui 2 menit lalu • akurasi ±12 m'),
        findsOneWidget,
      );
      await unmount(tester);
    });
  });

  group('merchant inbox', () {
    testWidgets('card only for admins, shows new count', (tester) async {
      final inbox = FakeInbox()..admin = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MerchantInboxCard(inbox: inbox)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('merchant-inbox-card')), findsNothing);

      inbox.admin = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MerchantInboxCard(key: UniqueKey(), inbox: inbox),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('merchant-inbox-card')), findsOneWidget);
      expect(find.text('1 pendaftar baru menunggu dihubungi'), findsOneWidget);
    });

    testWidgets('list, WhatsApp with greeting, document, set status', (
      tester,
    ) async {
      final inbox = FakeInbox();
      final opened = <Uri>[];
      tester.view.physicalSize = const Size(1200, 4000);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          home: MerchantInboxScreen(
            inbox: inbox,
            open: (u) async {
              opened.add(u);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(inbox.calls.first, 'list:new');
      expect(find.text('Groom Ceria'), findsOneWidget);

      await tester.tap(find.text('Groom Ceria'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('inbox-whatsapp')));
      await tester.pumpAndSettle();
      expect(opened.last.host, 'wa.me');
      expect(opened.last.path, '/6281234567890');
      expect(opened.last.queryParameters['text'], contains('Groom Ceria'));

      await tester.tap(find.byKey(const Key('inbox-call')));
      await tester.pumpAndSettle();
      expect(opened.last.toString(), 'tel:081234567890');

      await tester.tap(find.byKey(const Key('inbox-document')));
      await tester.pumpAndSettle();
      expect(inbox.calls, contains('doc:u1/akta.pdf'));
      expect(opened.last.path, '/signed/u1/akta.pdf');

      await tester.enterText(
        find.byKey(const Key('inbox-note')),
        'Sudah WA, jadwal survei Senin',
      );
      await tester.tap(find.byKey(const Key('inbox-set-contacted')));
      await tester.pumpAndSettle();
      expect(
        inbox.calls,
        contains('set:a1:contacted:Sudah WA, jadwal survei Senin'),
      );
      expect(find.text('Status: Sudah dihubungi'), findsOneWidget);
    });

    testWidgets('approve: listed when the owner agreed, else says so', (
      tester,
    ) async {
      AdminApplication app({double? lat, double? lng, String? maps}) =>
          AdminApplication(
            id: 'a9',
            businessName: 'Uji Klinik',
            contactName: 'Ani',
            phone: '0812-0000-1111',
            city: 'Depok',
            area: 'Beji',
            status: 'new',
            categories: const ['vet'],
            createdAt: DateTime.utc(2026, 12, 20),
            listingLat: lat,
            listingLng: lng,
            mapsUrl: maps,
          );
      final opened = <Uri>[];
      Future<void> pump(AdminApplication a) async {
        tester.view.physicalSize = const Size(1200, 4000);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          MaterialApp(
            home: MerchantApplicationDetail(
              key: UniqueKey(),
              inbox: FakeInbox(),
              application: a,
              open: (u) async {
                opened.add(u);
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      // The applicant's Google Maps link opens before any point is marked.
      await pump(app(maps: 'https://maps.app.goo.gl/AbC123'));
      await tester.tap(find.byKey(const Key('inbox-maps')));
      expect('${opened.last}', 'https://maps.app.goo.gl/AbC123');
      // Anything that is not Google Maps gets no button.
      await pump(app(maps: 'https://evil.example/maps'));
      expect(find.byKey(const Key('inbox-maps')), findsNothing);

      await pump(app());
      expect(find.text('Link tidak diisi'), findsOneWidget);
      expect(find.byKey(const Key('inbox-point')), findsNothing);
      await tester.tap(find.byKey(const Key('inbox-set-approved')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Usaha belum tampil'), findsOneWidget);
      await tester.tap(find.byKey(const Key('inbox-whatsapp')));
      expect(
        opened.last.queryParameters['text'],
        contains('Tampilkan di peta'),
      );

      await pump(app(lat: -6.23, lng: 106.85));
      await tester.tap(find.byKey(const Key('inbox-point')));
      expect(opened.last.queryParameters['query'], '-6.23,106.85');
      await tester.tap(find.byKey(const Key('inbox-set-approved')));
      await tester.pumpAndSettle();
      expect(find.text('Status disimpan: Disetujui'), findsOneWidget);
      expect(find.text('Tampil di peta'), findsOneWidget);
    });

    test('whatsAppUri turns 08… into 628…', () {
      expect(
        whatsAppUri('0812-3456-7890').toString(),
        'https://wa.me/6281234567890',
      );
      expect(whatsAppUri('+62 812 1').path, '/628121');
    });
  });

  group('iOS variant', () {
    Future<FakeBackend> pumpVariant(WidgetTester tester, bool ios) async {
      final api = FakeBackend()
        ..mapMerchantRows = const [
          Merchant(id: 'demo', name: 'Demo Vet', category: 'vet', isDemo: true),
        ];
      tester.view.physicalSize = const Size(1200, 9000);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          home: ConnectedHome(
            backend: api,
            locator: fakeGps,
            picker: fakePicker,
            mapsEnabled: false,
            merchantsLive: false,
            iosVariantOverride: ios,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return api;
    }

    testWidgets(
      'Layanan: iOS keeps the sign-up form, hides the category list',
      (tester) async {
        await pumpVariant(tester, true);
        await tester.tap(find.text('Layanan').last);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('open-merchant-form')), findsOneWidget);
        expect(find.text('Segera hadir'), findsNothing);
        expect(find.text('Layanan hewan di Kumpaw'), findsNothing);
        expect(find.text('Premium'), findsNothing);
      },
    );

    testWidgets('Layanan: Android still shows the categories', (tester) async {
      await pumpVariant(tester, false);
      await tester.tap(find.text('Layanan').last);
      await tester.pumpAndSettle();
      expect(find.text('Layanan hewan di Kumpaw'), findsOneWidget);
      expect(find.text('Premium'), findsOneWidget);
    });

    testWidgets('map: demo merchants left out on iOS', (tester) async {
      await pumpVariant(tester, true);
      await tester.tap(find.text('Beranda').last);
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const Key('map-filter-vet')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('merchant-row-demo')), findsNothing);
      expect(
        find.text('Belum ada dokter hewan terverifikasi di Kumpaw.'),
        findsOneWidget,
      );
    });
  });
}
