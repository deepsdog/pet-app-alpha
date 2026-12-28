// "Pengumuman" tab (Pak D 2026-12-28): lost pets, visible to every signed-in
// user, and the announcements of the communities the user joined.
import 'package:flutter/material.dart';

import '../l10n/language.dart' show tr;
import '../l10n/language_picker.dart';
import '../services/backend.dart' show Backend;
import '../services/community.dart';
import 'community_media.dart' show CommunityMediaScreen;
import 'community_screens.dart' show CommunityChatScreen, CommunityMessageCard;
import 'connected.dart' show Locator;
import 'lost_pets_screens.dart' show LostPetsView;
import 'social_screens.dart' show BusyMixin, PhotoPicker;

class AnnouncementsTab extends StatefulWidget {
  final Backend backend;
  final Locator locator;
  final PhotoPicker picker;
  final bool mapsEnabled;

  /// On screen. The lists load on the first visit and again on every next.
  final bool active;
  const AnnouncementsTab({
    super.key,
    required this.backend,
    required this.locator,
    required this.picker,
    this.mapsEnabled = true,
    this.active = true,
  });
  @override
  State<AnnouncementsTab> createState() => _AnnouncementsTabState();
}

class _AnnouncementsTabState extends State<AnnouncementsTab> {
  late int visit = widget.active ? 1 : 0;

  @override
  void didUpdateWidget(AnnouncementsTab old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) visit++;
  }

  @override
  Widget build(BuildContext context) {
    if (visit == 0) return const SizedBox.shrink();
    final lost = widget.backend.lostPets;
    return DefaultTabController(
      length: lost == null ? 1 : 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Pengumuman')),
          actions: const [LanguageButton()],
          bottom: TabBar(
            tabs: [
              if (lost != null)
                Tab(key: const Key('news-lost'), text: tr('Pet hilang')),
              Tab(key: const Key('news-community'), text: tr('Komunitas')),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          child: TabBarView(
            children: [
              if (lost != null)
                LostPetsView(
                  backend: widget.backend,
                  lost: lost,
                  locator: widget.locator,
                  picker: widget.picker,
                  mapsEnabled: widget.mapsEnabled,
                  visit: visit,
                ),
              CommunityAnnouncementsView(backend: widget.backend, visit: visit),
            ],
          ),
        ),
      ),
    );
  }
}

/// Newest first; a tap opens the community.
class CommunityAnnouncementsView extends StatefulWidget {
  final Backend backend;
  final int visit;
  const CommunityAnnouncementsView({
    super.key,
    required this.backend,
    this.visit = 0,
  });
  @override
  State<CommunityAnnouncementsView> createState() =>
      _CommunityAnnouncementsViewState();
}

class _CommunityAnnouncementsViewState extends State<CommunityAnnouncementsView>
    with BusyMixin {
  List<CommunityAnnouncement> rows = const [];
  bool loaded = false;

  void _reload() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) run(load);
  });

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void didUpdateWidget(CommunityAnnouncementsView old) {
    super.didUpdateWidget(old);
    if (old.visit != widget.visit) _reload();
  }

  Future<void> load() async {
    final r = await widget.backend.communityAnnouncements();
    if (!mounted) return;
    setState(() {
      rows = r;
      loaded = true;
    });
  }

  Future<void> open(CommunityAnnouncement a) async {
    Community? community;
    await run(() async {
      final all = await widget.backend.communities('');
      community =
          all.where((c) => c.id == a.communityId).firstOrNull ??
          Community(id: a.communityId, name: a.communityName, isMember: true);
    });
    final c = community;
    if (c == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            CommunityChatScreen(backend: widget.backend, community: c),
      ),
    );
    if (mounted) await run(load);
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () => run(load),
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        if (busy) const LinearProgressIndicator(),
        if (status.isNotEmpty) Text(status),
        if (loaded && rows.isEmpty)
          Padding(
            key: const Key('community-news-empty'),
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              '${tr('Belum ada pengumuman dari komunitas yang Anda ikuti.')} '
              '${tr('Bergabunglah di tab Komunitas untuk melihat pengumumannya di sini.')}',
              textAlign: TextAlign.center,
            ),
          ),
        for (final a in rows) ...[
          TextButton.icon(
            key: ValueKey('community-of-${a.message.id}'),
            style: TextButton.styleFrom(alignment: Alignment.centerLeft),
            onPressed: busy ? null : () => open(a),
            icon: const Icon(Icons.groups_rounded),
            label: Text(a.communityName, overflow: TextOverflow.ellipsis),
          ),
          CommunityMessageCard(
            backend: widget.backend,
            message: a.message,
            onMenu: (_) => open(a),
            onMedia: (m) => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    CommunityMediaScreen(backend: widget.backend, message: m),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    ),
  );
}
