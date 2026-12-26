import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/legal.dart';
import 'legal_screens.dart' show openPolicy;
import 'merchant_inbox_screen.dart';
import 'payout_screens.dart';
import 'merchant_listing_screens.dart';
import '../services/backend.dart';
import '../services/commerce.dart';
import '../services/media.dart' show preparePhoto;
import '../services/payments.dart';
import '../theme.dart';
import 'connected.dart' show Locator;
import 'social_screens.dart' show BusyMixin;
import '../l10n/language.dart';
import '../l10n/language_picker.dart';

/// "Layanan" tab. While the full directory is closed ([merchantsLive] false,
/// the default) it lists verified merchants by category and offers
/// businesses the registration form. When open: pet services
/// nearby, promos (opt-in), bookings, own business, premium (coming soon)
/// and policy links.
class ServicesTab extends StatefulWidget {
  final Backend backend;
  final Locator locator;
  final bool merchantsLive;
  final DocumentPicker pickDocument;
  final PointPicker pickPoint;

  /// Featured listings are sold on the web only (see [canSellListings]).
  final bool sellListings;
  final Future<bool> Function(Uri url) openCheckout;

  /// iOS build: only the business sign-up form, without the category list
  /// or Premium (App Store 2.1/2.2).
  final bool iosVariant;
  const ServicesTab({
    super.key,
    required this.backend,
    required this.locator,
    this.sellListings = canSellListings,
    this.openCheckout = openCheckoutPage,
    this.merchantsLive = merchantsLiveDefault,
    this.pickDocument = pickDocumentFile,
    this.pickPoint = pickPointOnMap,
    this.iosVariant = false,
  });
  @override
  State<ServicesTab> createState() => _ServicesTabState();
}

/// Web: same tab, so the browser cannot block it as a pop-up. Mobile: the
/// device browser, where bank and e-wallet apps can open.
Future<bool> openCheckoutPage(Uri url) => launchUrl(
  url,
  mode: LaunchMode.externalApplication,
  webOnlyWindowName: kIsWeb ? '_self' : null,
);

