// Lost-pet announcements ("Pengumuman pet hilang", 0.6.2).
//
// * Home banner: how many announcements are near / from friends, and the
//   user's own active ones.
// * List: own announcements, friends' (any distance) and those within
//   ±10 km of the device location (sent once, rounded to ~1 km, not stored)
//   or of the shared map area.
// * Form: pet, photo (EXIF/GPS removed), last-seen area picked on the map or
//   from the device (stored as a ~220 m area, never a point), time,
//   description, optional WhatsApp/phone number.
// * Detail: photo, area on the map, "Saya melihatnya" (sighting to the owner
//   only), WhatsApp/telepon, share, report. Owner: found / extend / edit /
//   close / delete, and the list of sightings.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../services/backend.dart' show Backend, friendlyError;
import '../services/lost_pets.dart';
import '../services/media.dart';
import '../theme.dart';
import 'area_map.dart' show mapStyle, appPackage;
import 'connected.dart' show Locator;
import 'invite.dart';
import 'social_screens.dart' show PhotoPicker;

/// Radius drawn around an announced area (the stored cell is ~220 m wide).
const lostAreaRadiusM = 250.0;

/// Default map centre when nothing is known yet (Monas, Jakarta).
const _defaultCentre = LatLng(-6.1754, 106.8272);

Color _statusColor(LostPetAlert a) {
  if (a.hidden) return KumpawColors.muted;
  if (a.status == 'found') return KumpawColors.tealDark;
  if (!a.isActive || a.expired()) return KumpawColors.muted;
  return KumpawColors.coralDeep;
}

String statusText(LostPetAlert a) {
  if (a.hidden) return 'Disembunyikan (ditinjau)';
  if (a.status == 'found') return 'Sudah ditemukan';
  if (a.status == 'closed') return 'Ditutup';
  if (a.expired()) return 'Kedaluwarsa';
  return 'HILANG';
}

class _StatusLabel extends StatelessWidget {
  final LostPetAlert alert;
  const _StatusLabel(this.alert);
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: _statusColor(alert),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      statusText(alert),
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w800,
        fontSize: 12,
      ),
    ),
  );
}

/// Photo from a signed URL, or a paw placeholder.
class _LostPhoto extends StatefulWidget {
  final LostPetsBackend lost;
  final String? path;
  final double size;
  final BoxFit fit;
  const _LostPhoto(
    this.lost,
    this.path, {
    this.size = 64,
    this.fit = BoxFit.cover,
  });
  @override
  State<_LostPhoto> createState() => _LostPhotoState();
}

class _LostPhotoState extends State<_LostPhoto> {
  String? url;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_LostPhoto old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _load();
  }

  Future<void> _load() async {
    final u = await widget.lost.photoUrl(widget.path);
    if (mounted) setState(() => url = u);
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: widget.size,
      height: widget.size,
      color: KumpawColors.peach,
      child: Icon(
        Icons.pets_rounded,
        color: KumpawColors.coralDeep,
        size: widget.size / 2.2,
      ),
    );
    if (url == null) return placeholder;
    return Image.network(
      url!,
      width: widget.size,
      height: widget.size,
      fit: widget.fit,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}

// ---------------------------------------------------------------- home banner

/// Card on the Beranda tab. Loads without asking for location (own,
/// friends' and — if the map area is shared — nearby announcements).
class LostPetsBanner extends StatefulWidget {
  final Backend backend;
  final LostPetsBackend lost;
  final Locator locator;
  final PhotoPicker picker;
  final bool mapsEnabled;
  const LostPetsBanner({
    super.key,
    required this.backend,
    required this.lost,
    required this.locator,
    required this.picker,
    this.mapsEnabled = true,
  });
  @override
  State<LostPetsBanner> createState() => _LostPetsBannerState();
}

