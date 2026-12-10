import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/area_map.dart';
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

  test('own position is rounded to about 100 m', () {
    final p = approximateOwnPosition(-6.2087634, 106.8456123);
    expect(p.latitude, -6.209);
    expect(p.longitude, 106.846);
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
}
