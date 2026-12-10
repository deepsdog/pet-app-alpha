import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../config/legal.dart';
import 'legal_screens.dart' show openPolicy;
import '../services/backend.dart';
import '../services/commerce.dart';
import '../services/media.dart' show preparePhoto;
import '../services/payments.dart';
import '../theme.dart';
import 'connected.dart' show Locator;
import 'social_screens.dart' show BusyMixin;

/// "Layanan" tab. While the merchant directory is closed ([merchantsLive]
/// false, the default) it lists the coming categories as "Segera hadir" and
/// offers businesses a pre-registration form. When open: pet services
/// nearby, promos (opt-in), bookings, own business, premium (coming soon)
/// and policy links.
class ServicesTab extends StatefulWidget {
  final Backend backend;
  final Locator locator;
  final PaymentGateway payments;
  final bool merchantsLive;
  final DocumentPicker pickDocument;
  const ServicesTab({
    super.key,
    required this.backend,
    required this.locator,
    this.payments = const PaymentsNotEnabled(),
    this.merchantsLive = merchantsLiveDefault,
    this.pickDocument = pickDocumentFile,
  });
  @override
  State<ServicesTab> createState() => _ServicesTabState();
}

class _ServicesTabState extends State<ServicesTab> with BusyMixin {
  bool consent = false;
  List<Promo> promos = [];
  List<Merchant> merchants = [];
  List<Booking> bookings = [];
  List<OwnMerchant> mine = [];
  List<OwnApplication> applications = [];
  String? category;
  double radius = 10;
  Backend get api => widget.backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
    if (!widget.merchantsLive) {
      // Documents left behind (upload without submit, failed delete, expired
      // application) are removed automatically; failures are retried next time.
      unawaited(api.cleanOrphanMerchantDocuments().catchError((_) => 0));
      final a = await api.myMerchantApplications();
      if (mounted) setState(() => applications = a);
      return;
    }
    final c = await api.promoConsent();
    final p = c ? await api.promosForMe() : <Promo>[];
    final b = await api.bookings();
    final m = await api.myMerchants();
    if (!mounted) return;
    setState(() {
      consent = c;
      promos = p;
      bookings = b;
      mine = m;
    });
  }

  Future<void> search() async {
    final pos = await widget.locator();
    if (pos.error != null || pos.lat == null) {
      setState(
        () => status =
            pos.error ?? 'Lokasi tidak tersedia / Location unavailable',
      );
      return;
    }
    final rows = await api.nearbyMerchants(
      pos.lat!,
      pos.lng!,
      radius,
      category,
    );
    if (mounted) setState(() => merchants = rows);
  }

  Future<void> openMerchant(Merchant m) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MerchantScreen(backend: api, merchant: m),
      ),
    );
    await run(load);
  }

  Widget bookingTile(Booking b) => Card(
    child: ListTile(
      title: Text(
        '${b.service} • ${b.mine ? 'Pesanan saya / My booking' : 'Untuk bisnis saya / For my business'}',
      ),
      subtitle: Text(
        [
          '${b.slotAt.toLocal()}'.substring(0, 16),
          bookingStatusLabels[b.status] ?? b.status,
          if (b.priceIdr != null) rupiah(b.priceIdr!),
          if (b.status == 'confirmed' && b.paymentStatus == 'unpaid')
            'Bayar di tempat; pembayaran online belum aktif',
        ].join(' • '),
      ),
      trailing: Wrap(
        children: [
          if (b.mine && (b.status == 'requested' || b.status == 'confirmed'))
            IconButton(
              tooltip: 'Batalkan / Cancel',
              onPressed: busy
                  ? null
                  : () => run(() async {
                      await api.cancelBooking(b.id);
                      await load();
                    }),
              icon: const Icon(Icons.cancel_outlined),
            ),
          if (!b.mine && b.status == 'requested') ...[
            IconButton(
              tooltip: 'Konfirmasi / Confirm',
              onPressed: busy ? null : () => confirmBooking(b),
              icon: const Icon(Icons.check),
            ),
            IconButton(
              tooltip: 'Tolak / Decline',
              onPressed: busy
                  ? null
                  : () => run(() async {
                      await api.respondBooking(b.id, false, null);
                      await load();
                    }),
              icon: const Icon(Icons.close),
            ),
          ],
        ],
      ),
    ),
  );

  Future<void> confirmBooking(Booking b) async {
    final price = await showDialog<int>(
      context: context,
      builder: (_) => const PriceDialog(),
    );
    if (price == null) return;
    await run(() async {
      await api.respondBooking(b.id, true, price);
      await load();
    });
  }

  Future<void> openApplicationForm() async {
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MerchantApplicationScreen(
          backend: api,
          pickDocument: widget.pickDocument,
        ),
      ),
    );
    if (sent == true && mounted) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Terima kasih!'),
          content: const Text(
            'Pendaftaran usaha Anda sudah kami terima. Tim Kumpaw akan '
            'menghubungi Anda sebelum fitur merchant dibuka. Status '
            'pendaftaran dapat dilihat di bagian "Pendaftaran usaha saya".',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Oke'),
            ),
          ],
        ),
      );
    }
    await run(load);
  }

  Future<void> withdraw(OwnApplication a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tarik pendaftaran?'),
        content: Text(
          'Pendaftaran "${a.businessName}" dan data kontaknya akan dihapus '
          'dari Kumpaw. Anda dapat mendaftar lagi kapan saja.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Tarik & hapus'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.withdrawMerchantApplication(a.id);
      await load();
      if (mounted) setState(() => status = 'Pendaftaran ditarik dan dihapus.');
    });
  }

  Widget comingSoon(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Layanan')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(status, key: const Key('services-status')),
            ),
          Card(
            color: KumpawColors.mint,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Merchant Kumpaw segera hadir', style: text.titleLarge),
                  const SizedBox(height: 6),
                  const Text(
                    'Sebentar lagi Anda dapat menemukan dan memesan layanan '
                    'hewan terpercaya di sekitar Anda langsung dari Kumpaw. '
                    'Saat ini kami sedang mengajak para pelaku usaha bergabung.',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text('Kategori merchant', style: text.titleMedium),
          const SizedBox(height: 4),
          ...merchantApplicationCategories.map(
            (c) => Card(
              key: ValueKey('category-${c.key}'),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: KumpawColors.peach,
                  foregroundColor: KumpawColors.coralDeep,
                  child: Icon(merchantCategoryIcons[c.key] ?? Icons.pets),
                ),
                title: Text(c.title),
                // Label under the text so long titles keep one line.
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.subtitle),
                    const SizedBox(height: 6),
                    const ComingSoonChip(),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            color: KumpawColors.butter,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Punya usaha layanan hewan?', style: text.titleMedium),
                  const SizedBox(height: 6),
                  const Text(
                    'Daftarkan usaha Anda sekarang, gratis. Tim Kumpaw akan '
                    'menghubungi Anda dan usaha Anda dapat tampil sejak hari '
                    'pertama fitur merchant dibuka.',
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const Key('open-merchant-form'),
                    onPressed: busy ? null : openApplicationForm,
                    icon: const Icon(Icons.add_business_outlined),
                    label: const Text('Daftarkan usaha Anda'),
                  ),
                ],
              ),
            ),
          ),
          if (applications.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Pendaftaran usaha saya', style: text.titleMedium),
            ...applications.map(
              (a) => Card(
                child: ListTile(
                  leading: const Icon(Icons.store_outlined),
                  title: Text(a.businessName),
                  subtitle: Text(
                    '${a.categories.map(merchantCategoryTitle).join(', ')}\n'
                    '${a.area}, ${a.city}\n'
                    '${applicationStatusLabels[a.status] ?? a.status}',
                  ),
                  isThreeLine: true,
                  trailing: IconButton(
                    tooltip: 'Tarik pendaftaran',
                    onPressed: busy ? null : () => withdraw(a),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Card(
            child: ListTile(
              leading: Icon(Icons.workspace_premium_outlined),
              title: Text('Premium'),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Diari tanpa batas, rekam kesehatan lengkap, lencana stamboom '
                    'terverifikasi, statistik. Fitur keamanan, chat, dan peta tetap gratis.',
                  ),
                  SizedBox(height: 6),
                  ComingSoonChip(),
                ],
              ),
            ),
          ),
          const Divider(),
          const LegalLinks(),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      widget.merchantsLive ? liveDirectory(context) : comingSoon(context);

  Widget liveDirectory(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Layanan / Services')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (busy) const LinearProgressIndicator(),
        if (status.isNotEmpty) Text(status),
        SwitchListTile(
          key: const Key('promo-consent'),
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Terima promo dari bisnis terdekat / Nearby promos',
          ),
          subtitle: const Text(
            'Opsional. Promo hanya muncul saat Anda membagikan area. Bisnis tidak melihat siapa Anda. '
            'Dapat dimatikan kapan saja.',
          ),
          value: consent,
          onChanged: busy
              ? null
              : (v) => run(() async {
                  await api.setPromoConsent(v);
                  await load();
                }),
        ),
        ...promos.map(
          (p) => Card(
            child: ListTile(
              leading: const Icon(Icons.local_offer_outlined),
              title: Text(p.title),
              subtitle: Text(
                'Promo • ${p.merchantName} • ±${p.distanceKm} km${p.body == null ? '' : '\n${p.body}'}',
              ),
            ),
          ),
        ),
        const Divider(),
        Text(
          'Layanan terdekat / Nearby services',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        DropdownButton<String?>(
          isExpanded: true,
          value: category,
          items: [
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('Semua kategori / All categories'),
            ),
            ...merchantCategories.entries.map(
              (e) =>
                  DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
            ),
          ],
          onChanged: (v) => setState(() => category = v),
        ),
        Text('Radius ${radius.round()} km'),
        Slider(
          min: 1,
          max: 50,
          divisions: 49,
          value: radius,
          onChanged: (v) => setState(() => radius = v),
        ),
        OutlinedButton.icon(
          onPressed: busy ? null : () => run(search),
          icon: const Icon(Icons.search),
          label: const Text('Cari layanan / Find services'),
        ),
        ...merchants.map(
          (m) => ListTile(
            onTap: () => openMerchant(m),
            leading: const Icon(Icons.storefront_outlined),
            title: Text(m.name),
            subtitle: Text(
              '${m.isFeatured ? 'Bersponsor / Sponsored • ' : ''}${merchantCategories[m.category] ?? m.category} • ±${m.distanceKm} km',
            ),
          ),
        ),
        const Divider(),
        Text('Booking', style: Theme.of(context).textTheme.titleMedium),
        if (bookings.isEmpty)
          const Text('Belum ada booking. / No bookings yet.'),
        ...bookings.map(bookingTile),
        if (!widget.payments.enabled)
          const Text(
            'Pembayaran online belum aktif; harga dibayar langsung ke bisnis. / Online payment is not yet available.',
          ),
        const Divider(),
        Text(
          'Bisnis saya / My business',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        ...mine.map(
          (m) => ListTile(
            leading: const Icon(Icons.store),
            title: Text(m.name),
            subtitle: Text(switch (m.verificationStatus) {
              'pending' => 'Menunggu verifikasi / Pending verification',
              'verified' => 'Terverifikasi / Verified',
              'rejected' => 'Ditolak / Rejected',
              _ => 'Ditangguhkan / Suspended',
            }),
          ),
        ),
        OutlinedButton.icon(
          onPressed: busy
              ? null
              : () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RegisterMerchantScreen(
                        backend: api,
                        locator: widget.locator,
                      ),
                    ),
                  );
                  await run(load);
                },
          icon: const Icon(Icons.add_business_outlined),
          label: const Text('Daftarkan bisnis / Register a business'),
        ),
        const Divider(),
        const Card(
          child: ListTile(
            leading: Icon(Icons.workspace_premium_outlined),
            title: Text('Premium — segera hadir / coming soon'),
            subtitle: Text(
              'Diari tanpa batas, rekam kesehatan lengkap, lencana stamboom terverifikasi, statistik. '
              'Fitur keamanan, chat, dan peta tetap gratis.',
            ),
          ),
        ),
        const Divider(),
        const LegalLinks(),
      ],
    ),
  );
}