class _LostPetsBannerState extends State<LostPetsBanner> {
  List<LostPetAlert> rows = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.lost.near();
      if (mounted) setState(() => rows = r);
    } catch (_) {
      // Optional on the home screen (e.g. migration 015 not run yet).
    }
  }

  Future<void> _open() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LostPetsScreen(
          backend: widget.backend,
          lost: widget.lost,
          locator: widget.locator,
          picker: widget.picker,
          mapsEnabled: widget.mapsEnabled,
        ),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final others = rows.where((a) => !a.isMine && a.live()).length;
    final mine = rows.where((a) => a.isMine && a.live()).toList();
    final urgent = others > 0;
    final title = urgent
        ? '$others pet hilang di sekitar Anda / dari teman'
        : mine.isNotEmpty
        ? 'Pengumuman Anda aktif: ${mine.map((a) => a.petName).join(', ')}'
        : 'Pet hilang?';
    final subtitle = urgent
        ? 'Bantu cari: lihat foto dan kabari pemiliknya.'
        : mine.isNotEmpty
        ? '${mine.fold<int>(0, (n, a) => n + a.sightingCount)} laporan "saya melihatnya"'
        : 'Umumkan ke pengguna Kumpaw dalam ±$lostRadiusKm km, atau lihat pengumuman di sekitar.';
    return Card(
      key: const Key('lost-banner'),
      color: urgent ? KumpawColors.peach : KumpawColors.labelBg,
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: ListTile(
        onTap: _open,
        leading: Icon(
          urgent ? Icons.campaign_rounded : Icons.search_rounded,
          color: KumpawColors.coralDeep,
          size: 32,
        ),
        title: Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            color: KumpawColors.ink,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(color: KumpawColors.inkSoft),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
      ),
    );
  }
}

// ---------------------------------------------------------------- list

class LostPetsScreen extends StatefulWidget {
  final Backend backend;
  final LostPetsBackend lost;
  final Locator locator;
  final PhotoPicker picker;
  final bool mapsEnabled;
  const LostPetsScreen({
    super.key,
    required this.backend,
    required this.lost,
    required this.locator,
    required this.picker,
    this.mapsEnabled = true,
  });
  @override
  State<LostPetsScreen> createState() => _LostPetsScreenState();
}

class _LostPetsScreenState extends State<LostPetsScreen> {
  List<LostPetAlert> rows = const [];
  bool busy = false, usedLocation = false, loaded = false;
  String status = '';
  ({double lat, double lng})? point;

  LostPetsBackend get lost => widget.lost;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      run(load);
      lost.cleanOrphans().catchError((_) => 0);
    });
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    final r = await lost.near(lat: point?.lat, lng: point?.lng);
    if (!mounted) return;
    setState(() {
      rows = r;
      loaded = true;
    });
  }

  Future<void> useMyLocation() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cari di sekitar lokasi saya?'),
        content: const Text(
          'Lokasi perangkat dipakai sekali untuk mencari pengumuman dalam '
          '±$lostRadiusKm km. Server membulatkannya ke ±1 km dan tidak '
          'menyimpannya; orang lain tidak melihat lokasi Anda.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Izinkan'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await run(() async {
      final pos = await widget.locator();
      if (pos.lat == null || pos.lng == null) {
        if (mounted) {
          setState(() => status = pos.error ?? 'Lokasi tidak tersedia');
        }
        return;
      }
      point = (lat: pos.lat!, lng: pos.lng!);
      usedLocation = true;
      await load();
    });
  }

  Future<void> create() async {
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => LostPetFormScreen(
          backend: widget.backend,
          lost: lost,
          locator: widget.locator,
          picker: widget.picker,
          mapsEnabled: widget.mapsEnabled,
        ),
      ),
    );
    if (id == null || !mounted) return;
    setState(
      () => status =
          'Pengumuman terbit. Bagikan agar lebih banyak yang membantu.',
    );
    await run(load);
    if (!mounted) return;
    final a = rows.where((r) => r.id == id).firstOrNull;
    if (a != null) await open(a);
  }

  Future<void> open(LostPetAlert a) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LostPetDetailScreen(
          lost: lost,
          alert: a,
          locator: widget.locator,
          mapsEnabled: widget.mapsEnabled,
        ),
      ),
    );
    await run(load);
  }

  Widget _tile(LostPetAlert a) => Card(
    key: Key('lost-${a.id}'),
    child: ListTile(
      onTap: busy ? null : () => open(a),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: _LostPhoto(lost, a.photoPath, size: 56),
      ),
      title: Text(
        '${a.petName} • ${speciesLabel(a.species)}',
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sekitar ${a.areaText}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            [
              'terlihat ${agoLabel(a.lastSeenAt)}',
              if (a.distanceKm != null && !a.isMine)
                distanceLabel(a.distanceKm),
              if (a.isFriend) 'teman',
              if (a.isMine && a.sightingCount > 0) '${a.sightingCount} laporan',
            ].join(' • '),
          ),
          const SizedBox(height: 4),
          _StatusLabel(a),
        ],
      ),
      isThreeLine: true,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final mine = rows.where((a) => a.isMine).toList();
    final others = rows.where((a) => !a.isMine).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Pet hilang')),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(status, key: const Key('lost-status')),
              ),
            FilledButton.icon(
              key: const Key('lost-create'),
              onPressed: busy ? null : create,
              icon: const Icon(Icons.campaign_rounded),
              label: const Text('Umumkan pet hilang'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('lost-use-location'),
              onPressed: busy ? null : useMyLocation,
              icon: const Icon(Icons.my_location_rounded),
              label: Text(
                usedLocation
                    ? 'Perbarui dari lokasi saya (±$lostRadiusKm km)'
                    : 'Cari di sekitar lokasi saya (±$lostRadiusKm km)',
              ),
            ),
            if (mine.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Pengumuman saya',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              ...mine.map(_tile),
            ],
            const SizedBox(height: 16),
            Text(
              'Di sekitar & dari teman',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (others.isEmpty && loaded)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  usedLocation
                      ? 'Tidak ada pengumuman pet hilang dalam ±$lostRadiusKm km. Semoga tetap begitu!'
                      : 'Belum ada pengumuman dari teman. Tekan "Cari di sekitar lokasi saya" '
                            'untuk melihat pengumuman dalam ±$lostRadiusKm km.',
                  key: const Key('lost-empty'),
                ),
              ),
            ...others.map(_tile),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- small map

