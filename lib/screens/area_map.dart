import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../services/commerce.dart' show Merchant, mapCategoryLabels;
import '../services/discovery_logic.dart';
import '../l10n/language.dart';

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

/// The user's own position, shown only on their own device (0.5.5: drawn as
/// an area with a 10 m radius, never as an exact point). Rounded to ~5 m
/// (0.00005°) first. Never sent to the server.
LatLng approximateOwnPosition(double lat, double lng) => LatLng(
  (lat * 20000).roundToDouble() / 20000,
  (lng * 20000).roundToDouble() / 20000,
);

/// Icons for merchant categories on the map.
const mapMerchantIcons = <String, IconData>{
  'vet': Icons.local_hospital_rounded,
  'grooming': Icons.content_cut_rounded,
  'pet_shop': Icons.storefront_rounded,
  'hotel': Icons.hotel_rounded,
  'trainer': Icons.school_rounded,
  'cafe': Icons.local_cafe_rounded,
  'other': Icons.pets_rounded,
};

/// Map of approximate positions only (0.5.5 rules):
///  * strangers within ~100 m: one group circle around the viewer;
///  * friends at any distance: ~50 m approximate markers;
///  * verified merchants at any distance (business addresses are public);
///  * the viewer's own position: a 10 m area, device only.
class AreaMap extends StatefulWidget {
  final List<NearbyPet> nearby;
  final List<FriendSpot> friends;
  final List<Merchant> merchants;
  final MapController controller;
  final void Function(List<NearbyPet> pets) onArea;
  final void Function(FriendSpot friend)? onFriend;
  final void Function(Merchant merchant)? onMerchant;

  /// "Ke lokasi saya" button (top right); null hides it.
  final VoidCallback? onLocate;

  /// Own approximate position (opt-in), already rounded; null = not shown.
  final LatLng? me;
  final String tileKey;
  const AreaMap({
    super.key,
    required this.nearby,
    required this.controller,
    required this.onArea,
    this.friends = const [],
    this.merchants = const [],
    this.onFriend,
    this.onMerchant,
    this.onLocate,
    this.me,
    this.tileKey = mapTileKey,
  });

  static const meRadiusMeters = 10.0;

  /// Strangers are detectable only within this distance (server rule).
  static const groupRadiusMeters = 100.0;
  static const friendRadiusMeters = 50.0;

  static const jakarta = LatLng(-6.2, 106.816);

  @override
  State<AreaMap> createState() => _AreaMapState();
}

class _AreaMapState extends State<AreaMap> {
  List<NearbyPet> get nearby => widget.nearby;
  List<FriendSpot> get friends => widget.friends;
  List<Merchant> get merchants => widget.merchants;
  MapController get controller => widget.controller;
  void Function(List<NearbyPet> pets) get onArea => widget.onArea;
  void Function(FriendSpot friend)? get onFriend => widget.onFriend;
  void Function(Merchant merchant)? get onMerchant => widget.onMerchant;
  LatLng? get me => widget.me;
  String get tileKey => widget.tileKey;
  static const meRadiusMeters = AreaMap.meRadiusMeters;
  static const groupRadiusMeters = AreaMap.groupRadiusMeters;
  static const friendRadiusMeters = AreaMap.friendRadiusMeters;
  static const jakarta = AreaMap.jakarta;

  /// Live on the web (0.5.5/0.5.6) tiles were downloaded (HTTP 200) but not
  /// painted until something above the map changed the page layout (e.g. a
  /// search result line). Until then the map stayed a grey grid. As a
  /// workaround, for the first seconds after the map is ready, re-lay out the
  /// map every second (a 0.01 px padding toggle, invisible) and nudge the
  /// camera, which is what made the tiles appear in the live check.
  bool _jiggle = false;
  int _ticks = 0;

  void _kick() {
    if (!mounted) return;
    try {
      final cam = controller.camera;
      controller.move(cam.center, cam.zoom);
    } catch (_) {
      // Controller not attached yet: the re-layout below still helps.
    }
    setState(() => _jiggle = !_jiggle);
  }

