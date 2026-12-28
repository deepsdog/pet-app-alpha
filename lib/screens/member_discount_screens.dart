// Discounts from merchants for Premium users (migration 037).
//
// The Premium page itself is in premium_screen.dart.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/language.dart';
import '../services/commerce.dart' show rupiah;
import '../services/member_discounts.dart';
import '../services/premium.dart';
import '../theme.dart';
import 'legal_screens.dart' show openPolicy;
import 'services_screens.dart' show ComingSoonChip;
import 'social_screens.dart' show BusyMixin;
import 'premium_screen.dart';
import 'subscription_screens.dart' show shortDate;

String clock(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.hour)}.${two(l.minute)}';
}

/// Conditions of an offer, one per line.
List<String> offerConditions(MemberOffer o) => [
  tr('Berlaku untuk: {0}', [o.appliesTo]),
  if (o.minSpendIdr != null)
    tr('Minimal belanja {0}', [rupiah(o.minSpendIdr!)]),
  memberOfferUsageLabels[o.usage] ?? o.usage,
  tr('Sampai {0}', [shortDate(o.endsAt)]),
  if (o.terms != null) o.terms!,
];

/// Premium card of the Layanan tab; opens the Premium page.
class PremiumCard extends StatefulWidget {
  final MemberDiscountBackend? discounts;
  final PremiumService? premium;

  /// iOS: nothing for users without Premium until it can be bought there.
  final bool hideWithoutPremium;
  const PremiumCard({
    super.key,
    required this.discounts,
    this.premium,
    this.hideWithoutPremium = false,
  });
  @override
  State<PremiumCard> createState() => _PremiumCardState();
}

class _PremiumCardState extends State<PremiumCard> {
  MemberOffers data = const MemberOffers();

  @override
  void initState() {
    super.initState();
    widget.premium?.addListener(changed);
    widget.premium?.start();
    load();
  }

  @override
  void dispose() {
    widget.premium?.removeListener(changed);
    super.dispose();
  }

  void changed() {
    if (!mounted) return;
    setState(() {});
    // Premium started or ended since the discounts were read.
    if (widget.premium!.loaded &&
        widget.premium!.info.premium != data.premium) {
      load();
    }
  }

  Future<void> load() async {
    try {
      final d = await widget.discounts?.forMe();
      if (d != null && mounted) setState(() => data = d);
    } catch (_) {
      // Offline or an older server: the plain card stays.
    }
  }