const merchantCategoryIcons = <String, IconData>{
  'vet': Icons.medical_services_outlined,
  'grooming': Icons.content_cut_rounded,
  'pet_shop': Icons.storefront_outlined,
  'hotel': Icons.hotel_outlined,
  'sitter': Icons.directions_walk_rounded,
  'trainer': Icons.school_outlined,
  'cafe': Icons.local_cafe_outlined,
  'transport': Icons.local_taxi_outlined,
  'other': Icons.more_horiz_rounded,
};

class ComingSoonChip extends StatelessWidget {
  const ComingSoonChip({super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: KumpawColors.labelBg,
      borderRadius: BorderRadius.circular(8),
    ),
    child: const Text(
      'Segera hadir',
      style: TextStyle(
        color: KumpawColors.labelText,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class LegalLinks extends StatelessWidget {
  const LegalLinks({super.key});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Kebijakan', style: Theme.of(context).textTheme.titleMedium),
      ...legalDocuments.map(
        (d) => ListTile(
          key: ValueKey('legal-${d.$1}'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.description_outlined),
          title: Text(d.$2),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => openPolicy(context, d.$1),
        ),
      ),
    ],
  );
}

class PriceDialog extends StatefulWidget {
  const PriceDialog({super.key});
  @override
  State<PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends State<PriceDialog> {
  final price = TextEditingController();
  String? error;
  @override
  void dispose() {
    price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Konfirmasi dengan harga / Confirm with price'),
    content: TextField(
      controller: price,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: 'Harga (Rp) / Price (IDR)',
        errorText: error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Batal / Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final v = int.tryParse(
            price.text.replaceAll('.', '').replaceAll(',', '').trim(),
          );
          if (v == null || v < 1000 || v > 100000000) {
            setState(() => error = 'Rp1.000 - Rp100.000.000');
            return;
          }
          Navigator.pop(context, v);
        },
        child: const Text('Konfirmasi / Confirm'),
      ),
    ],
  );
}

/// Merchant detail and booking request.
class MerchantScreen extends StatefulWidget {
  final Backend backend;
  final Merchant merchant;
  const MerchantScreen({
    super.key,
    required this.backend,
    required this.merchant,
  });
  @override
  State<MerchantScreen> createState() => _MerchantScreenState();
}

class _MerchantScreenState extends State<MerchantScreen> with BusyMixin {
  final service = TextEditingController(), note = TextEditingController();
  late DateTime slot = () {
    final t = DateTime.now().add(const Duration(days: 1));
    return DateTime(t.year, t.month, t.day, 10);
  }();

