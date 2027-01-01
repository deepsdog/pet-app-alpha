// Owner profile (0.6.5), in Kumpaw's own colours: avatar with
// the Flash paw, numbers, name, bio, buttons, pet circles ("sorotan") that
// filter the grid, and tabs Semua / Video / Anabul.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/discovery_logic.dart' show validateName;
import '../services/flash.dart';
import '../services/kata_kasar.dart';
import '../services/pet_details.dart';
import '../services/pet_posts.dart';
import '../services/profile_links.dart';
import '../services/social.dart';
import '../theme.dart';
import '../wide_layout.dart';
import 'flash_screens.dart';
import 'invite.dart';
import 'pet_posts_screens.dart';
import 'social_feed_screens.dart';
import 'social_screens.dart';

/// Share text for "Bagikan profil" with my own link (048).
String profileLinkMessage(String name, String code) => tr(
  'Yuk berteman dengan saya di Kumpaw, aplikasi komunitas pemilik hewan peliharaan! Buka profil {0} di sini: {1}',
  [name, profileUrl(code)],
);

/// Share text without a link of my own (older server): the display name.
String profileShareMessage(String name, [String url = inviteUrl]) => tr(
  'Yuk berteman dengan saya di Kumpaw, aplikasi komunitas pemilik hewan peliharaan! Nama saya di Kumpaw: {0}. Daftar gratis: {1}',
  [name, url],
);

class ProfileView extends StatefulWidget {
  final Backend backend;
  final String ownerId;
  final PhotoPicker picker;

  /// Buttons for someone else's profile (add friend, chat...).
  final Widget Function(OwnerProfile p, Future<void> Function() reload)?
  actions;

  /// Called with the loaded profile (e.g. to show the name in the app bar).
  final ValueChanged<OwnerProfile>? onLoaded;
  final UrlOpener openUrl;
  const ProfileView({
    super.key,
    required this.backend,
    required this.ownerId,
    this.picker = pickPhoto,
    this.actions,
    this.onLoaded,
    this.openUrl = openExternal,
  });
  @override
  State<ProfileView> createState() => ProfileViewState();
}

class ProfileViewState extends State<ProfileView> {
  OwnerProfile? profile;

  /// Head of a closed profile: name and request status only (046).
  OwnerProfile? stranger;

  /// Code of my own profile link; null until loaded (or an older server).
  String? linkCode;
  PostStats stats = const PostStats(friends: null);
  FlashStatus flashStatus = const FlashStatus();
  int myLiveFlash = 0;
  bool loading = true, closed = false;
  String status = '';
  String? petFilter;
  int tab = 0;