  Future<void> open(Widget page) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.premium;
    if (data.premium) {
      return Card(
        color: KumpawColors.butter,
        child: Column(
          children: [
            ListTile(
              key: const Key('member-discounts'),
              leading: const Icon(Icons.local_offer_outlined),
              title: Text(tr('Diskon Premium')),
              subtitle: Text(
                data.offers.isEmpty
                    ? tr('Belum ada diskon dari usaha mitra.')
                    : tr('{0} diskon di usaha mitra', [data.offers.length]),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () =>
                  open(MemberOffersScreen(discounts: widget.discounts!)),
            ),
            if (p != null)
              ListTile(
                key: const Key('open-premium'),
                leading: const Icon(Icons.workspace_premium_outlined),
                title: Text(tr('Langganan Premium saya')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => open(
                  PremiumScreen(premium: p, discounts: widget.discounts),
                ),
              ),
          ],
        ),
      );
    }
    if (widget.hideWithoutPremium && !(p?.salesOpen ?? false)) {
      return const SizedBox.shrink();
    }
    return Card(
      child: ListTile(
        key: const Key('open-premium'),
        leading: const Icon(Icons.workspace_premium_outlined),
        title: const Text('Premium'),
        trailing: p == null ? null : const Icon(Icons.chevron_right_rounded),
        onTap: p == null
            ? null
            : () =>
                  open(PremiumScreen(premium: p, discounts: widget.discounts)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'Dapatkan diskon di usaha mitra, buat komunitas kapan saja, dan dukung perkembangan Kumpaw. Chat, peta, dan fitur keamanan tetap gratis.',
              ),
            ),
            const SizedBox(height: 6),
            if (p == null || !p.salesOpen) const ComingSoonChip(),
            if (data.count > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  tr('{0} diskon dari usaha mitra sudah disiapkan.', [
                    data.count,
                  ]),
                  key: const Key('member-discount-count'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class MemberOffersScreen extends StatefulWidget {
  final MemberDiscountBackend discounts;
  const MemberOffersScreen({super.key, required this.discounts});
  @override
  State<MemberOffersScreen> createState() => _MemberOffersScreenState();
}

class _MemberOffersScreenState extends State<MemberOffersScreen>
    with BusyMixin {
  MemberOffers? data;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
    final d = await widget.discounts.forMe();
    if (mounted) setState(() => data = d);
  }

  /// A code lasts 15 minutes, so ask first.
  Future<void> use(MemberOffer o) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Pakai diskon sekarang?')),
        content: Text(
          tr(
            'Buat kode saat Anda sudah di kasir {0}. Kode berlaku 15 menit dan diperiksa oleh usaha.',
            [o.merchantName ?? ''],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Nanti')),
          ),
          FilledButton(
            key: const Key('make-code'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Buat kode')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    MemberCode? code;
    await run(() async {
      setState(() => status = '');
      code = await widget.discounts.code(o.id);
    });
    if (code == null || !mounted) return;
    await showCode(o, code!);
    // The business may have used it up in the meantime.
    if (mounted) await run(load);
  }

  Future<void> showCode(MemberOffer o, MemberCode code) => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('Tunjukkan kode ini')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${code.code.substring(0, 3)} ${code.code.substring(3)}',
            key: const Key('member-code'),
            style: Theme.of(c).textTheme.displaySmall,
          ),
          const SizedBox(height: 8),
          Text(
            '${o.title} • ${o.merchantName ?? ''}\n${tr('Berlaku sampai pukul {0}', [clock(code.expiresAt)])}',
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(c),
          child: Text(tr('Tutup')),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final d = data;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Diskon Premium'))),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () => run(load),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (busy) const LinearProgressIndicator(),
              if (status.isNotEmpty)
                Text(status, key: const Key('member-offers-status')),
              Text(
                tr(
                  'Diskon diberikan oleh usaha mitra. Anda membayar langsung ke usaha. Usaha tidak melihat siapa Anda, hanya bahwa kode Anda sah.',
                ),
              ),
              const SizedBox(height: 8),
              if (d != null && d.offers.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    tr('Belum ada diskon dari usaha mitra.'),
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final o in d?.offers ?? const <MemberOffer>[])
                Card(
                  key: ValueKey('member-offer-${o.id}'),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          o.title,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          [
                            o.merchantName ?? '',
                            if (o.city != null) o.city!,
                            if (o.distanceKm != null) '±${o.distanceKm} km',
                          ].join(' • '),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        for (final c in offerConditions(o)) Text(c),
                        const SizedBox(height: 8),
                        FilledButton(
                          key: ValueKey('use-offer-${o.id}'),
                          onPressed: busy || o.used ? null : () => use(o),
                          child: Text(
                            !o.used
                                ? tr('Pakai diskon')
                                : o.usage == 'monthly'
                                ? tr('Sudah dipakai bulan ini')
                                : tr('Sudah dipakai'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Owner's verified businesses with their discounts for Premium users.
class MerchantDiscountSection extends StatefulWidget {
  final MemberDiscountBackend discounts;
  const MerchantDiscountSection({super.key, required this.discounts});
  @override
  State<MerchantDiscountSection> createState() =>
      _MerchantDiscountSectionState();
}

class _MerchantDiscountSectionState extends State<MerchantDiscountSection> {
  List<BusinessOffers> rows = const [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final r = await widget.discounts.mine();
      if (mounted) setState(() => rows = r);
    } catch (_) {
      // Offline or an older server: the section stays as it was.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(
          tr('Kerja sama diskon Premium'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final b in rows)
          Card(
            child: ListTile(
              key: ValueKey('member-discount-${b.merchantId}'),
              leading: const Icon(Icons.percent_rounded),
              title: Text(b.name),
              subtitle: Text(
                b.offers.every((o) => o.stopNote != null)
                    ? tr(
                        'Tawarkan diskon kepada anggota Premium, tanpa biaya atau komisi.',
                      )
                    : tr('{0} diskon berjalan', [
                        b.offers.where((o) => o.stopNote == null).length,
                      ]),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MerchantDiscountScreen(
                      discounts: widget.discounts,
                      merchantId: b.merchantId,
                      businessName: b.name,
                    ),
                  ),
                );
                await load();
              },
            ),
          ),
      ],
    );
  }
}

/// Check a member's code, manage running discounts, offer a new one.
class MerchantDiscountScreen extends StatefulWidget {
  final MemberDiscountBackend discounts;
  final String merchantId, businessName;
  const MerchantDiscountScreen({
    super.key,
    required this.discounts,
    required this.merchantId,
    required this.businessName,
  });
  @override
  State<MerchantDiscountScreen> createState() => _MerchantDiscountScreenState();
}

class _MerchantDiscountScreenState extends State<MerchantDiscountScreen>
    with BusyMixin {
  final code = TextEditingController(),
      value = TextEditingController(),
      appliesTo = TextEditingController(),
      minSpend = TextEditingController(),
      terms = TextEditingController();
  String kind = 'percent', usage = 'monthly';
  int months = 3;
  bool agreed = false;
  List<MemberOffer>? rows;
  CodeCheck? checked;

  /// Of the form, shown next to its button.
  String formStatus = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  @override
  void dispose() {
    for (final c in [code, value, appliesTo, minSpend, terms]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    final r = await widget.discounts.mine();
    if (!mounted) return;
    setState(
      () => rows = [
        for (final b in r)
          if (b.merchantId == widget.merchantId) ...b.offers,
      ],
    );
  }

  Future<void> check() async {
    final digits = code.text.replaceAll(RegExp('[^0-9]'), '');
    if (digits.length != 6) {
      setState(() => status = tr('Kode terdiri dari 6 angka.'));
      return;
    }
    await run(() async {
      setState(() {
        status = '';
        checked = null;
      });
      final r = await widget.discounts.redeem(widget.merchantId, digits);
      if (!mounted) return;
      setState(() => checked = r);
      if (r.result == 'ok') {
        code.clear();
        await load();
      }
    });
  }

  Widget checkResult(CodeCheck c) {
    final ok = c.result == 'ok';
    final o = c.offer;
    return Card(
      key: ValueKey('code-${c.result}'),
      color: ok ? KumpawColors.mint : KumpawColors.peach,
      child: ListTile(
        leading: Icon(
          ok ? Icons.check_circle : Icons.error_outline,
          color: ok ? Colors.green.shade800 : KumpawColors.coralDeep,
          size: 32,
        ),
        title: Text(switch (c.result) {
          'ok' => tr('Kode sah. Berikan {0}', [o?.title ?? '']),
          'used' => tr('Kode sudah dipakai pukul {0}', [
            c.usedAt == null ? '-' : clock(c.usedAt!),
          ]),
          'expired' => tr(
            'Kode sudah kedaluwarsa. Minta anggota membuat kode baru.',
          ),
          _ => tr('Kode tidak dikenali di usaha ini.'),
        }),
        subtitle: o == null ? null : Text(offerConditions(o).join('\n')),
      ),
    );
  }

  Future<void> stop(MemberOffer o) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Hentikan diskon?')),
        content: Text(
          tr(
            '"{0}" tidak lagi ditawarkan. Kode yang sudah dibuat anggota tetap harus dihormati sampai habis masa 15 menitnya.',
            [o.title],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            key: const Key('stop-offer-yes'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Hentikan')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await widget.discounts.stop(o.id);
      await load();
    });
  }

  Future<void> send() async {
    int? number(TextEditingController c) =>
        int.tryParse(c.text.replaceAll(RegExp('[^0-9]'), ''));
    final o = NewMemberOffer(
      kind: kind,
      value: number(value),
      appliesTo: appliesTo.text.trim(),
      terms: terms.text.trim(),
      minSpendIdr: number(minSpend),
      usage: usage,
      months: months,
    );
    final error =
        o.validate() ??
        (agreed
            ? null
            : tr('Centang persetujuan ketentuan kerja sama dahulu.'));
    if (error != null) {
      setState(() => formStatus = error);
      return;
    }
    setState(() => status = '');
    await run(() async {
      await widget.discounts.create(widget.merchantId, o);
      for (final c in [value, appliesTo, minSpend, terms]) {
        c.clear();
      }
      if (mounted) {
        setState(() {
          agreed = false;
          formStatus = tr('Diskon ditayangkan untuk anggota Premium.');
        });
      }
      await load();
    });
    // Errors of the server belong to the form as well.
    if (mounted && status.isNotEmpty) {
      setState(() {
        formStatus = status;
        status = '';
      });
    }
  }

  Widget choices<T>(
    String key,
    Map<T, String> options,
    T selected,
    void Function(T) onSelected,
  ) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final e in options.entries)
        ChoiceChip(
          key: ValueKey('$key-${e.key}'),
          label: Text(e.value),
          selected: selected == e.key,
          onSelected: (_) => setState(() => onSelected(e.key)),
        ),
    ],
  );

  List<Widget> form(TextTheme text) => [
    Text(tr('Diskon baru'), style: text.titleMedium),
    const SizedBox(height: 6),
    Card(
      color: KumpawColors.cream,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          tr(
            'Bentuk kerja sama:\n• Anda menentukan dan menanggung diskonnya; Kumpaw menampilkannya kepada anggota Premium.\n• Tidak ada biaya atau komisi. Pelanggan membayar langsung kepada Anda.\n• Diskon dihitung dari harga normal Anda, dan tidak kalah dari promo umum untuk layanan yang sama.\n• Anda dapat berhenti kapan saja.',
          ),
        ),
      ),
    ),
    const SizedBox(height: 8),
    choices(
      'offer-kind',
      {'percent': tr('Persen'), 'amount': tr('Potongan rupiah')},
      kind,
      (v) => kind = v,
    ),
    TextField(
      key: const Key('offer-value'),
      controller: value,
      keyboardType: TextInputType.number,
      inputFormatters: [LengthLimitingTextInputFormatter(11)],
      decoration: InputDecoration(
        labelText: kind == 'percent'
            ? tr('Besar diskon (%)')
            : tr('Besar potongan (Rp)'),
      ),
    ),
    TextField(
      key: const Key('offer-applies'),
      controller: appliesTo,
      maxLength: 80,
      decoration: InputDecoration(
        labelText: tr('Berlaku untuk'),
        hintText: tr('Contoh: semua paket grooming'),
      ),
    ),
    TextField(
      key: const Key('offer-min'),
      controller: minSpend,
      keyboardType: TextInputType.number,
      inputFormatters: [LengthLimitingTextInputFormatter(11)],
      decoration: InputDecoration(
        labelText: tr('Minimal belanja (Rp), opsional'),
      ),
    ),
    TextField(
      key: const Key('offer-terms'),
      controller: terms,
      maxLength: 500,
      maxLines: 3,
      minLines: 1,
      decoration: InputDecoration(labelText: tr('Syarat lain, opsional')),
    ),
    Text(tr('Pemakaian')),
    choices('offer-usage', memberOfferUsageLabels, usage, (v) => usage = v),
    const SizedBox(height: 8),
    Text(tr('Masa berlaku')),
    choices(
      'offer-months',
      {
        for (final m in memberOfferMonthChoices) m: tr('{0} bulan', [m]),
      },
      months,
      (v) => months = v,
    ),
    CheckboxListTile(
      key: const Key('offer-agree'),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: agreed,
      onChanged: busy ? null : (v) => setState(() => agreed = v ?? false),
      title: Text(
        tr(
          'Saya berwenang mewakili usaha ini dan menyetujui Ketentuan Merchant bagian "Kerja sama diskon Premium".',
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
    if (formStatus.isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(formStatus, key: const Key('offer-status')),
      ),
    FilledButton(
      key: const Key('offer-send'),
      onPressed: busy ? null : send,
      child: Text(tr('Tayangkan diskon')),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Diskon Premium'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            Text(widget.businessName, style: text.titleLarge),
            const SizedBox(height: 8),
            Text(tr('Periksa kode anggota'), style: text.titleMedium),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('check-code'),
                    controller: code,
                    keyboardType: TextInputType.number,
                    maxLength: 7,
                    decoration: InputDecoration(
                      labelText: tr('Kode 6 angka'),
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('check-code-button'),
                  // The theme makes buttons full width; not inside a row.
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  onPressed: busy ? null : check,
                  child: Text(tr('Periksa')),
                ),
              ],
            ),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(status, key: const Key('discount-status')),
              ),
            if (checked != null) checkResult(checked!),
            const SizedBox(height: 16),
            Text(tr('Diskon saya'), style: text.titleMedium),
            if (rows != null && rows!.isEmpty) Text(tr('Belum ada diskon.')),
            for (final o in rows ?? const <MemberOffer>[])
              Card(
                child: ListTile(
                  title: Text(o.title),
                  subtitle: Text(
                    [
                      ...offerConditions(o),
                      tr('Dipakai {0} kali', [o.usedCount]),
                      if (o.stopNote != null)
                        tr('Dihentikan Kumpaw: {0}', [o.stopNote]),
                    ].join('\n'),
                  ),
                  trailing: o.stopNote != null
                      ? null
                      : IconButton(
                          key: ValueKey('stop-offer-${o.id}'),
                          tooltip: tr('Hentikan'),
                          onPressed: busy ? null : () => stop(o),
                          icon: const Icon(Icons.stop_circle_outlined),
                        ),
                ),
              ),
            const SizedBox(height: 16),
            ...form(text),
          ],
        ),
      ),
    );
  }
}

/// Card in the Layanan tab, shown only to administrators.
class AdminDiscountCard extends StatefulWidget {
  final MemberDiscountBackend discounts;
  const AdminDiscountCard({super.key, required this.discounts});
  @override
  State<AdminDiscountCard> createState() => _AdminDiscountCardState();
}

class _AdminDiscountCardState extends State<AdminDiscountCard> {
  List<MemberOffer>? rows;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final r = await widget.discounts.adminOffers();
      if (mounted) setState(() => rows = r);
    } catch (_) {
      // Not an administrator, offline or an older server: stays hidden.
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = rows;
    if (r == null) return const SizedBox.shrink();
    return Card(
      key: const Key('admin-discount-card'),
      child: ListTile(
        leading: const Icon(Icons.percent_rounded),
        title: Text(tr('Diskon merchant untuk Premium')),
        subtitle: Text(tr('{0} diskon berjalan', [r.length])),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AdminDiscountScreen(discounts: widget.discounts),
            ),
          );
          await load();
        },
      ),
    );
  }
}