  @override
  void dispose() {
    service.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> pickSlot() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: now.add(const Duration(days: 90)),
      initialDate: slot,
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(slot),
    );
    if (t == null) return;
    setState(() => slot = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.merchant;
    return Scaffold(
      appBar: AppBar(title: Text(m.name)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty) Text(status),
          if (m.isFeatured)
            const Align(
              alignment: Alignment.centerLeft,
              child: Chip(label: Text('Bersponsor / Sponsored')),
            ),
          Text(merchantCategories[m.category] ?? m.category),
          if (m.description != null) Text(m.description!),
          if (m.addressText != null) Text('Alamat / Address: ${m.addressText}'),
          if (m.phone != null) Text('Telepon / Phone: ${m.phone}'),
          if (m.website != null) Text('Web: ${m.website}'),
          const Divider(),
          Text(
            'Minta booking / Request a booking',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TextField(
            controller: service,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'Layanan, mis. vaksin, grooming / Service',
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Waktu / Time: ${'$slot'.substring(0, 16)}'),
            trailing: const Icon(Icons.edit_calendar_outlined),
            onTap: pickSlot,
          ),
          TextField(
            controller: note,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Catatan (opsional) / Note',
            ),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if (service.text.trim().length < 2) {
                      setState(() => status = 'Isi layanan / Enter a service');
                      return;
                    }
                    await run(() async {
                      await widget.backend.requestBooking(
                        m.id,
                        service.text,
                        slot,
                        note.text.trim().isEmpty ? null : note.text.trim(),
                      );
                      if (mounted) {
                        setState(
                          () => status = 'Permintaan terkirim / Request sent',
                        );
                      }
                    });
                  },
            child: const Text('Kirim permintaan / Send request'),
          ),
          const Text(
            'Bisnis akan mengonfirmasi harga. Pembayaran online belum aktif.',
          ),
        ],
      ),
    );
  }
}