  void _onReady() {
    _timer?.cancel();
    _ticks = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || ++_ticks > 15) {
        t.cancel();
        return;
      }
      _kick();
    });
  }

  Timer? _timer;

  /// Tiles that failed (slow first connection, etc.) stay grey in
  /// flutter_map until the layer is rebuilt: rebuild the tile layer a few
  /// times after an error so they are requested again.
  int _tileGeneration = 0;
  int _retries = 0;
  Timer? _retryTimer;

  void _onTileError(TileImage tile, Object error, StackTrace? stackTrace) {
    if (_retries >= 3 || (_retryTimer?.isActive ?? false)) return;
    _retryTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted) return;
      setState(() {
        _retries++;
        _tileGeneration++;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _retryTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final groups = groupByCell(nearby).values.toList();
    final scheme = Theme.of(context).colorScheme;
    final style = mapStyle(tileKey);
    final shownMerchants = merchants
        .where((m) => m.latitude != null && m.longitude != null)
        .toList();
    final map = Padding(
      padding: EdgeInsets.only(bottom: _jiggle ? 0.01 : 0),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: FlutterMap(
          mapController: controller,
          options: MapOptions(
            initialCenter: jakarta,
            initialZoom: 11,
            minZoom: 5,
            maxZoom: 19,
            onMapReady: _onReady,
          ),
          children: [
            TileLayer(
              key: ValueKey('tiles-$_tileGeneration'),
              errorTileCallback: _onTileError,
              urlTemplate: style.url,
              userAgentPackageName: appPackage,
              // 0.5.9 speed: high-resolution (@2x) tiles are 4x the bytes;
              // use them only in the phone apps, not on the web.
              retinaMode:
                  !kIsWeb &&
                  tileKey.isNotEmpty &&
                  RetinaMode.isHighDensity(context),
              // Load only the visible tiles first (default also loads a ring
              // around them), so the first screen appears sooner.
              panBuffer: 0,
              // Fade-in never completed on the web build (tiles stayed
              // invisible over the grey placeholder grid): show at once.
              tileDisplay: const TileDisplay.instantaneous(),
            ),
            CircleLayer(
              circles: [
                for (final pets in groups)
                  CircleMarker(
                    point: LatLng(pets.first.latitude, pets.first.longitude),
                    radius: groupRadiusMeters,
                    useRadiusInMeter: true,
                    color: scheme.primary.withValues(alpha: 0.16),
                    borderColor: scheme.primary,
                    borderStrokeWidth: 1.5,
                  ),
                for (final f in friends)
                  CircleMarker(
                    point: LatLng(f.latitude, f.longitude),
                    radius: friendRadiusMeters,
                    useRadiusInMeter: true,
                    color: scheme.tertiary.withValues(alpha: 0.18),
                    borderColor: scheme.tertiary,
                    borderStrokeWidth: 1,
                  ),
              ],
            ),
            if (me != null)
              CircleLayer(
                key: const Key('my-approx-location'),
                circles: [
                  CircleMarker(
                    point: me!,
                    radius: meRadiusMeters,
                    useRadiusInMeter: true,
                    color: const Color(0x404285F4),
                    borderColor: const Color(0xff4285F4),
                    borderStrokeWidth: 2,
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                for (final m in shownMerchants)
                  Marker(
                    point: LatLng(m.latitude!, m.longitude!),
                    width: 40,
                    height: 40,
                    child: Semantics(
                      button: true,
                      label:
                          '${mapCategoryLabels[m.category] ?? m.category}: ${m.name}',
                      child: GestureDetector(
                        key: Key('map-merchant-${m.id}'),
                        onTap: onMerchant == null ? null : () => onMerchant!(m),
                        child: CircleAvatar(
                          backgroundColor: Colors.white,
                          foregroundColor: scheme.secondary,
                          child: Icon(
                            mapMerchantIcons[m.category] ?? Icons.pets_rounded,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                  ),
                for (final f in friends)
                  Marker(
                    point: LatLng(f.latitude, f.longitude),
                    width: 40,
                    height: 40,
                    child: Semantics(
                      button: true,
                      label: tr('Teman: {0} (perkiraan)', [f.name]),
                      child: GestureDetector(
                        key: Key('map-friend-${f.ownerId}'),
                        onTap: onFriend == null ? null : () => onFriend!(f),
                        child: CircleAvatar(
                          backgroundColor: scheme.tertiary,
                          foregroundColor: scheme.onTertiary,
                          child: Text(
                            f.name.isEmpty ? '?' : f.name[0].toUpperCase(),
                          ),
                        ),
                      ),
                    ),
                  ),
                for (final pets in groups)
                  Marker(
                    point: LatLng(pets.first.latitude, pets.first.longitude),
                    width: 44,
                    height: 44,
                    child: Semantics(
                      button: true,
                      label: tr(
                        '{0} peliharaan di sekitar Anda (radius 100 m)',
                        [pets.length],
                      ),
                      child: GestureDetector(
                        key: const Key('map-group'),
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
            SimpleAttributionWidget(source: Text(style.attribution)),
          ],
        ),
      ),
    );
    if (widget.onLocate == null) return map;
    return Stack(
      children: [
        Positioned.fill(child: map),
        Positioned(
          top: 10,
          right: 10,
          child: FloatingActionButton.small(
            key: const Key('go-to-my-location'),
            heroTag: null,
            tooltip: tr('Ke lokasi saya'),
            onPressed: widget.onLocate,
            child: const Icon(Icons.my_location_rounded),
          ),
        ),
      ],
    );
  }
}
