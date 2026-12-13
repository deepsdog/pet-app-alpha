// Flash (0.6.5, migration 018): a quick photo taken with the camera, sent to
// all friends. It disappears for a friend after they open it, and for
// everyone after 24 hours. The owner keeps a private archive for 7 days.
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/language.dart';
import 'kata_kasar.dart';
import 'media.dart';

const flashBucket = 'flash';

/// Limits mirrored from private.settings (the server checks them again).
const maxFlashCaption = 100;
const maxFlashEdge = 1080;
const maxFlashBytes = 1024 * 1024;

/// Reactions a friend can give (code, emoji).
const flashReactions = <(String, String)>[
  ('love', '❤️'),
  ('haha', '😂'),
  ('wow', '😮'),
  ('sad', '😢'),
  ('paw', '🐾'),
];

/// Label of a reaction for screen readers.
String reactionLabel(String code) => switch (code) {
  'love' => tr('Suka sekali'),
  'haha' => tr('Lucu'),
  'wow' => tr('Wah'),
  'sad' => tr('Sedih'),
  _ => tr('Tos kaki'),
};

String? reactionEmoji(String? code) {
  for (final r in flashReactions) {
    if (r.$1 == code) return r.$2;
  }
  return null;
}

/// Opens the camera (not the gallery: a Flash is taken right now).
typedef FlashCamera = Future<Uint8List?> Function();

Future<Uint8List?> takeFlashPhoto() async {
  final file = await ImagePicker().pickImage(
    source: ImageSource.camera,
    preferredCameraDevice: CameraDevice.rear,
    requestFullMetadata: false,
  );
  return file?.readAsBytes();
}

/// Re-encoded JPEG, max 1080 px, all EXIF (incl. GPS) removed.
Uint8List prepareFlashPhoto(Uint8List raw) {
  final jpeg = preparePhoto(raw, maxEdge: maxFlashEdge);
  if (jpeg == null) throw FlashError(tr('Foto tidak bisa dibaca.'));
  if (jpeg.length > maxFlashBytes) {
    throw FlashError(tr('Foto terlalu besar. Coba ambil lagi.'));
  }
  return jpeg;
}

class FlashError implements Exception {
  final String message;
  const FlashError(this.message);
  @override
  String toString() => message;
}

/// A friend with Flash I have not opened yet (circle above the feed).
class FlashTrayItem {
  final String ownerId, ownerName;
  final String? ownerAvatar;
  final int unseen;
  final DateTime latestAt;
  const FlashTrayItem({
    required this.ownerId,
    required this.ownerName,
    required this.unseen,
    required this.latestAt,
    this.ownerAvatar,
  });
  factory FlashTrayItem.fromRow(Map<String, dynamic> r) => FlashTrayItem(
    ownerId: '${r['owner_id']}',
    ownerName: '${r['owner_name']}',
    ownerAvatar: r['owner_avatar'] as String?,
    unseen: (r['unseen'] as num?)?.toInt() ?? 0,
    latestAt: DateTime.parse('${r['latest_at']}'),
  );
}

/// One unopened Flash of a friend (the picture comes from [FlashBackend.open]).
class FriendFlash {
  final String id;
  final String? caption;
  final DateTime createdAt, expiresAt;
  const FriendFlash({
    required this.id,
    required this.createdAt,
    required this.expiresAt,
    this.caption,
  });
  factory FriendFlash.fromRow(Map<String, dynamic> r) => FriendFlash(
    id: '${r['id']}',
    caption: r['caption'] as String?,
    createdAt: DateTime.parse('${r['created_at']}'),
    expiresAt: DateTime.parse('${r['expires_at']}'),
  );
}

/// My own Flash in the archive.
class MyFlash {
  final String id, mediaPath;
  final String? caption;
  final DateTime createdAt, expiresAt;
  final int views, reactions;
  const MyFlash({
    required this.id,
    required this.mediaPath,
    required this.createdAt,
    required this.expiresAt,
    this.caption,
    this.views = 0,
    this.reactions = 0,
  });

  /// Still visible to friends who have not opened it.
  bool isLive([DateTime? now]) => expiresAt.isAfter(now ?? DateTime.now());

  factory MyFlash.fromRow(Map<String, dynamic> r) => MyFlash(
    id: '${r['id']}',
    mediaPath: '${r['media_path']}',
    caption: r['caption'] as String?,
    createdAt: DateTime.parse('${r['created_at']}'),
    expiresAt: DateTime.parse('${r['expires_at']}'),
    views: (r['views'] as num?)?.toInt() ?? 0,
    reactions: (r['reactions'] as num?)?.toInt() ?? 0,
  );
}

class FlashViewer {
  final String viewerId, name;
  final String? avatarPath, reaction;
  final DateTime viewedAt;
  const FlashViewer({
    required this.viewerId,
    required this.name,
    required this.viewedAt,
    this.avatarPath,
    this.reaction,
  });
  factory FlashViewer.fromRow(Map<String, dynamic> r) => FlashViewer(
    viewerId: '${r['viewer']}',
    name: '${r['display_name']}',
    avatarPath: r['avatar_path'] as String?,
    viewedAt: DateTime.parse('${r['viewed_at']}'),
    reaction: r['reaction'] as String?,
  );
}

