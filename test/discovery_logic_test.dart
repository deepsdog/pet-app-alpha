import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/discovery_logic.dart';

void main() {
  test('GPS is snapped to the ~1 km cell centre before leaving the device', () {
    final c = snapPosition(-6.20881, 106.84561);
    expect(c.lat, -6.205);
    expect(c.lng, 106.845);
  });

  test('area sharing uses the ~55 m grid (0.5.5)', () {
    final c = snapFinePosition(-6.20881, 106.84561);
    expect(c.lat, -6.20875);
    expect(c.lng, 106.84575);
    expect(snapFinePosition(-6.20851, 106.84551), c);
  });

  test('map search text maps to a merchant category', () {
    expect(mapCategoryForQuery('dokter hewan'), 'vet');
    expect(mapCategoryForQuery('Klinik 24 jam'), 'vet');
    expect(mapCategoryForQuery('grooming kucing'), 'grooming');
    expect(mapCategoryForQuery('penitipan anjing'), 'hotel');
    expect(mapCategoryForQuery('Toko Pakan'), 'pet_shop');
    expect(mapCategoryForQuery('Salon'), 'grooming');
    expect(mapCategoryForQuery('Budi Jaya'), isNull);
    expect(mapCategoryForQuery('  '), isNull);
  });

  test('two points in the same cell snap identically', () {
    expect(snapPosition(-6.2001, 106.8401), snapPosition(-6.2099, 106.8499));
  });

  test('snapping stays inside valid bounds', () {
    expect(snapToGrid(90, 90), lessThanOrEqualTo(90));
    expect(snapToGrid(180, 180), lessThanOrEqualTo(180));
    expect(snapToGrid(-180, 180), greaterThanOrEqualTo(-180));
  });

  test('results in the same cell are grouped into one marker', () {
    NearbyPet p(String id, double lat) => NearbyPet(
      petId: id,
      ownerId: 'o$id',
      petName: id,
      ownerName: 'O',
      species: 'Dog',
      breed: null,
      latitude: lat,
      longitude: 106.845,
      distanceKm: 1,
    );
    final groups = groupByCell([
      p('a', -6.205),
      p('b', -6.205),
      p('c', -6.215),
    ]);
    expect(groups.length, 2);
    expect(groups.values.map((g) => g.length).toList()..sort(), [1, 2]);
  });

  test('status label reflects server expiry, not a stored preference', () {
    final now = DateTime(2026, 12, 8, 10);
    expect(
      statusLabel(DiscoveryStatus.hidden, now: now),
      startsWith('Tidak terlihat'),
    );
    expect(
      statusLabel(DiscoveryStatus(true, DateTime(2026, 12, 8, 9)), now: now),
      startsWith('Tidak terlihat'),
    );
    expect(
      statusLabel(
        DiscoveryStatus(true, DateTime(2026, 12, 9, 10, 5)),
        now: now,
      ),
      contains('10:05'),
    );
  });

  test('name validation mirrors database constraints', () {
    expect(validateName('  '), isNotNull);
    expect(validateName('x' * 51), isNotNull);
    expect(validateName('bad\u0001name'), isNotNull);
    expect(validateName('Milo'), isNull);
  });
}
