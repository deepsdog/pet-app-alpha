// Kumpaw Premium: Rp29.000 a month or Rp290.000 a year; new subscribers
// pay Rp9.000 for each of the first 3 months or Rp230.000 for the first year
// (Pak D 2026-12-28). The crossed-out prices were never charged before, so they
// are called normal prices, not old ones.
//
// Buying happens only in the Android and iPhone apps, through their stores,
// and only while the sales switch of that store is on. The iPhone app shows
// nothing about Premium before that (App Store 2.1) and never mentions another
// way to pay (3.1.1).
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/language.dart';
import '../services/member_discounts.dart';
import '../services/premium.dart';
import '../theme.dart';
import 'legal_screens.dart' show openPolicy;
import 'member_discount_screens.dart' show MemberOffersScreen;
import 'services_screens.dart' show ComingSoonChip;
import 'subscription_screens.dart' show shortDate;

class PremiumScreen extends StatefulWidget {
  final PremiumService premium;
  final MemberDiscountBackend? discounts;
  const PremiumScreen({super.key, required this.premium, this.discounts});
  @override
  State<PremiumScreen> createState() => _PremiumScreenState();
}

class _PremiumScreenState extends State<PremiumScreen> {
  PremiumPlan? chosen;

  /// Until the user chooses: the plan with the introductory price, or the
  /// yearly one when there is none.
  PremiumPlan get plan =>
      chosen ??
      (price(PremiumPlan.monthly).intro != null
          ? PremiumPlan.monthly
          : PremiumPlan.yearly);
  int offers = 0;
  PremiumService get p => widget.premium;

  @override
  void initState() {
    super.initState();
    p.message = '';
    p.retry();
    loadOffers();
  }

  Future<void> loadOffers() async {
    try {
      final d = await widget.discounts?.forMe();
      if (d == null || !mounted) return;
      setState(() => offers = d.premium ? d.offers.length : d.count);
    } catch (_) {
      // The page also works without the number of discounts.
    }
  }

  PlanPrice price(PremiumPlan x) => p.storePrices[x] ?? p.info.price(x);

