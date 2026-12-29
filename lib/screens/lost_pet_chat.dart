// Chat on a lost-pet announcement (migration 044), in place of a phone
// number: text, photos (EXIF/GPS removed) and a location that the sender
// picks. Everybody who can open the announcement reads it.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../l10n/language.dart' show tr;
import '../services/backend.dart' show friendlyError;
import '../services/community.dart' show chatTime;
import '../services/lost_pets.dart';
import '../services/maps_link.dart';
import '../services/media.dart';
import '../theme.dart';
import 'area_map.dart' show appPackage, mapStyle;
import 'community_screens.dart' show pickReportReason;
import 'live_location_screens.dart' show PreciseLocator;
import 'lost_pets_screens.dart' show LostPhoto;
import 'social_screens.dart' show PhotoPicker;

/// Messages and the unsent message of one announcement.
class LostChat extends ChangeNotifier {
  final LostPetsBackend lost;
  final String alertId;
  LostChat(this.lost, this.alertId);

  List<LostPetMessage> messages = const [];
  bool loaded = false, more = false, busy = false;
  String status = '';
  final input = TextEditingController();
  Uint8List? photo;
  LatLng? point;
  bool _loading = false, _closed = false;

  @override
  void dispose() {
    _closed = true;
    input.dispose();
    super.dispose();
  }

  void changed(VoidCallback change) {
    if (_closed) return;
    change();
    notifyListeners();
  }

  /// The newest messages; older ones already on screen are kept.
  Future<void> load() async {
    if (_loading || _closed) return;
    _loading = true;
    try {
      final rows = await lost.messages(alertId);
      changed(() {
        final first = rows.firstOrNull?.createdAt;
        final older = !loaded || first == null
            ? const <LostPetMessage>[]
            : messages.where((m) => m.createdAt.isBefore(first)).toList();
        messages = [...older, ...rows];
        if (older.isEmpty) more = rows.length >= lostChatPage;
        loaded = true;
      });
    } finally {
      _loading = false;
    }
  }

  Future<void> loadOlder() => _run(() async {
    final rows = await lost.messages(
      alertId,
      before: messages.firstOrNull?.createdAt,
    );
    changed(() {
      messages = [...rows, ...messages];
      more = rows.length >= lostChatPage;
    });
  });

  Future<bool> _run(Future<void> Function() action) async {
    if (busy) return false;
    changed(() {
      busy = true;
      status = '';
    });
    try {
      await action();
      return true;
    } catch (e) {
      changed(() => status = friendlyError(e));
      return false;
    } finally {
      changed(() => busy = false);
    }
  }

  /// True when the message was sent. A failed one stays in the input.
  Future<bool> send() async {
    final text = input.text.trim();
    if (text.isEmpty && photo == null && point == null) return false;
    final sent = await _run(
      () => lost.sendMessage(
        alertId,
        body: text,
        photoJpeg: photo,
        lat: point?.latitude,
        lng: point?.longitude,
      ),
    );
    if (!sent || _closed) return sent;
    changed(() {
      input.clear();
      photo = null;
      point = null;
    });
    await _run(load);
    return true;
  }

  Future<void> delete(LostPetMessage m) => _run(() async {
    await lost.deleteMessage(m.id);
    changed(() => messages = messages.where((x) => x.id != m.id).toList());
  });

  Future<void> report(LostPetMessage m, String reason) => _run(() async {
    await lost.reportMessage(m.id, reason);
    changed(() => status = tr('Terima kasih, laporan terkirim.'));
  });

  Future<void> block(LostPetMessage m) => _run(() async {
    await lost.blockUser(m.authorId);
    changed(
      () => messages = messages.where((x) => x.authorId != m.authorId).toList(),
    );
  });
}

/// The messages, below the details of the announcement.
class LostChatMessages extends StatelessWidget {
  final LostChat chat;
  final bool canWrite;
  final ValueChanged<Uri> onOpen;
  const LostChatMessages({
    super.key,
    required this.chat,
    required this.canWrite,
    required this.onOpen,
  });

