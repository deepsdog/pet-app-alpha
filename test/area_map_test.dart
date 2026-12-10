import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/area_map.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/discovery_logic.dart';

NearbyPet pet(String id, double lat, double lng) => NearbyPet(
  petId: id,
  ownerId: 'o$id',
  petName: 'Pet $id',
  ownerName: 'Owner',
  species: 'Dog',
  breed: null,
  latitude: lat,
  longitude: lng,
  distanceKm: 1,
);

void main() {
  testWidgets('one marker per shared area with pet count; tap opens area', (
    tester,
  ) async {
    List<NearbyPet>? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 320,
            child: AreaMap(
              nearby: [
                pet('1', -6.205, 106.815),
                pet('2', -6.205, 106.815),
                pet('3', -6.245, 106.795),
              ],
              controller: MapController(),
              onArea: (p) => tapped = p,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.textContaining('OpenStreetMap contributors'), findsOneWidget);
    await tester.tap(find.text('2'));
    expect(tapped?.length, 2);
  });

  test('own position is rounded to about 5 m and drawn as a 10 m area', () {
    final p = approximateOwnPosition(-6.2087634, 106.8456123);
    expect(p.latitude, closeTo(-6.20875, 1e-9));
    expect(p.longitude, closeTo(106.8456, 1e-9));
    expect(AreaMap.meRadiusMeters, 10);
    expect(AreaMap.groupRadiusMeters, 100);
  });

  testWidgets('friends and merchants appear as their own markers', (
    tester,
  ) async {
    FriendSpot? friend;
    Merchant? merchant;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 320,
            child: AreaMap(
              nearby: const [],
              friends: const [
                FriendSpot(
                  ownerId: 'f1',
                  name: 'citra',
                  latitude: -6.2,
                  longitude: 106.816,
                ),
              ],
              merchants: const [
                Merchant(
                  id: 'm1',
                  name: 'Klinik',
                  category: 'vet',
                  latitude: -6.2,
                  longitude: 106.86,
                ),
                Merchant(id: 'm2', name: 'No position', category: 'vet'),
              ],
              controller: MapController(),
              onArea: (_) {},
              onFriend: (f) => friend = f,
              onMerchant: (m) => merchant = m,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('C'), findsOneWidget);
    expect(find.byKey(const Key('map-merchant-m2')), findsNothing);
    await tester.tap(find.byKey(const Key('map-friend-f1')));
    await tester.tap(find.byKey(const Key('map-merchant-m1')));
    expect(friend?.ownerId, 'f1');
    expect(merchant?.id, 'm1');
  });

  test('map style: CARTO Voyager with key, OSM without', () {
    expect(mapStyle('').url, osmTiles);
    final carto = mapStyle('k123');
    expect(carto.url, contains('basemaps.cartocdn.com/rastertiles/voyager'));
    expect(carto.url, endsWith('key=k123'));
    expect(carto.attribution, contains('CARTO'));
  });

  testWidgets('own approximate location drawn only when given', (tester) async {
    Future<void> pump(LatLng? me) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 320,
            child: AreaMap(
              nearby: const [],
              controller: MapController(),
              onArea: (_) {},
              me: me,
            ),
          ),
        ),
      ),
    );
    await pump(null);
    expect(find.byKey(const Key('my-approx-location')), findsNothing);
    await pump(approximateOwnPosition(-6.2, 106.8));
    await tester.pump();
    expect(find.byKey(const Key('my-approx-location')), findsOneWidget);
  });

  testWidgets('go-to-my-location button only when a handler is given', (
    tester,
  ) async {
    var taps = 0;
    Future<void> pump(VoidCallback? onLocate) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 320,
            child: AreaMap(
              nearby: const [],
              controller: MapController(),
              onArea: (_) {},
              onLocate: onLocate,
            ),
          ),
        ),
      ),
    );
    await pump(null);
    expect(find.byKey(const Key('go-to-my-location')), findsNothing);
    await pump(() => taps++);
    await tester.tap(find.byKey(const Key('go-to-my-location')));
    expect(taps, 1);
  });
}
