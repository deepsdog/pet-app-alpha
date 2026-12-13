import 'invite.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../services/backend.dart';
import '../services/community.dart';
import '../services/device_contacts.dart';
import '../theme.dart';
import 'social_screens.dart' show BusyMixin;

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
  Backend get api => widget.backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => run(() async {
        final d = await api.contactDiscoverable();
        if (mounted) setState(() => discoverable = d);
      }),
    );
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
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
        title: const Text('Sambungkan kontak?'),
        content: const Text(
          'Kumpaw akan mencocokkan email dan nomor HP di kontak Anda dengan '
          'pengguna Kumpaw yang mengizinkan dirinya ditemukan.\n\n'
          '• Nomor dan email disandikan (hash SHA-256) di HP Anda sebelum '
          'dikirim; nama kontak tidak pernah dikirim.\n'
          '• Server hanya mencocokkan, lalu membuang data kontak. Yang '
          'disimpan hanya daftar kecocokan selama 24 jam.\n'
          '• Anda bisa berhenti kapan saja.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Setuju'),
          ),
        ],
      ),
    );
    if (ok != true || widget.contactReader == null) return;
    await run(() async {
      final c = await widget.contactReader!();
      if (c == null) {
        if (mounted) {
          setState(
            () => status = 'Izin kontak tidak diberikan. / Contacts permission not granted.',
          );
        }
        return;
      }
      await search(
        contactHashes(c.emails, c.phones),
        'Belum ada kontak Anda yang memakai Kumpaw. Ajak mereka bergabung!',
      );
    });
  }

  Future<void> searchOne() async {
    final hashes = hashesForQuery(query.text);
    if (hashes.isEmpty) {
      setState(() => status = 'Masukkan email atau nomor HP yang valid.');
      return;
    }
    await run(
      () => search(
        hashes,
        'Tidak ditemukan. Mungkin teman Anda belum mengizinkan dirinya ditemukan.',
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
                Expanded(child: Text('Cari teman', style: t.titleLarge)),
              ],
            ),
            const SizedBox(height: 8),
            if (widget.contactsSupported)
              FilledButton.icon(
                key: const ValueKey('sync-contacts'),
                onPressed: busy ? null : syncContacts,
                icon: const Icon(Icons.contacts_rounded),
                label: const Text('Sambungkan kontak'),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('friend-query'),
                    controller: query,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      hintText: 'Email / no. HP teman',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                    onSubmitted: (_) => searchOne(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'Cari',
                  onPressed: busy ? null : searchOne,
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
              ],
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
              title: const Text('Teman bisa menemukan saya'),
              subtitle: const Text(
                'Lewat email atau nomor HP terverifikasi yang mereka simpan.',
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
                  'accepted' => const Chip(label: Text('Teman')),
                  'pending_sent' => const Chip(label: Text('Menunggu')),
                  'pending_received' => const Chip(
                    label: Text('Minta berteman'),
                  ),
                  _ => FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed: busy ? null : () => add(m),
                    child: const Text('Tambah'),
                  ),
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// Communities: browse, search, create, join.
/// Share sheet (WhatsApp / email / copy) inviting people to [c].
Future<void> shareCommunity(BuildContext context, Community c) =>
    showInviteSheet(
      context,
      title: 'Bagikan komunitas',
      subject: 'Gabung komunitas ${c.name} di Kumpaw',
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
  }

  Future<void> create() async {
    // 0.5.8: a full page instead of a dialog, so the form and the "Buat"
    // button stay reachable with the keyboard open (tablets in landscape)
    // and server errors (e.g. daily limit) show inside the form.
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => CommunityFormScreen(backend: api)),
    );
    if (id == null) return;
    await run(load);
    if (!mounted) return;
    final c = items.where((x) => x.id == id).firstOrNull;
    if (c == null) return;
    final share = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Komunitas dibuat! 🎉'),
        content: Text(
          'Ajak teman bergabung ke "${c.name}" lewat WhatsApp atau email.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Nanti saja'),
          ),
          FilledButton.icon(
            key: const ValueKey('share-new-community'),
            onPressed: () => Navigator.pop(d, true),
            icon: const Icon(Icons.share_rounded),
            label: const Text('Bagikan'),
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
      appBar: AppBar(title: const Text('Komunitas')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null, // several tabs with buttons stay mounted (IndexedStack)
        key: const ValueKey('create-community'),
        onPressed: busy ? null : create,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Buat komunitas'),
      ),
      body: RefreshIndicator(
        onRefresh: () => run(load),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            TextField(
              controller: search,
              decoration: const InputDecoration(
                hintText: 'Cari komunitas',
                prefixIcon: Icon(Icons.search_rounded),
              ),
              onSubmitted: (_) => run(load),
            ),
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty) Text(status),
            const SizedBox(height: 12),
            if (mine.isNotEmpty) ...[
              Text('Komunitas saya', style: t.titleMedium),
              for (final c in mine) _tile(c),
              const SizedBox(height: 12),
            ],
            Text('Jelajahi', style: t.titleMedium),
            if (others.isEmpty && !busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'Belum ada komunitas lain. Jadilah yang pertama membuatnya! 🐶🐱',
                  textAlign: TextAlign.center,
                ),
              ),
            for (final c in others) _tile(c),
          ],
        ),
      ),
    );
  }

  Widget _tile(Community c) => Card(
    child: ListTile(
      leading: CircleAvatar(
        backgroundColor: c.isMember ? KumpawColors.peach : KumpawColors.butter,
        child: Text(c.name.characters.first.toUpperCase()),
      ),
      title: Text(c.name),
      subtitle: Text(
        [
          '${c.memberCount} anggota',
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
                  : () => run(() async {
                      await api.joinCommunity(c.id);
                      await load();
                    }),
              child: const Text('Gabung'),
            ),
      onTap: c.isMember ? () => open(c) : null,
    ),
  );
}

