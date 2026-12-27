// Live location for friends (0.7.1). Opt-in, 15/30/60 minutes, foreground
// only: the position is sent every 15 s while the app is open and stops by
// itself when the session ends. Friends see it on a map with a route button.
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../l10n/language.dart';
import '../services/backend.dart' show friendlyError;
import '../services/live_location.dart';
import 'area_map.dart' show appPackage, mapStyle;
import 'invite.dart' show openExternal;

typedef PreciseFix = ({
  double? lat,
  double? lng,
  double? accuracy,
  String? error,
});
typedef PreciseLocator = Future<PreciseFix> Function();

/// Precise foreground position for live sharing (asked only after consent).
Future<PreciseFix> preciseDeviceLocator() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    return (
      lat: null,
      lng: null,
      accuracy: null,
      error: tr('Aktifkan layanan lokasi'),
    );
  }
  var perm = await Geolocator.checkPermission();
  if (perm == LocationPermission.denied) {
    perm = await Geolocator.requestPermission();
  }
  if (perm == LocationPermission.denied ||
      perm == LocationPermission.deniedForever) {
    return (
      lat: null,
      lng: null,
      accuracy: null,
      error: tr('Izin lokasi ditolak; periksa pengaturan'),
    );
  }
  final p = await Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.high,
      timeLimit: Duration(seconds: 20),
    ),
  );
  return (lat: p.latitude, lng: p.longitude, accuracy: p.accuracy, error: null);
}

/// Card on Beranda: start/stop own live location and list live friends.
class LiveLocationCard extends StatefulWidget {
  final LiveLocationBackend live;
  final PreciseLocator locator;
  final Duration tick;
  const LiveLocationCard({
    super.key,
    required this.live,
    this.locator = preciseDeviceLocator,
    this.tick = const Duration(seconds: liveUpdateSeconds),
  });
  @override
  State<LiveLocationCard> createState() => _LiveLocationCardState();
}