class AdminDiscountScreen extends StatefulWidget {
  final MemberDiscountBackend discounts;
  const AdminDiscountScreen({super.key, required this.discounts});
  @override
  State<AdminDiscountScreen> createState() => _AdminDiscountScreenState();
}

class _AdminDiscountScreenState extends State<AdminDiscountScreen>
    with BusyMixin {
  List<MemberOffer> rows = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
    final r = await widget.discounts.adminOffers();
    if (mounted) setState(() => rows = r ?? const []);
  }

  Future<void> stop(MemberOffer o) async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => _StopDialog(offer: o),
    );
    if (note == null) return;
    await run(() async {
      await widget.discounts.adminStop(o.id, note);
      await load();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Diskon merchant untuk Premium'))),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty) Text(status),
          if (rows.isEmpty) Text(tr('Belum ada diskon.')),
          for (final o in rows)
            Card(
              child: ListTile(
                title: Text('${o.merchantName ?? ''}: ${o.title}'),
                subtitle: Text(
                  [
                    ...offerConditions(o),
                    tr('Dipakai {0} kali', [o.usedCount]),
                  ].join('\n'),
                ),
                trailing: IconButton(
                  key: ValueKey('admin-stop-${o.id}'),
                  tooltip: tr('Hentikan'),
                  onPressed: busy ? null : () => stop(o),
                  icon: const Icon(Icons.stop_circle_outlined),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _StopDialog extends StatefulWidget {
  final MemberOffer offer;
  const _StopDialog({required this.offer});
  @override
  State<_StopDialog> createState() => _StopDialogState();
}

class _StopDialogState extends State<_StopDialog> {
  final note = TextEditingController();
  String? error;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Hentikan diskon?')),
    content: TextField(
      key: const Key('admin-stop-note'),
      controller: note,
      maxLength: 300,
      decoration: InputDecoration(
        labelText: tr('Alasan, dibaca oleh pemilik usaha'),
        errorText: error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Batal')),
      ),
      FilledButton(
        key: const Key('admin-stop-yes'),
        onPressed: () {
          if (note.text.trim().length < 3) {
            setState(() => error = tr('Isi alasannya.'));
            return;
          }
          Navigator.pop(context, note.text.trim());
        },
        child: Text(tr('Hentikan')),
      ),
    ],
  );
}