/// Business registration. The business location is public business
/// information (unlike users' locations), so the exact GPS point is used.
class RegisterMerchantScreen extends StatefulWidget {
  final Backend backend;
  final Locator locator;
  const RegisterMerchantScreen({
    super.key,
    required this.backend,
    required this.locator,
  });
  @override
  State<RegisterMerchantScreen> createState() => _RegisterMerchantScreenState();
}

class _RegisterMerchantScreenState extends State<RegisterMerchantScreen>
    with BusyMixin {
  final fields = {
    for (final k in [
      'name',
      'description',
      'phone',
      'website',
      'address',
      'city',
    ])
      k: TextEditingController(),
  };
  String category = 'vet';
  bool agreed = false;

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? v(String k) =>
      fields[k]!.text.trim().isEmpty ? null : fields[k]!.text.trim();

  Future<void> submit() async {
    if ((v('name') ?? '').length < 2) {
      setState(() => status = 'Nama bisnis wajib / Business name required');
      return;
    }
    if (v('website') != null && !v('website')!.startsWith('https://')) {
      setState(
        () => status =
            'Website harus diawali https:// / Website must start with https://',
      );
      return;
    }
    if (!agreed) {
      setState(
        () => status = 'Setujui Ketentuan Merchant / Accept the Merchant Terms',
      );
      return;
    }
    await run(() async {
      final pos = await widget.locator();
      if (pos.lat == null) {
        setState(() => status = pos.error ?? 'Lokasi tidak tersedia');
        return;
      }
      await widget.backend.registerMerchant(
        name: v('name')!,
        category: category,
        lat: pos.lat!,
        lng: pos.lng!,
        description: v('description'),
        phone: v('phone'),
        website: v('website'),
        addressText: v('address'),
        city: v('city'),
      );
      if (mounted) {
        setState(
          () => status =
              'Terkirim; menunggu verifikasi / Submitted; pending verification',
        );
      }
    });
  }

  Widget field(String k, String label, {int max = 80, int lines = 1}) =>
      TextField(
        key: Key('merchant-$k'),
        controller: fields[k],
        maxLength: max,
        maxLines: lines,
        decoration: InputDecoration(labelText: label, counterText: ''),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Daftarkan bisnis / Register a business')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (busy) const LinearProgressIndicator(),
        if (status.isNotEmpty) Text(status),
        field('name', 'Nama bisnis / Business name'),
        DropdownButton<String>(
          isExpanded: true,
          value: category,
          items: merchantCategories.entries
              .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
              .toList(),
          onChanged: (x) => setState(() => category = x!),
        ),
        field('description', 'Deskripsi / Description', max: 1000, lines: 3),
        field('phone', 'Telepon bisnis / Business phone', max: 20),
        field('website', 'Website (https://)', max: 200),
        field('address', 'Alamat bisnis / Business address', max: 300),
        field('city', 'Kota / City'),
        const Text(
          'Lokasi bisnis diambil dari GPS perangkat saat ini dan ditampilkan publik di peta. '
          'Daftarkan dari lokasi usaha, bukan dari rumah.',
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: agreed,
          onChanged: (x) => setState(() => agreed = x ?? false),
          title: const Text('Saya menyetujui Ketentuan Merchant'),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('read-merchant-terms'),
            onPressed: () => openPolicy(context, 'merchant'),
            child: const Text('Baca Ketentuan Merchant'),
          ),
        ),
        FilledButton(
          onPressed: busy ? null : submit,
          child: const Text('Kirim untuk verifikasi / Submit for verification'),
        ),
      ],
    ),
  );
}

