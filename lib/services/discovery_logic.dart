import '../l10n/language.dart';

// Pure, testable discovery helpers (no Flutter or network dependencies).

/// Species accepted by the backend (must match private.known_species in
/// migration 029).
const backendSpecies = [
  'Dog',
  'Cat',
  'Rabbit',
  'Hamster',
  'Hedgehog',
  'SugarGlider',
  'Bird',
  'Turtle',
  'Reptile',
  'Fish',
  'Other',
];

/// Grid size in degrees used by the backend (~1.1 km at the equator).
const gridDegrees = 0.01;

/// Snaps a coordinate to the centre of its grid cell so that precise GPS
/// never leaves the device (audit D9). The server snaps again independently.
double snapToGrid(double value, double max) {
  final snapped =
      (value / gridDegrees).floorToDouble() * gridDegrees + gridDegrees / 2;
  final limit = max - gridDegrees / 2;
  final clamped = snapped > limit ? limit : snapped;
  return double.parse(clamped.toStringAsFixed(4));
}

({double lat, double lng}) snapPosition(double lat, double lng) =>
    (lat: snapToGrid(lat, 90), lng: snapToGrid(lng, 180));

/// Fine grid (0.5.5, ~55 m) used when sharing the area: strangers are
/// detected only within ~100 m, so the server needs this precision. It is
/// stored privately and never shown to strangers. The server snaps again.
const fineGridDegrees = 0.0005;

double snapToFineGrid(double value, double max) {
  final snapped =
      (value / fineGridDegrees).floorToDouble() * fineGridDegrees +
      fineGridDegrees / 2;
  final limit = max - fineGridDegrees / 2;
  final clamped = snapped > limit ? limit : snapped;
  return double.parse(clamped.toStringAsFixed(5));
}

({double lat, double lng}) snapFinePosition(double lat, double lng) =>
    (lat: snapToFineGrid(lat, 90), lng: snapToFineGrid(lng, 180));

/// A friend sharing their area (any distance, ~50 m approximate).
class FriendSpot {
  final String ownerId, name;
  final String? avatarPath;
  final double latitude, longitude;
  const FriendSpot({
    required this.ownerId,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.avatarPath,
  });
  factory FriendSpot.fromRow(Map<String, dynamic> r) => FriendSpot(
    ownerId: '${r['owner_id']}',
    name: '${r['display_name']}',
    avatarPath: r['avatar_path'] as String?,
    latitude: (r['latitude'] as num).toDouble(),
    longitude: (r['longitude'] as num).toDouble(),
  );
}

class NearbyPet {
  final String petId, ownerId, petName, ownerName, species;
  final String? breed;
  final double latitude, longitude, distanceKm;
  const NearbyPet({
    required this.petId,
    required this.ownerId,
    required this.petName,
    required this.ownerName,
    required this.species,
    required this.breed,
    required this.latitude,
    required this.longitude,
    required this.distanceKm,
  });

  factory NearbyPet.fromRow(Map<String, dynamic> r) => NearbyPet(
    petId: '${r['pet_id']}',
    ownerId: '${r['owner_id']}',
    petName: '${r['pet_name']}',
    ownerName: '${r['owner_name']}',
    species: '${r['species']}',
    breed: r['breed'] as String?,
    latitude: (r['latitude'] as num).toDouble(),
    longitude: (r['longitude'] as num).toDouble(),
    distanceKm: (r['distance_km'] as num?)?.toDouble() ?? 0,
  );
}

/// Groups results that share the same coarse centre so that map markers do
/// not stack on top of each other (audit D16).
Map<String, List<NearbyPet>> groupByCell(List<NearbyPet> pets) {
  final groups = <String, List<NearbyPet>>{};
  for (final p in pets) {
    final key =
        '${p.latitude.toStringAsFixed(4)},${p.longitude.toStringAsFixed(4)}';
    (groups[key] ??= []).add(p);
  }
  return groups;
}

class DiscoveryStatus {
  final bool visible;
  final DateTime? expiresAt;
  const DiscoveryStatus(this.visible, this.expiresAt);
  static const hidden = DiscoveryStatus(false, null);
}

String _two(int v) => v.toString().padLeft(2, '0');

/// Human-readable visibility line (audit D7): based on the server's
/// effective status and expiry, not on a stored preference.
String statusLabel(DiscoveryStatus s, {DateTime? now}) {
  final until = s.expiresAt?.toLocal();
  if (!s.visible || until == null || until.isBefore(now ?? DateTime.now())) {
    return tr('Tidak terlihat');
  }
  return tr('Terlihat (area perkiraan) sampai {0}:{1}, {2}/{3}', [
    _two(until.hour),
    _two(until.minute),
    _two(until.day),
    _two(until.month),
  ]);
}

/// Validates a pet or owner name before it is sent (mirrors DB constraints).
String? validateName(String value) {
  final v = value.trim();
  if (v.isEmpty) return tr('Wajib diisi');
  if (v.length > 50) return tr('Maksimal 50 karakter');
  if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(v)) {
    return tr('Karakter tidak valid');
  }
  return null;
}