/// Create a community, or edit the name and description of one you own.
/// Create returns the new id; edit returns the updated [Community].
class CommunityFormScreen extends StatefulWidget {
  final Backend backend;
  final Community? existing;
  const CommunityFormScreen({super.key, required this.backend, this.existing});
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
  bool get editing => widget.existing != null;

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    super.dispose();
  }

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
      if (editing) {
        final c = widget.existing!;
        await widget.backend.updateCommunity(c.id, n, d);
        if (!mounted) return;
        Navigator.pop(
          context,
          Community(
            id: c.id,
            name: n.replaceAll(RegExp(r'\s+'), ' '),
            description: d.isEmpty ? null : d,
            memberCount: c.memberCount,
            isMember: c.isMember,
            isOwner: c.isOwner,
          ),
        );
      } else {
        final id = await widget.backend.createCommunity(n, d);
        if (mounted) Navigator.pop(context, id);
      }
    } catch (err) {
      if (mounted) setState(() => serverError = friendlyError(err));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = editing ? 'Simpan' : 'Buat';
    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? 'Ubah info komunitas' : 'Buat komunitas'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  key: const ValueKey('community-name'),
                  controller: name,
                  maxLength: 60,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'Nama komunitas',
                    hintText: 'mis. Kucing Bekasi',
                    errorText: error,
                  ),
                ),
                TextField(
                  key: const ValueKey('community-description'),
                  controller: description,
                  maxLength: 500,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Deskripsi (opsional)',
                    hintText: 'Untuk siapa komunitas ini, jadwal kumpul, dll.',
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
                  onPressed: busy ? null : save,
                  child: Text(label),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Group chat inside a community. Long-press a message to report or delete.
class CommunityChatScreen extends StatefulWidget {
  final Backend backend;
  final Community community;
  const CommunityChatScreen({
    super.key,
    required this.backend,
    required this.community,
  });
  @override
  State<CommunityChatScreen> createState() => _CommunityChatScreenState();
}

class _CommunityChatScreenState extends State<CommunityChatScreen>
    with BusyMixin {
  final input = TextEditingController();
  List<CommunityMessage> messages = [];
  StreamSubscription<void>? sub;
  Backend get api => widget.backend;
  late Community c = widget.community;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
    sub = api.communityEvents(c.id).listen((_) => run(load));
  }

  @override
  void dispose() {
    sub?.cancel();
    input.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final rows = await api.communityMessages(c.id);
    if (mounted) setState(() => messages = rows);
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

  Future<void> actions(CommunityMessage m) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (m.mine || c.isOwner)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('Hapus pesan'),
                onTap: () => Navigator.pop(context, 'delete'),
              ),
            if (!m.mine)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Laporkan pesan'),
                onTap: () => Navigator.pop(context, 'report'),
              ),
          ],
        ),
      ),
    );
    if (choice == 'delete') {
      await run(() async {
        await api.deleteCommunityMessage(m.id);
        await load();
      });
    } else if (choice == 'report') {
      if (!mounted) return;
      final reason = await pickReportReason(context);
      if (reason == null) return;
      await run(() async {
        await api.reportCommunityMessage(m.id, reason);
        if (mounted) setState(() => status = 'Terima kasih, laporan terkirim.');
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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(c.name),
      actions: [
        IconButton(
          key: const ValueKey('community-share'),
          tooltip: 'Bagikan komunitas',
          onPressed: () => shareCommunity(context, c),
          icon: const Icon(Icons.share_rounded),
        ),
        IconButton(
          key: const ValueKey('community-info'),
          tooltip: 'Info komunitas',
          onPressed: busy ? null : openInfo,
          icon: const Icon(Icons.info_outline_rounded),
        ),
      ],
    ),
    body: Column(
      children: [
        if (busy) const LinearProgressIndicator(),
        if (status.isNotEmpty)
          Padding(padding: const EdgeInsets.all(8), child: Text(status)),
        Expanded(
          child: messages.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'Belum ada pesan. Sapa anggota lain! 👋',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView(
                  key: const ValueKey('community-messages'),
                  // Newest at the bottom and on screen when the chat opens.
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final m in messages.reversed)
                      Align(
                        alignment: m.mine
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: GestureDetector(
                          onTap: () => actions(m),
                          onLongPress: () => actions(m),
                          onSecondaryTap: () => actions(m),
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 300),
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: m.mine
                                  ? KumpawColors.myBubble
                                  : KumpawColors.theirBubble,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!m.mine)
                                  Text(
                                    m.authorName,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: KumpawColors.tealDark,
                                    ),
                                  ),
                                Text(m.body),
                                const SizedBox(height: 2),
                                Text(
                                  chatTime(m.createdAt),
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(color: KumpawColors.inkSoft),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('community-input'),
                    controller: input,
                    maxLength: 2000,
                    minLines: 1,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      hintText: 'Tulis pesan…',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'Kirim',
                  onPressed: busy ? null : send,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// Asks why a message or user is reported. Null when cancelled.
Future<String?> pickReportReason(BuildContext context) =>
    showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('Kenapa dilaporkan?')),
            for (final r in reportReasons)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: Text(r),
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
      status = 'Info komunitas disimpan.';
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

  Future<void> remove(CommunityMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Keluarkan ${m.displayName}?'),
        content: const Text(
          'Anggota ini dikeluarkan dan diblokir dari komunitas, sehingga tidak '
          'bisa bergabung lagi atau membaca pesan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            key: const ValueKey('confirm-remove'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Keluarkan'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.removeCommunityMember(c.id, m.userId);
      await load();
      if (mounted) {
        setState(() => status = '${m.displayName} dikeluarkan.');
      }
    });
  }

  Future<void> leaveOrDelete() async {
    final owner = c.isOwner;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(owner ? 'Hapus komunitas?' : 'Keluar dari komunitas?'),
        content: Text(
          owner
              ? 'Semua pesan di "${c.name}" akan terhapus untuk semua anggota.'
              : 'Anda tidak akan melihat pesan "${c.name}" lagi.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 44),
              backgroundColor: KumpawColors.coral,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(owner ? 'Hapus' : 'Keluar'),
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
      appBar: AppBar(title: const Text('Info komunitas')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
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
              label: const Text('Ubah nama & deskripsi'),
            ),
          ],
          const SizedBox(height: 16),
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty) Text(status),
          Text('Anggota (${members.length})', style: t.titleMedium),
          for (final m in members)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: KumpawColors.peach,
                child: Text(m.displayName.characters.first.toUpperCase()),
              ),
              title: Text(m.displayName),
              subtitle: m.isOwner ? const Text('Pemilik') : null,
              trailing: c.isOwner && !m.isOwner && m.userId != api.myId
                  ? IconButton(
                      key: ValueKey('remove-${m.userId}'),
                      tooltip: 'Keluarkan ${m.displayName}',
                      onPressed: busy ? null : () => remove(m),
                      icon: const Icon(Icons.person_remove_outlined),
                    )
                  : null,
            ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            key: const ValueKey('leave-or-delete'),
            onPressed: busy ? null : leaveOrDelete,
            icon: Icon(
              c.isOwner ? Icons.delete_outline_rounded : Icons.logout_rounded,
            ),
            label: Text(
              c.isOwner ? 'Hapus komunitas' : 'Keluar dari komunitas',
            ),
          ),
        ],
      ),
    );
  }
}
