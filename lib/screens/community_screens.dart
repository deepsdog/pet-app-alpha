import 'invite.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/backend.dart';
import '../services/community.dart';
import '../services/device_contacts.dart';
import '../services/media.dart';
import '../services/phone.dart';
import '../services/social_login.dart' show isIosApp;
import '../services/video_pick.dart';
import '../theme.dart';
import 'community_events.dart';
import 'community_media.dart';
import 'community_polls.dart';
import 'phone_verify_screen.dart';
import 'social_screens.dart'
    show BusyMixin, PhotoPicker, PhotoUrlCache, pickPhoto;
import '../l10n/language.dart';
import '../l10n/language_picker.dart';

/// "Find friends" card: opt-in to be found, match phone contacts (hashed,
/// after consent) or search one email/phone number.
class FindFriendsCard extends StatefulWidget {
  final Backend backend;
  final ContactReader? contactReader;
  final bool contactsSupported;
  final VoidCallback? onRequested;
  FindFriendsCard({
    super.key,
    required this.backend,
    this.contactReader = readDeviceContacts,
    bool? contactsSupported,
    this.onRequested,
  }) : contactsSupported = contactsSupported ?? deviceContactsSupported;
  @override
  State<FindFriendsCard> createState() => _FindFriendsCardState();
}

class _FindFriendsCardState extends State<FindFriendsCard> with BusyMixin {
  final query = TextEditingController();
  bool discoverable = false;
  List<ContactMatch>? matches;
  PhoneStatus? phone;
  Backend get api => widget.backend;

