// Monthly plan for businesses (migration 034).
//
// Store rules: the plan is sold on the web only. The mobile apps never show a
// price, a bill or a hint to pay elsewhere (App Store 3.1.1/3.1.3, Google Play
// Payments policy), so everything about buying sits behind [sellsPlans].
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/language.dart';
import '../services/commerce.dart' show rupiah;
import '../services/merchant_inbox.dart' show whatsAppUri;
import '../services/subscription.dart';
import '../theme.dart';
import 'invite.dart' show UrlOpener, openExternal;
import 'legal_screens.dart' show openPolicy;
import 'social_screens.dart' show BusyMixin;

const sellsPlans = kIsWeb;

/// On the web the payment page replaces Kumpaw in the same tab: browsers block
/// a new tab that opens after waiting for the server.
Future<bool> openPaymentPage(Uri uri) =>
    launchUrl(uri, webOnlyWindowName: '_self');

String shortDate(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}/${two(l.month)}/${l.year}';
}

String planLabel(BusinessPlan p) => switch (p.plan) {
  'trial' => tr('Pro, masa gratis sampai {0}', [shortDate(p.until!)]),
  'pro' => tr('Pro sampai {0}', [shortDate(p.until!)]),
  _ => tr('Paket Dasar'),
};

/// Owner's businesses with their plan (web) and promos (Pro only). Empty when
/// the account has no verified business.
class SubscriptionSection extends StatefulWidget {
  final SubscriptionBackend subscriptions;
  final bool sell;
  const SubscriptionSection({
    super.key,
    required this.subscriptions,
    this.sell = sellsPlans,
  });
  @override
  State<SubscriptionSection> createState() => _SubscriptionSectionState();
}

