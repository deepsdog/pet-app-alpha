// Merchant bank account form and the administrator's check (migration 031).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/language.dart';
import '../services/payout.dart';
import 'legal_screens.dart' show openPolicy;
import 'social_screens.dart' show BusyMixin;

String payoutStatus(PayoutBusiness b) => switch (b.status) {
  null => tr('Rekening belum diisi'),
  'submitted' => tr('{0} ••••{1}: sedang diperiksa', [b.bankName, b.last4]),
  'active' => tr('{0} ••••{1}: aktif', [b.bankName, b.last4]),
  _ => tr('Perlu diperbaiki: {0}', [b.reviewNote ?? '-']),
};

/// Section of the Layanan tab. Shows nothing while the form is closed and
/// no account was sent, and nothing extra for people without a business.
class PayoutSection extends StatefulWidget {
  final PayoutBackend payouts;
  const PayoutSection({super.key, required this.payouts});
  @override
  State<PayoutSection> createState() => _PayoutSectionState();
}

class _PayoutSectionState extends State<PayoutSection> with BusyMixin {
  PayoutOverview mine = const PayoutOverview();
  List<AdminPayoutAccount> accounts = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final m = await widget.payouts.mine();
      final a = await widget.payouts.adminAccounts();
      if (mounted) {
        setState(() {
          mine = m;
          accounts = a;
        });
      }
    } catch (_) {
      // Offline or migration 031 not run yet: the section stays hidden.
    }
  }

  Future<void> open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    await load();
  }

  Future<void> remove(PayoutBusiness b) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Hapus rekening?')),
        content: Text(
          tr(
            'Data rekening "{0}" dihapus dari Kumpaw dan usaha ini tidak lagi menerima pembayaran online.',
            [b.name],
          ),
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
    if (yes != true) return;
    await run(() async {
      await widget.payouts.remove(b.merchantId);
      await load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final shown = mine.businesses
        .where((b) => mine.open || b.status != null)
        .toList();
    final waiting = accounts.where((a) => a.status == 'submitted').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (accounts.isNotEmpty)
          Card(
            child: ListTile(
              key: const Key('payout-admin-card'),
              leading: const Icon(Icons.fact_check_outlined),
              title: Text(tr('Rekening merchant')),
              subtitle: Text(tr('{0} menunggu diperiksa', [waiting])),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => open(PayoutReviewScreen(payouts: widget.payouts)),
            ),
          ),
        if (shown.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            tr('Terima pembayaran'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ],
        for (final b in shown)
          Card(
            child: ListTile(
              key: ValueKey('payout-${b.merchantId}'),
              leading: const Icon(Icons.account_balance_outlined),
              title: Text(b.name),
              subtitle: Text(payoutStatus(b)),
              onTap: !mine.open || busy
                  ? null
                  : () => open(
                      PayoutFormScreen(payouts: widget.payouts, business: b),
                    ),
              trailing: b.status == null
                  ? const Icon(Icons.chevron_right_rounded)
                  : IconButton(
                      tooltip: tr('Hapus rekening'),
                      onPressed: busy ? null : () => remove(b),
                      icon: const Icon(Icons.delete_outline),
                    ),
            ),
          ),
        if (status.isNotEmpty) Text(status),
      ],
    );
  }
}

class PayoutFormScreen extends StatefulWidget {
  final PayoutBackend payouts;
  final PayoutBusiness business;
  const PayoutFormScreen({
    super.key,
    required this.payouts,
    required this.business,
  });
  @override
  State<PayoutFormScreen> createState() => _PayoutFormScreenState();
}

class _PayoutFormScreenState extends State<PayoutFormScreen> with BusyMixin {
  final otherBank = TextEditingController();
  final number = TextEditingController();
  final holder = TextEditingController();
  String? bank; // '' = another bank, typed in
  String? holderType;
  bool agreed = false;

  @override
  void dispose() {
    otherBank.dispose();
    number.dispose();
    holder.dispose();
    super.dispose();
  }