/// Merchant pre-registration form (0.5.2). Saves to merchant_applications,
/// readable only by Kumpaw administrators. Consent per UU PDP is explicit,
/// unticked by default and recorded with [merchantFormConsentVersion].
typedef DocumentPicker = Future<PickedDocument?> Function();

/// Picks a KTP photo or akta (JPG/PNG/PDF). Photos are re-encoded as JPEG
/// with all metadata removed (no GPS/EXIF); PDFs are uploaded as they are.
Future<PickedDocument?> pickDocumentFile() async {
  final f = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: const ['jpg', 'jpeg', 'png', 'pdf'],
  );
  if (f == null) return null;
  final raw = await f.readAsBytes();
  final ext = (f.extension ?? '').toLowerCase();
  if (ext == 'pdf') return PickedDocument(raw, f.name, 'pdf');
  final jpg = preparePhoto(raw, maxEdge: 2000);
  return jpg == null
      ? PickedDocument(raw, f.name, 'unknown')
      : PickedDocument(jpg, f.name, 'jpg');
}

class MerchantApplicationScreen extends StatefulWidget {
  final Backend backend;
  final DocumentPicker pickDocument;
  const MerchantApplicationScreen({
    super.key,
    required this.backend,
    this.pickDocument = pickDocumentFile,
  });
  @override
  State<MerchantApplicationScreen> createState() =>
      _MerchantApplicationScreenState();
}