class _AreaPreview extends StatelessWidget {
  final double lat, lng;
  static const height = 180.0;
  const _AreaPreview(this.lat, this.lng);
  @override
  Widget build(BuildContext context) {
    final style = mapStyle();
    final c = LatLng(lat, lng);
    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: FlutterMap(
          options: MapOptions(
            initialCenter: c,
            initialZoom: 14,
            maxZoom: 16,
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag,
            ),
          ),
          children: [
            TileLayer(urlTemplate: style.url, userAgentPackageName: appPackage),
            CircleLayer(
              circles: [
                CircleMarker(
                  point: c,
                  radius: lostAreaRadiusM,
                  useRadiusInMeter: true,
                  color: KumpawColors.coral.withValues(alpha: 0.25),
                  borderColor: KumpawColors.coralDeep,
                  borderStrokeWidth: 2,
                ),
              ],
            ),
            SimpleAttributionWidget(source: Text(style.attribution)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- detail

class LostPetDetailScreen extends StatefulWidget {
  final LostPetsBackend lost;
  final LostPetAlert alert;
  final Locator locator;
  final bool mapsEnabled;
  final UrlOpener open;
  const LostPetDetailScreen({
    super.key,
    required this.lost,
    required this.alert,
    required this.locator,
    this.mapsEnabled = true,
    this.open = openExternal,
  });
  @override
  State<LostPetDetailScreen> createState() => _LostPetDetailScreenState();
}

class _LostPetDetailScreenState extends State<LostPetDetailScreen> {
  late LostPetAlert a = widget.alert;
  List<LostPetSighting> sightings = const [];
  bool busy = false;
  String status = '';

  LostPetsBackend get lost => widget.lost;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(reload));
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> reload() async {
    final fresh = await lost.alert(a.id);
    final s = fresh.isMine
        ? await lost.sightings(a.id)
        : const <LostPetSighting>[];
    if (!mounted) return;
    setState(() {
      // Keep the distance from the list (the detail has no search point).
      a = LostPetAlert.fromRow({
        ..._toRow(fresh),
        'distance_km': fresh.distanceKm ?? a.distanceKm,
      });
      sightings = s;
    });
  }

  Future<void> openUri(Uri uri) async {
    if (!await widget.open(uri) && mounted) {
      setState(() => status = 'Tidak dapat membuka aplikasi untuk tautan ini.');
    }
  }

  Future<void> sighting() async {
    final r =
        await showDialog<({String note, bool withLocation, String? phone})>(
          context: context,
          builder: (_) => SightingDialog(petName: a.petName),
        );
    if (r == null || !mounted) return;
    await run(() async {
      double? lat, lng;
      if (r.withLocation) {
        final pos = await widget.locator();
        if (pos.lat == null || pos.lng == null) {
          if (mounted) {
            setState(() => status = pos.error ?? 'Lokasi tidak tersedia');
          }
          return;
        }
        lat = pos.lat;
        lng = pos.lng;
      }
      await lost.addSighting(
        a.id,
        r.note,
        lat: lat,
        lng: lng,
        contactPhone: r.phone,
      );
      if (mounted) {
        setState(
          () => status =
              'Terima kasih! Laporan Anda terkirim ke pemilik ${a.petName}.',
        );
      }
    });
  }

  Future<void> report() async {
    final r = await showDialog<(String, String?)>(
      context: context,
      builder: (_) => const LostReportDialog(),
    );
    if (r == null || !mounted) return;
    await run(() async {
      await lost.report(a.id, r.$1, r.$2);
      if (mounted) setState(() => status = 'Laporan terkirim. Terima kasih.');
    });
  }

  Future<bool> confirm(String title, String body, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> found() async {
    if (!await confirm(
      '${a.petName} sudah ditemukan?',
      'Pengumuman langsung hilang dari daftar pengguna lain. Semoga ${a.petName} sehat!',
      'Ya, sudah ditemukan',
    )) {
      return;
    }
    await run(() async {
      await lost.resolve(a.id, 'found');
      await reload();
      if (mounted) {
        setState(
          () => status = 'Syukurlah! Pengumuman ditandai "Sudah ditemukan".',
        );
      }
    });
  }

  Future<void> close() async {
    if (!await confirm(
      'Tutup pengumuman?',
      'Pengumuman tidak lagi terlihat oleh pengguna lain.',
      'Tutup',
    )) {
      return;
    }
    await run(() async {
      await lost.resolve(a.id, 'closed');
      await reload();
    });
  }

  Future<void> delete() async {
    if (!await confirm(
      'Hapus pengumuman?',
      'Pengumuman, foto, dan semua laporan "saya melihatnya" dihapus permanen.',
      'Hapus',
    )) {
      return;
    }
    await run(() async {
      await lost.delete(a.id);
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> edit() async {
    final r =
        await showDialog<({String area, String? description, String? phone})>(
          context: context,
          builder: (_) => LostEditDialog(alert: a),
        );
    if (r == null || !mounted) return;
    await run(() async {
      await lost.update(
        a.id,
        areaText: r.area,
        description: r.description,
        contactPhone: r.phone,
      );
      await reload();
      if (mounted) setState(() => status = 'Perubahan tersimpan.');
    });
  }

  Future<void> extend() => run(() async {
    await lost.extend(a.id);
    await reload();
    if (mounted) setState(() => status = 'Diperpanjang $lostActiveDays hari.');
  });

  void share() => showInviteSheet(
    context,
    message: lostShareMessage(a, appUrl: inviteUrl),
    subject: '${speciesLabel(a.species)} hilang: ${a.petName}',
    title: 'Bagikan pengumuman',
    open: widget.open,
  );

  Widget _row(IconData icon, String text, {Key? key}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: KumpawColors.inkSoft),
        const SizedBox(width: 8),
        Expanded(child: Text(text, key: key)),
      ],
    ),
  );

  Widget _sightingTile(LostPetSighting s) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${s.reporterName} • ${agoLabel(s.createdAt)}',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(s.note),
          Wrap(
            spacing: 8,
            children: [
              if (s.lat != null && s.lng != null)
                TextButton.icon(
                  onPressed: () => openUri(mapsUri(s.lat!, s.lng!)),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Lihat area (±100 m)'),
                ),
              if (s.contactPhone != null) ...[
                TextButton.icon(
                  onPressed: () => openUri(whatsappUri(s.contactPhone!)),
                  icon: const Icon(Icons.chat_rounded),
                  label: const Text('WhatsApp'),
                ),
                TextButton.icon(
                  onPressed: () => openUri(telUri(s.contactPhone!)),
                  icon: const Icon(Icons.call_rounded),
                  label: Text(s.contactPhone!),
                ),
              ],
            ],
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final live = a.live();
    final soon =
        a.isActive &&
        a.expiresAt.isBefore(DateTime.now().add(const Duration(days: 7)));
    return Scaffold(
      appBar: AppBar(
        title: Text('${speciesLabel(a.species)} hilang: ${a.petName}'),
        actions: [
          if (live || a.isMine)
            IconButton(
              key: const Key('lost-share'),
              tooltip: 'Bagikan',
              onPressed: share,
              icon: const Icon(Icons.share_rounded),
            ),
          if (!a.isMine)
            PopupMenuButton<String>(
              key: const Key('lost-menu'),
              onSelected: (_) => report(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'report', child: Text('Laporkan')),
              ],
            ),
          if (a.isMine)
            PopupMenuButton<String>(
              key: const Key('lost-owner-menu'),
              enabled: !busy,
              onSelected: (v) => switch (v) {
                'edit' => edit(),
                'extend' => extend(),
                'close' => close(),
                _ => delete(),
              },
              itemBuilder: (_) => [
                if (a.isActive)
                  const PopupMenuItem(
                    value: 'edit',
                    child: Text('Ubah keterangan'),
                  ),
                if (a.isActive)
                  const PopupMenuItem(
                    value: 'extend',
                    child: Text('Perpanjang $lostActiveDays hari'),
                  ),
                if (a.isActive)
                  const PopupMenuItem(
                    value: 'close',
                    child: Text('Tutup pengumuman'),
                  ),
                const PopupMenuItem(value: 'delete', child: Text('Hapus')),
              ],
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                status,
                key: const Key('lost-detail-status'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: LayoutBuilder(
                builder: (_, c) => _LostPhoto(
                  lost,
                  a.photoPath,
                  size: c.maxWidth,
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  a.petName,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              _StatusLabel(a),
            ],
          ),
          Text(
            '${speciesLabel(a.species)}${a.breed == null ? '' : ' • ${a.breed}'} • pemilik: ${a.ownerName}',
          ),
          const SizedBox(height: 8),
          _row(
            Icons.place_outlined,
            'Terakhir terlihat sekitar ${a.areaText}'
            '${a.distanceKm == null || a.isMine ? '' : ' (${distanceLabel(a.distanceKm)} dari Anda)'}',
          ),
          _row(
            Icons.schedule_rounded,
            '${dateTimeLabel(a.lastSeenAt)} (${agoLabel(a.lastSeenAt)})',
          ),
          if ((a.description ?? '').isNotEmpty)
            _row(Icons.notes_rounded, a.description!),
          if (a.isMine && a.isActive)
            _row(
              Icons.timer_outlined,
              'Aktif sampai ${dateTimeLabel(a.expiresAt)}',
            ),
          if (widget.mapsEnabled) ...[
            const SizedBox(height: 8),
            _AreaPreview(a.areaLat, a.areaLng),
          ],
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Area perkiraan (±250 m), bukan titik tepat.',
              style: TextStyle(color: KumpawColors.inkSoft, fontSize: 13),
            ),
          ),
          const SizedBox(height: 12),
          if (!a.isMine && live) ...[
            FilledButton.icon(
              key: const Key('lost-sighting'),
              onPressed: busy ? null : sighting,
              icon: const Icon(Icons.visibility_rounded),
              label: const Text('Saya melihatnya'),
            ),
            if (a.contactPhone != null)
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('lost-whatsapp'),
                      onPressed: () => openUri(
                        whatsappUri(
                          a.contactPhone!,
                          'Halo, saya melihat pengumuman ${a.petName} yang hilang di Kumpaw.',
                        ),
                      ),
                      icon: const Icon(Icons.chat_rounded),
                      label: const Text('WhatsApp'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => openUri(telUri(a.contactPhone!)),
                      icon: const Icon(Icons.call_rounded),
                      label: const Text('Telepon'),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            const Text(
              'Waspada penipuan: jangan transfer uang sebelum bertemu dan melihat hewannya. '
              'Bertemulah di tempat umum.',
              style: TextStyle(
                color: KumpawColors.labelText,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (a.isMine) ...[
            if (a.isActive)
              FilledButton.icon(
                key: const Key('lost-found'),
                onPressed: busy ? null : found,
                icon: const Icon(Icons.celebration_rounded),
                label: const Text('Sudah ditemukan'),
              ),
            if (a.isActive && soon)
              OutlinedButton.icon(
                key: const Key('lost-extend'),
                onPressed: busy ? null : extend,
                icon: const Icon(Icons.update_rounded),
                label: Text(
                  a.expired()
                      ? 'Aktifkan lagi $lostActiveDays hari'
                      : 'Perpanjang $lostActiveDays hari',
                ),
              ),
            const SizedBox(height: 16),
            Text(
              'Laporan "saya melihatnya" (${sightings.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (sightings.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Belum ada laporan. Bagikan pengumuman ke grup WhatsApp warga, '
                  'komunitas, dan teman agar lebih banyak yang membantu.',
                ),
              ),
            ...sightings.map(_sightingTile),
          ],
        ],
      ),
    );
  }
}

Map<String, dynamic> _toRow(LostPetAlert a) => {
  'id': a.id,
  'owner_id': a.ownerId,
  'owner_name': a.ownerName,
  'pet_id': a.petId,
  'pet_name': a.petName,
  'species': a.species,
  'breed': a.breed,
  'photo_path': a.photoPath,
  'area_lat': a.areaLat,
  'area_lng': a.areaLng,
  'area_text': a.areaText,
  'last_seen_at': a.lastSeenAt.toIso8601String(),
  'description': a.description,
  'contact_phone': a.contactPhone,
  'status': a.status,
  'expires_at': a.expiresAt.toIso8601String(),
  'created_at': a.createdAt.toIso8601String(),
  'distance_km': a.distanceKm,
  'is_mine': a.isMine,
  'is_friend': a.isFriend,
  'sighting_count': a.sightingCount,
  'hidden': a.hidden,
};

// ---------------------------------------------------------------- dialogs

class SightingDialog extends StatefulWidget {
  final String petName;
  const SightingDialog({super.key, required this.petName});
  @override
  State<SightingDialog> createState() => _SightingDialogState();
}

class _SightingDialogState extends State<SightingDialog> {
  final note = TextEditingController(), phone = TextEditingController();
  bool withLocation = false;
  String? error;

  @override
  void dispose() {
    note.dispose();
    phone.dispose();
    super.dispose();
  }

  void submit() {
    final n = note.text.trim();
    if (n.isEmpty) {
      setState(() => error = 'Tulis di mana dan kapan Anda melihatnya.');
      return;
    }
    String? p;
    try {
      p = cleanPhone(phone.text);
    } on FormatException catch (e) {
      setState(() => error = e.message);
      return;
    }
    Navigator.pop(context, (note: n, withLocation: withLocation, phone: p));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Saya melihat ${widget.petName}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('sighting-note'),
            controller: note,
            maxLength: maxSightingNote,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Di mana dan kapan?',
              hintText: 'mis. Tadi jam 7 pagi di dekat warung Bu Sri, lari ke arah gang',
            ),
          ),
          SwitchListTile(
            key: const Key('sighting-location'),
            contentPadding: EdgeInsets.zero,
            value: withLocation,
            onChanged: (v) => setState(() => withLocation = v),
            title: const Text('Sertakan lokasi saya sekarang'),
            subtitle: const Text('Dibulatkan ±100 m, hanya untuk pemilik.'),
          ),
          TextField(
            key: const Key('sighting-phone'),
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'No. WhatsApp saya (opsional)',
              helperText: 'Hanya terlihat oleh pemilik.',
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error!,
                style: const TextStyle(color: KumpawColors.coralDeep),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Batal'),
      ),
      FilledButton(
        key: const Key('sighting-send'),
        onPressed: submit,
        child: const Text('Kirim ke pemilik'),
      ),
    ],
  );
}

class LostReportDialog extends StatefulWidget {
  const LostReportDialog({super.key});
  @override
  State<LostReportDialog> createState() => _LostReportDialogState();
}

class _LostReportDialogState extends State<LostReportDialog> {
  String? reason;
  final note = TextEditingController();
  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Laporkan pengumuman'),
    content: SingleChildScrollView(
      child: RadioGroup<String>(
        groupValue: reason,
        onChanged: (v) => setState(() => reason = v),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final r in lostReportReasons)
              RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                value: r.$1,
                title: Text(r.$2),
              ),
            TextField(
              controller: note,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Catatan (opsional)',
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Batal'),
      ),
      FilledButton(
        onPressed: reason == null
            ? null
            : () => Navigator.pop(context, (reason!, note.text)),
        child: const Text('Kirim'),
      ),
    ],
  );
}

class LostEditDialog extends StatefulWidget {
  final LostPetAlert alert;
  const LostEditDialog({super.key, required this.alert});
  @override
  State<LostEditDialog> createState() => _LostEditDialogState();
}

class _LostEditDialogState extends State<LostEditDialog> {
  late final area = TextEditingController(text: widget.alert.areaText);
  late final description = TextEditingController(
    text: widget.alert.description ?? '',
  );
  late final phone = TextEditingController(
    text: widget.alert.contactPhone ?? '',
  );
  String? error;