  /// What is paid now.
  String now(PremiumPlan x) => price(x).intro ?? price(x).normal;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Kumpaw Premium')),
    body: SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: p,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            header(context),
            const SizedBox(height: 16),
            ...benefits(context),
            const SizedBox(height: 16),
            if (p.info.premium) ...active(context) else ...offer(context),
            if (p.message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  p.message,
                  key: const Key('premium-message'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget header(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: KumpawColors.butter,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      children: [
        const Icon(
          Icons.workspace_premium_rounded,
          size: 48,
          color: KumpawColors.coralDeep,
        ),
        const SizedBox(height: 8),
        Text(
          tr('Dukung Kumpaw, dukung komunitas pet Indonesia'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          tr(
            'Langganan Anda membantu Kumpaw terus dikembangkan dan komunitas hewan peliharaan di Indonesia terus tumbuh.',
          ),
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );

  List<Widget> benefits(BuildContext context) => [
    Text(
      tr('Yang Anda dapatkan'),
      style: Theme.of(context).textTheme.titleMedium,
    ),
    for (final (icon, title, text) in [
      (
        Icons.local_offer_outlined,
        tr('Diskon di usaha mitra'),
        offers > 0
            ? tr('{0} diskon tersedia saat ini.', [offers])
            : tr('Diskon tampil di sini begitu usaha mitra menawarkannya.'),
      ),
      (
        Icons.groups_outlined,
        tr('Buat komunitas kapan saja'),
        tr('Tanpa syarat jumlah teman.'),
      ),
    ])
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon, color: KumpawColors.coralDeep),
        title: Text(title),
        subtitle: Text(text),
      ),
    Text(
      tr('Chat, peta, dan fitur keamanan tetap gratis untuk semua orang.'),
      style: const TextStyle(color: KumpawColors.inkSoft),
    ),
  ];

  List<Widget> offer(BuildContext context) => [
    monthlyTile(),
    const SizedBox(height: 10),
    yearlyTile(),
    const SizedBox(height: 16),
    FilledButton(
      key: const Key('buy-premium'),
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      onPressed: p.salesOpen && p.storePrices[plan] != null && !p.busy
          ? () => p.buy(plan)
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            plan == PremiumPlan.yearly
                ? price(plan).intro != null
                      ? tr('Mulai Premium, {0} tahun pertama', [now(plan)])
                      : tr('Mulai Premium, {0} per tahun', [now(plan)])
                : tr('Mulai Premium, {0} per bulan', [now(plan)]),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            tr(
              'Dukungan Anda membantu Kumpaw terus berkembang dan memajukan komunitas pet di Indonesia',
            ),
            key: const Key('premium-support'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
    const SizedBox(height: 10),
    if (price(plan).intro != null)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          plan == PremiumPlan.yearly
              ? tr(
                  '{0} untuk tahun pertama, lalu {1} per tahun sampai Anda berhenti.',
                  [price(plan).intro!, price(plan).normal],
                )
              : tr(
                  '{0} per bulan selama {1} bulan pertama, lalu {2} per bulan sampai Anda berhenti.',
                  [
                    price(plan).intro!,
                    price(plan).introPeriods,
                    price(plan).normal,
                  ],
                ),
          key: const Key('premium-intro'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    if (p.busy) const LinearProgressIndicator(),
    if (p.salesOpen) ...[
      if (p.storePrices.isEmpty)
        Text(
          tr('Harga dari toko aplikasi belum dapat dimuat. Coba lagi nanti.'),
          textAlign: TextAlign.center,
        ),
      Text(
        p.store!.provider == 'app_store'
            ? tr(
                'Dibayar lewat akun App Store Anda. Diperpanjang otomatis dengan harga normal sampai Anda membatalkannya, paling lambat 24 jam sebelum masa berlaku habis, di pengaturan langganan App Store.',
              )
            : tr(
                'Dibayar lewat akun Google Play Anda. Diperpanjang otomatis dengan harga normal sampai Anda membatalkannya di menu Langganan Google Play.',
              ),
        key: const Key('premium-renewal'),
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13, color: KumpawColors.inkSoft),
      ),
      TextButton(
        key: const Key('restore-premium'),
        onPressed: p.busy ? null : p.restore,
        child: Text(tr('Pulihkan pembelian')),
      ),
      Wrap(
        alignment: WrapAlignment.center,
        children: [
          TextButton(
            onPressed: () => openPolicy(context, 'terms'),
            child: Text(tr('Syarat & Ketentuan')),
          ),
          TextButton(
            onPressed: () => openPolicy(context, 'privacy'),
            child: Text(tr('Kebijakan Privasi')),
          ),
        ],
      ),
    ] else if (p.store == null && (p.info.salesAndroid || p.info.salesIos))
      Text(
        tr('Premium dapat dibeli di aplikasi Kumpaw di HP Anda.'),
        key: const Key('premium-in-app'),
        textAlign: TextAlign.center,
      )
    else
      const Center(child: ComingSoonChip()),
  ];

  Widget monthlyTile() {
    final m = price(PremiumPlan.monthly), intro = m.intro != null;
    return planTile(
      PremiumPlan.monthly,
      tr('Bulanan'),
      tr('{0} per bulan', [now(PremiumPlan.monthly)]),
      intro
          ? tr(
              '{0} bulan pertama. Setelah itu harga normal {1} per bulan. Bisa berhenti kapan saja.',
              [m.introPeriods, m.normal],
            )
          : tr('Bisa berhenti kapan saja'),
      crossed: intro ? m.normal : null,
      badge: intro ? tr('Harga perkenalan') : null,
    );
  }

  Widget yearlyTile() {
    final y = price(PremiumPlan.yearly), intro = y.intro != null;
    return planTile(
      PremiumPlan.yearly,
      tr('Tahunan'),
      tr('{0} per tahun', [now(PremiumPlan.yearly)]),
      intro
          ? tr(
              'Harga perkenalan tahun pertama. Setelah itu harga normal {0} per tahun.',
              [y.normal],
            )
          : tr('Bayar 10 bulan harga normal untuk 12 bulan'),
      crossed: intro ? y.normal : null,
      badge: tr('Gratis 2 bulan'),
    );
  }

  Widget planTile(
    PremiumPlan x,
    String title,
    String cost,
    String note, {
    String? badge,
    String? crossed,
  }) {
    final on = plan == x;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        key: ValueKey('plan-${x.name}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() => chosen = x),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: on ? KumpawColors.butter : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: on ? KumpawColors.coral : KumpawColors.line,
              width: 2,
            ),
          ),
          child: Row(
            children: [
              Icon(
                on ? Icons.radio_button_checked : Icons.radio_button_off,
                color: KumpawColors.coralDeep,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (badge != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: KumpawColors.coralDeep,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              badge,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (crossed != null)
                          Text(
                            crossed,
                            key: ValueKey('crossed-${x.name}'),
                            semanticsLabel: tr('Harga normal {0}', [crossed]),
                            style: const TextStyle(
                              color: KumpawColors.inkSoft,
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                        Text(
                          cost,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                    Text(
                      note,
                      style: const TextStyle(color: KumpawColors.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> active(BuildContext context) {
    final i = p.info;
    final manage = switch (i.provider) {
      'app_store' => Uri.parse('https://apps.apple.com/account/subscriptions'),
      'play_store' => Uri.https(
        'play.google.com',
        '/store/account/subscriptions',
        {'sku': ?i.productId, 'package': 'com.qodetech.kumpaw'},
      ),
      _ => null,
    };
    return [
      Card(
        color: KumpawColors.butter,
        child: ListTile(
          key: const Key('premium-active'),
          leading: const Icon(Icons.verified_rounded),
          title: Text(tr('Premium Anda aktif')),
          subtitle: i.until == null
              ? null
              : Text(
                  i.autoRenew
                      ? tr('Diperpanjang otomatis pada {0}', [
                          shortDate(i.until!),
                        ])
                      : tr('Berlaku sampai {0}', [shortDate(i.until!)]),
                ),
        ),
      ),
      if (widget.discounts != null)
        FilledButton(
          key: const Key('open-member-discounts'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => MemberOffersScreen(discounts: widget.discounts!),
            ),
          ),
          child: Text(tr('Lihat diskon saya')),
        ),
      if (manage != null)
        TextButton(
          key: const Key('manage-premium'),
          onPressed: () =>
              launchUrl(manage, mode: LaunchMode.externalApplication),
          child: Text(tr('Kelola atau batalkan langganan')),
        ),
    ];
  }
}
