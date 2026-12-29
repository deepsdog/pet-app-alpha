// Lost-pet announcements ("Pengumuman pet hilang", 0.6.2).
//
// * Home banner: how many announcements are near / from friends, and the
//   user's own active ones.
// * List: every live announcement (043). Own first, then friends' and those
//   within ±10 km of the device location (sent once, rounded to ~1 km, not
//   stored) or of the shared map area, then the rest.
// * Form: pet, photo (EXIF/GPS removed), last-seen area picked on the map or
//   from the device (stored as a ~220 m area, never a point), time,
//   description. No phone number: contact goes through the chat (044).
// * Detail: photo, area on the map, "Saya melihatnya" (sighting to the owner
//   only), share, report, and the chat (lost_pet_chat.dart). Owner: found /
//   extend / edit / close / delete, and the list of sightings.
import 'dart:async';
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
import 'live_location_screens.dart' show PreciseLocator, preciseDeviceLocator;
import 'lost_pet_chat.dart';
import 'social_screens.dart' show PhotoPicker, pickPhoto;
import '../l10n/language.dart' show tr;

/// Radius drawn around an announced area (the stored cell is ~220 m wide).
const lostAreaRadiusM = 250.0;

/// Default map centre when nothing is known yet (Monas, Jakarta).
const _defaultCentre = LatLng(-6.1754, 106.8272);

Color _statusColor(LostPetAlert a) {
  if (a.hidden) return KumpawColors.inkSoft;
  if (a.status == 'found') return KumpawColors.tealDark;
  if (!a.isActive || a.expired()) return KumpawColors.inkSoft;
  return KumpawColors.coralDeep;
}