  @override
  void dispose() {
    area.dispose();
    description.dispose();
    phone.dispose();
    super.dispose();
  }

  void submit() {
    if (area.text.trim().length < 3) {
      setState(() => error = 'Tulis nama area (min. 3 huruf).');
      return;
    }
    String? p;
    try {
      p = cleanPhone(phone.text);
    } on FormatException catch (e) {
      setState(() => error = e.message);
      return;
    }
    Navigator.pop(context, (
      area: area.text.trim(),
      description: description.text.trim(),
      phone: p,
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ubah keterangan'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: area,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: 'Area terakhir terlihat',
            ),
          ),
          TextField(
            controller: description,
            maxLength: maxLostDescription,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Ciri-ciri & keterangan',
            ),
          ),
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText:
                  'No. WhatsApp/telepon (kosongkan untuk menyembunyikan)',
            ),
          ),
          if (error != null)
            Text(error!, style: const TextStyle(color: KumpawColors.coralDeep)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Batal'),
      ),
      FilledButton(onPressed: submit, child: const Text('Simpan')),
    ],
  );
}

// ---------------------------------------------------------------- form

class LostPetFormScreen extends StatefulWidget {
  final Backend backend;
  final LostPetsBackend lost;
  final Locator locator;
  final PhotoPicker picker;
  final bool mapsEnabled;
  const LostPetFormScreen({
    super.key,
    required this.backend,
    required this.lost,
    required this.locator,
    required this.picker,
    this.mapsEnabled = true,
  });
  @override
  State<LostPetFormScreen> createState() => _LostPetFormScreenState();
}

