// Real merchants (migration 024): the applicant marks the business location
// and agrees to be shown, and users browse verified merchants by category.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show MapController;
import 'package:latlong2/latlong.dart' show LatLng;

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/commerce.dart';
import '../theme.dart';
import 'area_map.dart';
import 'connected.dart' show Locator;
import 'invite.dart' show UrlOpener, openExternal;
import 'legal_screens.dart' show openPolicy;
import 'services_screens.dart' show MerchantScreen;
import 'social_screens.dart' show BusyMixin;

/// Lets the user choose a point on a map; null when cancelled.
typedef PointPicker = Future<LatLng?> Function(
  BuildContext context,
  Locator locator,
  LatLng? initial,
);

Future<LatLng?> pickPointOnMap(
  BuildContext context,
  Locator locator,
  LatLng? initial,
) => Navigator.of(context).push<LatLng>(
  MaterialPageRoute(
    builder: (_) => MapPointScreen(locator: locator, initial: initial),
  ),
);

/// Full-screen map with a fixed pin in the middle: move the map, not the pin.
class MapPointScreen extends StatefulWidget {
  final Locator locator;
  final LatLng? initial;
  const MapPointScreen({super.key, required this.locator, this.initial});

  /// Street names are readable from here; a point chosen further out would
  /// put the business on the wrong street.
  static const minZoom = 15.0;
  @override
  State<MapPointScreen> createState() => _MapPointScreenState();
}

class _MapPointScreenState extends State<MapPointScreen> with BusyMixin {
  final map = MapController();