class _LiveLocationCardState extends State<LiveLocationCard>
    with AutomaticKeepAliveClientMixin {
  LiveSession? _session;
  LiveSession? get session => _session;
  set session(LiveSession? s) {
    _session = s;
    updateKeepAlive();
  }

  /// The card sits in a scrolling list. While sharing it must stay alive when
  /// scrolled off screen, or the timer below stops and friends see an old spot.
  @override
  bool get wantKeepAlive => _session != null;

  List<LiveFriend> friends = [];
  String status = '';
  bool busy = false;
  Timer? timer;
  LiveLocationBackend get api => widget.live;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
    timer = Timer.periodic(widget.tick, (_) => tick());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final s = await api.mine();
      final f = await api.friends();
      if (!mounted) return;
      setState(() {
        session = s;
        friends = f;
      });
      if (s != null) await sendPosition();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    }
  }

  Future<void> tick() async {
    if (!mounted) return;
    if (session != null) {
      if (!session!.active) {
        setState(() {
          session = null;
          status = tr('Lokasi live selesai');
        });
      } else {
        await sendPosition();
      }
    }
    try {
      final f = await api.friends();
      if (mounted) setState(() => friends = f);
    } catch (_) {
      // Keep the last list; the next tick retries.
    }
  }

  Future<void> sendPosition() async {
    try {
      final fix = await widget.locator(); // throws when no fix within 20 s
      if (!mounted) return;
      if (fix.lat == null || fix.lng == null) {
        setState(() => status = fix.error ?? tr('Lokasi tidak tersedia'));
        return;
      }
      final still = await api.update(fix.lat!, fix.lng!, fix.accuracy);
      if (!mounted) return;
      setState(() {
        if (!still) {
          session = null;
          status = tr('Lokasi live selesai');
        } else {
          status = '';
        }
      });
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    }
  }

  Future<void> start() async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Bagikan lokasi live ke teman?')),
        content: Text(
          tr(
            'Teman Anda (yang sudah berteman dan tidak diblokir) melihat lokasi tepat Anda di peta, diperbarui tiap 15 detik selama aplikasi terbuka. Orang lain tidak dapat melihatnya. Berhenti otomatis setelah waktu yang Anda pilih, atau tekan Hentikan kapan saja. Riwayat lokasi tidak disimpan.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(tr('Batal')),
          ),
          for (final m in liveDurations)
            FilledButton(
              key: Key('live-start-$m'),
              onPressed: () => Navigator.pop(c, m),
              child: Text(tr('{0} menit', [m])),
            ),
        ],
      ),
    );
    if (minutes == null || !mounted) return;
    setState(() {
      busy = true;
      status = '';
    });
    try {
      // Ask for the location before the session starts, so a refused
      // permission does not leave an empty session behind.
      final fix = await widget.locator();
      if (fix.lat == null || fix.lng == null) {
        if (mounted) {
          setState(() => status = fix.error ?? tr('Lokasi tidak tersedia'));
        }
        return;
      }
      final until = await api.start(minutes);
      await api.update(fix.lat!, fix.lng!, fix.accuracy);
      if (!mounted) return;
      setState(
        () => session = LiveSession(
          startedAt: DateTime.now(),
          expiresAt: until.toLocal(),
          updatedAt: DateTime.now(),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> stop() async {
    setState(() => busy = true);
    try {
      await api.stop();
      if (mounted) {
        setState(() {
          session = null;
          status = tr('Lokasi live dihentikan');
        });
      }
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final s = session;
    final text = Theme.of(context).textTheme;
    return Card(
      key: const Key('live-card'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.share_location_rounded,
                  color: s != null ? Colors.red.shade700 : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(tr('Lokasi live'), style: text.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (s == null) ...[
              Text(
                tr(
                  'Bagikan lokasi tepat Anda ke teman selama 15, 30, atau 60 menit, misalnya saat jalan-jalan dengan anabul atau mencari hewan yang hilang.',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('live-start'),
                onPressed: busy ? null : start,
                icon: const Icon(Icons.share_location_rounded),
                label: Text(tr('Bagikan lokasi live')),
              ),
            ] else ...[
              Text(
                tr(
                  'Lokasi live aktif • sisa {0} menit. Teman melihat lokasi Anda selama aplikasi terbuka.',
                  [(s.remaining.inSeconds / 60).ceil()],
                ),
                key: const Key('live-active'),
                style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('live-stop'),
                onPressed: busy ? null : stop,
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(tr('Hentikan')),
              ),
            ],
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(status, key: const Key('live-status')),
              ),
            if (friends.isNotEmpty) ...[
              const Divider(),
              Text(tr('Teman yang sedang live'), style: text.titleSmall),
              for (final f in friends)
                ListTile(
                  key: Key('live-friend-${f.ownerId}'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.person_pin_circle_rounded),
                  title: Text(f.name),
                  subtitle: Text(
                    tr('Live • diperbarui {0} menit lalu', [
                      liveAgeMinutes(f.updatedAt),
                    ]),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => LiveFriendMapScreen(live: api, friend: f),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Full-screen map following one friend's live position.
class LiveFriendMapScreen extends StatefulWidget {
  final LiveLocationBackend live;
  final LiveFriend friend;
  final Duration tick;
  const LiveFriendMapScreen({
    super.key,
    required this.live,
    required this.friend,
    this.tick = const Duration(seconds: liveUpdateSeconds),
  });
  @override
  State<LiveFriendMapScreen> createState() => _LiveFriendMapScreenState();
}

class _LiveFriendMapScreenState extends State<LiveFriendMapScreen> {
  late LiveFriend? friend = widget.friend;
  final map = MapController();
  Timer? timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(widget.tick, (_) => refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    map.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final all = await widget.live.friends();
      final f = all
          .where((x) => x.ownerId == widget.friend.ownerId)
          .firstOrNull;
      if (!mounted) return;
      setState(() => friend = f);
      if (f != null) {
        try {
          map.move(LatLng(f.latitude, f.longitude), map.camera.zoom);
        } catch (_) {}
      }
    } catch (_) {
      // Keep the last position; the next tick retries.
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = friend;
    final style = mapStyle();
    final scheme = Theme.of(context).colorScheme;
    final last = f ?? widget.friend;
    final point = LatLng(last.latitude, last.longitude);
    return Scaffold(
      appBar: AppBar(title: Text(tr('{0} • live', [widget.friend.name]))),
      body: Column(
        children: [
          Expanded(
            child: FlutterMap(
              mapController: map,
              options: MapOptions(
                initialCenter: point,
                initialZoom: 17,
                minZoom: 5,
                maxZoom: 19,
              ),
              children: [
                TileLayer(
                  urlTemplate: style.url,
                  userAgentPackageName: appPackage,
                  retinaMode: !kIsWeb && RetinaMode.isHighDensity(context),
                ),
                if (f != null && (f.accuracyM ?? 0) > 0)
                  CircleLayer(
                    circles: [
                      CircleMarker(
                        point: point,
                        radius: f.accuracyM!.clamp(5, 500).toDouble(),
                        useRadiusInMeter: true,
                        color: scheme.primary.withValues(alpha: 0.15),
                        borderColor: scheme.primary,
                        borderStrokeWidth: 1,
                      ),
                    ],
                  ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: point,
                      width: 44,
                      height: 44,
                      child: Icon(
                        Icons.person_pin_circle_rounded,
                        size: 44,
                        color: f == null ? Colors.grey : Colors.red.shade700,
                      ),
                    ),
                  ],
                ),
                RichAttributionWidget(
                  attributions: [TextSourceAttribution(style.attribution)],
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    f == null
                        ? tr('{0} sudah berhenti membagikan lokasi live.', [
                            widget.friend.name,
                          ])
                        : tr('Diperbarui {0} menit lalu • akurasi ±{1} m', [
                            liveAgeMinutes(f.updatedAt),
                            (f.accuracyM ?? 0).round(),
                          ]),
                    key: const Key('live-friend-status'),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const Key('live-route'),
                    onPressed: f == null
                        ? null
                        : () => openExternal(
                            Uri.https('www.google.com', '/maps/dir/', {
                              'api': '1',
                              'destination': '${f.latitude},${f.longitude}',
                            }),
                          ),
                    icon: const Icon(Icons.directions_rounded),
                    label: Text(tr('Rute ke lokasi ini')),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