class _SubscriptionSectionState extends State<SubscriptionSection> {
  PlanOverview data = const PlanOverview();

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final d = await widget.subscriptions.mine();
      if (mounted) setState(() => data = d);
    } catch (_) {
      // Offline or an older server: the section stays as it was.
    }
  }

  Future<void> open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final b in data.businesses)
        if (widget.sell || b.isPro) b,
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(
          widget.sell ? tr('Paket usaha saya') : tr('Promo usaha saya'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final b in shown)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(b.name, style: Theme.of(context).textTheme.titleSmall),
                  if (widget.sell) Text(planLabel(b)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (widget.sell)
                        FilledButton(
                          key: ValueKey('plan-${b.merchantId}'),
                          onPressed: () => open(
                            ProPlanScreen(
                              subscriptions: widget.subscriptions,
                              merchantId: b.merchantId,
                            ),
                          ),
                          child: Text(
                            b.bill != null
                                ? tr('Lihat tagihan')
                                : b.isPro
                                ? tr('Lihat paket')
                                : tr('Pilih Pro'),
                          ),
                        ),
                      if (b.isPro)
                        OutlinedButton(
                          key: ValueKey('promos-${b.merchantId}'),
                          onPressed: () => open(
                            PromoScreen(
                              subscriptions: widget.subscriptions,
                              merchantId: b.merchantId,
                              businessName: b.name,
                            ),
                          ),
                          child: Text(tr('Kelola promo')),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class ProPlanScreen extends StatefulWidget {
  final SubscriptionBackend subscriptions;
  final String merchantId;
  final UrlOpener openPage;
  const ProPlanScreen({
    super.key,
    required this.subscriptions,
    required this.merchantId,
    this.openPage = openPaymentPage,
  });
  @override
  State<ProPlanScreen> createState() => _ProPlanScreenState();
}

class _ProPlanScreenState extends State<ProPlanScreen> with BusyMixin {
  PlanOverview? data;
  int months = 1;
  final sender = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => run(() async {
        await load();
        final p = current?.bill;
        // Back from DOKU's page.
        if (p != null && p.onlinePending) await check(p, quiet: true);
      }),
    );
  }

  @override
  void dispose() {
    sender.dispose();
    super.dispose();
  }

  BusinessPlan? get current => data?.businesses
      .where((x) => x.merchantId == widget.merchantId)
      .firstOrNull;

  Future<void> load() async {
    final d = await widget.subscriptions.mine();
    if (mounted) setState(() => data = d);
  }

  Future<void> check(ProBill p, {bool quiet = false}) async {
    final paid = await widget.subscriptions.checkOnline(p.id);
    await load();
    if (!mounted || (quiet && !paid)) return;
    setState(
      () => status = paid || current?.bill == null
          ? tr('Pembayaran diterima. Pro sudah aktif.')
          : tr(
              'Pembayaran belum tercatat. Bila Anda baru saja membayar, tunggu sekitar satu menit lalu cek lagi.',
            ),
    );
  }

  Future<void> act(Future<void> Function() f) => run(() async {
    setState(() => status = '');
    await f();
    await load();
  });

  Future<void> copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) setState(() => status = tr('Disalin: {0}', [value]));
  }

  Widget copyRow(String label, String shown, [String? value]) => ListTile(
    contentPadding: EdgeInsets.zero,
    dense: true,
    title: Text(label),
    subtitle: Text(shown, style: Theme.of(context).textTheme.titleMedium),
    trailing: IconButton(
      tooltip: tr('Salin'),
      onPressed: () => copy(value ?? shown),
      icon: const Icon(Icons.copy_rounded),
    ),
  );

  Widget planCard(
    String title,
    String price,
    List<String> items,
    Color color,
  ) => Card(
    color: color,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          Text(price),
          const SizedBox(height: 6),
          for (final i in items)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.check_rounded, size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text(i)),
              ],
            ),
        ],
      ),
    ),
  );

  List<Widget> order(PlanOverview d, BusinessPlan b) => [
    Text(tr('Perpanjang Pro'), style: Theme.of(context).textTheme.titleMedium),
    const SizedBox(height: 6),
    if (d.account == null && !d.online)
      Text(
        tr('Pembayaran untuk memperpanjang belum dibuka.'),
        key: const Key('plan-closed'),
      )
    else ...[
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final m in proMonthChoices)
            ChoiceChip(
              key: ValueKey('months-$m'),
              label: Text(tr('{0} bulan', [m])),
              selected: months == m,
              onSelected: (_) => setState(() => months = m),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        tr('Total {0}. Tidak diperpanjang otomatis.', [
          rupiah(d.priceIdr * months),
        ]),
        key: const Key('plan-total'),
      ),
      const SizedBox(height: 8),
      FilledButton(
        key: const Key('plan-order'),
        onPressed: busy
            ? null
            : () => act(
                () => widget.subscriptions.createBill(b.merchantId, months),
              ),
        child: Text(tr('Buat tagihan')),
      ),
    ],
  ];

  List<Widget> bill(PlanOverview d, ProBill p) {
    final a = d.account;
    if (p.reported) {
      return [
        Text(
          tr(
            'Terima kasih. Tim Kumpaw sedang mencocokkan transfer {0} dengan kode {1}. Pro aktif setelah dikonfirmasi.',
            [rupiah(p.amountIdr), p.reference],
          ),
          key: const Key('bill-reported'),
        ),
      ];
    }
    return [
      Text(
        tr('Tagihan Pro {0} bulan', [p.months]),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (p.note != null)
        Text(
          tr('Catatan Kumpaw: {0}', [p.note]),
          style: const TextStyle(color: KumpawColors.coralDeep),
        ),
      if (d.online) ...[
        Text(
          tr(
            '{0} dibayar lewat halaman DOKU, misalnya QRIS atau virtual account. Penerima: {1}. Pro aktif otomatis setelah pembayaran masuk.',
            [rupiah(p.amountIdr), sellerName],
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('bill-online'),
          onPressed: busy
              ? null
              : () => act(
                  () async => widget.openPage(
                    await widget.subscriptions.payOnline(p.id),
                  ),
                ),
          child: Text(tr('Bayar online')),
        ),
        if (p.onlinePending)
          OutlinedButton(
            key: const Key('bill-check'),
            onPressed: busy ? null : () => run(() => check(p)),
            child: Text(tr('Cek pembayaran')),
          ),
      ],
      if (a != null) ...transfer(p, a, d.online),
      TextButton(
        key: const Key('bill-cancel'),
        onPressed: busy
            ? null
            : () => act(() => widget.subscriptions.cancelBill(p.id)),
        child: Text(tr('Batalkan tagihan')),
      ),
    ];
  }

  List<Widget> transfer(ProBill p, BankAccount a, bool alternative) => [
    if (alternative) ...[
      const SizedBox(height: 16),
      Text(
        tr('Atau transfer bank'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
    ],
    copyRow(a.bankName, a.accountNumber),
    Text(tr('Atas nama {0}', [a.holderName])),
    copyRow(tr('Jumlah transfer'), rupiah(p.amountIdr), '${p.amountIdr}'),
    copyRow(tr('Kode untuk berita transfer'), p.reference),
    const SizedBox(height: 8),
    TextField(
      key: const Key('bill-sender'),
      controller: sender,
      maxLength: 100,
      decoration: InputDecoration(
        labelText: tr('Nama pemilik rekening pengirim'),
        counterText: '',
      ),
    ),
    const SizedBox(height: 8),
    FilledButton(
      key: const Key('bill-report'),
      onPressed: busy
          ? null
          : () {
              if (sender.text.trim().length < 2) {
                setState(() => status = tr('Isi nama pengirim transfer.'));
                return;
              }
              act(
                () => widget.subscriptions.reportTransfer(
                  p.id,
                  sender.text.trim(),
                ),
              );
            },
      child: Text(tr('Saya sudah transfer')),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final d = data;
    final b = current;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Paket usaha'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(status, key: const Key('plan-status')),
              ),
            if (d != null && b != null) ...[
              Text(b.name, style: Theme.of(context).textTheme.titleLarge),
              Text(planLabel(b), key: const Key('plan-current')),
              const SizedBox(height: 12),
              if (b.bill == null) ...order(d, b) else ...bill(d, b.bill!),
              const SizedBox(height: 16),
              planCard('Pro', tr('{0} per bulan', [rupiah(d.priceIdr)]), [
                tr('Tampil paling atas di daftar, dengan label "Bersponsor"'),
                tr('Promo untuk pengguna di sekitar usaha Anda'),
                tr('Menerima booking dari pengguna Kumpaw'),
                tr('Semua isi paket Dasar'),
              ], KumpawColors.butter),
              planCard(tr('Dasar'), tr('Gratis'), [
                tr('Tampil di peta dan di daftar kategori'),
                tr('Tombol telepon dan rute'),
              ], KumpawColors.cream),
              const SizedBox(height: 8),
              Text(
                tr(
                  'Usaha baru mendapat Pro gratis {0} bulan. Setelah Pro berakhir, usaha Anda kembali ke Dasar dan tetap tampil di peta. Pelanggan membayar langsung kepada Anda; Kumpaw tidak mengambil komisi.',
                  [d.trialMonths],
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => openPolicy(context, 'merchant'),
                  child: Text(tr('Baca Ketentuan Merchant')),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class PromoScreen extends StatefulWidget {
  final SubscriptionBackend subscriptions;
  final String merchantId, businessName;
  const PromoScreen({
    super.key,
    required this.subscriptions,
    required this.merchantId,
    required this.businessName,
  });
  @override
  State<PromoScreen> createState() => _PromoScreenState();
}

class _PromoScreenState extends State<PromoScreen> with BusyMixin {
  final title = TextEditingController(), body = TextEditingController();
  double radius = 3;
  int days = 7;
  List<OwnPromo>? rows;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final r = await widget.subscriptions.promos(widget.merchantId);
    if (mounted) setState(() => rows = r);
  }

  Future<void> send() async {
    if (title.text.trim().length < 3) {
      setState(() => status = tr('Isi judul promo.'));
      return;
    }
    await run(() async {
      await widget.subscriptions.createPromo(
        widget.merchantId,
        title: title.text.trim(),
        body: body.text.trim(),
        radiusKm: radius,
        days: days,
      );
      title.clear();
      body.clear();
      await load();
      if (mounted) setState(() => status = tr('Promo ditayangkan.'));
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Promo {0}', [widget.businessName]))),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty) Text(status, key: const Key('promo-status')),
          for (final p in rows ?? const <OwnPromo>[])
            Card(
              child: ListTile(
                title: Text(p.title),
                subtitle: Text(
                  tr('Radius {0} km, sampai {1}', [
                    p.radiusKm.round(),
                    shortDate(p.endsAt),
                  ]),
                ),
                trailing: IconButton(
                  key: ValueKey('end-promo-${p.id}'),
                  tooltip: tr('Hentikan promo'),
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          await widget.subscriptions.endPromo(p.id);
                          await load();
                        }),
                  icon: const Icon(Icons.stop_circle_outlined),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            tr('Promo baru'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TextField(
            key: const Key('promo-title'),
            controller: title,
            maxLength: 80,
            decoration: InputDecoration(labelText: tr('Judul promo')),
          ),
          TextField(
            key: const Key('promo-body'),
            controller: body,
            maxLength: 500,
            maxLines: 3,
            decoration: InputDecoration(labelText: tr('Isi dan syarat promo')),
          ),
          Text(tr('Radius {0} km dari usaha', [radius.round()])),
          Slider(
            min: 1,
            max: 10,
            divisions: 9,
            value: radius,
            onChanged: (v) => setState(() => radius = v),
          ),
          Text(tr('Tayang {0} hari', [days])),
          Slider(
            min: 1,
            max: 31,
            divisions: 30,
            value: days.toDouble(),
            onChanged: (v) => setState(() => days = v.round()),
          ),
          Text(
            tr(
              'Promo hanya dilihat pengguna yang menyetujui promo dan sedang membagikan area. Anda tidak melihat siapa mereka. Maksimal 3 promo sekaligus.',
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('promo-send'),
            onPressed: busy ? null : send,
            child: Text(tr('Tayangkan promo')),
          ),
        ],
      ),
    ),
  );
}

/// Card in the Layanan tab, shown only to administrators.
class AdminProCard extends StatefulWidget {
  final SubscriptionBackend subscriptions;
  const AdminProCard({super.key, required this.subscriptions});
  @override
  State<AdminProCard> createState() => _AdminProCardState();
}

class _AdminProCardState extends State<AdminProCard> {
  AdminProOverview? data;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final d = await widget.subscriptions.adminOverview();
      if (mounted) setState(() => data = d);
    } catch (_) {
      // Not an administrator, offline or an older server: stays hidden.
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    if (d == null) return const SizedBox.shrink();
    final n =
        d.payments.where((p) => p.status == 'reported').length +
        d.onlineReview.length;
    return Card(
      key: const Key('admin-pro-card'),
      child: ListTile(
        leading: Badge(
          isLabelVisible: n > 0,
          label: Text('$n'),
          child: const Icon(Icons.receipt_long_rounded),
        ),
        title: Text(tr('Langganan merchant')),
        subtitle: Text(
          n > 0
              ? tr('{0} pembayaran menunggu Anda', [n])
              : d.account == null && d.onlineMode != 3
              ? tr('Isi rekening Kumpaw agar merchant bisa membayar')
              : tr('Tidak ada pembayaran yang menunggu'),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  AdminProScreen(subscriptions: widget.subscriptions),
            ),
          );
          await load();
        },
      ),
    );
  }
}

class AdminProScreen extends StatefulWidget {
  final SubscriptionBackend subscriptions;
  final UrlOpener open, openPage;
  const AdminProScreen({
    super.key,
    required this.subscriptions,
    this.open = openExternal,
    this.openPage = openPaymentPage,
  });
  @override
  State<AdminProScreen> createState() => _AdminProScreenState();
}

class _AdminProScreenState extends State<AdminProScreen> with BusyMixin {
  AdminProOverview data = const AdminProOverview();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
    final d = await widget.subscriptions.adminOverview();
    if (d != null && mounted) setState(() => data = d);
  }

  Future<void> editAccount() async {
    final a = await showDialog<BankAccount>(
      context: context,
      builder: (_) => _AccountDialog(initial: data.account),
    );
    if (a == null) return;
    await run(() async {
      await widget.subscriptions.adminSetAccount(a);
      await load();
      if (mounted) setState(() => status = tr('Rekening tersimpan.'));
    });
  }

  Future<void> testOnline() => run(() async {
    setState(() => status = '');
    await widget.openPage(await widget.subscriptions.payOnline(null));
    await load();
  });

  Future<void> checkTest() => run(() async {
    final paid = await widget.subscriptions.checkOnline(null);
    await load();
    if (!mounted) return;
    setState(
      () => status = paid || data.lastTest == 'paid'
          ? tr('Pembayaran uji berhasil dan tercatat.')
          : tr('Pembayaran uji belum tercatat di DOKU.'),
    );
  });

  Widget onlineCard() => Card(
    key: const Key('online-card'),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Pembayaran online DOKU'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text(switch (data.onlineMode) {
            1 => tr(
              'Mode uji: tidak ada uang sungguhan dan merchant belum melihatnya.',
            ),
            2 => tr(
              'Uji dengan uang sungguhan: hanya admin, merchant belum melihatnya.',
            ),
            3 => tr('Aktif: merchant dapat membayar tagihan lewat DOKU.'),
            _ => tr('Belum aktif.'),
          }),
          if (data.lastTest != null)
            Text(switch (data.lastTest) {
              'paid' => tr('Uji terakhir: berhasil dan tercatat.'),
              'review' => tr('Uji terakhir: perlu diperiksa.'),
              _ => tr('Uji terakhir: menunggu pembayaran.'),
            }, key: const Key('online-last-test')),
          if (data.onlineMode > 0) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  key: const Key('online-test'),
                  onPressed: busy ? null : testOnline,
                  child: Text(
                    data.onlineMode == 1
                        ? tr('Uji pembayaran {0}', [rupiah(10000)])
                        : tr('Uji dengan uang sungguhan {0}', [rupiah(10000)]),
                  ),
                ),
                if (data.lastTest == 'pending')
                  OutlinedButton(
                    key: const Key('online-check'),
                    onPressed: busy ? null : checkTest,
                    child: Text(tr('Cek hasil uji')),
                  ),
              ],
            ),
          ],
          for (final r in data.onlineReview)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tr('Perlu diperiksa: {0}, {1}, kode {2}. {3}', [
                  r.businessName ?? '-',
                  rupiah(r.amountIdr),
                  r.invoice,
                  r.note ?? '',
                ]),
                style: const TextStyle(color: KumpawColors.coralDeep),
              ),
            ),
        ],
      ),
    ),
  );

  Future<void> review(AdminProPayment p, bool received) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(received ? tr('Uang sudah masuk?') : tr('Belum masuk?')),
        content: Text(
          received
              ? tr(
                  'Pastikan {0} dengan kode {1} terlihat di mutasi rekening. Pro untuk "{2}" langsung aktif {3} bulan dan tidak bisa dibatalkan dari sini.',
                  [rupiah(p.amountIdr), p.reference, p.businessName, p.months],
                )
              : tr(
                  '"{0}" akan melihat bahwa transfernya belum ditemukan dan dapat melapor lagi.',
                  [p.businessName],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            key: const Key('review-yes'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(received ? tr('Ya, aktifkan') : tr('Ya, kabari')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await widget.subscriptions.adminReview(p.id, received);
      await load();
      if (mounted) {
        setState(
          () => status = received
              ? tr('Pro untuk {0} sudah aktif.', [p.businessName])
              : tr('Merchant melihat bahwa transfernya belum ditemukan.'),
        );
      }
    });
  }

  Widget payment(AdminProPayment p) => Card(
    key: ValueKey('admin-pay-${p.id}'),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p.businessName, style: Theme.of(context).textTheme.titleSmall),
          Text(
            '${rupiah(p.amountIdr)} • ${tr('{0} bulan', [p.months])} • ${p.reference}',
          ),
          if (p.senderName != null) Text(tr('Pengirim: {0}', [p.senderName])),
          Text(switch (p.status) {
            'reported' => tr('Menunggu konfirmasi Anda'),
            'awaiting' => tr('Belum dibayar'),
            _ when p.online => tr('Lunas lewat DOKU, Pro sampai {0}', [
              p.periodEnd == null ? '-' : shortDate(p.periodEnd!),
            ]),
            _ => tr('Lunas, Pro sampai {0}', [
              p.periodEnd == null ? '-' : shortDate(p.periodEnd!),
            ]),
          }),
          if (p.status != 'confirmed') ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  key: ValueKey('received-${p.id}'),
                  onPressed: busy ? null : () => review(p, true),
                  child: Text(tr('Uang sudah masuk')),
                ),
                if (p.status == 'reported')
                  OutlinedButton(
                    key: ValueKey('missing-${p.id}'),
                    onPressed: busy ? null : () => review(p, false),
                    child: Text(tr('Belum masuk')),
                  ),
              ],
            ),
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final a = data.account;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Langganan merchant'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(status, key: const Key('admin-pro-status')),
              ),
            Card(
              color: KumpawColors.butter,
              child: ListTile(
                title: Text(tr('Rekening Kumpaw untuk menerima langganan')),
                subtitle: Text(
                  a == null
                      ? data.onlineMode == 3
                            ? tr('Belum diisi. Merchant membayar lewat DOKU.')
                            : tr('Belum diisi. Merchant belum bisa membayar.')
                      : '${a.bankName} ${a.accountNumber}\n${a.holderName}',
                ),
                trailing: IconButton(
                  key: const Key('edit-account'),
                  tooltip: tr('Ubah rekening'),
                  onPressed: busy ? null : editAccount,
                  icon: const Icon(Icons.edit_outlined),
                ),
              ),
            ),
            onlineCard(),
            const SizedBox(height: 12),
            Text(tr('Tagihan'), style: text.titleMedium),
            if (data.payments.isEmpty) Text(tr('Belum ada tagihan.')),
            ...data.payments.map(payment),
            const SizedBox(height: 12),
            Text(tr('Paket setiap usaha'), style: text.titleMedium),
            if (data.businesses.isEmpty)
              Text(tr('Belum ada usaha terverifikasi.')),
            for (final b in data.businesses)
              Card(
                child: ListTile(
                  title: Text(b.name),
                  subtitle: Text(planLabel(b)),
                  trailing: b.phone == null
                      ? null
                      : IconButton(
                          tooltip: 'WhatsApp',
                          onPressed: () => widget.open(
                            whatsAppUri(
                              b.phone!,
                              tr(
                                'Halo, saya dari tim Kumpaw. Status paket {0} di Kumpaw: {1}. Paket dapat dilihat dan diperpanjang di kumpaw.id, tab Layanan.',
                                [b.name, planLabel(b)],
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.chat_rounded),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AccountDialog extends StatefulWidget {
  final BankAccount? initial;
  const _AccountDialog({this.initial});
  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  late final bank = TextEditingController(text: widget.initial?.bankName);
  late final number = TextEditingController(
    text: widget.initial?.accountNumber,
  );
  late final holder = TextEditingController(text: widget.initial?.holderName);
  String? error;

  @override
  void dispose() {
    bank.dispose();
    number.dispose();
    holder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Rekening Kumpaw')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr(
              'Rekening ini ditampilkan kepada merchant yang membayar langganan. Gunakan rekening perusahaan, bukan rekening pribadi.',
            ),
          ),
          TextField(
            key: const Key('account-bank'),
            controller: bank,
            decoration: InputDecoration(labelText: tr('Nama bank')),
          ),
          TextField(
            key: const Key('account-number'),
            controller: number,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('Nomor rekening')),
          ),
          TextField(
            key: const Key('account-holder'),
            controller: holder,
            decoration: InputDecoration(
              labelText: tr('Nama pemilik rekening'),
              errorText: error,
              errorMaxLines: 3,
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
        key: const Key('account-save'),
        onPressed: () {
          final a = BankAccount(
            bank.text.trim(),
            number.text.trim(),
            holder.text.trim(),
          );
          final e = a.validate();
          if (e != null) {
            setState(() => error = e);
            return;
          }
          Navigator.pop(context, a);
        },
        child: Text(tr('Simpan')),
      ),
    ],
  );
}
