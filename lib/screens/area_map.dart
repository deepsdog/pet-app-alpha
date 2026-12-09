import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../services/discovery_logic.dart';

/// OpenStreetMap tiles: free, no API key. Fine for alpha traffic; switch to a
/// commercial tile provider (MapTiler/Stadia, free tiers) before public launch
/// to respect the OSM tile usage policy.
const osmTiles = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const appPackage = 'com.qodetech.kumpaw';

/// Shows only approximate shared areas (grid cell centres from the server),
/// never exact positions. Zoom is capped so the map never implies precision.
class AreaMap extends StatelessWidget {
  final List<NearbyPet> nearby;
  final MapController controller;
  final void Function(List<NearbyPet> pets) onArea;
  const AreaMap({
    super.key,
    required this.nearby,
    required this.controller,
    required this.onArea,
  });

  static const jakarta = LatLng(-6.2, 106.816);
  static const cellRadiusMeters = 700.0;

  @override
  Widget build(BuildContext context) {
    final cells = groupByCell(nearby).values.toList();
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: FlutterMap(
        mapController: controller,
        options: const MapOptions(
          initialCenter: jakarta,
          initialZoom: 11,
          minZoom: 5,
          maxZoom: 15,
        ),
        children: [
          TileLayer(urlTemplate: osmTiles, userAgentPackageName: appPackage),
          CircleLayer(
            circles: [
              for (final pets in cells)
                CircleMarker(
                  point: LatLng(pets.first.latitude, pets.first.longitude),
                  radius: cellRadiusMeters,
                  useRadiusInMeter: true,
                  color: scheme.primary.withValues(alpha: 0.18),
                  borderColor: scheme.primary,
                  borderStrokeWidth: 1.5,
                ),
            ],
          ),
          MarkerLayer(
            markers: [
              for (final pets in cells)
                Marker(
                  point: LatLng(pets.first.latitude, pets.first.longitude),
                  width: 44,
                  height: 44,
                  child: Semantics(
                    button: true,
                    label: '${pets.length} peliharaan di area ini',
                    child: GestureDetector(
                      onTap: () => onArea(pets),
                      child: CircleAvatar(
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                        child: Text('${pets.length}'),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SimpleAttributionWidget(
            source: Text('© OpenStreetMap contributors'),
          ),
        ],
      ),
    );
  }
}
