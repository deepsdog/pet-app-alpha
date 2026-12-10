import 'package:flutter/material.dart';

import '../config/legal.dart';
import 'legal_screens.dart' show openPolicy;
import '../services/backend.dart';
import '../services/commerce.dart';
import '../services/payments.dart';
import 'connected.dart' show Locator;
import 'social_screens.dart' show BusyMixin;

/// "Layanan" tab: pet services nearby, promos (opt-in), bookings, own
/// business, premium (coming soon) and policy links.
class ServicesTab extends StatefulWidget {
  final Backend backend;
  final Locator locator;
  final PaymentGateway payments;
  const ServicesTab({
    super.key,
    required this.backend,
    required this.locator,
    this.payments = const PaymentsNotEnabled(),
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
  String? category;
  double radius = 10;
  Backend get api => widget.backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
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

  @override
  Widget build(BuildContext context) => Scaffold(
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
