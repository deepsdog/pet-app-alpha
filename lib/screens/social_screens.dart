import 'invite.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'community_screens.dart' show FindFriendsCard;

import '../theme.dart';

import 'package:image_picker/image_picker.dart';

import '../services/backend.dart';
import '../services/community.dart' show chatTime;
import '../services/media.dart';
import '../services/pet_details.dart';
import '../services/social.dart';
import 'pet_posts_screens.dart' show ProfilePostsSection;
import '../l10n/language.dart';

/// Returns raw image bytes chosen by the user, or null if cancelled.
typedef PhotoPicker = Future<Uint8List?> Function();

Future<Uint8List?> pickPhoto() async {
  final file = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    requestFullMetadata: false,
  );
  return file?.readAsBytes();
}

/// Picks, strips metadata, uploads; returns the storage path or null.
Future<String?> uploadPickedPhoto(
  Backend api,
  PhotoPicker picker,
  String kind,
) async {
  final raw = await picker();
  if (raw == null) return null;
  final jpeg = preparePhoto(raw);
  if (jpeg == null) throw StateError('Unsupported image');
  return api.uploadPhoto(kind, jpeg);
}

/// Small helper so every screen handles busy state and safe errors alike.
mixin BusyMixin<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String status = '';
  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

/// Signed photo URLs, reused until shortly before they expire so photos are
/// not downloaded again on every rebuild.
class PhotoUrlCache {
  static final _urls = <String, ({String url, DateTime until})>{};
  static Future<String?> get(Backend backend, String? path) async {
    if (path == null) return null;
    final hit = _urls[path];
    if (hit != null && hit.until.isAfter(DateTime.now())) return hit.url;
    final url = await backend.photoUrl(path);
    if (url != null) {
      // Signed for 60 minutes; refresh after 50.
      _urls[path] = (
        url: url,
        until: DateTime.now().add(const Duration(minutes: 50)),
      );
    }
    return url;
  }

  static void clear() => _urls.clear();
}

class PhotoBox extends StatefulWidget {
  final Backend backend;
  final String? path;
  final double size;
  const PhotoBox({
    super.key,
    required this.backend,
    required this.path,
    this.size = 96,
  });
  @override
  State<PhotoBox> createState() => _PhotoBoxState();
}

class _PhotoBoxState extends State<PhotoBox> {
  late Future<String?> url;

  @override
  void initState() {
    super.initState();
    url = PhotoUrlCache.get(widget.backend, widget.path);
  }

  @override
  void didUpdateWidget(PhotoBox old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      url = PhotoUrlCache.get(widget.backend, widget.path);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: url,
    builder: (context, snap) => ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: snap.data == null
            ? const ColoredBox(
                color: KumpawColors.mint,
                child: Icon(Icons.pets),
              )
            : Image.network(
                snap.data!,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                semanticLabel: tr('Foto'),
              ),
      ),
    ),
  );
}

/// Edit own pet showcase: photo and short bio.
class PetEditorScreen extends StatefulWidget {
  final Backend backend;
  final PhotoPicker picker;
  final String petId, name;
  final String? bio;
  const PetEditorScreen({
    super.key,
    required this.backend,
    required this.picker,
    required this.petId,
    required this.name,
    this.bio,
  });
  @override
  State<PetEditorScreen> createState() => _PetEditorScreenState();
}

class _PetEditorScreenState extends State<PetEditorScreen> with BusyMixin {
  late final bio = TextEditingController(text: widget.bio ?? '');
  String? photoPath;