String statusText(LostPetAlert a) {
  if (a.hidden) return tr('Disembunyikan (ditinjau)');
  if (a.status == 'found') return tr('Sudah ditemukan');
  if (a.status == 'closed') return tr('Ditutup');
  if (a.expired()) return tr('Kedaluwarsa');
  return tr('HILANG');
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
class LostPhoto extends StatefulWidget {
  final LostPetsBackend lost;
  final String? path;
  final double size;
  final BoxFit fit;
  const LostPhoto(
    this.lost,
    this.path, {
    this.size = 64,
    this.fit = BoxFit.cover,
  });
  @override
  State<LostPhoto> createState() => _LostPhotoState();
}

class _LostPhotoState extends State<LostPhoto> {
  String? url;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LostPhoto old) {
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
    final near = rows.where((a) => !a.isMine && a.live() && a.isNear).length;
    final mine = rows.where((a) => a.isMine && a.live()).toList();
    final urgent = others > 0;
    final title = urgent
        ? near > 0
              ? tr('{0} pet hilang di sekitar Anda / dari teman', [near])
              : tr('{0} pengumuman pet hilang', [others])
        : mine.isNotEmpty
        ? tr('Pengumuman Anda aktif: {0}', [
            mine.map((a) => a.petName).join(', '),
          ])
        : tr('Pet hilang?');
    final subtitle = urgent
        ? tr('Bantu cari: lihat foto dan kabari pemiliknya.')
        : mine.isNotEmpty
        ? tr('{0} laporan "saya melihatnya"', [
            mine.fold<int>(0, (n, a) => n + a.sightingCount),
          ])
        : tr('Umumkan ke semua pengguna Kumpaw, atau bantu cari.');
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

/// The list on its own page (from the card on Beranda).
class LostPetsScreen extends StatelessWidget {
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Pet hilang'))),
    body: SafeArea(
      top: false,
      child: LostPetsView(
        backend: backend,
        lost: lost,
        locator: locator,
        picker: picker,
        mapsEnabled: mapsEnabled,
      ),
    ),
  );
}

/// Every live announcement, nearest and friends' first; also in the
/// Pengumuman tab.
class LostPetsView extends StatefulWidget {
  final Backend backend;
  final LostPetsBackend lost;
  final Locator locator;
  final PhotoPicker picker;
  final bool mapsEnabled;

  /// Loads again when this changes (the tab was opened again).
  final int visit;
  const LostPetsView({
    super.key,
    required this.backend,
    required this.lost,
    required this.locator,
    required this.picker,
    this.mapsEnabled = true,
    this.visit = 0,
  });
  @override
  State<LostPetsView> createState() => _LostPetsViewState();
}

class _LostPetsViewState extends State<LostPetsView>
    with AutomaticKeepAliveClientMixin {
  List<LostPetAlert> rows = const [];
  bool busy = false, usedLocation = false, loaded = false;
  String status = '';
  ({double lat, double lng})? point;

  LostPetsBackend get lost => widget.lost;

  @override
  bool get wantKeepAlive => true; // keeps the search point

  @override
  void didUpdateWidget(LostPetsView old) {
    super.didUpdateWidget(old);
    if (old.visit != widget.visit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) run(load);
      });
    }
  }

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
        title: Text(tr('Tampilkan yang terdekat dulu?')),
        content: Text(
          tr(
            'Lokasi perangkat dipakai sekali agar pengumuman dalam ±{0} km tampil lebih dulu. Server membulatkannya ke ±1 km dan tidak menyimpannya; orang lain tidak melihat lokasi Anda.',
            [lostRadiusKm],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Izinkan')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await run(() async {
      final pos = await widget.locator();
      if (pos.lat == null || pos.lng == null) {
        if (mounted) {
          setState(() => status = pos.error ?? tr('Lokasi tidak tersedia'));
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
      () => status = tr(
        'Pengumuman terbit. Bagikan agar lebih banyak yang membantu.',
      ),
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
          picker: widget.picker,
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
        child: LostPhoto(lost, a.photoPath, size: 56),
      ),
      title: Text(
        '${a.petName} • ${speciesLabel(a.species)}',
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Sekitar {0}', [a.areaText]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            [
              tr('terlihat {0}', [agoLabel(a.lastSeenAt)]),
              if (a.distanceKm != null && !a.isMine)
                distanceLabel(a.distanceKm),
              if (a.isFriend) tr('teman'),
              if (a.isMine && a.sightingCount > 0)
                tr('{0} laporan', [a.sightingCount]),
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
    super.build(context);
    final mine = rows.where((a) => a.isMine).toList();
    final near = rows.where((a) => !a.isMine && a.isNear).toList();
    final far = rows.where((a) => !a.isMine && !a.isNear).toList();
    return RefreshIndicator(
      onRefresh: () => run(load),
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
            label: Text(tr('Umumkan pet hilang')),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('lost-use-location'),
            onPressed: busy ? null : useMyLocation,
            icon: const Icon(Icons.my_location_rounded),
            label: Text(
              usedLocation
                  ? tr('Perbarui dari lokasi saya')
                  : tr('Tampilkan yang terdekat dulu'),
            ),
          ),
          if (mine.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              tr('Pengumuman saya'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            ...mine.map(_tile),
          ],
          const SizedBox(height: 16),
          if (near.isNotEmpty) ...[
            Text(
              tr('Di sekitar & dari teman'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            ...near.map(_tile),
            const SizedBox(height: 16),
          ],
          if (near.isEmpty || far.isNotEmpty)
            Text(
              near.isEmpty ? tr('Semua pet hilang') : tr('Daerah lain'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          if (near.isEmpty && far.isEmpty && loaded)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                tr(
                  'Tidak ada pengumuman pet hilang saat ini. Semoga tetap begitu!',
                ),
                key: const Key('lost-empty'),
              ),
            ),
          ...far.map(_tile),
        ],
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
  final PhotoPicker picker;

  /// For a location shared in the chat.
  final PreciseLocator preciseLocator;

  /// Starts at the newest message (from a notification).
  final bool openChat;

  /// How often new messages are loaded.
  final Duration chatEvery;

  /// The announcement on screen; no banner for its new messages.
  static String? openId;
  const LostPetDetailScreen({
    super.key,
    required this.lost,
    required this.alert,
    required this.locator,
    this.mapsEnabled = true,
    this.open = openExternal,
    this.picker = pickPhoto,
    this.preciseLocator = preciseDeviceLocator,
    this.openChat = false,
    this.chatEvery = const Duration(seconds: 10),
  });
  @override
  State<LostPetDetailScreen> createState() => _LostPetDetailScreenState();
}

class _LostPetDetailScreenState extends State<LostPetDetailScreen> {
  late LostPetAlert a = widget.alert;
  late final chat = LostChat(widget.lost, a.id);
  final scroll = ScrollController();
  Timer? timer;
  List<LostPetSighting> sightings = const [];
  bool busy = false;
  String status = '';

  LostPetsBackend get lost => widget.lost;

  @override
  void initState() {
    super.initState();
    LostPetDetailScreen.openId = a.id;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await run(reload);
      await refreshChat();
      if (widget.openChat) toNewest();
    });
    timer = Timer.periodic(widget.chatEvery, (_) {
      // Not while the app is in the background.
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) refreshChat();
    });
  }

  @override
  void dispose() {
    if (LostPetDetailScreen.openId == a.id) LostPetDetailScreen.openId = null;
    timer?.cancel();
    scroll.dispose();
    chat.dispose();
    super.dispose();
  }

  Future<void> refreshChat() async {
    try {
      await chat.load();
    } catch (_) {} // Keeps what is on screen; the next round tries again.
  }

  void toNewest() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !scroll.hasClients) return;
    scroll.animateTo(
      scroll.position.maxScrollExtent,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  });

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
      setState(
        () => status = tr('Tidak dapat membuka aplikasi untuk tautan ini.'),
      );
    }
  }

  Future<void> sighting() async {
    final r = await showDialog<({String note, bool withLocation})>(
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
            setState(() => status = pos.error ?? tr('Lokasi tidak tersedia'));
          }
          return;
        }
        lat = pos.lat;
        lng = pos.lng;
      }
      await lost.addSighting(a.id, r.note, lat: lat, lng: lng);
      if (mounted) {
        setState(
          () => status = tr(
            'Terima kasih! Laporan Anda terkirim ke pemilik {0}.',
            [a.petName],
          ),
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
      if (mounted)
        setState(() => status = tr('Laporan terkirim. Terima kasih.'));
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
              child: Text(tr('Batal')),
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
      tr('{0} sudah ditemukan?', [a.petName]),
      tr(
        'Pengumuman langsung hilang dari daftar pengguna lain. Semoga {0} sehat!',
        [a.petName],
      ),
      tr('Ya, sudah ditemukan'),
    )) {
      return;
    }
    await run(() async {
      await lost.resolve(a.id, 'found');
      await reload();
      if (mounted) {
        setState(
          () =>
              status = tr('Syukurlah! Pengumuman ditandai "Sudah ditemukan".'),
        );
      }
    });
  }

  Future<void> close() async {
    if (!await confirm(
      tr('Tutup pengumuman?'),
      tr('Pengumuman tidak lagi terlihat oleh pengguna lain.'),
      tr('Tutup'),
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
      tr('Hapus pengumuman?'),
      tr(
        'Pengumuman, foto, chat, dan semua laporan "saya melihatnya" dihapus permanen.',
      ),
      tr('Hapus'),
    )) {
      return;
    }
    await run(() async {
      await lost.delete(a.id);
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> edit() async {
    final r = await showDialog<({String area, String? description})>(
      context: context,
      builder: (_) => LostEditDialog(alert: a),
    );
    if (r == null || !mounted) return;
    await run(() async {
      await lost.update(a.id, areaText: r.area, description: r.description);
      await reload();
      if (mounted) setState(() => status = tr('Perubahan tersimpan.'));
    });
  }

  Future<void> extend() => run(() async {
    await lost.extend(a.id);
    await reload();
    if (mounted)
      setState(() => status = tr('Diperpanjang {0} hari.', [lostActiveDays]));
  });

  void share() => showInviteSheet(
    context,
    message: lostShareMessage(a, appUrl: inviteUrl),
    subject: tr('{0} hilang: {1}', [speciesLabel(a.species), a.petName]),
    title: tr('Bagikan pengumuman'),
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
                  label: Text(tr('Lihat area (±100 m)')),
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
        title: Text(
          tr('{0} hilang: {1}', [speciesLabel(a.species), a.petName]),
        ),
        actions: [
          if (live || a.isMine)
            IconButton(
              key: const Key('lost-share'),
              tooltip: tr('Bagikan'),
              onPressed: share,
              icon: const Icon(Icons.share_rounded),
            ),
          if (!a.isMine)
            PopupMenuButton<String>(
              key: const Key('lost-menu'),
              onSelected: (_) => report(),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'report', child: Text(tr('Laporkan'))),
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
                  PopupMenuItem(
                    value: 'edit',
                    child: Text(tr('Ubah keterangan')),
                  ),
                if (a.isActive)
                  PopupMenuItem(
                    value: 'extend',
                    child: Text(tr('Perpanjang {0} hari', [lostActiveDays])),
                  ),
                if (a.isActive)
                  PopupMenuItem(
                    value: 'close',
                    child: Text(tr('Tutup pengumuman')),
                  ),
                PopupMenuItem(value: 'delete', child: Text(tr('Hapus'))),
              ],
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                controller: scroll,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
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
                          builder: (_, c) => LostPhoto(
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
                      tr('{0}{1} • pemilik: {2}', [
                        speciesLabel(a.species),
                        a.breed == null ? '' : ' • ${a.breed}',
                        a.ownerName,
                      ]),
                    ),
                    const SizedBox(height: 8),
                    _row(
                      Icons.place_outlined,
                      tr('Terakhir terlihat sekitar {0}{1}', [
                        a.areaText,
                        a.distanceKm == null || a.isMine
                            ? ''
                            : ' (${tr('{0} dari Anda', [distanceLabel(a.distanceKm)])})',
                      ]),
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
                        tr('Aktif sampai {0}', [dateTimeLabel(a.expiresAt)]),
                      ),
                    if (widget.mapsEnabled) ...[
                      const SizedBox(height: 8),
                      _AreaPreview(a.areaLat, a.areaLng),
                    ],
                    Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text(
                        tr('Area perkiraan (±250 m), bukan titik tepat.'),
                        style: TextStyle(
                          color: KumpawColors.inkSoft,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (!a.isMine && live) ...[
                      FilledButton.icon(
                        key: const Key('lost-sighting'),
                        onPressed: busy ? null : sighting,
                        icon: const Icon(Icons.visibility_rounded),
                        label: Text(tr('Saya melihatnya')),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        tr(
                          'Waspada penipuan: jangan transfer uang sebelum bertemu dan melihat hewannya. Bertemulah di tempat umum.',
                        ),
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
                          label: Text(tr('Sudah ditemukan')),
                        ),
                      if (a.isActive && soon)
                        OutlinedButton.icon(
                          key: const Key('lost-extend'),
                          onPressed: busy ? null : extend,
                          icon: const Icon(Icons.update_rounded),
                          label: Text(
                            a.expired()
                                ? tr('Aktifkan lagi {0} hari', [lostActiveDays])
                                : tr('Perpanjang {0} hari', [lostActiveDays]),
                          ),
                        ),
                      const SizedBox(height: 16),
                      Text(
                        tr('Laporan "saya melihatnya" ({0})', [
                          sightings.length,
                        ]),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (sightings.isEmpty)
                        Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            tr(
                              'Belum ada laporan. Bagikan pengumuman ke grup WhatsApp warga, komunitas, dan teman agar lebih banyak yang membantu.',
                            ),
                          ),
                        ),
                      ...sightings.map(_sightingTile),
                    ],
                    const SizedBox(height: 16),
                    LostChatMessages(
                      chat: chat,
                      canWrite: live,
                      onOpen: openUri,
                    ),
                  ],
                ),
              ),
            ),
            if (live)
              LostChatComposer(
                chat: chat,
                picker: widget.picker,
                locator: widget.preciseLocator,
                centre: LatLng(a.areaLat, a.areaLng),
                mapsEnabled: widget.mapsEnabled,
                onSent: toNewest,
              ),
          ],
        ),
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
  final note = TextEditingController();
  bool withLocation = false;
  String? error;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  void submit() {
    final n = note.text.trim();
    if (n.isEmpty) {
      setState(() => error = tr('Tulis di mana dan kapan Anda melihatnya.'));
      return;
    }
    Navigator.pop(context, (note: n, withLocation: withLocation));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Saya melihat {0}', [widget.petName])),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('sighting-note'),
            controller: note,
            maxLength: maxSightingNote,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: tr('Di mana dan kapan?'),
              hintText: tr(
                'mis. Tadi jam 7 pagi di dekat warung Bu Sri, lari ke arah gang',
              ),
            ),
          ),
          SwitchListTile(
            key: const Key('sighting-location'),
            contentPadding: EdgeInsets.zero,
            value: withLocation,
            onChanged: (v) => setState(() => withLocation = v),
            title: Text(tr('Sertakan lokasi saya sekarang')),
            subtitle: Text(tr('Dibulatkan ±100 m, hanya untuk pemilik.')),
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
        child: Text(tr('Batal')),
      ),
      FilledButton(
        key: const Key('sighting-send'),
        onPressed: submit,
        child: Text(tr('Kirim ke pemilik')),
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
    title: Text(tr('Laporkan pengumuman')),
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
              decoration: InputDecoration(labelText: tr('Catatan (opsional)')),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Batal')),
      ),
      FilledButton(
        onPressed: reason == null
            ? null
            : () => Navigator.pop(context, (reason!, note.text)),
        child: Text(tr('Kirim')),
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
  String? error;

  @override
  void dispose() {
    area.dispose();
    description.dispose();
    super.dispose();
  }

  void submit() {
    if (area.text.trim().length < 3) {
      setState(() => error = tr('Tulis nama area (min. 3 huruf).'));
      return;
    }
    Navigator.pop(context, (
      area: area.text.trim(),
      description: description.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Ubah keterangan')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: area,
            maxLength: 120,
            decoration: InputDecoration(
              labelText: tr('Area terakhir terlihat'),
            ),
          ),
          TextField(
            controller: description,
            maxLength: maxLostDescription,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: tr('Ciri-ciri & keterangan'),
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
        child: Text(tr('Batal')),
      ),
      FilledButton(onPressed: submit, child: Text(tr('Simpan'))),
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
  final area = TextEditingController(), description = TextEditingController();
  bool busy = false, loaded = false;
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
        status = tr('Berkas ini bukan foto yang didukung (JPG/PNG/WebP).');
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
        setState(() => status = pos.error ?? tr('Lokasi tidak tersedia'));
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
    if (pets.isEmpty) return tr('Tambahkan hewan Anda dulu di Beranda.');
    if (petId == null) return tr('Pilih hewan yang hilang.');
    if (point == null) {
      return tr(
        'Tentukan lokasi terakhir terlihat (ketuk peta atau pakai lokasi saya).',
      );
    }
    if (area.text.trim().length < 3) {
      return tr('Tulis nama area, mis. "Dekat Taman Suropati, Menteng".');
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
    appBar: AppBar(title: Text(tr('Umumkan pet hilang'))),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (busy) const LinearProgressIndicator(),
              if (loaded && pets.isEmpty)
                Text(
                  tr(
                    'Anda belum menambahkan hewan. Tambahkan dulu di Beranda > Tambah pet.',
                  ),
                ),
              DropdownButtonFormField<String>(
                key: const Key('lost-pet'),
                initialValue: petId,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr('Hewan yang hilang')),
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
                        photo == null
                            ? tr('Pilih foto yang jelas')
                            : tr('Ganti foto'),
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                tr('Data lokasi di foto (EXIF/GPS) dihapus sebelum diunggah.'),
                style: TextStyle(color: KumpawColors.inkSoft, fontSize: 13),
              ),
              const SizedBox(height: 16),
              Text(
                tr('Terakhir terlihat di mana?'),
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
                child: Text(
                  tr(
                    'Lokasi ditampilkan sebagai area ±250 m, bukan titik tepat. Bila hilang dari rumah, tandai jalan atau tempat umum terdekat, bukan rumah Anda.',
                  ),
                  style: TextStyle(
                    color: KumpawColors.labelText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (widget.mapsEnabled) ...[
                Text(tr('Ketuk peta untuk menandai area.')),
                const SizedBox(height: 4),
                _mapPicker(),
              ],
              TextButton.icon(
                key: const Key('lost-form-location'),
                onPressed: busy ? null : useMyLocation,
                icon: const Icon(Icons.my_location_rounded),
                label: Text(tr('Pakai lokasi saya sekarang')),
              ),
              if (point != null)
                Text(tr('Area ditandai.'), key: Key('lost-point-set'))
              else
                Text(tr('Belum ada area ditandai.')),
              TextField(
                key: const Key('lost-area'),
                controller: area,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: tr('Nama area'),
                  hintText: tr('mis. Dekat Taman Suropati, Menteng'),
                ),
              ),
              ListTile(
                key: const Key('lost-time'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.schedule_rounded),
                title: Text(tr('Waktu terakhir terlihat')),
                subtitle: Text(dateTimeLabel(lastSeen)),
                trailing: Text(tr('Ubah')),
                onTap: busy ? null : pickTime,
              ),
              TextField(
                key: const Key('lost-description'),
                controller: description,
                maxLength: maxLostDescription,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: tr('Ciri-ciri & keterangan (opsional)'),
                  hintText: tr(
                    'Warna, kalung, sifat (penakut/ramah), imbalan, dll.',
                  ),
                ),
              ),
              Row(
                key: const Key('lost-chat-note'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 20,
                    color: KumpawColors.inkSoft,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr(
                        'Orang menghubungi Anda lewat chat di pengumuman ini: pesan, foto, dan lokasi. Nomor telepon tidak ditampilkan, jadi jangan tulis di keterangan.',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'Pengumuman terlihat oleh semua pengguna Kumpaw yang masuk akun selama {0} hari (bisa diperpanjang). Tandai "Sudah ditemukan" bila hewan sudah pulang.',
                  [lostActiveDays],
                ),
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
                label: Text(tr('Umumkan')),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