  Future<void> _menu(BuildContext context, LostPetMessage m) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (code, icon, label) in [
              if (m.canDelete)
                ('delete', Icons.delete_outline_rounded, tr('Hapus pesan')),
              if (!m.mine)
                ('report', Icons.flag_outlined, tr('Laporkan pesan')),
              if (!m.mine)
                (
                  'block',
                  Icons.block_rounded,
                  tr('Blokir {0}', [m.authorName]),
                ),
            ])
              ListTile(
                key: Key('lost-message-$code'),
                leading: Icon(icon),
                title: Text(label),
                onTap: () => Navigator.pop(c, code),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'delete':
        await chat.delete(m);
      case 'report':
        final reason = await pickReportReason(context);
        if (reason != null) await chat.report(m, reason);
      case 'block':
        final yes = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(tr('Blokir {0}?', [m.authorName])),
            content: Text(
              tr(
                'Anda dan {0} tidak bisa lagi saling melihat atau mengirim pesan.',
                [m.authorName],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(tr('Batal')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(tr('Blokir')),
              ),
            ],
          ),
        );
        if (yes == true) await chat.block(m);
    }
  }

  Widget _bubble(BuildContext context, LostPetMessage m) {
    final small = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: KumpawColors.inkSoft);
    final maps = m.lat != null && m.lng != null
        ? mapsUri(m.lat!, m.lng!)
        : MapsLink.tryParse(m.body)?.url;
    return Align(
      key: ValueKey('lost-message-${m.id}'),
      alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Card(
          color: m.mine ? KumpawColors.myBubble : KumpawColors.theirBubble,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onLongPress: () => _menu(context, m),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          m.byOwner
                              ? tr('{0} (pemilik)', [m.authorName])
                              : m.authorName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        key: Key('lost-message-menu-${m.id}'),
                        tooltip: tr('Pilihan pesan'),
                        onPressed: () => _menu(context, m),
                        icon: const Icon(Icons.more_vert_rounded, size: 18),
                      ),
                    ],
                  ),
                  if (m.photoPath != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 8, bottom: 6),
                      child: Semantics(
                        button: true,
                        label: tr('Foto dari {0}', [m.authorName]),
                        child: InkWell(
                          key: Key('lost-message-photo-${m.id}'),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => _PhotoScreen(chat.lost, m),
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: LostPhoto(chat.lost, m.photoPath, size: 220),
                          ),
                        ),
                      ),
                    ),
                  if (m.body.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(m.body),
                    ),
                  if (maps != null)
                    TextButton.icon(
                      key: Key('lost-message-map-${m.id}'),
                      onPressed: () => onOpen(maps),
                      icon: const Icon(Icons.place_rounded),
                      label: Text(tr('Buka di Google Maps')),
                    ),
                  Text(
                    m.hidden
                        ? '${chatTime(m.createdAt)} • ${tr('Disembunyikan (ditinjau)')}'
                        : chatTime(m.createdAt),
                    style: small,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('Chat pengumuman'),
          key: const Key('lost-chat-title'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          tr(
            'Terlihat oleh semua pengguna Kumpaw. Jangan tulis nomor telepon atau alamat rumah.',
          ),
          style: const TextStyle(color: KumpawColors.inkSoft, fontSize: 13),
        ),
        const SizedBox(height: 8),
        if (chat.more)
          TextButton(
            key: const Key('lost-chat-older'),
            onPressed: chat.busy ? null : chat.loadOlder,
            child: Text(tr('Muat pesan sebelumnya')),
          ),
        if (chat.loaded && chat.messages.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              canWrite
                  ? tr(
                      'Belum ada pesan. Tulis bila Anda punya info, foto, atau lokasi.',
                    )
                  : tr('Belum ada pesan.'),
            ),
          ),
        for (final m in chat.messages) _bubble(context, m),
      ],
    ),
  );
}

