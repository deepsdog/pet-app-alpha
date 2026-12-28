// Merchant application inbox for Kumpaw administrators (0.7.1). Shows every
// business that sent the pre-registration form, with WhatsApp, phone and
// email buttons, the uploaded document, and a status the applicant sees.
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../l10n/language.dart';
import '../services/backend.dart' show friendlyError;
import '../services/commerce.dart'
    show applicationStatusLabels, merchantCategoryTitle;
import '../services/maps_link.dart';
import '../services/merchant_inbox.dart';
import 'invite.dart' show openExternal;

typedef UriOpener = Future<bool> Function(Uri uri);

/// Card in the Layanan tab, shown only to administrators.
class MerchantInboxCard extends StatefulWidget {
  final MerchantInboxBackend inbox;
  final UriOpener open;
  const MerchantInboxCard({
    super.key,
    required this.inbox,
    this.open = openExternal,
  });
  @override
  State<MerchantInboxCard> createState() => _MerchantInboxCardState();
}

class _MerchantInboxCardState extends State<MerchantInboxCard> {
  bool admin = false;
  int fresh = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final a = await widget.inbox.isAdmin();
      final n = a ? await widget.inbox.newCount() : 0;
      if (mounted) {
        setState(() {
          admin = a;
          fresh = n;
        });
      }
    } catch (_) {
      // Not an administrator or offline: the card stays hidden.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!admin) return const SizedBox.shrink();
    return Card(
      key: const Key('merchant-inbox-card'),
      child: ListTile(
        leading: Badge(
          isLabelVisible: fresh > 0,
          label: Text('$fresh'),
          child: const Icon(Icons.inbox_rounded),
        ),
        title: Text(tr('Pendaftar merchant')),
        subtitle: Text(
          fresh > 0
              ? tr('{0} pendaftar baru menunggu dihubungi', [fresh])
              : tr('Tidak ada pendaftar baru'),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  MerchantInboxScreen(inbox: widget.inbox, open: widget.open),
            ),
          );
          await load();
        },
      ),
    );
  }
}

class MerchantInboxScreen extends StatefulWidget {
  final MerchantInboxBackend inbox;
  final UriOpener open;
  const MerchantInboxScreen({
    super.key,
    required this.inbox,
    this.open = openExternal,
  });
  @override
  State<MerchantInboxScreen> createState() => _MerchantInboxScreenState();
}

const inboxFilters = ['new', 'contacted', 'approved', 'rejected'];

class _MerchantInboxScreenState extends State<MerchantInboxScreen> {
  String? filter = 'new';
  List<AdminApplication> rows = [];
  bool busy = false;
  String status = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => busy = true);
    try {
      final r = await widget.inbox.applications(status: filter);
      if (mounted) {
        setState(() {
          rows = r;
          status = '';
        });
      }
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Pendaftar merchant'))),
    body: SafeArea(
      top: false,
      child: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  key: const Key('inbox-filter-all'),
                  label: Text(tr('Semua')),
                  selected: filter == null,
                  onSelected: (_) {
                    setState(() => filter = null);
                    load();
                  },
                ),
                for (final f in inboxFilters)
                  ChoiceChip(
                    key: Key('inbox-filter-$f'),
                    label: Text(inboxFilterLabel(f)),
                    selected: filter == f,
                    onSelected: (_) {
                      setState(() => filter = f);
                      load();
                    },
                  ),
              ],
            ),
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(status),
              ),
            if (!busy && rows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  tr('Belum ada pendaftar di daftar ini.'),
                  textAlign: TextAlign.center,
                ),
              ),
            for (final a in rows)
              Card(
                key: Key('inbox-${a.id}'),
                child: ListTile(
                  leading: const Icon(Icons.storefront_outlined),
                  title: Text(a.businessName),
                  subtitle: Text(
                    '${a.contactName} • ${a.phone}\n'
                    '${a.categories.map(merchantCategoryTitle).join(', ')} • ${a.area}, ${a.city}\n'
                    '${inboxFilterLabel(a.status)} • ${_date(a.createdAt)}',
                  ),
                  isThreeLine: true,
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MerchantApplicationDetail(
                          inbox: widget.inbox,
                          application: a,
                          open: widget.open,
                        ),
                      ),
                    );
                    await load();
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

String inboxFilterLabel(String s) => switch (s) {
  'new' => tr('Baru'),
  'contacted' => tr('Sudah dihubungi'),
  'approved' => tr('Disetujui'),
  'rejected' => tr('Ditolak'),
  _ => s,
};

String _date(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}/${two(l.month)}/${l.year} ${two(l.hour)}:${two(l.minute)}';
}

class MerchantApplicationDetail extends StatefulWidget {
  final MerchantInboxBackend inbox;
  final AdminApplication application;
  final UriOpener open;
  const MerchantApplicationDetail({
    super.key,
    required this.inbox,
    required this.application,
    this.open = openExternal,
  });
  @override
  State<MerchantApplicationDetail> createState() =>
      _MerchantApplicationDetailState();
}