class FlashStatus {
  final int unseen;
  final bool muted;
  const FlashStatus({this.unseen = 0, this.muted = false});
}

/// "3 mnt", "5 jam" since [t]; used under Flash and in the archive.
String flashAgo(DateTime t, [DateTime? now]) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return tr('baru saja');
  if (d.inHours < 1) return tr('{0} mnt', [d.inMinutes]);
  if (d.inDays < 1) return tr('{0} jam', [d.inHours]);
  return tr('{0} hari', [d.inDays]);
}

abstract class FlashBackend {
  String get myId;
  Future<List<FlashTrayItem>> tray();
  Future<List<FriendFlash>> friendFlashes(String ownerId);

  /// Marks the Flash as opened and returns a URL of the picture.
  Future<String?> open(String flashId);
  Future<void> react(String flashId, String? reaction);
  Future<List<MyFlash>> myFlashes();
  Future<List<FlashViewer>> viewers(String flashId);
  Future<FlashStatus> status(String ownerId);
  Future<void> setMute(String ownerId, bool mute);

  /// Uploads a prepared JPEG and sends it to all friends.
  Future<String> send(Uint8List jpeg, {String? caption});
  Future<void> delete(String flashId);
  Future<String?> mediaUrl(String path);

  /// Removes own files past the archive period and leftovers.
  Future<int> cleanup();
}

class SupabaseFlash implements FlashBackend {
  final SupabaseClient db;
  final String uid;
  SupabaseFlash(this.db, this.uid);

  @override
  String get myId => uid;

  List<Map<String, dynamic>> _rows(Object? r) =>
      List<Map<String, dynamic>>.from(r as List);

  @override
  Future<List<FlashTrayItem>> tray() async =>
      _rows(await db.rpc('flash_tray')).map(FlashTrayItem.fromRow).toList();

  @override
  Future<List<FriendFlash>> friendFlashes(String ownerId) async =>
      _rows(await db.rpc('friend_flashes', params: {'owner': ownerId}))
          .map(FriendFlash.fromRow)
          .toList();

  @override
  Future<String?> open(String flashId) async {
    final path = '${await db.rpc('open_flash', params: {'flash': flashId})}';
    return mediaUrl(path);
  }

  @override
  Future<void> react(String flashId, String? reaction) =>
      db.rpc('react_flash', params: {'flash': flashId, 'reaction': reaction});

  @override
  Future<List<MyFlash>> myFlashes() async =>
      _rows(await db.rpc('my_flashes')).map(MyFlash.fromRow).toList();

  @override
  Future<List<FlashViewer>> viewers(String flashId) async =>
      _rows(await db.rpc('flash_viewers', params: {'flash': flashId}))
          .map(FlashViewer.fromRow)
          .toList();

  @override
  Future<FlashStatus> status(String ownerId) async {
    final rows = _rows(
      await db.rpc('flash_status', params: {'target': ownerId}),
    );
    if (rows.isEmpty) return const FlashStatus();
    return FlashStatus(
      unseen: (rows.first['unseen'] as num?)?.toInt() ?? 0,
      muted: rows.first['muted'] == true,
    );
  }

  @override
  Future<void> setMute(String ownerId, bool mute) =>
      db.rpc('set_flash_mute', params: {'target': ownerId, 'mute': mute});

  @override
  Future<String> send(Uint8List jpeg, {String? caption}) async {
    tolakKataKasar(teks: [caption]); // before uploading, so nothing is wasted
    final bucket = db.storage.from(flashBucket);
    final path = '$uid/f/${DateTime.now().millisecondsSinceEpoch}.jpg';
    await bucket.uploadBinary(
      path,
      jpeg,
      fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false),
    );
    try {
      final cap = caption?.trim();
      return '${await db.rpc('create_flash', params: {'media_path': path, 'caption': (cap == null || cap.isEmpty) ? null : cap})}';
    } catch (_) {
      try {
        await bucket.remove([path]);
      } catch (_) {} // left for my_flash_cleanup
      rethrow;
    }
  }

  @override
  Future<void> delete(String flashId) async {
    final path = await db.rpc('delete_flash', params: {'flash': flashId});
    try {
      await db.storage.from(flashBucket).remove(['$path']);
    } catch (_) {} // cleaned later as a leftover
  }

  @override
  Future<String?> mediaUrl(String path) async {
    try {
      // Short-lived: a Flash is meant to be seen once.
      return await db.storage.from(flashBucket).createSignedUrl(path, 300);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<int> cleanup() async {
    final names = List<String>.from(await db.rpc('my_flash_cleanup') as List);
    if (names.isEmpty) return 0;
    await db.storage.from(flashBucket).remove(names);
    return names.length;
  }
}