class _ServicesTabState extends State<ServicesTab>
    with BusyMixin, WidgetsBindingObserver {
  PaymentOptions payments = const PaymentOptions();
  bool checkoutOpened = false;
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
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the payment page in the browser: show the new status.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && checkoutOpened) {
      checkoutOpened = false;
      run(load);
    }
  }

  /// Payment options, after re-checking payments that are still open. A
  /// payment problem never hides the rest of the tab.
  Future<PaymentOptions> loadPayments() async {
    final gateway = api.payments;
    if (gateway == null) return const PaymentOptions();
    try {
      final o = await gateway.options();
      if (o.pendingOrders.isEmpty) return o;
      await Future.wait(o.pendingOrders.map(gateway.refresh));
      return await gateway.options();
    } catch (_) {
      return const PaymentOptions();
    }
  }

  Future<void> pay(String kind, String target) => run(() async {
    final url = await api.payments!.checkoutUrl(kind, target);
    checkoutOpened = true;
    if (!await widget.openCheckout(url)) {
      checkoutOpened = false;
      if (mounted) {
        setState(() => status = tr('Halaman pembayaran tidak bisa dibuka.'));
      }
    }
  });

  Future<void> load() async {
    if (!widget.merchantsLive) {
      // Documents left behind (upload without submit, failed delete, expired
      // application) are removed automatically; failures are retried next time.
      unawaited(api.cleanOrphanMerchantDocuments().catchError((_) => 0));
      final a = await api.myMerchantApplications();
      final m = await api.myMerchants();
      if (mounted) {
        setState(() {
          applications = a;
          mine = m;
        });
      }
      return;
    }
    final c = await api.promoConsent();
    final p = c ? await api.promosForMe() : <Promo>[];
    final pay = await loadPayments();
    final b = await api.bookings();
    final m = await api.myMerchants();
    if (!mounted) return;
    setState(() {
      consent = c;
      promos = p;
      payments = pay;
      bookings = b;
      mine = m;
    });
  }

  Future<void> search() async {
    final pos = await widget.locator();
    if (pos.error != null || pos.lat == null) {
      setState(() => status = pos.error ?? tr('Lokasi tidak tersedia'));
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
        '${b.service} • ${b.mine ? tr('Pesanan saya') : tr('Untuk bisnis saya')}',
      ),
      subtitle: Text(
        [
          '${b.slotAt.toLocal()}'.substring(0, 16),
          bookingStatusLabels[b.status] ?? b.status,
          if (b.priceIdr != null) rupiah(b.priceIdr!),
          if (b.paymentStatus == 'paid') tr('Lunas'),
          if (b.paymentStatus == 'refunded') tr('Dana dikembalikan'),
          if (b.status == 'confirmed' &&
              b.paymentStatus == 'unpaid' &&
              !payments.payableBookings.contains(b.id))
            tr('Bayar langsung ke bisnis'),
        ].join(' • '),
      ),
      trailing: Wrap(
        children: [
          if (b.mine && payments.payableBookings.contains(b.id))
            IconButton(
              key: ValueKey('pay-${b.id}'),
              tooltip: tr('Bayar online'),
              onPressed: busy ? null : () => pay('booking', b.id),
              icon: const Icon(Icons.payments_outlined),
            ),
          if (b.mine &&
              (b.status == 'requested' || b.status == 'confirmed') &&
              b.paymentStatus != 'paid')
            IconButton(
              tooltip: tr('Batalkan'),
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
              tooltip: tr('Konfirmasi'),
              onPressed: busy ? null : () => confirmBooking(b),
              icon: const Icon(Icons.check),
            ),
            IconButton(
              tooltip: tr('Tolak'),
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
    final sent = await Navigator.of(context).push<SentApplication>(
      MaterialPageRoute(
        builder: (_) => MerchantApplicationScreen(
          backend: api,
          pickDocument: widget.pickDocument,
        ),
      ),
    );
    if (sent != null && mounted) {
      final list = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('Terima kasih!')),
          content: Text(
            tr(
              'Pendaftaran usaha Anda sudah kami terima dan akan diperiksa tim Kumpaw. Agar usaha tampil di peta setelah disetujui, tandai lokasinya sekarang. Anda juga dapat melakukannya nanti di "Pendaftaran usaha saya".',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Nanti')),
            ),
            FilledButton(
              key: const Key('sent-mark-location'),
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('Tandai lokasi usaha')),
            ),
          ],
        ),
      );
      if (list == true && mounted) {
        await openListing(sent.id, sent.businessName);
        return;
      }
    }
    await run(load);
  }

  /// Marks the location and records consent to show the business.
  Future<void> openListing(String id, String businessName) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MerchantListingScreen(
          backend: api,
          locator: widget.locator,
          applicationId: id,
          businessName: businessName,
          pickPoint: widget.pickPoint,
        ),
      ),
    );
    await run(() async {
      await load();
      if (saved == true && mounted) {
        final live = applications.any(
          (a) => a.id == id && a.status == 'approved',
        );
        setState(
          () => status = live
              ? tr('Usaha Anda sekarang tampil di peta.')
              : tr(
                  'Lokasi tersimpan. Usaha Anda tampil di peta setelah disetujui tim Kumpaw.',
                ),
        );
      }
    });
  }

  Future<void> removeListing(OwnMerchant m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Hapus dari peta?')),
        content: Text(
          tr('"{0}" tidak lagi terlihat oleh pengguna Kumpaw.', [m.name]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Hapus')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.removeMyMerchant(m.id);
      await load();
      if (mounted) {
        setState(() => status = tr('Usaha dihapus dari peta.'));
      }
    });
  }

  Future<void> withdraw(OwnApplication a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Tarik pendaftaran?')),
        content: Text(
          tr(
            'Pendaftaran "{0}" dan data kontaknya akan dihapus dari Kumpaw, dan usaha tidak lagi tampil di peta. Anda dapat mendaftar lagi kapan saja.',
            [a.businessName],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Tarik & hapus')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.withdrawMerchantApplication(a.id);
      await load();
      if (mounted) {
        setState(() => status = tr('Pendaftaran ditarik dan dihapus.'));
      }
    });
  }

  Widget comingSoon(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final ios = widget.iosVariant;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Layanan')),
        actions: const [LanguageButton()],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(status, key: const Key('services-status')),
            ),
          if (api.merchantInbox != null)
            MerchantInboxCard(inbox: api.merchantInbox!),
          if (!ios) ...[
            Card(
              color: KumpawColors.mint,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Layanan hewan di Kumpaw'), style: text.titleLarge),
                    const SizedBox(height: 6),
                    Text(
                      tr(
                        'Pilih kategori untuk melihat usaha yang sudah diverifikasi tim Kumpaw, lalu telepon atau buka rutenya. Hanya usaha yang mendaftar sendiri yang tampil.',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(tr('Kategori merchant'), style: text.titleMedium),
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
                  subtitle: Text(c.subtitle),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          MerchantCategoryScreen(backend: api, category: c.key),
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Card(
            color: KumpawColors.butter,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Punya usaha layanan hewan?'),
                    style: text.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    ios
                        ? tr(
                            'Klinik hewan, grooming, pet shop, penitipan, dan layanan hewan lainnya dapat mendaftar gratis. Tim Kumpaw akan menghubungi Anda lewat WhatsApp atau telepon.',
                          )
                        : tr(
                            'Daftarkan usaha Anda, gratis. Setelah diperiksa dan disetujui tim Kumpaw, usaha Anda tampil di peta dan di daftar kategori.',
                          ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const Key('open-merchant-form'),
                    onPressed: busy ? null : openApplicationForm,
                    icon: const Icon(Icons.add_business_outlined),
                    label: Text(tr('Daftarkan usaha Anda')),
                  ),
                ],
              ),
            ),
          ),
          if (applications.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(tr('Pendaftaran usaha saya'), style: text.titleMedium),
            ...applications.map(
              (a) => Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.store_outlined),
                      title: Text(a.businessName),
                      subtitle: Text(
                        '${a.categories.map(merchantCategoryTitle).join(', ')}\n'
                        '${a.area}, ${a.city}\n'
                        '${a.statusLabel}',
                      ),
                      isThreeLine: true,
                      trailing: IconButton(
                        tooltip: tr('Tarik pendaftaran'),
                        onPressed: busy ? null : () => withdraw(a),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                    if (!a.listingConsented && a.status != 'rejected')
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: OutlinedButton.icon(
                          key: Key('list-application-${a.id}'),
                          onPressed: busy
                              ? null
                              : () => openListing(a.id, a.businessName),
                          icon: const Icon(Icons.add_location_alt_outlined),
                          label: Text(tr('Tampilkan di peta')),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (mine.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(tr('Usaha saya di peta'), style: text.titleMedium),
            ...mine.map(
              (m) => Card(
                child: ListTile(
                  leading: const Icon(Icons.place_outlined),
                  title: Text(m.name),
                  subtitle: Text(ownMerchantStatus(m)),
                  trailing: IconButton(
                    key: Key('remove-merchant-${m.id}'),
                    tooltip: tr('Hapus dari peta'),
                    onPressed: busy ? null : () => removeListing(m),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ),
              ),
            ),
          ],
          if (api.payouts != null) PayoutSection(payouts: api.payouts!),
          const SizedBox(height: 12),
          if (!ios)
            Card(
              child: ListTile(
                leading: Icon(Icons.workspace_premium_outlined),
                title: Text('Premium'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr(
                        'Diari tanpa batas, rekam kesehatan lengkap, lencana stamboom terverifikasi, statistik. Fitur keamanan, chat, dan peta tetap gratis.',
                      ),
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
    appBar: AppBar(
      title: Text(tr('Layanan')),
      actions: const [LanguageButton()],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (busy) const LinearProgressIndicator(),
        if (status.isNotEmpty) Text(status),
        SwitchListTile(
          key: const Key('promo-consent'),
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Terima promo dari bisnis terdekat')),
          subtitle: Text(
            tr(
              'Opsional. Promo hanya muncul saat Anda membagikan area. Bisnis tidak melihat siapa Anda. Dapat dimatikan kapan saja.',
            ),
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
                tr('Promo • {0} • ±{1} km{2}', [
                  p.merchantName,
                  p.distanceKm,
                  p.body == null ? '' : '\n${p.body}',
                ]),
              ),
            ),
          ),
        ),
        const Divider(),
        Text(
          tr('Layanan terdekat'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        DropdownButton<String?>(
          isExpanded: true,
          value: category,
          items: [
            DropdownMenuItem<String?>(
              value: null,
              child: Text(tr('Semua kategori')),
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
          label: Text(tr('Cari layanan')),
        ),
        ...merchants.map(
          (m) => ListTile(
            onTap: () => openMerchant(m),
            leading: const Icon(Icons.storefront_outlined),
            title: Text(m.name),
            subtitle: Text(
              '${m.isFeatured ? '${tr('Bersponsor')} • ' : ''}${merchantCategories[m.category] ?? m.category} • ±${m.distanceKm} km',
            ),
          ),
        ),
        const Divider(),
        Text('Booking', style: Theme.of(context).textTheme.titleMedium),
        if (bookings.isEmpty) Text(tr('Belum ada booking.')),
        ...bookings.map(bookingTile),
        if (payments.sandbox)
          Text(tr('Mode uji pembayaran: tidak ada uang sungguhan.')),
        if (!payments.enabled)
          Text(
            tr(
              'Pembayaran online belum aktif; harga dibayar langsung ke bisnis.',
            ),
          ),
        const Divider(),
        Text(tr('Bisnis saya'), style: Theme.of(context).textTheme.titleMedium),
        for (final m in mine) ...[
          ListTile(
            leading: const Icon(Icons.store),
            title: Text(m.name),
            subtitle: Text(ownMerchantStatus(m)),
          ),
          // Below the row: too wide for a ListTile trailing on phones.
          if (widget.sellListings &&
              payments.enabled &&
              m.verificationStatus == 'verified')
            OutlinedButton.icon(
              key: ValueKey('feature-${m.id}'),
              onPressed: busy ? null : () => pay('listing', m.id),
              icon: const Icon(Icons.star_outline),
              label: Text(
                tr('Tampil utama {0} hari: {1}', [
                  '${payments.listingDays}',
                  rupiah(payments.listingPriceIdr),
                ]),
              ),
            ),
        ],
        if (api.payouts != null) PayoutSection(payouts: api.payouts!),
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
          label: Text(tr('Daftarkan bisnis')),
        ),
        const Divider(),
        Card(
          child: ListTile(
            leading: Icon(Icons.workspace_premium_outlined),
            title: Text(tr('Premium — segera hadir')),
            subtitle: Text(
              tr(
                'Diari tanpa batas, rekam kesehatan lengkap, lencana stamboom terverifikasi, statistik. Fitur keamanan, chat, dan peta tetap gratis.',
              ),
            ),
          ),
        ),
        const Divider(),
        const LegalLinks(),
      ],
    ),
  );
}

String ownMerchantStatus(OwnMerchant m) => switch (m.verificationStatus) {
  'pending' => tr('Menunggu verifikasi'),
  'verified' => tr('Terverifikasi'),
  'rejected' => tr('Ditolak'),
  _ => tr('Ditangguhkan'),
};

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
    child: Text(
      tr('Segera hadir'),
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
      Text(tr('Kebijakan'), style: Theme.of(context).textTheme.titleMedium),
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
    title: Text(tr('Konfirmasi dengan harga')),
    content: TextField(
      controller: price,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: tr('Harga (Rp)'),
        errorText: error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Batal')),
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
        child: Text(tr('Konfirmasi')),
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
            Align(
              alignment: Alignment.centerLeft,
              child: Chip(label: Text(tr('Bersponsor'))),
            ),
          Text(merchantCategories[m.category] ?? m.category),
          if (m.description != null) Text(m.description!),
          if (m.addressText != null) Text(tr('Alamat: {0}', [m.addressText])),
          if (m.phone != null) Text(tr('Telepon: {0}', [m.phone])),
          if (m.website != null) Text('Web: ${m.website}'),
          const Divider(),
          Text(
            tr('Minta booking'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TextField(
            controller: service,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: tr('Layanan, mis. vaksin, grooming'),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Waktu: {0}', ['$slot'.substring(0, 16)])),
            trailing: const Icon(Icons.edit_calendar_outlined),
            onTap: pickSlot,
          ),
          TextField(
            controller: note,
            maxLength: 500,
            decoration: InputDecoration(labelText: tr('Catatan (opsional)')),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if (service.text.trim().length < 2) {
                      setState(() => status = tr('Isi layanan'));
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
                        setState(() => status = tr('Permintaan terkirim'));
                      }
                    });
                  },
            child: Text(tr('Kirim permintaan')),
          ),
          Text(
            tr(
              'Bisnis akan mengonfirmasi harga. Pembayaran online belum aktif.',
            ),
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
      setState(() => status = tr('Nama bisnis wajib'));
      return;
    }
    if (v('website') != null && !v('website')!.startsWith('https://')) {
      setState(() => status = tr('Website harus diawali https://'));
      return;
    }
    if (!agreed) {
      setState(() => status = tr('Setujui Ketentuan Merchant'));
      return;
    }
    await run(() async {
      final pos = await widget.locator();
      if (pos.lat == null) {
        setState(() => status = pos.error ?? tr('Lokasi tidak tersedia'));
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
        setState(() => status = tr('Terkirim; menunggu verifikasi'));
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
    appBar: AppBar(title: Text(tr('Daftarkan bisnis'))),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (busy) const LinearProgressIndicator(),
        if (status.isNotEmpty) Text(status),
        field('name', tr('Nama bisnis')),
        DropdownButton<String>(
          isExpanded: true,
          value: category,
          items: merchantCategories.entries
              .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
              .toList(),
          onChanged: (x) => setState(() => category = x!),
        ),
        field('description', tr('Deskripsi'), max: 1000, lines: 3),
        field('phone', tr('Telepon bisnis'), max: 20),
        field('website', 'Website (https://)', max: 200),
        field('address', tr('Alamat bisnis'), max: 300),
        field('city', tr('Kota')),
        Text(
          tr(
            'Lokasi bisnis diambil dari GPS perangkat saat ini dan ditampilkan publik di peta. Daftarkan dari lokasi usaha, bukan dari rumah.',
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: agreed,
          onChanged: (x) => setState(() => agreed = x ?? false),
          title: Text(tr('Saya menyetujui Ketentuan Merchant')),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('read-merchant-terms'),
            onPressed: () => openPolicy(context, 'merchant'),
            child: Text(tr('Baca Ketentuan Merchant')),
          ),
        ),
        FilledButton(
          onPressed: busy ? null : submit,
          child: Text(tr('Kirim untuk verifikasi')),
        ),
      ],
    ),
  );
}

/// Merchant pre-registration form (0.5.2). Saves to merchant_applications,
/// readable only by Kumpaw administrators. Consent per UU PDP is explicit,
/// unticked by default and recorded with [merchantFormConsentVersion].
/// Returned by the form after a successful submit.
typedef SentApplication = ({String id, String businessName});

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
        () => status = tr('Unggah {0} terlebih dahulu.', [
          applicantTypes[applicantType]!.document,
        ]),
      );
      return;
    }
    if (!authorised || !consent) {
      setState(
        () => status = tr(
          'Centang kedua pernyataan di bawah untuk mengirim pendaftaran.',
        ),
      );
      return;
    }
    await run(() async {
      final path = await widget.backend.uploadMerchantDocument(doc);
      final String id;
      try {
        id = await widget.backend.submitMerchantApplication(form, path);
      } catch (_) {
        // Do not leave an unattached identity document behind.
        try {
          await widget.backend.deleteMerchantDocument(path);
        } catch (_) {}
        rethrow;
      }
      if (mounted) {
        Navigator.of(context).pop((id: id, businessName: form.businessName));
      }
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
      appBar: AppBar(title: Text(tr('Daftarkan usaha'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          Text(
            tr(
              'Isi formulir ini agar tim Kumpaw dapat memeriksa usaha Anda dan menghubungi Anda. Gratis dan tanpa pembayaran apa pun. Tanda * wajib diisi.',
            ),
          ),
          const SizedBox(height: 12),
          Text(tr('Tentang usaha'), style: text.titleMedium),
          const SizedBox(height: 6),
          field(
            'business',
            tr('Nama usaha *'),
            hint: tr('mis. Klinik Hewan Sehat'),
          ),
          Text(tr('Kategori layanan * (boleh lebih dari satu)')),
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
            tr('Ceritakan singkat usaha Anda'),
            hint: tr('Layanan, jam buka, hewan yang dilayani'),
            max: 1000,
            lines: 3,
          ),
          field(
            'social',
            tr('Media sosial atau website'),
            hint: tr('@namausaha atau https://…'),
            max: 200,
          ),
          Text(tr('Lokasi'), style: text.titleMedium),
          const SizedBox(height: 6),
          field(
            'city',
            tr('Kota/kabupaten *'),
            hint: tr('mis. Jakarta Selatan'),
            max: 80,
          ),
          field(
            'area',
            tr('Kecamatan / area layanan *'),
            hint: tr('mis. Kebayoran Baru, Cilandak'),
          ),
          field('address', tr('Alamat usaha'), max: 300, lines: 2),
          Text(tr('Kontak'), style: text.titleMedium),
          const SizedBox(height: 6),
          field('contact', tr('Nama penanggung jawab *')),
          field(
            'phone',
            tr('Nomor WhatsApp/telepon *'),
            hint: '0812 3456 7890',
            max: 20,
            keyboard: TextInputType.phone,
          ),
          field(
            'email',
            tr('Email usaha'),
            max: 254,
            keyboard: TextInputType.emailAddress,
          ),
          const SizedBox(height: 6),
          Text(tr('Dokumen identitas *'), style: text.titleMedium),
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
                ? tr('Pilih jenis pendaftar untuk mengunggah dokumen.')
                : tr('Unggah {0} (foto JPG/PNG atau PDF, maks. 5 MB). {1}', [
                    applicantTypes[applicantType]!.document,
                    applicantType == 'individual'
                        ? tr(
                            'Anda boleh menutupi data yang tidak diperlukan, seperti agama dan status perkawinan, asalkan nama dan NIK terbaca.',
                          )
                        : tr(
                            'Cukup halaman yang memuat nama badan usaha, nomor akta, dan pengesahan.',
                          ),
                  ]),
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
                  ? tr('Pilih file {0}', [
                      applicantType == null
                          ? 'dokumen'
                          : applicantTypes[applicantType]!.document,
                    ])
                  : tr('{0} ({1} KB) - ganti', [
                      document!.name,
                      (document!.bytes.length / 1024).ceil(),
                    ]),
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
            title: Text(
              tr(
                'Saya berwenang mewakili usaha ini, dan data yang saya isi benar.',
              ),
            ),
          ),
          CheckboxListTile(
            key: const Key('apply-consent'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: consent,
            onChanged: (v) => setState(() => consent = v ?? false),
            title: Text(
              tr(
                'Saya menyetujui pemrosesan data pada formulir ini, termasuk KTP/akta yang saya unggah, untuk tujuan yang dijelaskan di atas, sesuai Kebijakan Privasi Kumpaw.',
              ),
            ),
          ),
          Wrap(
            children: [
              TextButton(
                onPressed: () => openPolicy(context, 'privacy'),
                child: Text(tr('Baca Kebijakan Privasi')),
              ),
              TextButton(
                onPressed: () => openPolicy(context, 'merchant'),
                child: Text(tr('Baca Ketentuan Merchant')),
              ),
            ],
          ),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                status,
                key: const Key('apply-status'),
                style: const TextStyle(color: KumpawColors.coralDeep),
              ),
            ),
          FilledButton(
            key: const Key('apply-submit'),
            onPressed: busy ? null : submit,
            child: Text(tr('Kirim pendaftaran')),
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
            tr('Pemberitahuan pelindungan data pribadi'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              '• Pengendali data: PT Qode Tech Indonesia (Kumpaw).\n• Data: isi formulir ini (nama usaha, kategori, lokasi, nama penanggung jawab, WhatsApp/telepon, email, akun media sosial), salinan KTP (perorangan) atau akta pendirian (badan usaha), beserta akun Kumpaw Anda.\n• Tujuan: memverifikasi identitas pemilik atau badan usaha dan menghubungi Anda tentang kemitraan merchant Kumpaw. Tidak untuk iklan pihak lain dan tidak dijual.\n• Akses: hanya tim admin Kumpaw. KTP/akta disimpan di penyimpanan privat yang tidak dapat dibuka pengguna lain. Data tidak ditampilkan ke publik; profil merchant baru tampil setelah Anda menyetujuinya.\n• Masa simpan: paling lama 12 bulan sejak pembaruan terakhir, atau sampai Anda menarik pendaftaran (KTP/akta ikut dihapus).\n• Hak Anda (UU No. 27 Tahun 2022 tentang Pelindungan Data Pribadi): Anda dapat menarik persetujuan dan menghapus pendaftaran kapan saja di "Pendaftaran usaha saya", atau menghubungi Kami melalui kontak di Kebijakan Privasi.',
            ),
          ),
        ],
      ),
    ),
  );
}