  // Detailed profile (all optional).
  static Map<String, (String, int)> get _fields => {
    'registered_name': (tr('Nama stamboom'), 100),
    'registry': (tr('Registri, mis. PERKIN, FCI, ICA, CFA'), 50),
    'registration_number': (tr('Nomor registrasi'), 50),
    'color_markings': (tr('Warna & tanda'), 100),
    'sire_name': (tr('Nama ayah'), 100),
    'dam_name': (tr('Nama induk'), 100),
    'weight_kg': (tr('Berat (kg)'), 6),
    'temperament': (tr('Temperamen'), 200),
    'titles': (tr('Gelar & prestasi'), 300),
    'microchip_number': (tr('Nomor mikrocip'), 23),
  };
  final text = {for (final k in _fields.keys) k: TextEditingController()};
  String? sex;
  bool? neutered;
  DateTime? birthDate;
  bool registrationPublic = false, microchipPublic = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(loadDetails));
  }

  Future<void> loadDetails() async {
    final d = await widget.backend.petDetails(widget.petId);
    if (!mounted) return;
    setState(() {
      final row = d.toRow();
      for (final e in text.entries) {
        e.value.text = row[e.key] == null ? '' : '${row[e.key]}';
      }
      sex = d.sex;
      neutered = d.neutered;
      birthDate = d.birthDate;
      registrationPublic = d.registrationPublic;
      microchipPublic = d.microchipPublic;
    });
  }

  PetDetails collect() {
    String? v(String k) =>
        text[k]!.text.trim().isEmpty ? null : text[k]!.text.trim();
    return PetDetails(
      registeredName: v('registered_name'),
      registry: v('registry'),
      registrationNumber: v('registration_number'),
      registrationPublic: registrationPublic,
      sex: sex,
      birthDate: birthDate,
      colorMarkings: v('color_markings'),
      microchipNumber: v('microchip_number')?.replaceAll(' ', ''),
      microchipPublic: microchipPublic,
      sireName: v('sire_name'),
      damName: v('dam_name'),
      neutered: neutered,
      weightKg: v('weight_kg') == null
          ? null
          : double.tryParse(v('weight_kg')!.replaceAll(',', '.')) ?? -1,
      temperament: v('temperament'),
      titles: v('titles'),
    );
  }

  Future<void> saveDetails() async {
    final d = collect();
    final err = d.validate();
    if (err != null) {
      setState(() => status = err);
      return;
    }
    await run(() async {
      await widget.backend.savePetDetails(widget.petId, d);
      if (mounted) setState(() => status = tr('Detail tersimpan'));
    });
  }

  Widget field(String key) => TextField(
    key: Key('pet-$key'),
    controller: text[key],
    maxLength: _fields[key]!.$2,
    keyboardType: key == 'weight_kg'
        ? const TextInputType.numberWithOptions(decimal: true)
        : null,
    decoration: InputDecoration(labelText: _fields[key]!.$1, counterText: ''),
  );

  List<Widget> detailForm() => [
    const Divider(),
    Text(
      tr('Detail & stamboom (opsional)'),
      style: Theme.of(context).textTheme.titleMedium,
    ),
    field('registered_name'),
    field('registry'),
    field('registration_number'),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(tr('Tampilkan nomor registrasi ke pengguna lain')),
      value: registrationPublic,
      onChanged: (v) => setState(() => registrationPublic = v),
    ),
    DropdownButton<String?>(
      isExpanded: true,
      key: const Key('pet-sex'),
      value: sex,
      hint: Text(tr('Jenis kelamin')),
      items: [
        DropdownMenuItem<String?>(
          value: null,
          child: Text(tr('Jenis kelamin: -')),
        ),
        ...petSexes.entries.map(
          (e) => DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
        ),
      ],
      onChanged: (v) => setState(() => sex = v),
    ),
    ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        birthDate == null
            ? tr('Tanggal lahir: -')
            : tr('Tanggal lahir: {0}', [isoDate(birthDate!)]),
      ),
      trailing: const Icon(Icons.calendar_today_outlined),
      onTap: () async {
        final now = DateTime.now();
        final picked = await showDatePicker(
          context: context,
          firstDate: DateTime(1950),
          lastDate: now,
          initialDate: birthDate ?? now,
        );
        if (picked != null) setState(() => birthDate = picked);
      },
    ),
    field('color_markings'),
    field('sire_name'),
    field('dam_name'),
    DropdownButton<bool?>(
      isExpanded: true,
      value: neutered,
      items: [
        DropdownMenuItem<bool?>(value: null, child: Text(tr('Steril: -'))),
        DropdownMenuItem<bool?>(value: true, child: Text(tr('Sudah steril'))),
        DropdownMenuItem<bool?>(value: false, child: Text(tr('Belum steril'))),
      ],
      onChanged: (v) => setState(() => neutered = v),
    ),
    field('weight_kg'),
    field('temperament'),
    field('titles'),
    field('microchip_number'),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(tr('Tampilkan nomor mikrocip ke pengguna lain')),
      subtitle: Text(tr('Disarankan tetap mati.')),
      value: microchipPublic,
      onChanged: (v) => setState(() => microchipPublic = v),
    ),
    FilledButton(
      onPressed: busy ? null : saveDetails,
      child: Text(tr('Simpan detail')),
    ),
  ];

  @override
  void dispose() {
    bio.dispose();
    for (final c in text.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Showcase ${widget.name}')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (busy) const LinearProgressIndicator(),
        Text(status),
        if (photoPath != null)
          PhotoBox(backend: widget.backend, path: photoPath, size: 200),
        OutlinedButton.icon(
          onPressed: busy
              ? null
              : () => run(() async {
                  final path = await uploadPickedPhoto(
                    widget.backend,
                    widget.picker,
                    'pets',
                  );
                  if (path == null) return;
                  await widget.backend.setPetPhoto(widget.petId, path);
                  setState(() {
                    photoPath = path;
                    status = tr('Foto tersimpan; metadata lokasi dihapus');
                  });
                }),
          icon: const Icon(Icons.photo_library_outlined),
          label: Text(tr('Pilih foto')),
        ),
        TextField(
          controller: bio,
          maxLength: 500,
          maxLines: 4,
          decoration: InputDecoration(labelText: tr('Cerita singkat')),
        ),
        FilledButton(
          onPressed: busy
              ? null
              : () => run(() async {
                  final err = validateText(bio.text, 500);
                  if (err != null) {
                    setState(() => status = err);
                    return;
                  }
                  await widget.backend.savePetBio(widget.petId, bio.text);
                  if (mounted) setState(() => status = tr('Tersimpan'));
                }),
          child: Text(tr('Simpan')),
        ),
        ...detailForm(),
      ],
    ),
  );
}