class _MerchantApplicationDetailState extends State<MerchantApplicationDetail> {
  late String current = widget.application.status;
  late final note = TextEditingController(
    text: widget.application.adminNote ?? '',
  );
  bool busy = false;
  String status = '';
  AdminApplication get a => widget.application;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> act(Future<void> Function() f) async {
    setState(() {
      busy = true;
      status = '';
    });
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> setStatus(String s) => act(() async {
    final text = note.text.trim();
    await widget.inbox.setStatus(a.id, s, note: text.isEmpty ? null : text);
    if (mounted) {
      setState(() {
        current = s;
        status = s == 'approved' && !a.canList
            ? tr(
                'Status disimpan: Disetujui. Usaha belum tampil: pemilik perlu menekan "Tampilkan di peta" di aplikasinya. Tekan WhatsApp untuk memberi tahu.',
              )
            : tr('Status disimpan: {0}', [inboxFilterLabel(s)]);
      });
    }
  });

  Future<void> openDocument() => act(() async {
    final url = await widget.inbox.documentUrl(a.documentPath!);
    await widget.open(Uri.parse(url));
  });

  Widget row(String label, String? value) => value == null || value.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 110,
                child: Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Expanded(child: SelectableText(value)),
            ],
          ),
        );

  @override
  Widget build(BuildContext context) {
    final greeting = current == 'approved' && !a.canList
        ? tr(
            'Halo {0}, saya dari tim Kumpaw. {1} sudah disetujui. Agar tampil di peta, buka Kumpaw > Layanan > Pendaftaran usaha saya, lalu tekan "Tampilkan di peta".',
            [a.contactName, a.businessName],
          )
        : tr(
            'Halo {0}, saya dari tim Kumpaw. Terima kasih sudah mendaftarkan {1} di Kumpaw.',
            [a.contactName, a.businessName],
          );
    final maps = MapsLink.tryParse(a.mapsUrl ?? '')?.url;
    return Scaffold(
      appBar: AppBar(title: Text(a.businessName)),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            Text(
              tr('Status: {0}', [inboxFilterLabel(current)]),
              key: const Key('inbox-detail-status'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(applicationStatusLabels[current] ?? ''),
            const SizedBox(height: 12),
            row(tr('Kontak'), a.contactName),
            row(tr('Telepon'), a.phone),
            row('Email', a.email),
            row(
              tr('Kategori'),
              a.categories.map(merchantCategoryTitle).join(', '),
            ),
            row(tr('Wilayah'), '${a.area}, ${a.city}'),
            row(tr('Alamat'), a.address),
            if (maps == null) row('Google Maps', tr('Link tidak diisi')),
            row(tr('Media sosial'), a.social),
            row(tr('Deskripsi'), a.description),
            row(tr('Jenis pendaftar'), a.applicantType),
            row(tr('Dokumen'), a.documentType),
            row(tr('Dikirim'), _date(a.createdAt)),
            row(
              tr('Peta'),
              !a.canList
                  ? tr('Pemilik belum menandai lokasi dan menyetujui tampil')
                  : current == 'approved'
                  ? tr('Tampil di peta')
                  : tr('Siap; tampil begitu Anda menyetujui'),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('inbox-whatsapp'),
                  onPressed: () => widget.open(whatsAppUri(a.phone, greeting)),
                  icon: const Icon(Icons.chat_rounded),
                  label: const Text('WhatsApp'),
                ),
                OutlinedButton.icon(
                  key: const Key('inbox-call'),
                  onPressed: () => widget.open(
                    Uri(
                      scheme: 'tel',
                      path: a.phone.replaceAll(RegExp(r'[^0-9+]'), ''),
                    ),
                  ),
                  icon: const Icon(Icons.call_rounded),
                  label: Text(tr('Telepon')),
                ),
                if (a.email != null && a.email!.isNotEmpty)
                  OutlinedButton.icon(
                    key: const Key('inbox-email'),
                    onPressed: () => widget.open(
                      Uri(
                        scheme: 'mailto',
                        path: a.email,
                        query:
                            'subject=${Uri.encodeComponent(tr('Pendaftaran merchant Kumpaw'))}',
                      ),
                    ),
                    icon: const Icon(Icons.email_outlined),
                    label: const Text('Email'),
                  ),
                if (maps != null)
                  OutlinedButton.icon(
                    key: const Key('inbox-maps'),
                    onPressed: () => widget.open(maps),
                    icon: const Icon(Icons.map_outlined),
                    label: Text(tr('Buka di Google Maps')),
                  ),
                if (a.canList)
                  OutlinedButton.icon(
                    key: const Key('inbox-point'),
                    onPressed: () => widget.open(
                      MapsLink.pointUrl(LatLng(a.listingLat!, a.listingLng!)),
                    ),
                    icon: const Icon(Icons.place_outlined),
                    label: Text(tr('Lihat titik lokasi')),
                  ),
                if (a.documentPath != null)
                  OutlinedButton.icon(
                    key: const Key('inbox-document'),
                    onPressed: busy ? null : openDocument,
                    icon: const Icon(Icons.description_outlined),
                    label: Text(tr('Lihat dokumen')),
                  ),
              ],
            ),
            const Divider(height: 32),
            TextField(
              key: const Key('inbox-note'),
              controller: note,
              maxLength: 500,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: tr('Catatan internal (opsional)'),
                helperText: tr(
                  'Pendaftar melihat statusnya di aplikasi, tetapi tidak melihat catatan ini.',
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in const ['contacted', 'approved', 'rejected'])
                  OutlinedButton(
                    key: Key('inbox-set-$s'),
                    onPressed: busy || current == s ? null : () => setStatus(s),
                    child: Text(inboxFilterLabel(s)),
                  ),
              ],
            ),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(status, key: const Key('inbox-detail-message')),
              ),
          ],
        ),
      ),
    );
  }
}