  Backend get api => widget.backend;
  PostsBackend? get posts => api.posts;
  FlashBackend? get flash => api.flash;
  bool get isMe =>
      posts?.myId == widget.ownerId || profile?.connection == 'self';

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    setState(() => loading = true);
    try {
      final p = await api.ownerProfile(widget.ownerId);
      if (!mounted) return;
      setState(() {
        profile = p;
        closed = false;
        status = '';
      });
      widget.onLoaded?.call(p);
    } catch (e) {
      // Not a friend and not nearby: only public posts are shown.
      if (mounted) {
        setState(() {
          closed = true;
          status = friendlyError(e);
        });
      }
      try {
        final s = await api.suggestions?.closedProfile(widget.ownerId);
        if (!mounted) return;
        setState(() => stranger = s);
        if (s != null) widget.onLoaded?.call(s);
      } catch (_) {} // older server
    }
    final links = api.profileLinks;
    if (links != null && isMe && linkCode == null) {
      try {
        final c = await links.myCode();
        if (mounted) setState(() => linkCode = c);
      } catch (_) {} // older server: sharing works without it
    }
    final ps = posts;
    if (ps != null) {
      try {
        final s = await ps.postStats(widget.ownerId);
        if (mounted) setState(() => stats = s);
      } catch (_) {}
    }
    final fl = flash;
    if (fl != null && profile != null) {
      try {
        if (isMe) {
          final mine = await fl.myFlashes();
          if (mounted) {
            setState(() => myLiveFlash = mine.where((f) => f.isLive()).length);
          }
        } else if (profile!.connection == 'accepted') {
          final s = await fl.status(widget.ownerId);
          if (mounted) setState(() => flashStatus = s);
        }
      } catch (_) {} // Flash not on the server yet (migration 018)
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> tapAvatar(OwnerProfile p) async {
    final fl = flash;
    if (fl == null) return;
    if (isMe) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MyFlashScreen(backend: api, flash: fl),
        ),
      );
    } else if (flashStatus.unseen > 0) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          settings: darkSides,
          builder: (_) => FlashViewerScreen(
            backend: api,
            flash: fl,
            ownerId: p.ownerId,
            ownerName: p.displayName,
            ownerAvatar: p.avatarPath,
          ),
        ),
      );
    } else {
      return;
    }
    await reload();
  }

  Future<void> editProfile(OwnerProfile p) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) =>
          EditProfileSheet(backend: api, picker: widget.picker, profile: p),
    );
    // Reload even when closed without saving: the photo may have changed.
    if (saved == true) PhotoUrlCache.clear();
    await reload();
  }

  void say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> copyLink(String code) async {
    await Clipboard.setData(ClipboardData(text: profileUrl(code)));
    say(tr('Link profil disalin.'));
  }

  Future<void> renewLink() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Ganti link profil?')),
        content: Text(
          tr(
            'Link lama langsung berhenti berfungsi, juga bagi orang yang sudah menerimanya. Teman Anda tetap menjadi teman.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            key: const ValueKey('profile-link-renew-yes'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Ganti link')),
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      final code = await api.profileLinks!.myCode(renew: true);
      if (mounted) setState(() => linkCode = code);
      say(tr('Link profil Anda sudah diganti.'));
    } catch (e) {
      say(friendlyError(e));
    }
  }

  Future<void> shareProfile(OwnerProfile p) {
    final code = linkCode;
    if (code == null) {
      return showInviteSheet(
        context,
        open: widget.openUrl,
        title: tr('Bagikan profil'),
        message: profileShareMessage(p.displayName),
      );
    }
    return showInviteSheet(
      context,
      open: widget.openUrl,
      title: tr('Bagikan profil'),
      message: profileLinkMessage(p.displayName, code),
      link: profileUrl(code),
      note: tr(
        'Siapa pun yang membuka link ini dan masuk ke Kumpaw melihat nama dan foto profil Anda, lalu bisa mengirim permintaan pertemanan. Isi profil baru terbuka setelah Anda menerimanya.',
      ),
      more: (sheet) => [
        ListTile(
          key: const ValueKey('profile-link-renew'),
          leading: const CircleAvatar(
            backgroundColor: KumpawColors.butter,
            foregroundColor: KumpawColors.ink,
            child: Icon(Icons.autorenew_rounded),
          ),
          title: Text(tr('Ganti link')),
          subtitle: Text(tr('Bila link tersebar ke orang yang salah.')),
          onTap: () {
            Navigator.pop(sheet);
            renewLink();
          },
        ),
      ],
    );
  }

  Future<void> toggleFlashMute(OwnerProfile p) async {
    final fl = flash;
    if (fl == null) return;
    try {
      await fl.setMute(p.ownerId, !flashStatus.muted);
      if (!mounted) return;
      setState(
        () => flashStatus = FlashStatus(
          unseen: flashStatus.unseen,
          muted: !flashStatus.muted,
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            flashStatus.muted
                ? tr('Flash dari {0} dibisukan', [p.displayName])
                : tr('Flash dari {0} tampil lagi', [p.displayName]),
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final ps = posts;
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (loading) const LinearProgressIndicator(),
          if (closed && stranger != null && widget.actions != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Column(
                key: const ValueKey('closed-profile'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (stranger!.avatarPath != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ClipOval(
                          child: PhotoBox(
                            backend: api,
                            path: stranger!.avatarPath,
                            size: 96,
                          ),
                        ),
                      ),
                    ),
                  Text(
                    stranger!.displayName,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  widget.actions!(stranger!, reload),
                ],
              ),
            ),
          if (closed && ps != null) ...[
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                tr(
                  'Profil ini hanya untuk teman. Berikut foto & video publiknya.',
                ),
              ),
            ),
            ProfilePostsSection(
              posts: ps,
              backend: api,
              ownerId: widget.ownerId,
            ),
          ] else if (closed)
            Padding(padding: const EdgeInsets.all(16), child: Text(status)),
          if (p != null) ...[
            _header(context, p),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(status),
              ),
            if (ps != null && p.pets.isNotEmpty) _highlights(p),
            _tabs(ps != null),
            if (ps != null && isMe && tab == 3) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Text(
                  tr('Hanya Anda yang melihat unggahan tersimpan.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: KumpawColors.inkSoft),
                ),
              ),
              PagedPostGrid(
                key: const ValueKey('saved-grid'),
                keep: (p) => p.saved != false,
                backend: api,
                posts: ps,
                load: (loaded) =>
                    ps.savedPosts(before: loaded.lastOrNull?.createdAt),
                emptyIcon: Icons.bookmark_border_rounded,
                emptyText: tr(
                  'Belum ada yang disimpan. Ketuk ikon pita di bawah foto untuk menyimpannya.',
                ),
              ),
            ] else if (ps != null && tab < 2)
              Padding(
                padding: EdgeInsets.zero,
                child: ProfilePostsSection(
                  key: ValueKey('grid-$tab-$petFilter'),
                  posts: ps,
                  backend: api,
                  ownerId: p.ownerId,
                  showStats: false,
                  petId: petFilter,
                  kind: tab == 1 ? 'video' : null,
                ),
              )
            else
              _pets(context, p),
          ],
        ],
      ),
    );
  }

  Widget _header(BuildContext context, OwnerProfile p) {
    final ringActive = isMe ? myLiveFlash > 0 : flashStatus.unseen > 0;
    final canTapAvatar = flash != null && (isMe || flashStatus.unseen > 0);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Semantics(
                button: canTapAvatar,
                label: isMe
                    ? tr('Foto profil. Ketuk untuk melihat Flash saya')
                    : flashStatus.unseen > 0
                    ? tr('Foto profil. {0} Flash baru, ketuk untuk melihat', [
                        flashStatus.unseen,
                      ])
                    : tr('Foto profil'),
                excludeSemantics: true,
                child: InkWell(
                  key: const ValueKey('profile-avatar'),
                  customBorder: const CircleBorder(),
                  onTap: canTapAvatar ? () => tapAvatar(p) : null,
                  child: FlashRing(
                    backend: api,
                    avatarPath: p.avatarPath,
                    size: 108,
                    active: ringActive,
                    badge: ringActive
                        ? const FlashBadge(icon: Icons.flash_on_rounded)
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    if (posts != null)
                      Flexible(child: ProfileStat(stats.posts, tr('Unggahan'))),
                    if (posts == null)
                      Flexible(child: ProfileStat(p.pets.length, tr('Anabul'))),
                    if (stats.friends != null)
                      Flexible(child: ProfileStat(stats.friends!, tr('Teman'))),
                    if (posts != null)
                      Flexible(child: ProfileStat(stats.likes, tr('Reaksi'))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(p.displayName, style: text.titleLarge),
          if (p.pets.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text.rich(
                TextSpan(
                  children: [
                    const WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: EdgeInsets.only(right: 4),
                        child: Icon(
                          Icons.pets_rounded,
                          size: 16,
                          color: KumpawColors.inkSoft,
                        ),
                      ),
                    ),
                    TextSpan(
                      text: p.pets
                          .map((x) => '${x.name} (${speciesLabel(x.species)})')
                          .join(' · '),
                    ),
                  ],
                ),
                style: const TextStyle(color: KumpawColors.inkSoft),
              ),
            ),
          if (p.bio != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(p.bio!),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (isMe) ...[
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('edit-profile'),
                    onPressed: () => editProfile(p),
                    child: Text(tr('Edit profil')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('share-profile'),
                    onPressed: () => shareProfile(p),
                    child: Text(tr('Bagikan profil')),
                  ),
                ),
              ] else ...[
                if (widget.actions != null)
                  Expanded(child: widget.actions!(p, reload)),
                if (flash != null && p.connection == 'accepted') ...[
                  const SizedBox(width: 8),
                  PopupMenuButton<String>(
                    key: const ValueKey('profile-menu'),
                    tooltip: tr('Menu lainnya'),
                    icon: const Icon(Icons.more_horiz_rounded),
                    onSelected: (_) => toggleFlashMute(p),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'mute',
                        child: Text(
                          flashStatus.muted
                              ? tr('Tampilkan lagi Flash-nya')
                              : tr('Bisukan Flash'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ],
          ),
          if (isMe && linkCode != null)
            TextButton.icon(
              key: const ValueKey('profile-link'),
              onPressed: () => copyLink(linkCode!),
              icon: const Icon(Icons.link_rounded),
              label: Row(
                children: [
                  Expanded(
                    child: Text(
                      profileUrl(linkCode!).replaceFirst('https://', ''),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    Icons.copy_rounded,
                    size: 18,
                    semanticLabel: tr('Salin'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Pet circles: tap one to see only that pet's posts.
  Widget _highlights(OwnerProfile p) {
    Widget circle({
      required String key,
      required String label,
      required bool selected,
      required VoidCallback onTap,
      required Widget child,
    }) => Semantics(
      button: true,
      selected: selected,
      label: key == 'highlight-all'
          ? tr('Semua anabul')
          : tr('Hanya unggahan {0}', [label]),
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey(key),
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: SizedBox(
            width: 70,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? KumpawColors.coralDeep
                          : const Color(0xffd9ccc4),
                      width: selected ? 3 : 1.5,
                    ),
                  ),
                  child: ClipOval(child: child),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return SizedBox(
      height: 120,
      child: ListView(
        key: const ValueKey('pet-highlights'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        children: [
          circle(
            key: 'highlight-all',
            label: tr('Semua'),
            selected: petFilter == null,
            onTap: () => setState(() => petFilter = null),
            child: Container(
              width: 58,
              height: 58,
              color: KumpawColors.butter,
              child: const Icon(Icons.pets_rounded, color: KumpawColors.ink),
            ),
          ),
          for (final pet in p.pets)
            circle(
              key: 'highlight-${pet.id}',
              label: pet.name,
              selected: petFilter == pet.id,
              onTap: () => setState(() {
                petFilter = petFilter == pet.id ? null : pet.id;
                if (tab >= 2) tab = 0;
              }),
              child: PhotoBox(backend: api, path: pet.photoPath, size: 58),
            ),
        ],
      ),
    );
  }

  Widget _tabs(bool hasPosts) {
    final items = <(int, IconData, String)>[
      if (hasPosts) (0, Icons.grid_on_rounded, tr('Semua unggahan')),
      if (hasPosts) (1, Icons.smart_display_outlined, tr('Video')),
      (2, Icons.pets_rounded, tr('Profil anabul')),
      if (hasPosts && isMe) (3, Icons.bookmark_border_rounded, tr('Tersimpan')),
    ];
    final current = hasPosts ? tab : 2;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          for (final t in items)
            Expanded(
              child: Tooltip(
                message: t.$3,
                child: Semantics(
                  selected: current == t.$1,
                  button: true,
                  label: t.$3,
                  excludeSemantics: true,
                  child: InkWell(
                    key: ValueKey('profile-tab-${t.$1}'),
                    onTap: () => setState(() => tab = t.$1),
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: current == t.$1
                                ? KumpawColors.coralDeep
                                : const Color(0xffe8ddd6),
                            width: current == t.$1 ? 2.5 : 1,
                          ),
                        ),
                      ),
                      child: Icon(
                        t.$2,
                        color: current == t.$1
                            ? KumpawColors.coralDeep
                            : KumpawColors.inkSoft,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pets(BuildContext context, OwnerProfile p) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (p.pets.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              isMe
                  ? tr('Belum ada hewan. Tambahkan anabul Anda di tab Beranda.')
                  : tr('Belum ada hewan peliharaan.'),
              textAlign: TextAlign.center,
            ),
          ),
        for (final pet in p.pets) PetShowcaseCard(backend: api, pet: pet),
      ],
    ),
  );
}

class ProfileStat extends StatelessWidget {
  final int value;
  final String label;
  const ProfileStat(this.value, this.label, {super.key});
  @override
  Widget build(BuildContext context) => Semantics(
    label: '$value $label',
    excludeSemantics: true,
    child: Column(
      children: [
        Text(
          compactCount(value),
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          style: const TextStyle(color: KumpawColors.inkSoft),
        ),
      ],
    ),
  );
}

/// 999, 1,2 rb, 12 rb, 1,5 jt (Indonesian short numbers).
String compactCount(int n) {
  String one(double v) {
    final dec = AppLanguage.instance.isEnglish ? '.' : ',';
    final s = v.toStringAsFixed(1).replaceAll('.', dec);
    return s.endsWith('${dec}0') ? s.substring(0, s.length - 2) : s;
  }

  if (n < 1000) return '$n';
  if (n < 10000) return tr('{0} rb', [one(n / 1000)]);
  if (n < 1000000) return tr('{0} rb', [n ~/ 1000]);
  return tr('{0} jt', [one(n / 1000000)]);
}

/// One pet with photo, species/breed, bio and pedigree details.
class PetShowcaseCard extends StatelessWidget {
  final Backend backend;
  final ShowcasePet pet;
  const PetShowcaseCard({super.key, required this.backend, required this.pet});
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PhotoBox(backend: backend, path: pet.photoPath),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(pet.name, style: Theme.of(context).textTheme.titleMedium),
                Text(
                  [pet.species, if (pet.breed != null) pet.breed!].join(' • '),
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
  );
}

/// Name, bio and profile photo in one sheet ("Edit profil").
class EditProfileSheet extends StatefulWidget {
  final Backend backend;
  final PhotoPicker picker;
  final OwnerProfile profile;
  const EditProfileSheet({
    super.key,
    required this.backend,
    required this.picker,
    required this.profile,
  });
  @override
  State<EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<EditProfileSheet> {
  late final name = TextEditingController(text: widget.profile.displayName);
  late final bio = TextEditingController(text: widget.profile.bio ?? '');
  late String? avatar = widget.profile.avatarPath;
  bool busy = false;
  String status = '';

  @override
  void dispose() {
    name.dispose();
    bio.dispose();
    super.dispose();
  }

  Future<void> guard(Future<void> Function() f) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> photo() => guard(() async {
    final path = await uploadPickedPhoto(
      widget.backend,
      widget.picker,
      'avatar',
    );
    if (path == null) return;
    await widget.backend.setAvatar(path);
    if (mounted) setState(() => avatar = path);
  });

  Future<void> save() async {
    final err =
        validateName(name.text) ??
        validateText(bio.text, 300) ??
        (mengandungKataKasar(name.text)
            ? pesanNamaKasar
            : mengandungKataKasar(bio.text)
            ? pesanTeksKasar
            : null);
    if (err != null) {
      setState(() => status = err);
      return;
    }
    await guard(() async {
      if (name.text.trim() != widget.profile.displayName) {
        await widget.backend.saveProfile(name.text);
      }
      if (bio.text.trim() != (widget.profile.bio ?? '')) {
        await widget.backend.saveBio(bio.text);
      }
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Edit profil'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Center(
              child: ClipOval(
                child: PhotoBox(
                  key: ValueKey(avatar),
                  backend: widget.backend,
                  path: avatar,
                  size: 88,
                ),
              ),
            ),
            TextButton.icon(
              key: const ValueKey('edit-avatar'),
              onPressed: busy ? null : photo,
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(tr('Ganti foto profil')),
            ),
            TextField(
              key: const ValueKey('edit-name'),
              controller: name,
              maxLength: 50,
              decoration: InputDecoration(labelText: tr('Nama')),
            ),
            TextField(
              key: const ValueKey('edit-bio'),
              controller: bio,
              maxLength: 300,
              maxLines: 3,
              decoration: InputDecoration(labelText: tr('Bio')),
            ),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  status,
                  style: const TextStyle(color: KumpawColors.coralDeep),
                ),
              ),
            if (busy) const LinearProgressIndicator(),
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('edit-save'),
              onPressed: busy ? null : save,
              child: Text(tr('Simpan')),
            ),
          ],
        ),
      ),
    ),
  );
}