/// Another owner's profile and pet showcase, with friend actions.
class OwnerProfileScreen extends StatefulWidget {
  final Backend backend;
  final PhotoPicker picker;
  final String ownerId;
  const OwnerProfileScreen({
    super.key,
    required this.backend,
    required this.ownerId,
    required this.picker,
  });
  @override
  State<OwnerProfileScreen> createState() => _OwnerProfileScreenState();
}

class _OwnerProfileScreenState extends State<OwnerProfileScreen>
    with BusyMixin {
  OwnerProfile? profile;
  Backend get api => widget.backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
  }

  Future<void> load() async {
    final p = await api.ownerProfile(widget.ownerId);
    if (mounted) setState(() => profile = p);
  }

  Widget action(OwnerProfile p) => switch (p.connection) {
    'none' => FilledButton.icon(
      onPressed: busy
          ? null
          : () => run(() async {
              await api.requestConnection(p.ownerId);
              await load();
            }),
      icon: const Icon(Icons.person_add_alt),
      label: Text(tr('Tambah teman')),
    ),
    'pending_sent' => OutlinedButton(
      onPressed: null,
      child: Text(tr('Permintaan terkirim')),
    ),
    'pending_received' => FilledButton(
      onPressed: busy
          ? null
          : () => run(() async {
              await api.respondConnection(p.ownerId, true);
              await load();
            }),
      child: Text(tr('Terima')),
    ),
    'accepted' => FilledButton.icon(
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            backend: api,
            otherId: p.ownerId,
            otherName: p.displayName,
          ),
        ),
      ),
      icon: const Icon(Icons.chat_bubble_outline),
      label: const Text('Chat'),
    ),
    _ => const SizedBox.shrink(),
  };

  @override
  Widget build(BuildContext context) {
    final p = profile;
    return Scaffold(
      appBar: AppBar(title: Text(p?.displayName ?? tr('Profil'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (p == null && !busy && api.posts != null && status.isNotEmpty) ...[
            // Profile closed to this viewer (not a friend, not nearby):
            // only the owner's public posts are shown.
            Text(
              tr(
                'Profil ini hanya untuk teman. Berikut foto & video publiknya.',
              ),
            ),
            const SizedBox(height: 12),
            ProfilePostsSection(
              posts: api.posts!,
              backend: api,
              ownerId: widget.ownerId,
            ),
          ] else
            Text(status),
          if (p != null) ...[
            Row(
              children: [
                PhotoBox(backend: api, path: p.avatarPath, size: 64),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    p.displayName,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            if (p.bio != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(p.bio!),
              ),
            action(p),
            if (api.posts != null) ...[
              const Divider(),
              Text(
                tr('Foto & video anabul'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              ProfilePostsSection(
                posts: api.posts!,
                backend: api,
                ownerId: p.ownerId,
              ),
            ],
            const Divider(),
            Text(
              tr('Peliharaan'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            ...p.pets.map(
              (pet) => Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PhotoBox(backend: api, path: pet.photoPath),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              pet.name,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              [
                                speciesLabel(pet.species),
                                if (pet.breed != null) pet.breed!,
                              ].join(' • '),
                            ),
                            if (pet.bio != null) Text(pet.bio!),
                            ...detailLines(pet.details).map(
                              (l) => Text(
                                '${l.$1}: ${l.$2}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Friend requests and conversations.
class FriendsTab extends StatefulWidget {
  final Backend backend;
  final PhotoPicker picker;
  final UrlOpener openUrl;
  const FriendsTab({
    super.key,
    required this.backend,
    required this.picker,
    this.openUrl = openExternal,
  });
  @override
  State<FriendsTab> createState() => _FriendsTabState();
}

class _FriendsTabState extends State<FriendsTab> with BusyMixin {
  List<Connection> items = [];
  StreamSubscription<void>? sub;
  Backend get api => widget.backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
    sub = api.messageEvents().listen((_) => run(load));
  }

  @override
  void dispose() {
    sub?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    final rows = await api.connections();
    if (mounted) setState(() => items = rows);
  }

  @override
  Widget build(BuildContext context) {
    final incoming = items
        .where((c) => c.status == 'pending_received')
        .toList();
    final friends = items.where((c) => c.status == 'accepted').toList();
    final sent = items.where((c) => c.status == 'pending_sent').toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Teman & Chat')),
        actions: [
          IconButton(
            tooltip: tr('Muat ulang'),
            onPressed: busy ? null : () => run(load),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          InviteCard(open: widget.openUrl),
          const SizedBox(height: 8),
          FindFriendsCard(backend: api, onRequested: () => run(load)),
          const SizedBox(height: 12),
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty) Text(status),
          if (incoming.isNotEmpty)
            Text(
              tr('Permintaan masuk'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ...incoming.map(
            (c) => ListTile(
              title: Text(c.displayName),
              trailing: Wrap(
                children: [
                  IconButton(
                    tooltip: tr('Terima'),
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            await api.respondConnection(c.otherId, true);
                            await load();
                          }),
                    icon: const Icon(Icons.check),
                  ),
                  IconButton(
                    tooltip: tr('Tolak'),
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            await api.respondConnection(c.otherId, false);
                            await load();
                          }),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),
          Text(tr('Teman'), style: Theme.of(context).textTheme.titleMedium),
          if (friends.isEmpty)
            Text(
              tr(
                'Belum ada teman. Cari lewat kontak di atas atau temukan pemilik lain di Beranda. 🐾',
              ),
            ),
          ...friends.map(
            (c) => ListTile(
              leading: const Icon(Icons.person),
              title: Text(c.displayName),
              trailing: c.unread > 0 ? Badge(label: Text('${c.unread}')) : null,
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ChatScreen(
                      backend: api,
                      otherId: c.otherId,
                      otherName: c.displayName,
                    ),
                  ),
                );
                await run(load);
              },
            ),
          ),
          if (sent.isNotEmpty)
            Text(
              tr('Menunggu'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ...sent.map(
            (c) => ListTile(
              title: Text(c.displayName),
              subtitle: Text(tr('Menunggu jawaban')),
            ),
          ),
        ],
      ),
    );
  }
}

/// 1:1 chat with an accepted friend. Live updates via Realtime; manual
/// refresh as fallback.
class ChatScreen extends StatefulWidget {
  final Backend backend;
  final String otherId, otherName;
  const ChatScreen({
    super.key,
    required this.backend,
    required this.otherId,
    required this.otherName,
  });
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with BusyMixin {
  final input = TextEditingController();
  List<ChatMessage> messages = [];
  StreamSubscription<void>? sub;
  Backend get api => widget.backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run(load));
    sub = api.messageEvents().listen((_) => load().catchError((_) {}));
  }

  @override
  void dispose() {
    sub?.cancel();
    input.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final rows = await api.conversation(widget.otherId);
    if (!mounted) return;
    setState(() => messages = rows);
    if (rows.any((m) => !m.mine && !m.read)) await api.markRead(widget.otherId);
  }

  Future<void> send() async {
    final err = validateText(input.text, 4000, required: true);
    if (err != null) {
      setState(() => status = err);
      return;
    }
    await run(() async {
      await api.sendMessage(widget.otherId, input.text);
      input.clear();
      await load();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.otherName),
      actions: [
        IconButton(
          tooltip: tr('Muat ulang'),
          onPressed: busy ? null : () => run(load),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          if (status.isNotEmpty) Text(status),
          Expanded(
            child: ListView(
              key: const ValueKey('dm-messages'),
              // Newest at the bottom and on screen when the chat opens.
              reverse: true,
              padding: const EdgeInsets.all(12),
              children: messages.reversed
                  .map(
                    (m) => Align(
                      alignment: m.mine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Card(
                        color: m.mine
                            ? KumpawColors.myBubble
                            : KumpawColors.theirBubble,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(m.body),
                              const SizedBox(height: 2),
                              Text(
                                m.mine && m.read
                                    ? tr('{0} · Dibaca', [
                                        chatTime(m.createdAt),
                                      ])
                                    : chatTime(m.createdAt),
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: KumpawColors.inkSoft),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: input,
                    maxLength: 4000,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(
                      hintText: tr('Tulis pesan'),
                      counterText: '',
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Kirim'),
                  onPressed: busy ? null : send,
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