  Future<void> send() async {
    final form = PayoutForm(
      bankName: bank == '' ? otherBank.text : bank ?? '',
      accountNumber: number.text,
      holderName: holder.text,
      holderType: holderType,
    );
    final problem =
        form.validate() ??
        (agreed ? null : tr('Centang persetujuan untuk melanjutkan.'));
    if (problem != null) {
      setState(() => status = problem);
      return;
    }
    await run(() async {
      await widget.payouts.submit(widget.business.merchantId, form);
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Terima pembayaran'))),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          widget.business.name,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          tr(
            'Isi rekening untuk menerima pembayaran booking. Tim Kumpaw memeriksanya lebih dahulu; pembayaran online baru aktif setelah statusnya "aktif".',
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          key: const Key('payout-bank'),
          isExpanded: true,
          initialValue: bank,
          decoration: InputDecoration(labelText: tr('Bank *')),
          items: [
            for (final b in payoutBanks)
              DropdownMenuItem(value: b, child: Text(b)),
            DropdownMenuItem(value: '', child: Text(tr('Bank lain'))),
          ],
          onChanged: (v) => setState(() => bank = v),
        ),
        if (bank == '') ...[
          const SizedBox(height: 12),
          TextField(
            key: const Key('payout-other-bank'),
            controller: otherBank,
            maxLength: 60,
            decoration: InputDecoration(labelText: tr('Nama bank *')),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          key: const Key('payout-number'),
          controller: number,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9 .-]')),
            LengthLimitingTextInputFormatter(30),
          ],
          decoration: InputDecoration(labelText: tr('Nomor rekening *')),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('payout-holder'),
          controller: holder,
          maxLength: 100,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: tr('Nama pemilik rekening *'),
            helperText: tr(
              'Persis seperti di buku tabungan. Gunakan rekening atas nama usaha atau pemilik usaha.',
            ),
            helperMaxLines: 3,
          ),
        ),
        const SizedBox(height: 12),
        Text(tr('Rekening atas nama *')),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          children: [
            for (final (key, label) in [
              ('individual', tr('Perorangan')),
              ('company', tr('Badan usaha (PT/CV)')),
            ])
              ChoiceChip(
                key: Key('payout-$key'),
                label: Text(label),
                selected: holderType == key,
                onSelected: (_) => setState(() => holderType = key),
              ),
          ],
        ),
        const SizedBox(height: 12),
        CheckboxListTile(
          key: const Key('payout-consent'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: agreed,
          onChanged: (v) => setState(() => agreed = v == true),
          title: Text(
            tr(
              'Saya berwenang atas rekening ini dan setuju Kumpaw menyimpan data di atas serta meneruskannya ke penyelenggara jasa pembayaran berizin untuk memproses pembayaran usaha saya. Saya dapat menghapusnya kapan saja.',
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => openPolicy(context, 'privacy'),
            child: Text(tr('Baca Kebijakan Privasi')),
          ),
        ),
        Text(
          tr(
            'Kumpaw tidak pernah meminta PIN, kata sandi, kode OTP, atau nomor kartu.',
          ),
        ),
        const SizedBox(height: 12),
        if (status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              status,
              key: const Key('payout-status'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        FilledButton(
          key: const Key('payout-send'),
          onPressed: busy ? null : send,
          child: Text(tr('Kirim untuk diperiksa')),
        ),
      ],
    ),
  );
}

class PayoutReviewScreen extends StatefulWidget {
  final PayoutBackend payouts;
  const PayoutReviewScreen({super.key, required this.payouts});
  @override
  State<PayoutReviewScreen> createState() => _PayoutReviewScreenState();
}

class _PayoutReviewScreenState extends State<PayoutReviewScreen>
    with BusyMixin {
  List<AdminPayoutAccount> rows = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
    final r = await widget.payouts.adminAccounts();
    if (mounted) setState(() => rows = r);
  }

  Future<void> review(AdminPayoutAccount a, {required bool approve}) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _ReviewDialog(approve: approve),
    );
    if (text == null) return;
    await run(() async {
      await widget.payouts.review(
        a,
        settlementId: approve ? text : null,
        note: approve ? null : text,
      );
      status = '';
      await load();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Rekening merchant'))),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (status.isNotEmpty) Text(status),
        for (final a in rows)
          Card(
            key: ValueKey('review-${a.merchantId}'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    a.businessName,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  SelectableText('${a.bankName} ${a.accountNumber}'),
                  SelectableText(
                    '${a.holderName} (${a.holderType == 'company' ? tr('Badan usaha (PT/CV)') : tr('Perorangan')})',
                  ),
                  Text(switch (a.status) {
                    'submitted' => tr('Menunggu diperiksa'),
                    'active' => tr('Aktif, Settlement ID {0}', [
                      a.settlementId,
                    ]),
                    _ => tr('Perlu diperbaiki: {0}', [a.reviewNote ?? '-']),
                  }),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (a.status != 'active')
                        FilledButton(
                          key: ValueKey('approve-${a.merchantId}'),
                          onPressed: busy
                              ? null
                              : () => review(a, approve: true),
                          child: Text(tr('Aktifkan')),
                        ),
                      OutlinedButton(
                        key: ValueKey('reject-${a.merchantId}'),
                        onPressed: busy
                            ? null
                            : () => review(a, approve: false),
                        child: Text(tr('Minta perbaikan')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

class _ReviewDialog extends StatefulWidget {
  final bool approve;
  const _ReviewDialog({required this.approve});
  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  final text = TextEditingController();
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.approve ? tr('Aktifkan') : tr('Minta perbaikan')),
    content: TextField(
      key: const Key('review-text'),
      controller: text,
      autofocus: true,
      maxLength: widget.approve ? 64 : 300,
      maxLines: widget.approve ? 1 : 3,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: widget.approve
            ? tr('Settlement ID dari dashboard DOKU')
            : tr('Alasan, dibaca oleh merchant'),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Batal')),
      ),
      FilledButton(
        onPressed: text.text.trim().length < 3
            ? null
            : () => Navigator.pop(context, text.text.trim()),
        child: Text(tr('Simpan')),
      ),
    ],
  );
}