  /// Numbers only match once verification is switched on; until then they are
  /// neither searched nor sent.
  bool get phoneOn => api.phone == null || phone?.available == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => run(() async {
        final d = await api.contactDiscoverable();
        if (mounted) setState(() => discoverable = d);
        await loadPhone();
      }),
    );
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<void> loadPhone() async {
    final p = await api.phone?.status();
    if (mounted) setState(() => phone = p);
  }

  Future<void> verifyPhone() async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => PhoneVerifyScreen(phone: api.phone!)),
    );
    if (done != true || !mounted) return;
    await run(() async {
      await loadPhone();
      if (!mounted) return;
      setState(
        () => status = discoverable
            ? tr('Nomor HP terverifikasi.')
            : tr(
                'Nomor HP terverifikasi. Nyalakan "Teman bisa menemukan saya" agar teman dapat menemukan Anda.',
              ),
      );
    });
  }

  Future<void> removePhone() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Hapus nomor HP?')),
        content: Text(
          tr('Teman tidak bisa lagi menemukan Anda lewat nomor ini.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Hapus')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.phone!.remove();
      await loadPhone();
    });
  }

  Future<void> search(
    List<String> hashes,
    String emptyText, {
    bool single = false,
  }) async {
    final rows = single
        ? await api.findContact(hashes)
        : await api.matchContacts(hashes);
    if (!mounted) return;
    setState(() {
      matches = rows;
      status = rows.isEmpty ? emptyText : '';
    });
  }

  Future<void> syncContacts() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Sambungkan kontak?')),
        content: Text(
          tr(
            'Kumpaw akan mencocokkan email dan nomor HP di kontak Anda dengan pengguna Kumpaw yang mengizinkan dirinya ditemukan.\n\n• Nomor dan email disandikan (hash SHA-256) di HP Anda sebelum dikirim; nama kontak tidak pernah dikirim.\n• Server hanya mencocokkan, lalu membuang data kontak. Yang disimpan hanya daftar kecocokan selama 24 jam.\n• Anda bisa berhenti kapan saja.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Setuju')),
          ),
        ],
      ),
    );
    if (ok != true || widget.contactReader == null) return;
    await run(() async {
      final c = await widget.contactReader!();
      if (c == null) {
        if (mounted) {
          setState(() => status = tr('Izin kontak tidak diberikan.'));
        }
        return;
      }
      await search(
        contactHashes(c.emails, phoneOn ? c.phones : const []),
        tr('Belum ada kontak Anda yang memakai Kumpaw. Ajak mereka bergabung!'),
      );
    });
  }

  Future<void> searchOne() async {
    if (!phoneOn && !query.text.contains('@')) {
      setState(
        () => status = tr(
          'Pencarian lewat nomor HP belum aktif. Gunakan email teman Anda.',
        ),
      );
      return;
    }
    final hashes = hashesForQuery(query.text);
    if (hashes.isEmpty) {
      setState(() => status = tr('Masukkan email atau nomor HP yang valid.'));
      return;
    }
    await run(
      () => search(
        hashes,
        tr(
          'Tidak ditemukan. Mungkin teman Anda belum mengizinkan dirinya ditemukan.',
        ),
        single: true,
      ),
    );
  }

  Future<void> add(ContactMatch m) => run(() async {
    final st = await api.requestConnection(m.userId);
    if (!mounted) return;
    setState(() {
      matches = [
        for (final x in matches ?? <ContactMatch>[])
          x.userId == m.userId
              ? ContactMatch(
                  userId: x.userId,
                  displayName: x.displayName,
                  avatarPath: x.avatarPath,
                  status: st == 'accepted' ? 'accepted' : 'pending_sent',
                )
              : x,
      ];
    });
    widget.onRequested?.call();
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      color: KumpawColors.mint,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.pets, color: KumpawColors.coral),
                const SizedBox(width: 8),
                Expanded(child: Text(tr('Cari teman'), style: t.titleLarge)),
              ],
            ),
            const SizedBox(height: 8),
            if (widget.contactsSupported)
              SmallFilledButton(
                key: const ValueKey('sync-contacts'),
                onPressed: busy ? null : syncContacts,
                icon: const Icon(Icons.contacts_rounded),
                label: Text(tr('Sambungkan kontak')),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('friend-query'),
                    controller: query,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      hintText: phoneOn
                          ? tr('Email / no. HP teman')
                          : tr('Email teman'),
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                    onSubmitted: (_) => searchOne(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: tr('Cari'),
                  onPressed: busy ? null : searchOne,
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
              ],
            ),
            // Also shown while switched off if a number is stored, so it can
            // always be removed.
            if (phone != null && (phone!.available || phone!.masked != null))
              ListTile(
                key: const ValueKey('my-phone'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.phone_android_rounded),
                title: Text(tr('Nomor HP saya')),
                subtitle: Text(phone!.masked ?? tr('Belum diverifikasi')),
                trailing: phone!.masked == null
                    ? TextButton(
                        key: const ValueKey('verify-phone'),
                        onPressed: busy ? null : verifyPhone,
                        child: Text(tr('Verifikasi')),
                      )
                    : IconButton(
                        key: const ValueKey('remove-phone'),
                        tooltip: tr('Hapus'),
                        onPressed: busy ? null : removePhone,
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
              ),
            SwitchListTile(
              key: const ValueKey('discoverable'),
              contentPadding: EdgeInsets.zero,
              value: discoverable,
              onChanged: busy
                  ? null
                  : (v) => run(() async {
                      await api.setContactDiscoverable(v);
                      if (mounted) setState(() => discoverable = v);
                    }),
              title: Text(tr('Teman bisa menemukan saya')),
              subtitle: Text(
                tr(
                  'Lewat email atau nomor HP terverifikasi yang mereka simpan.',
                ),
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty) Text(status),
            for (final m in matches ?? <ContactMatch>[])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: KumpawColors.peach,
                  child: Text(
                    m.displayName.isEmpty
                        ? '?'
                        : m.displayName[0].toUpperCase(),
                  ),
                ),
                title: Text(m.displayName),
                trailing: switch (m.status) {
                  'accepted' => Chip(label: Text(tr('Teman'))),
                  'pending_sent' => Chip(label: Text(tr('Menunggu'))),
                  'pending_received' => Chip(label: Text(tr('Minta berteman'))),
                  _ => FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed: busy ? null : () => add(m),
                    child: Text(tr('Tambah')),
                  ),
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// Round profile picture of a community, or its first letter without one.
class CommunityAvatar extends StatefulWidget {
  final Backend backend;
  final Community community;
  final double radius;
  const CommunityAvatar({
    super.key,
    required this.backend,
    required this.community,
    this.radius = 20,
  });
  @override
  State<CommunityAvatar> createState() => _CommunityAvatarState();
}

class _CommunityAvatarState extends State<CommunityAvatar> {
  late Future<String?> url = load();
  Future<String?> load() =>
      PhotoUrlCache.get(widget.backend, widget.community.photoPath);

  @override
  void didUpdateWidget(CommunityAvatar old) {
    super.didUpdateWidget(old);
    if (old.community.photoPath != widget.community.photoPath) url = load();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.community;
    final letter = Text(
      c.name.characters.first.toUpperCase(),
      style: TextStyle(fontSize: widget.radius * 0.8),
    );
    return FutureBuilder<String?>(
      future: url,
      builder: (context, snap) => CircleAvatar(
        radius: widget.radius,
        backgroundColor: c.isMember ? KumpawColors.peach : KumpawColors.butter,
        child: c.photoPath == null || snap.data == null
            ? letter
            : ClipOval(
                child: Image.network(
                  snap.data!,
                  width: widget.radius * 2,
                  height: widget.radius * 2,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  semanticLabel: tr('Gambar komunitas'),
                  errorBuilder: (_, _, _) => letter,
                ),
              ),
      ),
    );
  }
}

/// Shows the house rules, if any, before joining. True = join.
Future<bool> acceptCommunityRules(BuildContext context, Community c) async {
  final rules = c.rules;
  if (rules == null || rules.isEmpty) return true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(tr('Aturan {0}', [c.name])),
      content: SingleChildScrollView(child: Text(rules)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d, false),
          child: Text(tr('Batal')),
        ),
        FilledButton(
          key: const ValueKey('accept-rules'),
          onPressed: () => Navigator.pop(d, true),
          child: Text(tr('Setuju dan gabung')),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Communities: browse, search, create, join.
/// Share sheet (WhatsApp / email / copy) inviting people to [c].
Future<void> shareCommunity(BuildContext context, Community c) =>
    showInviteSheet(
      context,
      title: tr('Bagikan komunitas'),
      subject: tr('Gabung komunitas {0} di Kumpaw', [c.name]),
      message: communityInviteMessage(c.name),
    );

class CommunitiesTab extends StatefulWidget {
  final Backend backend;
  const CommunitiesTab({super.key, required this.backend});
  @override
  State<CommunitiesTab> createState() => _CommunitiesTabState();
}

class _CommunitiesTabState extends State<CommunitiesTab> with BusyMixin {
  final search = TextEditingController();
  List<Community> items = [];
  CommunityCreation? creation;
  Backend get api => widget.backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final rows = await api.communities(search.text);
    if (mounted) setState(() => items = rows);
    final rule = await loadCommunityCreation(api);
    if (mounted && rule != null) setState(() => creation = rule);
  }

  Future<void> create() async {
    // 0.5.8: a full page instead of a dialog, so the form and the "Buat"
    // button stay reachable with the keyboard open (tablets in landscape)
    // and server errors (e.g. daily limit) show inside the form.
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => CommunityFormScreen(backend: api)),
    );
    await run(load);
    if (id == null || !mounted) return;
    final c = items.where((x) => x.id == id).firstOrNull;
    if (c == null) return;
    final share = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr('Komunitas dibuat! 🎉')),
        content: Text(
          tr('Ajak teman bergabung ke "{0}" lewat WhatsApp atau email.', [
            c.name,
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(tr('Nanti saja')),
          ),
          FilledButton.icon(
            key: const ValueKey('share-new-community'),
            onPressed: () => Navigator.pop(d, true),
            icon: const Icon(Icons.share_rounded),
            label: Text(tr('Bagikan')),
          ),
        ],
      ),
    );
    if (share == true && mounted) await shareCommunity(context, c);
    if (mounted) await open(c);
  }

  Future<void> open(Community c) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CommunityChatScreen(backend: api, community: c),
      ),
    );
    await run(load);
  }

  @override
  Widget build(BuildContext context) {
    final mine = items.where((c) => c.isMember).toList();
    final others = items.where((c) => !c.isMember).toList();
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Komunitas')),
        actions: const [LanguageButton()],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null, // several tabs with buttons stay mounted (IndexedStack)
        key: const ValueKey('create-community'),
        onPressed: busy ? null : create,
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('Buat komunitas')),
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () => run(load),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              TextField(
                controller: search,
                decoration: InputDecoration(
                  hintText: tr('Cari komunitas'),
                  prefixIcon: Icon(Icons.search_rounded),
                ),
                onSubmitted: (_) => run(load),
              ),
              if (busy) const LinearProgressIndicator(),
              if (status.isNotEmpty) Text(status),
              const SizedBox(height: 12),
              if (creation != null) ...[
                CommunityRuleCard(rule: creation!),
                const SizedBox(height: 12),
              ],
              if (mine.isNotEmpty) ...[
                Text(tr('Komunitas saya'), style: t.titleMedium),
                for (final c in mine) _tile(c),
                const SizedBox(height: 12),
              ],
              Text(tr('Jelajahi'), style: t.titleMedium),
              if (others.isEmpty && !busy)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    tr(
                      'Belum ada komunitas lain. Jadilah yang pertama membuatnya! 🐶🐱',
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final c in others) _tile(c),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(Community c) => Card(
    child: ListTile(
      leading: CommunityAvatar(backend: api, community: c),
      title: Text(c.name),
      subtitle: Text(
        [
          tr('{0} anggota', [c.memberCount]),
          if ((c.description ?? '').isNotEmpty) c.description!,
        ].join(' • '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: c.isMember
          ? const Icon(Icons.chevron_right_rounded)
          : OutlinedButton(
              // Outline: many rows on one screen; full coral stays for
              // the main action ("Buat komunitas").
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                foregroundColor: KumpawColors.coralDeep,
                side: const BorderSide(
                  color: KumpawColors.coralDeep,
                  width: 1.5,
                ),
              ),
              onPressed: busy
                  ? null
                  : () async {
                      if (!await acceptCommunityRules(context, c)) return;
                      await run(() async {
                        await api.joinCommunity(c.id);
                        await load();
                      });
                    },
              child: Text(tr('Gabung')),
            ),
      onTap: c.isMember ? () => open(c) : null,
    ),
  );
}