class _PhotoScreen extends StatelessWidget {
  final LostPetsBackend lost;
  final LostPetMessage message;
  const _PhotoScreen(this.lost, this.message);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(message.authorName)),
    body: SafeArea(
      top: false,
      child: InteractiveViewer(
        child: Center(
          child: LayoutBuilder(
            builder: (_, c) => LostPhoto(
              lost,
              message.photoPath,
              size: c.biggest.shortestSide,
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Input at the bottom of the page: photo, location, text.
class LostChatComposer extends StatelessWidget {
  final LostChat chat;
  final PhotoPicker picker;
  final PreciseLocator locator;

  /// Where the map opens: the area of the announcement.
  final LatLng centre;
  final bool mapsEnabled;
  final VoidCallback onSent;
  const LostChatComposer({
    super.key,
    required this.chat,
    required this.picker,
    required this.locator,
    required this.centre,
    required this.mapsEnabled,
    required this.onSent,
  });

  Future<void> _photo() async {
    try {
      final raw = await picker();
      if (raw == null) return;
      final jpeg = preparePhoto(raw);
      chat.changed(() {
        if (jpeg == null) {
          chat.status = tr(
            'Berkas ini bukan foto yang didukung (JPG/PNG/WebP).',
          );
        } else {
          chat.photo = jpeg;
          chat.status = '';
        }
      });
    } catch (e) {
      chat.changed(() => chat.status = friendlyError(e));
    }
  }

  Future<void> _location(BuildContext context) async {
    final p = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute(
        builder: (_) => LostLocationScreen(
          centre: chat.point ?? centre,
          initial: chat.point,
          locator: locator,
          mapsEnabled: mapsEnabled,
        ),
      ),
    );
    if (p != null) chat.changed(() => chat.point = p);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, _) => Material(
      color: KumpawColors.labelBg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (chat.busy) const LinearProgressIndicator(),
            if (chat.status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  chat.status,
                  key: const Key('lost-chat-status'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            if (chat.photo != null || chat.point != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (chat.photo != null)
                      InputChip(
                        key: const Key('lost-chat-photo-chip'),
                        avatar: ClipOval(
                          child: Image.memory(
                            chat.photo!,
                            width: 32,
                            height: 32,
                            fit: BoxFit.cover,
                          ),
                        ),
                        label: Text(tr('Foto')),
                        onDeleted: chat.busy
                            ? null
                            : () => chat.changed(() => chat.photo = null),
                      ),
                    if (chat.point != null)
                      InputChip(
                        key: const Key('lost-chat-location-chip'),
                        avatar: const Icon(
                          Icons.place_rounded,
                          color: KumpawColors.coralDeep,
                        ),
                        label: Text(tr('Lokasi')),
                        onDeleted: chat.busy
                            ? null
                            : () => chat.changed(() => chat.point = null),
                      ),
                  ],
                ),
              ),
            Row(
              children: [
                IconButton(
                  key: const Key('lost-chat-photo'),
                  tooltip: tr('Kirim foto'),
                  onPressed: chat.busy ? null : _photo,
                  icon: const Icon(
                    Icons.add_a_photo_outlined,
                    color: KumpawColors.coralDeep,
                  ),
                ),
                IconButton(
                  key: const Key('lost-chat-location'),
                  tooltip: tr('Bagikan lokasi'),
                  onPressed: chat.busy ? null : () => _location(context),
                  icon: const Icon(
                    Icons.add_location_alt_outlined,
                    color: KumpawColors.coralDeep,
                  ),
                ),
                Expanded(
                  child: TextField(
                    key: const Key('lost-chat-input'),
                    controller: chat.input,
                    maxLength: maxLostMessage,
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
                  key: const Key('lost-chat-send'),
                  tooltip: tr('Kirim'),
                  onPressed: chat.busy
                      ? null
                      : () async {
                          if (await chat.send()) onSent();
                        },
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// Pick the point to share: tap the map or use the device location. Pops it.
class LostLocationScreen extends StatefulWidget {
  final LatLng centre;
  final LatLng? initial;
  final PreciseLocator locator;
  final bool mapsEnabled;
  const LostLocationScreen({
    super.key,
    required this.centre,
    required this.locator,
    this.initial,
    this.mapsEnabled = true,
  });
  @override
  State<LostLocationScreen> createState() => _LostLocationScreenState();
}

class _LostLocationScreenState extends State<LostLocationScreen> {
  late LatLng? point = widget.initial;
  final map = MapController();
  bool busy = false;
  String status = '';

  @override
  void dispose() {
    map.dispose();
    super.dispose();
  }

  Future<void> useMine() async {
    setState(() {
      busy = true;
      status = '';
    });
    try {
      final pos = await widget.locator();
      if (!mounted) return;
      if (pos.lat == null || pos.lng == null) {
        setState(() => status = pos.error ?? tr('Lokasi tidak tersedia'));
        return;
      }
      final p = LatLng(pos.lat!, pos.lng!);
      setState(() => point = p);
      if (widget.mapsEnabled) map.move(p, 16);
    } catch (_) {
      if (mounted) setState(() => status = tr('Lokasi tidak tersedia'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = mapStyle();
    return Scaffold(
      appBar: AppBar(title: Text(tr('Bagikan lokasi'))),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            if (widget.mapsEnabled)
              Expanded(
                child: FlutterMap(
                  mapController: map,
                  options: MapOptions(
                    initialCenter: widget.centre,
                    initialZoom: 15,
                    maxZoom: 18,
                    onTap: (_, p) => setState(() => point = p),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: style.url,
                      userAgentPackageName: appPackage,
                    ),
                    if (point != null)
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: point!,
                            width: 44,
                            height: 44,
                            alignment: Alignment.topCenter,
                            child: const Icon(
                              Icons.location_on_rounded,
                              size: 44,
                              color: KumpawColors.coralDeep,
                            ),
                          ),
                        ],
                      ),
                    SimpleAttributionWidget(source: Text(style.attribution)),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    status.isNotEmpty
                        ? status
                        : point != null
                        ? tr('Lokasi ditandai.')
                        : tr('Ketuk peta atau pakai lokasi Anda sekarang.'),
                    key: const Key('lost-location-status'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tr(
                      'Titik ini terlihat oleh semua pengguna yang membuka pengumuman. Jangan tandai rumah Anda.',
                    ),
                    style: const TextStyle(
                      color: KumpawColors.labelText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('lost-location-mine'),
                    onPressed: busy ? null : useMine,
                    icon: const Icon(Icons.my_location_rounded),
                    label: Text(tr('Pakai lokasi saya sekarang')),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: const Key('lost-location-done'),
                    onPressed: busy || point == null
                        ? null
                        : () => Navigator.pop(context, point),
                    child: Text(tr('Lampirkan lokasi')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
