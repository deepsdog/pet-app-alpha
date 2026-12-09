import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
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
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    await tester.tap(find.text('2'));
    expect(tapped?.length, 2);
  });
}
