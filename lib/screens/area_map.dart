import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../services/discovery_logic.dart';

/// OpenStreetMap standard tiles: fallback when no CARTO key is configured.
const osmTiles = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const appPackage = 'com.qodetech.kumpaw';

/// Simple "Waze-like" style (0.5.3): CARTO Voyager, built on OpenStreetMap
/// data, shows roads, street names and landmarks only (no terrain or
/// shading). CARTO needs a free key (carto.com/basemaps/apikey; free up to
/// 1 million tiles/month for commercial apps). Set MAP_TILE_KEY in
/// config/connected.json; without it the app falls back to OSM tiles.
const mapTileKey = String.fromEnvironment('MAP_TILE_KEY');

/// Tile URL and attribution for the configured map style.
/// Optional full tile URL template (testing or a self-hosted tile server).
const mapTileUrl = String.fromEnvironment('MAP_TILE_URL');

({String url, String attribution}) mapStyle([String key = mapTileKey]) =>
    mapTileUrl.isNotEmpty
    ? (url: mapTileUrl, attribution: 'OpenStreetMap contributors')
    : key.isEmpty
    ? (url: osmTiles, attribution: 'OpenStreetMap contributors')
    : (
        url:
            'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png?key=$key',
        attribution: 'OpenStreetMap contributors, © CARTO',
      );

/// The user's own approximate position, shown only on their own device.
/// Rounded to a ~100 m grid (0.001°) and drawn as a 100 m circle, so the
/// map never shows an exact point. Never sent to the server.
LatLng approximateOwnPosition(double lat, double lng) => LatLng(
  (lat * 1000).roundToDouble() / 1000,
  (lng * 1000).roundToDouble() / 1000,
);

/// Shows only approximate shared areas (grid cell centres from the server),
/// never exact positions. Zoom is capped so the map never implies precision.
class AreaMap extends StatelessWidget {
  final List<NearbyPet> nearby;
  final MapController controller;
  final void Function(List<NearbyPet> pets) onArea;

  /// Own approximate position (opt-in), already rounded; null = not shown.
  final LatLng? me;
  final String tileKey;
  const AreaMap({
    super.key,
    required this.nearby,
    required this.controller,
    required this.onArea,
    this.me,
    this.tileKey = mapTileKey,
  });

  static const meRadiusMeters = 100.0;

  static const jakarta = LatLng(-6.2, 106.816);
  static const cellRadiusMeters = 700.0;

  @override
  Widget build(BuildContext context) {
    final cells = groupByCell(nearby).values.toList();
    final scheme = Theme.of(context).colorScheme;
    final style = mapStyle(tileKey);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: FlutterMap(
        mapController: controller,
        options: const MapOptions(
          initialCenter: jakarta,
          initialZoom: 11,
          minZoom: 5,
          maxZoom: 16,
        ),
        children: [
          TileLayer(
            urlTemplate: style.url,
            userAgentPackageName: appPackage,
            retinaMode: tileKey.isNotEmpty && RetinaMode.isHighDensity(context),
            // Fade-in never completed on the web build (tiles stayed
            // invisible over the grey placeholder grid): show at once.
            tileDisplay: const TileDisplay.instantaneous(),
          ),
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
          if (me != null) ...[
            CircleLayer(
              circles: [
                CircleMarker(
                  point: me!,
                  radius: meRadiusMeters,
                  useRadiusInMeter: true,
                  color: const Color(0x334285F4),
                  borderColor: const Color(0xff4285F4),
                  borderStrokeWidth: 2,
                ),
              ],
            ),
            MarkerLayer(
              markers: [
                Marker(
                  point: me!,
                  width: 22,
                  height: 22,
                  child: Semantics(
                    label: 'Perkiraan lokasi Anda (sekitar 100 m)',
                    child: Container(
                      key: const Key('my-approx-location'),
                      decoration: BoxDecoration(
                        color: const Color(0xff4285F4),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          SimpleAttributionWidget(source: Text(style.attribution)),
        ],
      ),
    );
  }
}