/// The rule for creating communities, or null while it cannot be loaded
/// (offline or an older server). The server checks it again on create.
Future<CommunityCreation?> loadCommunityCreation(Backend api) async {
  try {
    return await api.communityCreation();
  } catch (_) {
    return null;
  }
}

/// Explains who may create a community, with the current numbers.
class CommunityRuleCard extends StatelessWidget {
  final CommunityCreation rule;

  /// iOS: Premium is named only to its members, as in the Layanan tab.
  final bool hidePremium;
  CommunityRuleCard({super.key, required this.rule, bool? hidePremium})
    : hidePremium = hidePremium ?? isIosApp;

  String get _status {
    if (rule.premium) {
      return tr('Anda anggota Premium dan bisa membuat komunitas.');
    }
    if (rule.allowed) return tr('Anda bisa membuat komunitas sekarang.');
    final friends = tr('Teman Anda sekarang {0} dari {1}.', [
      rule.friends,
      rule.minFriends,
    ]);
    return rule.slotUsed
        ? '${tr('Anda sudah memakai satu kesempatan terbuka.')} $friends'
        : friends;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final lines = [
      if (rule.slotsLeft > 0) ...[
        tr(
          'Terbuka untuk {0} pengguna lagi tanpa syarat jumlah teman, satu komunitas per pengguna.',
          [rule.slotsLeft],
        ),
        tr('Setelah itu, perlu minimal {0} teman di Kumpaw.', [
          rule.minFriends,
        ]),
      ] else
        tr('Perlu minimal {0} teman di Kumpaw.', [rule.minFriends]),
      if (rule.premium || !hidePremium)
        tr('Anggota Premium selalu bisa, tanpa minimal teman.'),
    ];
    return Card(
      key: const ValueKey('community-rule'),
      color: KumpawColors.butter,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Siapa yang bisa membuat komunitas?'),
              style: t.titleMedium,
            ),
            const SizedBox(height: 6),
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('•  '),
                    Expanded(child: Text(l)),
                  ],
                ),
              ),
            const SizedBox(height: 2),
            Text(
              _status,
              key: const ValueKey('community-rule-status'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

/// Create a community, or edit the picture, name and description of one you own.
/// Create returns the new id; edit returns the updated [Community].
class CommunityFormScreen extends StatefulWidget {
  final Backend backend;
  final Community? existing;
  final PhotoPicker picker;
  const CommunityFormScreen({
    super.key,
    required this.backend,
    this.existing,
    this.picker = pickPhoto,
  });
  @override
  State<CommunityFormScreen> createState() => _CommunityFormScreenState();
}

class _CommunityFormScreenState extends State<CommunityFormScreen> {
  late final name = TextEditingController(text: widget.existing?.name ?? '');
  late final description = TextEditingController(
    text: widget.existing?.description ?? '',
  );
  String? error, serverError;
  bool busy = false;

  /// Current picture, and a newly chosen one that is uploaded on save.
  late String? photoPath = widget.existing?.photoPath;
  Uint8List? picked;
  bool get hasPhoto => picked != null || photoPath != null;
  bool get editing => widget.existing != null;

  /// Null while editing, loading, or when the rule cannot be loaded.
  CommunityCreation? creation;
  bool get blocked => creation?.allowed == false;

  @override
  void initState() {
    super.initState();
    if (!editing) loadRule();
  }

  Future<void> loadRule() async {
    final rule = await loadCommunityCreation(widget.backend);
    if (mounted && rule != null) setState(() => creation = rule);
  }

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    super.dispose();
  }

  Future<void> choosePhoto() async {
    setState(() {
      busy = true;
      serverError = null;
    });
    try {
      final raw = await widget.picker();
      if (raw == null) return;
      final jpeg = preparePhoto(raw, maxEdge: 640);
      if (!mounted) return;
      setState(() {
        if (jpeg == null) {
          serverError = tr('Gambar tidak bisa dibaca. Pilih gambar lain.');
        } else {
          picked = jpeg;
        }
      });
    } catch (err) {
      if (mounted) setState(() => serverError = friendlyError(err));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void clearPhoto() => setState(() {
    picked = null;
    photoPath = null;
  });

  Future<void> save() async {
    final e = validateCommunityName(name.text);
    setState(() {
      error = e;
      serverError = null;
    });
    if (e != null || busy) return;
    setState(() => busy = true);
    try {
      final n = name.text.trim(), d = description.text.trim();
      final api = widget.backend;
      final photo = picked == null
          ? photoPath
          : await api.uploadPhoto('community', picked!);
      if (editing) {
        final c = widget.existing!;
        await api.updateCommunity(c.id, n, d);
        if (photo != c.photoPath) await api.setCommunityPhoto(c.id, photo);
        if (!mounted) return;
        Navigator.pop(
          context,
          Community(
            id: c.id,
            name: n.replaceAll(RegExp(r'\s+'), ' '),
            description: d.isEmpty ? null : d,
            photoPath: photo,
            memberCount: c.memberCount,
            isMember: c.isMember,
            isOwner: c.isOwner,
            isAdmin: c.isAdmin,
            rules: c.rules,
          ),
        );
      } else {
        final id = await api.createCommunity(n, d);
        if (photo != null) {
          try {
            await api.setCommunityPhoto(id, photo);
          } catch (_) {
            // The community exists already, so do not stay on "Buat".
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    tr(
                      'Komunitas dibuat, tetapi gambarnya belum tersimpan. Tambahkan lagi lewat Info komunitas.',
                    ),
                  ),
                ),
              );
            }
          }
        }
        if (mounted) Navigator.pop(context, id);
      }
    } catch (err) {
      if (mounted) setState(() => serverError = friendlyError(err));
      // Somebody else may have taken the last open place.
      if (!editing) await loadRule();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget photoPreview() {
    const radius = 40.0;
    if (picked != null) {
      return CircleAvatar(
        key: const ValueKey('community-photo-picked'),
        radius: radius,
        backgroundImage: MemoryImage(picked!),
      );
    }
    final c = widget.existing;
    if (c != null && photoPath != null) {
      return CommunityAvatar(
        backend: widget.backend,
        community: c,
        radius: radius,
      );
    }
    return const CircleAvatar(
      radius: radius,
      backgroundColor: KumpawColors.peach,
      child: Icon(Icons.groups_rounded, size: 44, color: KumpawColors.tealDark),
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = editing ? tr('Simpan') : tr('Buat');
    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? tr('Ubah info komunitas') : tr('Buat komunitas')),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            // Not a lazy list: "Buat" stays reachable on short screens.
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (creation != null) ...[
                    CommunityRuleCard(rule: creation!),
                    const SizedBox(height: 16),
                  ],
                  Row(
                    children: [
                      photoPreview(),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Wrap(
                          children: [
                            TextButton.icon(
                              key: const ValueKey('community-photo'),
                              onPressed: busy || blocked ? null : choosePhoto,
                              icon: const Icon(Icons.photo_camera_outlined),
                              label: Text(
                                hasPhoto
                                    ? tr('Ganti gambar')
                                    : tr('Tambah gambar profil'),
                              ),
                            ),
                            if (hasPhoto)
                              TextButton.icon(
                                key: const ValueKey('community-photo-remove'),
                                onPressed: busy ? null : clearPhoto,
                                icon: const Icon(Icons.delete_outline_rounded),
                                label: Text(tr('Hapus gambar')),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('community-name'),
                    enabled: !blocked,
                    controller: name,
                    maxLength: 60,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: tr('Nama komunitas'),
                      hintText: tr('mis. Kucing Bekasi'),
                      errorText: error,
                    ),
                  ),
                  TextField(
                    key: const ValueKey('community-description'),
                    enabled: !blocked,
                    controller: description,
                    maxLength: 500,
                    maxLines: 4,
                    decoration: InputDecoration(
                      labelText: tr('Deskripsi (opsional)'),
                      hintText: tr(
                        'Untuk siapa komunitas ini, jadwal kumpul, dll.',
                      ),
                    ),
                  ),
                  if (serverError != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        serverError!,
                        key: const ValueKey('community-form-error'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  if (busy) const LinearProgressIndicator(),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const ValueKey('community-save'),
                    onPressed: busy || blocked ? null : save,
                    child: Text(label),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a tap on a message or its menu does.
typedef MessageAction = void Function(CommunityMessage m);

/// One message: text, photo, video, announcement, meet-up or poll.
class CommunityMessageCard extends StatelessWidget {
  final Backend backend;
  final CommunityMessage message;
  final CommunityEvent? event;
  final CommunityPoll? poll;
  final MessageAction onMenu, onMedia;
  final void Function(CommunityEvent)? onEvent;
  final void Function(CommunityEvent, String)? onAnswer;
  final void Function(CommunityPoll, List<String>)? onVote;
  const CommunityMessageCard({
    super.key,
    required this.backend,
    required this.message,
    required this.onMenu,
    required this.onMedia,
    this.event,
    this.poll,
    this.onEvent,
    this.onAnswer,
    this.onVote,
  });

  @override
  Widget build(BuildContext context) {
    final m = message, e = event, p = poll;
    // Plain text opens the menu on a tap; the others use the tap themselves.
    final plain = !m.hasMedia && e == null && p == null;
    final small = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: KumpawColors.inkSoft);
    return Align(
      alignment: m.announcement
          ? Alignment.center
          : m.mine
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: GestureDetector(
        onTap: plain ? () => onMenu(m) : null,
        onLongPress: () => onMenu(m),
        onSecondaryTap: () => onMenu(m),
        child: Container(
          key: ValueKey('message-${m.id}'),
          constraints: BoxConstraints(maxWidth: m.announcement ? 480 : 300),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: m.announcement
                ? KumpawColors.labelBg
                : m.mine
                ? KumpawColors.myBubble
                : KumpawColors.theirBubble,
            borderRadius: BorderRadius.circular(20),
            border: m.announcement
                ? Border.all(color: KumpawColors.coral, width: 1.5)
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (m.announcement)
                Row(
                  children: [
                    const Icon(
                      Icons.campaign_rounded,
                      color: KumpawColors.coralDeep,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      tr('Pengumuman'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: KumpawColors.coralDeep,
                      ),
                    ),
                  ],
                ),
              if (!m.mine || m.announcement)
                Text(
                  m.authorName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: KumpawColors.tealDark,
                  ),
                ),
              if (m.hasMedia)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: InkWell(
                    key: ValueKey('media-${m.id}'),
                    onTap: () => onMedia(m),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: AspectRatio(
                        aspectRatio: 4 / 3,
                        child: CommunityMediaTile(backend: backend, message: m),
                      ),
                    ),
                  ),
                ),
              if (e != null)
                EventCard(
                  event: e,
                  onOpen: onEvent == null ? null : () => onEvent!(e),
                  onAnswer: onAnswer == null ? null : (a) => onAnswer!(e, a),
                )
              else if (p != null)
                PollCard(
                  poll: p,
                  onVote: onVote == null ? null : (c) => onVote!(p, c),
                )
              else if (m.body.isNotEmpty)
                Text(m.body),
              if (m.hidden)
                Text(
                  tr('Disembunyikan dari anggota lain karena dilaporkan.'),
                  style: small,
                ),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (m.pinned)
                    const Icon(
                      Icons.push_pin_rounded,
                      size: 14,
                      color: KumpawColors.inkSoft,
                    ),
                  Text(chatTime(m.createdAt), style: small),
                  if (!plain)
                    IconButton(
                      key: ValueKey('menu-${m.id}'),
                      tooltip: tr('Pilihan pesan'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => onMenu(m),
                      icon: const Icon(Icons.more_horiz_rounded, size: 20),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A community: chat, announcements, calendar and album. Tap or long-press a
/// message to pin, report or delete it.
class CommunityChatScreen extends StatefulWidget {
  final Backend backend;
  final Community community;
  final PhotoPicker photoPicker;
  final VideoPicker videoPicker;

  /// The community on screen; no banner for its new messages.
  static String? openId;
  const CommunityChatScreen({
    super.key,
    required this.backend,
    required this.community,
    this.photoPicker = pickPhoto,
    this.videoPicker = pickVideo,
  });
  @override
  State<CommunityChatScreen> createState() => _CommunityChatScreenState();
}

class _CommunityChatScreenState extends State<CommunityChatScreen>
    with BusyMixin {
  final input = TextEditingController();
  List<CommunityMessage> messages = [], pins = [], announcements = [];
  Map<String, CommunityEvent> events = {};
  Map<String, CommunityPoll> polls = {};
  StreamSubscription<void>? sub;
  bool loading = false, stale = false;

  /// Grows with every load, so the album loads again too.
  int version = 0;
  Backend get api => widget.backend;
  late Community c = widget.community;

  @override
  void initState() {
    super.initState();
    CommunityChatScreen.openId = c.id;
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
    sub = api.communityEvents(c.id).listen((_) => refresh());
  }

  @override
  void dispose() {
    if (CommunityChatScreen.openId == c.id) CommunityChatScreen.openId = null;
    unawaited(markRead());
    sub?.cancel();
    input.dispose();
    super.dispose();
  }

  /// Reloads after a change by others. Changes during a load are not missed.
  Future<void> refresh() async {
    if (loading) {
      stale = true;
      return;
    }
    loading = true;
    try {
      do {
        stale = false;
        await load();
      } while (stale && mounted);
    } catch (_) {
      // Keeps what is on screen; the next change or action loads again.
    } finally {
      loading = false;
    }
  }

  Future<void> load() async {
    final [rows, pinned, told] = await Future.wait([
      api.communityMessages(c.id),
      api.communityMessages(c.id, kind: 'pinned'),
      api.communityMessages(c.id, kind: 'announcement'),
    ]);
    final pollIds = {
      for (final m in [...rows, ...pinned]) ?m.pollId,
    };
    final (calendar, votes) = await (
      api.communityEventList(c.id),
      api.communityPolls(pollIds.toList()),
    ).wait;
    if (!mounted) return;
    setState(() {
      messages = rows;
      pins = pinned.reversed.toList();
      announcements = told.reversed.toList();
      events = {for (final e in calendar) e.id: e};
      polls = {for (final p in votes) p.id: p};
      version++;
    });
    unawaited(markRead());
  }

  /// What is on screen needs no notification any more.
  Future<void> markRead() async {
    try {
      await api.notices?.markRead(communityId: c.id);
    } catch (_) {} // offline: stays in the list
  }

  Future<void> send() async {
    final text = input.text.trim();
    if (text.isEmpty) return;
    await run(() async {
      await api.sendCommunityMessage(c.id, text);
      input.clear();
      await load();
    });
  }

  /// Opens a form; loads again when it sent something.
  Future<void> compose(Widget page) async {
    final sent = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => page));
    if (sent == true && mounted) await run(load);
  }

  Future<void> composeMedia(ComposeKind kind) => compose(
    CommunityComposeScreen(
      backend: api,
      community: c,
      kind: kind,
      photoPicker: widget.photoPicker,
      videoPicker: widget.videoPicker,
    ),
  );
  Future<void> newEvent() =>
      compose(EventFormScreen(backend: api, community: c));

  Future<void> attach() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (code, icon, label) in [
                ('photo', Icons.photo_outlined, tr('Kirim foto')),
                ('video', Icons.videocam_outlined, tr('Kirim video')),
                ('event', Icons.event_available_rounded, tr('Ajak ngumpul')),
                ('poll', Icons.poll_outlined, tr('Buat polling')),
                if (c.isManager)
                  (
                    'announcement',
                    Icons.campaign_outlined,
                    tr('Buat pengumuman'),
                  ),
              ])
                ListTile(
                  key: ValueKey('attach-$code'),
                  leading: Icon(icon),
                  title: Text(label),
                  onTap: () => Navigator.pop(context, code),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'photo':
        await composeMedia(ComposeKind.photo);
      case 'video':
        await composeMedia(ComposeKind.video);
      case 'announcement':
        await composeMedia(ComposeKind.announcement);
      case 'event':
        await newEvent();
      case 'poll':
        await compose(PollFormScreen(backend: api, community: c));
    }
  }

  Future<void> openEvent(CommunityEvent e) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EventDetailScreen(backend: api, community: c, event: e),
      ),
    );
    if (mounted) await run(load);
  }

  Future<void> answer(CommunityEvent e, String a) => run(() async {
    await api.answerCommunityEvent(e.id, a);
    await load();
  });

  Future<void> vote(CommunityPoll p, List<String> choices) => run(() async {
    await api.voteCommunityPoll(p.id, choices);
    await load();
  });

  void openMedia(CommunityMessage m) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CommunityMediaScreen(backend: api, message: m),
    ),
  );

  Future<void> actions(CommunityMessage m) async {
    final poll = polls[m.pollId];
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (c.isManager && !m.hidden)
              ListTile(
                leading: const Icon(Icons.push_pin_outlined),
                title: Text(
                  m.pinned ? tr('Lepas sematan') : tr('Sematkan pesan'),
                ),
                onTap: () => Navigator.pop(context, 'pin'),
              ),
            if (poll != null && poll.canClose && !poll.closed)
              ListTile(
                leading: const Icon(Icons.how_to_vote_outlined),
                title: Text(tr('Tutup polling')),
                onTap: () => Navigator.pop(context, 'close'),
              ),
            if (m.canDelete)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: Text(tr('Hapus pesan')),
                onTap: () => Navigator.pop(context, 'delete'),
              ),
            if (!m.mine)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: Text(tr('Laporkan pesan')),
                onTap: () => Navigator.pop(context, 'report'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'pin':
        await run(() async {
          await api.pinCommunityMessage(m.id, !m.pinned);
          await load();
        });
      case 'close':
        await run(() async {
          await api.closeCommunityPoll(poll!.id);
          await load();
        });
      case 'delete':
        await run(() async {
          await api.deleteCommunityMessage(m);
          await load();
        });
      case 'report':
        final reason = await pickReportReason(context);
        if (reason == null) return;
        await run(() async {
          await api.reportCommunityMessage(m.id, reason);
          if (mounted) {
            setState(() => status = tr('Terima kasih, laporan terkirim.'));
          }
        });
    }
  }

  Future<void> openInfo() async {
    final left = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CommunityInfoScreen(
          backend: api,
          community: c,
          onChanged: (updated) {
            if (mounted) setState(() => c = updated);
          },
        ),
      ),
    );
    if (left == true && mounted) Navigator.of(context).pop();
  }

  Widget card(CommunityMessage m) => CommunityMessageCard(
    key: ValueKey('card-${m.id}'),
    backend: api,
    message: m,
    event: events[m.eventId],
    poll: polls[m.pollId],
    onMenu: actions,
    onMedia: openMedia,
    onEvent: openEvent,
    onAnswer: busy ? null : answer,
    onVote: busy ? null : vote,
  );

  /// Meet-ups within a day that I said yes or maybe to.
  Iterable<CommunityEvent> get soon {
    final limit = DateTime.now().add(const Duration(hours: 24));
    return events.values.where(
      (e) =>
          e.open &&
          (e.myAnswer == 'going' || e.myAnswer == 'maybe') &&
          e.startsAt.isBefore(limit),
    );
  }

  void showPins() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(12),
        children: [
          Text(
            tr('Pesan tersemat'),
            style: Theme.of(sheet).textTheme.titleMedium,
          ),
          for (final m in pins)
            CommunityMessageCard(
              backend: api,
              message: m,
              event: events[m.eventId],
              poll: polls[m.pollId],
              onMenu: (m) {
                Navigator.pop(sheet);
                actions(m);
              },
              onMedia: (m) {
                Navigator.pop(sheet);
                openMedia(m);
              },
              onEvent: (e) {
                Navigator.pop(sheet);
                openEvent(e);
              },
            ),
        ],
      ),
    ),
  );

  Widget strip(String key, IconData icon, String text, VoidCallback onTap) =>
      Material(
        color: KumpawColors.butter,
        child: ListTile(
          key: ValueKey(key),
          dense: true,
          leading: Icon(icon, color: KumpawColors.coralDeep),
          title: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: onTap,
        ),
      );

  Widget chat() => Column(
    children: [
      for (final e in soon)
        strip(
          'soon-${e.id}',
          Icons.alarm_rounded,
          tr('Segera: {0}, {1}', [e.title, eventWhen(e.startsAt, null)]),
          () => openEvent(e),
        ),
      if (pins.isNotEmpty)
        strip(
          'pinned-strip',
          Icons.push_pin_rounded,
          pins.length == 1
              ? pins.first.summary
              : '(${pins.length}) ${pins.first.summary}',
          showPins,
        ),
      Expanded(
        child: messages.isEmpty
            ? Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    tr('Belum ada pesan. Sapa anggota lain! 👋'),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : ListView(
                key: const ValueKey('community-messages'),
                // Newest at the bottom and on screen when the chat opens.
                reverse: true,
                padding: const EdgeInsets.all(12),
                children: [for (final m in messages.reversed) card(m)],
              ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('community-attach'),
                tooltip: tr('Foto, video, acara, polling'),
                onPressed: busy ? null : attach,
                icon: const Icon(
                  Icons.add_circle_rounded,
                  size: 32,
                  color: KumpawColors.coralDeep,
                ),
              ),
              Expanded(
                child: TextField(
                  key: const ValueKey('community-input'),
                  controller: input,
                  maxLength: 2000,
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    hintText: tr('Tulis pesan…'),
                    counterText: '',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: tr('Kirim'),
                onPressed: busy ? null : send,
                icon: const Icon(Icons.send_rounded),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget announced() => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      if (c.isManager)
        FilledButton.icon(
          key: const ValueKey('create-announcement'),
          onPressed: busy ? null : () => composeMedia(ComposeKind.announcement),
          icon: const Icon(Icons.campaign_rounded),
          label: Text(tr('Buat pengumuman')),
        ),
      if (announcements.isEmpty)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Text(tr('Belum ada pengumuman.'), textAlign: TextAlign.center),
        ),
      for (final m in announcements) card(m),
    ],
  );

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    child: Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            CommunityAvatar(backend: api, community: c, radius: 16),
            const SizedBox(width: 8),
            Flexible(child: Text(c.name, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          IconButton(
            key: const ValueKey('community-share'),
            tooltip: tr('Bagikan komunitas'),
            onPressed: () => shareCommunity(context, c),
            icon: const Icon(Icons.share_rounded),
          ),
          IconButton(
            key: const ValueKey('community-info'),
            tooltip: tr('Info komunitas'),
            onPressed: busy ? null : openInfo,
            icon: const Icon(Icons.info_outline_rounded),
          ),
        ],
        bottom: TabBar(
          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
          tabs: [
            for (final label in [
              tr('Obrolan'),
              tr('Pengumuman'),
              tr('Kalender'),
              tr('Album'),
            ])
              Tab(
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
              ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(padding: const EdgeInsets.all(8), child: Text(status)),
            Expanded(
              child: TabBarView(
                children: [
                  chat(),
                  announced(),
                  CommunityCalendar(
                    events: events.values.toList(),
                    onCreate: busy ? null : newEvent,
                    onOpen: openEvent,
                    onAnswer: busy ? null : answer,
                  ),
                  CommunityAlbum(
                    backend: api,
                    communityId: c.id,
                    version: version,
                    onOpen: openMedia,
                    onMenu: actions,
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

/// Asks why a message or user is reported. Null when cancelled.
Future<String?> pickReportReason(BuildContext context) =>
    showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true, // scrolls on short screens
          children: [
            ListTile(title: Text(tr('Kenapa dilaporkan?'))),
            for (final r in reportReasons)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: Text(tr(r)),
                onTap: () => Navigator.pop(context, r),
              ),
          ],
        ),
      ),
    );

/// Community details: description, members, and owner tools (remove and ban
/// members, delete community). Members can leave. Pops `true` when the user
/// left or deleted the community.
class CommunityInfoScreen extends StatefulWidget {
  final Backend backend;
  final Community community;
  final ValueChanged<Community>? onChanged;
  const CommunityInfoScreen({
    super.key,
    required this.backend,
    required this.community,
    this.onChanged,
  });
  @override
  State<CommunityInfoScreen> createState() => _CommunityInfoScreenState();
}

class _CommunityInfoScreenState extends State<CommunityInfoScreen>
    with BusyMixin {
  List<CommunityMember> members = [];
  Backend get api => widget.backend;
  late Community c = widget.community;

  Future<void> edit() async {
    final updated = await Navigator.of(context).push<Community>(
      MaterialPageRoute(
        builder: (_) => CommunityFormScreen(backend: api, existing: c),
      ),
    );
    if (updated == null || !mounted) return;
    setState(() {
      c = updated;
      status = tr('Info komunitas disimpan.');
    });
    widget.onChanged?.call(updated);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
    final rows = await api.communityMembers(c.id);
    if (mounted) setState(() => members = rows);
  }

  Future<void> reportPhoto() async {
    final reason = await pickReportReason(context);
    if (reason == null) return;
    await run(() async {
      await api.reportCommunityPhoto(c.id, reason);
      if (mounted) {
        setState(() => status = tr('Terima kasih, laporan terkirim.'));
      }
    });
  }

  Future<void> editRules() async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _RulesDialog(c.rules ?? ''),
    );
    if (text == null) return;
    await run(() async {
      await api.setCommunityRules(c.id, text);
      if (!mounted) return;
      final rules = text.trim();
      setState(() {
        c = c.withRules(rules.isEmpty ? null : rules);
        status = tr('Aturan disimpan.');
      });
      widget.onChanged?.call(c);
    });
  }

  Future<void> toggleAdmin(CommunityMember m) async {
    final make = !m.isAdmin;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          make
              ? tr('Jadikan {0} admin?', [m.displayName])
              : tr('Cabut peran admin {0}?', [m.displayName]),
        ),
        content: Text(
          tr(
            'Admin dapat membuat pengumuman, menyematkan dan menghapus pesan, membatalkan acara, mengubah aturan, serta mengeluarkan anggota biasa.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            key: const ValueKey('confirm-admin'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(make ? tr('Jadikan admin') : tr('Cabut')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.setCommunityAdmin(c.id, m.userId, make);
      await load();
    });
  }

  /// Same rule as private.can_manage: admins only manage ordinary members.
  bool canRemove(CommunityMember m) =>
      m.userId != api.myId &&
      !m.isOwner &&
      (c.isOwner || (c.isAdmin && !m.isAdmin));

  Future<void> remove(CommunityMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Keluarkan {0}?', [m.displayName])),
        content: Text(
          tr(
            'Anggota ini dikeluarkan dan diblokir dari komunitas, sehingga tidak bisa bergabung lagi atau membaca pesan.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            key: const ValueKey('confirm-remove'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Keluarkan')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.removeCommunityMember(c.id, m.userId);
      await load();
      if (mounted) {
        setState(() => status = tr('{0} dikeluarkan.', [m.displayName]));
      }
    });
  }

  Future<void> leaveOrDelete() async {
    final owner = c.isOwner;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          owner ? tr('Hapus komunitas?') : tr('Keluar dari komunitas?'),
        ),
        content: Text(
          owner
              ? tr('Semua pesan di "{0}" akan terhapus untuk semua anggota.', [
                  c.name,
                ])
              : tr('Anda tidak akan melihat pesan "{0}" lagi.', [c.name]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 44),
              backgroundColor: KumpawColors.coralDeep,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(owner ? tr('Hapus') : tr('Keluar')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      owner ? await api.deleteCommunity(c.id) : await api.leaveCommunity(c.id);
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Info komunitas'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Center(
              child: CommunityAvatar(backend: api, community: c, radius: 48),
            ),
            if (c.photoPath != null && !c.isOwner)
              Center(
                child: TextButton.icon(
                  key: const ValueKey('report-community-photo'),
                  onPressed: busy ? null : reportPhoto,
                  icon: const Icon(Icons.flag_outlined),
                  label: Text(tr('Laporkan gambar')),
                ),
              ),
            const SizedBox(height: 12),
            Text(c.name, style: t.headlineSmall),
            if ((c.description ?? '').isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(c.description!),
            ],
            if (c.isOwner) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const ValueKey('edit-community'),
                onPressed: busy ? null : edit,
                icon: const Icon(Icons.edit_rounded),
                label: Text(tr('Ubah info & gambar')),
              ),
            ],
            if (c.rules != null || c.isManager) ...[
              const SizedBox(height: 16),
              Text(tr('Aturan komunitas'), style: t.titleMedium),
              Text(
                c.rules ?? tr('Belum ada aturan.'),
                key: const ValueKey('community-rules'),
              ),
              if (c.isManager)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('edit-rules'),
                    onPressed: busy ? null : editRules,
                    icon: const Icon(Icons.rule_rounded),
                    label: Text(
                      c.rules == null ? tr('Tulis aturan') : tr('Ubah aturan'),
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 16),
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty) Text(status),
            Text(tr('Anggota ({0})', [members.length]), style: t.titleMedium),
            for (final m in members)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: KumpawColors.peach,
                  child: Text(m.displayName.characters.first.toUpperCase()),
                ),
                title: Text(m.displayName),
                subtitle: m.isOwner
                    ? Text(tr('Pemilik'))
                    : m.isAdmin
                    ? Text(tr('Admin'))
                    : null,
                trailing: !canRemove(m)
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (c.isOwner)
                            IconButton(
                              key: ValueKey('admin-${m.userId}'),
                              tooltip: m.isAdmin
                                  ? tr('Cabut peran admin {0}', [m.displayName])
                                  : tr('Jadikan {0} admin', [m.displayName]),
                              onPressed: busy ? null : () => toggleAdmin(m),
                              icon: Icon(
                                m.isAdmin
                                    ? Icons.shield_rounded
                                    : Icons.shield_outlined,
                              ),
                            ),
                          IconButton(
                            key: ValueKey('remove-${m.userId}'),
                            tooltip: tr('Keluarkan {0}', [m.displayName]),
                            onPressed: busy ? null : () => remove(m),
                            icon: const Icon(Icons.person_remove_outlined),
                          ),
                        ],
                      ),
              ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              key: const ValueKey('leave-or-delete'),
              onPressed: busy ? null : leaveOrDelete,
              icon: Icon(
                c.isOwner ? Icons.delete_outline_rounded : Icons.logout_rounded,
              ),
              label: Text(
                c.isOwner ? tr('Hapus komunitas') : tr('Keluar dari komunitas'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RulesDialog extends StatefulWidget {
  final String rules;
  const _RulesDialog(this.rules);
  @override
  State<_RulesDialog> createState() => _RulesDialogState();
}

class _RulesDialogState extends State<_RulesDialog> {
  late final text = TextEditingController(text: widget.rules);

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Aturan komunitas')),
    content: SizedBox(
      width: 480,
      child: TextField(
        key: const ValueKey('rules-text'),
        controller: text,
        maxLength: 2000,
        minLines: 5,
        maxLines: 10,
        decoration: InputDecoration(
          hintText: tr(
            'mis. 1. Saling menghormati. 2. Dilarang jual beli hewan.',
          ),
          helperText: tr('Dibaca sebelum orang bergabung.'),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Batal')),
      ),
      FilledButton(
        key: const ValueKey('rules-save'),
        onPressed: () => Navigator.pop(context, text.text),
        child: Text(tr('Simpan')),
      ),
    ],
  );
}