  @override
  void initState() {
    super.initState();
    final start = widget.initial;
    if (start != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => map.move(start, 17));
    }
  }

  @override
  void dispose() {
    map.dispose();
    super.dispose();
  }

  Future<void> locate() => run(() async {
    final pos = await widget.locator();
    if (!mounted) return;
    if (pos.lat == null || pos.lng == null) {
      setState(() => status = pos.error ?? tr('Lokasi tidak tersedia'));
      return;
    }
    setState(() => status = '');
    map.move(LatLng(pos.lat!, pos.lng!), 17);
  });

  void confirm() {
    if (map.camera.zoom < MapPointScreen.minZoom) {
      setState(
        () => status = tr(
          'Perbesar peta sampai nama jalan terlihat, lalu tepatkan pin di lokasi usaha.',
        ),
      );
      return;
    }
    Navigator.of(context).pop(map.camera.center);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Titik lokasi usaha'))),
    body: SafeArea(
      child: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(
              status.isEmpty
                  ? tr(
                      'Geser dan perbesar peta sampai pin tepat di usaha Anda.',
                    )
                  : status,
              key: const Key('point-status'),
            ),
          ),
          Expanded(
            child: Stack(
              // The map fills the screen; the pin alone must not size the stack.
              fit: StackFit.expand,
              children: [
                AreaMap(
                  nearby: const [],
                  controller: map,
                  onArea: (_) {},
                  onLocate: busy ? null : locate,
                ),
                // The tip of the pin, not its middle, marks the point.
                const IgnorePointer(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 44),
                      child: Icon(
                        Icons.location_on_rounded,
                        size: 48,
                        color: KumpawColors.coralDeep,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton(
              key: const Key('point-confirm'),
              onPressed: confirm,
              child: Text(tr('Pakai titik ini')),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Location + explicit consent to publish the business (separate from the
/// consent to process the application form).
class MerchantListingScreen extends StatefulWidget {
  final Backend backend;
  final Locator locator;
  final String applicationId, businessName;
  final PointPicker pickPoint;

  /// Position found in the applicant's Google Maps link: the map opens there,
  /// and the owner still confirms the point.
  final LatLng? suggestedPoint;
  const MerchantListingScreen({
    super.key,
    required this.backend,
    required this.locator,
    required this.applicationId,
    required this.businessName,
    this.suggestedPoint,
    this.pickPoint = pickPointOnMap,
  });
  @override
  State<MerchantListingScreen> createState() => _MerchantListingScreenState();
}

class _MerchantListingScreenState extends State<MerchantListingScreen>
    with BusyMixin {
  LatLng? point;
  bool consent = false;

  Future<void> choose() async {
    final p = await widget.pickPoint(
      context,
      widget.locator,
      point ?? widget.suggestedPoint,
    );
    if (p != null && mounted) {
      setState(() {
        point = p;
        status = '';
      });
    }
  }

  Future<void> submit() async {
    final p = point;
    if (p == null) {
      setState(() => status = tr('Tandai lokasi usaha di peta.'));
      return;
    }
    if (!consent) {
      setState(() => status = tr('Centang persetujuan untuk melanjutkan.'));
      return;
    }
    await run(() async {
      await widget.backend.setMerchantListing(
        widget.applicationId,
        p.latitude,
        p.longitude,
      );
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Tampilkan di peta'))),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          Text(
            widget.businessName,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Card(
            color: KumpawColors.cream,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                tr(
                  'Setelah disetujui tim Kumpaw, pengguna Kumpaw dapat melihat:\n• nama usaha, kategori, dan deskripsi\n• alamat usaha (atau kecamatan bila alamat kosong) dan kota\n• nomor telepon/WhatsApp serta media sosial atau website\n• titik lokasi yang Anda tandai\n\nYang tidak ditampilkan: nama penanggung jawab, email, dan KTP/akta.\n\nJika Anda melayani dari rumah, tandai titik di sekitar area layanan, bukan tepat di rumah. Anda dapat menghapus usaha dari peta kapan saja.',
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('listing-point'),
            onPressed: busy ? null : choose,
            icon: Icon(
              point == null
                  ? Icons.add_location_alt_outlined
                  : Icons.check_circle,
            ),
            label: Text(
              point == null
                  ? tr('Tandai lokasi usaha')
                  : tr('Lokasi sudah ditandai - ubah'),
            ),
          ),
          CheckboxListTile(
            key: const Key('listing-consent'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: consent,
            onChanged: busy
                ? null
                : (v) => setState(() => consent = v ?? false),
            title: Text(
              tr(
                'Saya berwenang mewakili usaha ini, setuju data di atas ditampilkan kepada pengguna Kumpaw, dan menyetujui Ketentuan Merchant.',
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => openPolicy(context, 'merchant'),
              child: Text(tr('Baca Ketentuan Merchant')),
            ),
          ),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                status,
                key: const Key('listing-status'),
                style: const TextStyle(color: KumpawColors.coralDeep),
              ),
            ),
          FilledButton(
            key: const Key('listing-submit'),
            onPressed: busy ? null : submit,
            child: Text(tr('Setuju dan simpan')),
          ),
        ],
      ),
    ),
  );
}

/// Verified merchants of one category, nearest first when the user shares
/// an area.
class MerchantCategoryScreen extends StatefulWidget {
  final Backend backend;
  final String category;
  const MerchantCategoryScreen({
    super.key,
    required this.backend,
    required this.category,
  });
  @override
  State<MerchantCategoryScreen> createState() => _MerchantCategoryScreenState();
}

class _MerchantCategoryScreenState extends State<MerchantCategoryScreen>
    with BusyMixin {
  List<Merchant>? rows;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
    final r = await widget.backend.mapMerchants(widget.category, null);
    if (mounted) setState(() => rows = r);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(merchantCategoryTitle(widget.category))),
    body: SafeArea(
      top: false,
      child: RefreshIndicator(
        onRefresh: () => run(load),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty) Text(status),
            if (rows != null && rows!.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  tr(
                    'Belum ada usaha terverifikasi di kategori ini. Punya usaha seperti ini? Daftarkan gratis di tab Layanan.',
                  ),
                  key: const Key('category-empty'),
                  textAlign: TextAlign.center,
                ),
              ),
            for (final m in rows ?? const <Merchant>[])
              Card(
                child: ListTile(
                  key: Key('category-merchant-${m.id}'),
                  leading: Icon(
                    mapMerchantIcons[m.category] ?? Icons.storefront_rounded,
                  ),
                  title: Text(m.name),
                  subtitle: Text(
                    [
                      if (m.isFeatured) tr('Bersponsor'),
                      if (m.city != null) m.city!,
                      if (m.distanceKm > 0) '±${m.distanceKm} km',
                    ].join(' • '),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () =>
                      showMerchantSheet(context, m, backend: widget.backend),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Merchant details, like a real business listing. Demo businesses
/// (0.5.8) carry a "Contoh" badge and cannot be called. Businesses on the
/// Pro plan (034) take bookings.
void showMerchantSheet(
  BuildContext context,
  Merchant m, {
  Backend? backend,
  UrlOpener open = openExternal,
}) {
  final t = Theme.of(context).textTheme;
  final category = mapCategoryLabels[m.category] ?? m.category;
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        key: const Key('merchant-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: KumpawColors.mint,
                  child: Icon(
                    mapMerchantIcons[m.category] ?? Icons.storefront_rounded,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.name, style: t.titleLarge),
                      Text(category),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                Chip(
                  avatar: Icon(Icons.verified_rounded, size: 18),
                  label: Text(tr('Terverifikasi')),
                ),
                if (m.isFeatured) Chip(label: Text(tr('Bersponsor'))),
                if (m.isDemo)
                  Chip(
                    key: Key('merchant-demo-badge'),
                    avatar: Icon(Icons.info_outline_rounded, size: 18),
                    label: Text(tr('Contoh (data demo)')),
                  ),
              ],
            ),
            if ((m.description ?? '').isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(m.description!),
            ],
            const SizedBox(height: 12),
            if (m.addressText != null || m.city != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.place_outlined),
                title: Text(
                  [m.addressText, m.city].whereType<String>().join(', '),
                ),
                subtitle: m.distanceKm > 0
                    ? Text(tr('±{0} km dari Anda', [m.distanceKm]))
                    : null,
              ),
            if (m.phone != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.phone_outlined),
                title: Text(m.phone!),
                subtitle: m.isDemo
                    ? Text(tr('Nomor contoh, tidak dapat dihubungi'))
                    : null,
              ),
            if (m.website != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.language_rounded),
                onTap: () => open(Uri.parse(m.website!)),
                title: Text(m.website!),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (m.latitude != null && m.longitude != null)
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('merchant-directions'),
                      onPressed: () => open(
                        Uri.https('www.google.com', '/maps/dir/', {
                          'api': '1',
                          'destination': '${m.latitude},${m.longitude}',
                        }),
                      ),
                      icon: const Icon(Icons.directions_rounded),
                      label: Text(tr('Rute')),
                    ),
                  ),
                if (m.phone != null && !m.isDemo) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('merchant-call'),
                      onPressed: () => open(
                        Uri(
                          scheme: 'tel',
                          path: m.phone!.replaceAll(RegExp(r'[^0-9+]'), ''),
                        ),
                      ),
                      icon: const Icon(Icons.call_rounded),
                      label: Text(tr('Telepon')),
                    ),
                  ),
                ],
              ],
            ),
            if (backend != null && m.isFeatured && !m.isDemo) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('merchant-book'),
                  onPressed: () {
                    Navigator.of(sheet).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            MerchantScreen(backend: backend, merchant: m),
                      ),
                    );
                  },
                  icon: const Icon(Icons.edit_calendar_outlined),
                  label: Text(tr('Minta booking')),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