class _MerchantApplicationScreenState extends State<MerchantApplicationScreen>
    with BusyMixin {
  final fields = {
    for (final k in [
      'business',
      'contact',
      'phone',
      'email',
      'city',
      'area',
      'address',
      'social',
      'description',
    ])
      k: TextEditingController(),
  };
  final categories = <String>{};
  bool authorised = false, consent = false;
  String? applicantType;
  PickedDocument? document;

  Future<void> chooseDocument() async {
    final d = await widget.pickDocument();
    if (d == null || !mounted) return;
    final error = d.validate();
    setState(() {
      document = error == null ? d : null;
      status = error ?? '';
    });
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String t(String k) => fields[k]!.text.trim();

  Future<void> submit() async {
    final form = MerchantApplicationForm(
      businessName: t('business'),
      categories: [
        for (final c in merchantApplicationCategories)
          if (categories.contains(c.key)) c.key,
      ],
      contactName: t('contact'),
      phone: t('phone'),
      city: t('city'),
      area: t('area'),
      applicantType: applicantType,
      email: t('email'),
      address: t('address'),
      social: t('social'),
      description: t('description'),
    );
    final error = form.validate();
    if (error != null) {
      setState(() => status = error);
      return;
    }
    final doc = document;
    if (doc == null) {
      setState(
        () => status =
            'Unggah ${applicantTypes[applicantType]!.document} terlebih dahulu.',
      );
      return;
    }
    if (!authorised || !consent) {
      setState(
        () => status =
            'Centang kedua pernyataan di bawah untuk mengirim pendaftaran.',
      );
      return;
    }
    await run(() async {
      final path = await widget.backend.uploadMerchantDocument(doc);
      try {
        await widget.backend.submitMerchantApplication(form, path);
      } catch (_) {
        // Do not leave an unattached identity document behind.
        try {
          await widget.backend.deleteMerchantDocument(path);
        } catch (_) {}
        rethrow;
      }
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  Widget field(
    String k,
    String label, {
    String? hint,
    int max = 100,
    int lines = 1,
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(
      key: Key('apply-$k'),
      controller: fields[k],
      maxLength: max,
      maxLines: lines,
      keyboardType: keyboard,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        counterText: '',
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Daftarkan usaha')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          const Text(
            'Fitur merchant Kumpaw segera hadir. Isi formulir ini agar tim '
            'Kumpaw dapat menghubungi Anda sebelum peluncuran. Gratis dan '
            'tanpa pembayaran apa pun. Tanda * wajib diisi.',
          ),
          const SizedBox(height: 12),
          Text('Tentang usaha', style: text.titleMedium),
          const SizedBox(height: 6),
          field('business', 'Nama usaha *', hint: 'mis. Klinik Hewan Sehat'),
          const Text('Kategori layanan * (boleh lebih dari satu)'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final c in merchantApplicationCategories)
                FilterChip(
                  key: ValueKey('apply-cat-${c.key}'),
                  label: Text(c.title),
                  selected: categories.contains(c.key),
                  onSelected: (v) => setState(
                    () => v ? categories.add(c.key) : categories.remove(c.key),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          field(
            'description',
            'Ceritakan singkat usaha Anda',
            hint: 'Layanan, jam buka, hewan yang dilayani',
            max: 1000,
            lines: 3,
          ),
          field(
            'social',
            'Instagram atau website',
            hint: '@namausaha atau https://…',
            max: 200,
          ),
          Text('Lokasi', style: text.titleMedium),
          const SizedBox(height: 6),
          field(
            'city',
            'Kota/kabupaten *',
            hint: 'mis. Jakarta Selatan',
            max: 80,
          ),
          field(
            'area',
            'Kecamatan / area layanan *',
            hint: 'mis. Kebayoran Baru, Cilandak',
          ),
          field('address', 'Alamat usaha', max: 300, lines: 2),
          Text('Kontak', style: text.titleMedium),
          const SizedBox(height: 6),
          field('contact', 'Nama penanggung jawab *'),
          field(
            'phone',
            'Nomor WhatsApp/telepon *',
            hint: '0812 3456 7890',
            max: 20,
            keyboard: TextInputType.phone,
          ),
          field(
            'email',
            'Email usaha',
            max: 254,
            keyboard: TextInputType.emailAddress,
          ),
          const SizedBox(height: 6),
          Text('Dokumen identitas *', style: text.titleMedium),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final e in applicantTypes.entries)
                ChoiceChip(
                  key: ValueKey('apply-type-${e.key}'),
                  label: Text(e.value.label),
                  selected: applicantType == e.key,
                  onSelected: (_) => setState(() {
                    applicantType = e.key;
                    document = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            applicantType == null
                ? 'Pilih jenis pendaftar untuk mengunggah dokumen.'
                : 'Unggah ${applicantTypes[applicantType]!.document} '
                      '(foto JPG/PNG atau PDF, maks. 5 MB). '
                      '${applicantType == 'individual' ? 'Anda boleh menutupi data yang tidak diperlukan, seperti agama dan status perkawinan, asalkan nama dan NIK terbaca.' : 'Cukup halaman yang memuat nama badan usaha, nomor akta, dan pengesahan.'}',
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            key: const Key('apply-document'),
            onPressed: busy || applicantType == null ? null : chooseDocument,
            icon: Icon(
              document == null
                  ? Icons.upload_file_rounded
                  : Icons.check_circle_rounded,
            ),
            label: Text(
              document == null
                  ? 'Pilih file ${applicantType == null ? 'dokumen' : applicantTypes[applicantType]!.document}'
                  : '${document!.name} (${(document!.bytes.length / 1024).ceil()} KB) - ganti',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 12),
          const PrivacyNoticeCard(),
          CheckboxListTile(
            key: const Key('apply-authorised'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: authorised,
            onChanged: (v) => setState(() => authorised = v ?? false),
            title: const Text(
              'Saya berwenang mewakili usaha ini, dan data yang saya isi benar.',
            ),
          ),
          CheckboxListTile(
            key: const Key('apply-consent'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: consent,
            onChanged: (v) => setState(() => consent = v ?? false),
            title: const Text(
              'Saya menyetujui pemrosesan data pada formulir ini, termasuk '
              'KTP/akta yang saya unggah, untuk tujuan yang dijelaskan di '
              'atas, sesuai Kebijakan Privasi Kumpaw.',
            ),
          ),
          Wrap(
            children: [
              TextButton(
                onPressed: () => openPolicy(context, 'privacy'),
                child: const Text('Baca Kebijakan Privasi'),
              ),
              TextButton(
                onPressed: () => openPolicy(context, 'merchant'),
                child: const Text('Baca Ketentuan Merchant'),
              ),
            ],
          ),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                status,
                key: const Key('apply-status'),
                style: const TextStyle(color: KumpawColors.coral),
              ),
            ),
          FilledButton(
            key: const Key('apply-submit'),
            onPressed: busy ? null : submit,
            child: const Text('Kirim pendaftaran'),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// Short privacy notice shown before consent (UU PDP Pasal 21: purpose,
/// data, retention, controller, rights).
class PrivacyNoticeCard extends StatelessWidget {
  const PrivacyNoticeCard({super.key});
  @override
  Widget build(BuildContext context) => Card(
    color: KumpawColors.cream,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Pemberitahuan pelindungan data pribadi',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          const Text(
            '• Pengendali data: PT Qode Tech Indonesia (Kumpaw).\n'
            '• Data: isi formulir ini (nama usaha, kategori, lokasi, nama '
            'penanggung jawab, WhatsApp/telepon, email, akun media sosial), '
            'salinan KTP (perorangan) atau akta pendirian (badan usaha), '
            'beserta akun Kumpaw Anda.\n'
            '• Tujuan: memverifikasi identitas pemilik atau badan usaha dan '
            'menghubungi Anda tentang kemitraan merchant Kumpaw. Tidak untuk '
            'iklan pihak lain dan tidak dijual.\n'
            '• Akses: hanya tim admin Kumpaw. KTP/akta disimpan di penyimpanan '
            'privat yang tidak dapat dibuka pengguna lain. Data tidak '
            'ditampilkan ke publik; profil merchant baru tampil setelah Anda '
            'menyetujuinya.\n'
            '• Masa simpan: paling lama 12 bulan sejak pembaruan terakhir, '
            'atau sampai Anda menarik pendaftaran (KTP/akta ikut dihapus).\n'
            '• Hak Anda (UU No. 27 Tahun 2022 tentang Pelindungan Data '
            'Pribadi): Anda dapat menarik persetujuan dan menghapus '
            'pendaftaran kapan saja di "Pendaftaran usaha saya", atau '
            'menghubungi Kami melalui kontak di Kebijakan Privasi.',
          ),
        ],
      ),
    ),
  );
}