class _LostPetFormScreenState extends State<LostPetFormScreen> {
  List<Map<String, dynamic>> pets = const [];
  String? petId;
  Uint8List? photo;
  LatLng? point;
  DateTime lastSeen = DateTime.now();
  final area = TextEditingController(),
      description = TextEditingController(),
      phone = TextEditingController();
  bool showPhone = false, busy = false, loaded = false;
  String status = '';
  final map = MapController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => run(() async {
        final p = await widget.backend.myPets();
        if (!mounted) return;
        setState(() {
          pets = p;
          loaded = true;
          if (p.length == 1) petId = '${p.first['id']}';
        });
      }),
    );
  }

  @override
  void dispose() {
    area.dispose();
    description.dispose();
    phone.dispose();
    map.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pickPhoto() async {
    final raw = await widget.picker();
    if (raw == null) return;
    final jpeg = preparePhoto(raw);
    if (!mounted) return;
    setState(() {
      if (jpeg == null) {
        status = 'Berkas ini bukan foto yang didukung (JPG/PNG/WebP).';
      } else {
        photo = jpeg;
        status = '';
      }
    });
  }

  Future<void> useMyLocation() => run(() async {
    final pos = await widget.locator();
    if (pos.lat == null || pos.lng == null) {
      if (mounted) {
        setState(() => status = pos.error ?? 'Lokasi tidak tersedia');
      }
      return;
    }
    final p = LatLng(pos.lat!, pos.lng!);
    if (!mounted) return;
    setState(() => point = p);
    try {
      map.move(p, 15);
    } catch (_) {}
  });

  Future<void> pickTime() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: lastSeen,
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now,
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(lastSeen),
    );
    if (!mounted) return;
    var picked = DateTime(
      d.year,
      d.month,
      d.day,
      t?.hour ?? lastSeen.hour,
      t?.minute ?? lastSeen.minute,
    );
    if (picked.isAfter(now)) picked = now;
    setState(() => lastSeen = picked);
  }

  /// Returns an error message, or null when the form can be sent.
  String? validate() {
    if (pets.isEmpty) return 'Tambahkan hewan Anda dulu di Beranda.';
    if (petId == null) return 'Pilih hewan yang hilang.';
    if (point == null) {
      return 'Tentukan lokasi terakhir terlihat (ketuk peta atau pakai lokasi saya).';
    }
    if (area.text.trim().length < 3) {
      return 'Tulis nama area, mis. "Dekat Taman Suropati, Menteng".';
    }
    if (showPhone) {
      try {
        if (cleanPhone(phone.text) == null) {
          return 'Isi nomor WhatsApp/telepon atau matikan pilihannya.';
        }
      } on FormatException catch (e) {
        return e.message;
      }
    }
    return null;
  }

  Future<void> submit() async {
    final err = validate();
    if (err != null) {
      setState(() => status = err);
      return;
    }
    await run(() async {
      final id = await widget.lost.create(
        LostPetForm(
          petId: petId!,
          areaText: area.text.trim(),
          lat: point!.latitude,
          lng: point!.longitude,
          lastSeenAt: lastSeen,
          description: description.text.trim().isEmpty
              ? null
              : description.text.trim(),
          contactPhone: showPhone ? cleanPhone(phone.text) : null,
          photoJpeg: photo,
        ),
      );
      if (mounted) Navigator.of(context).pop(id);
    });
  }

  Widget _mapPicker() {
    final style = mapStyle();
    return SizedBox(
      height: 240,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: FlutterMap(
          mapController: map,
          options: MapOptions(
            initialCenter: point ?? _defaultCentre,
            initialZoom: point == null ? 11 : 15,
            maxZoom: 17,
            onTap: (_, p) => setState(() => point = p),
          ),
          children: [
            TileLayer(urlTemplate: style.url, userAgentPackageName: appPackage),
            if (point != null)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: point!,
                    radius: lostAreaRadiusM,
                    useRadiusInMeter: true,
                    color: KumpawColors.coral.withValues(alpha: 0.25),
                    borderColor: KumpawColors.coralDeep,
                    borderStrokeWidth: 2,
                  ),
                ],
              ),
            SimpleAttributionWidget(source: Text(style.attribution)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Umumkan pet hilang')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (loaded && pets.isEmpty)
              const Text(
                'Anda belum menambahkan hewan. Tambahkan dulu di Beranda > Tambah pet.',
              ),
            DropdownButtonFormField<String>(
              key: const Key('lost-pet'),
              initialValue: petId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Hewan yang hilang'),
              items: [
                for (final p in pets)
                  DropdownMenuItem(
                    value: '${p['id']}',
                    child: Text(
                      '${p['name']} (${speciesLabel('${p['species']}')})',
                    ),
                  ),
              ],
              onChanged: busy ? null : (v) => setState(() => petId = v),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: photo == null
                      ? Container(
                          width: 72,
                          height: 72,
                          color: KumpawColors.peach,
                          child: const Icon(
                            Icons.add_a_photo_outlined,
                            color: KumpawColors.coralDeep,
                          ),
                        )
                      : Image.memory(
                          photo!,
                          width: 72,
                          height: 72,
                          fit: BoxFit.cover,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    key: const Key('lost-photo'),
                    onPressed: busy ? null : pickPhoto,
                    child: Text(
                      photo == null ? 'Pilih foto yang jelas' : 'Ganti foto',
                    ),
                  ),
                ),
              ],
            ),
            const Text(
              'Data lokasi di foto (EXIF/GPS) dihapus sebelum diunggah.',
              style: TextStyle(color: KumpawColors.inkSoft, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Text(
              'Terakhir terlihat di mana?',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Container(
              key: const Key('lost-privacy-note'),
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: KumpawColors.labelBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Lokasi ditampilkan sebagai area ±250 m, bukan titik tepat. Bila hilang '
                'dari rumah, tandai jalan atau tempat umum terdekat, bukan rumah Anda.',
                style: TextStyle(
                  color: KumpawColors.labelText,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (widget.mapsEnabled) ...[
              const Text('Ketuk peta untuk menandai area.'),
              const SizedBox(height: 4),
              _mapPicker(),
            ],
            TextButton.icon(
              key: const Key('lost-form-location'),
              onPressed: busy ? null : useMyLocation,
              icon: const Icon(Icons.my_location_rounded),
              label: const Text('Pakai lokasi saya sekarang'),
            ),
            if (point != null)
              const Text('Area ditandai.', key: Key('lost-point-set'))
            else
              const Text('Belum ada area ditandai.'),
            TextField(
              key: const Key('lost-area'),
              controller: area,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Nama area',
                hintText: 'mis. Dekat Taman Suropati, Menteng',
              ),
            ),
            ListTile(
              key: const Key('lost-time'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule_rounded),
              title: const Text('Waktu terakhir terlihat'),
              subtitle: Text(dateTimeLabel(lastSeen)),
              trailing: const Text('Ubah'),
              onTap: busy ? null : pickTime,
            ),
            TextField(
              key: const Key('lost-description'),
              controller: description,
              maxLength: maxLostDescription,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Ciri-ciri & keterangan (opsional)',
                hintText: 'Warna, kalung, sifat (penakut/ramah), imbalan, dll.',
              ),
            ),
            SwitchListTile(
              key: const Key('lost-show-phone'),
              contentPadding: EdgeInsets.zero,
              value: showPhone,
              onChanged: busy ? null : (v) => setState(() => showPhone = v),
              title: const Text('Tampilkan nomor WhatsApp/telepon saya'),
              subtitle: const Text(
                'Terlihat oleh pengguna Kumpaw yang melihat pengumuman ini. Tanpa nomor, '
                'orang tetap bisa mengirim "Saya melihatnya" lewat aplikasi.',
              ),
            ),
            if (showPhone)
              TextField(
                key: const Key('lost-phone'),
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'No. WhatsApp/telepon',
                  hintText: '08xx…',
                ),
              ),
            const SizedBox(height: 12),
            Text(
              'Pengumuman terlihat oleh pengguna dalam ±$lostRadiusKm km dan teman Anda selama '
              '$lostActiveDays hari (bisa diperpanjang). Tandai "Sudah ditemukan" bila hewan sudah pulang.',
              style: const TextStyle(color: KumpawColors.inkSoft),
            ),
            const SizedBox(height: 12),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  status,
                  key: const Key('lost-form-status'),
                  style: const TextStyle(
                    color: KumpawColors.coralDeep,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            FilledButton.icon(
              key: const Key('lost-submit'),
              onPressed: busy ? null : submit,
              icon: const Icon(Icons.campaign_rounded),
              label: const Text('Umumkan'),
            ),
          ],
        ),
      ),
    ),
  );
}
