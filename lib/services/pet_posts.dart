// Pet photo and video posts on owner profiles (0.6.1, migration 014).
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'kata_kasar.dart';
import 'media.dart';
import 'video_meta.dart';
import '../l10n/language.dart';

const postsBucket = 'pet-posts';

/// Limits mirrored from private.settings (the server checks them again).
const maxVideoSeconds = 30;
const maxVideoBytes = 20 * 1024 * 1024;
const maxCaption = 500;
const maxComment = 300;

/// Reactions on a post (0.7.0, migration 019): code, emoji. The first one
/// is the quick "Tos kaki" of the paw button (and of a double tap).
const postReactions = <(String, String)>[
  ('paw', '🐾'),
  ('love', '❤️'),
  ('cute', '🥰'),
  ('haha', '😂'),
  ('wow', '🤩'),
  ('sad', '😢'),
];

/// Name of a reaction, shown in the picker and read by screen readers.
String postReactionLabel(String code) => switch (code) {
  'love' => tr('Suka'),
  'cute' => tr('Gemas'),
  'haha' => tr('Lucu'),
  'wow' => tr('Kagum'),
  'sad' => tr('Sedih'),
  _ => tr('Tos kaki'),
};

String postReactionEmoji(String code) {
  for (final r in postReactions) {
    if (r.$1 == code) return r.$2;
  }
  return '❤️';
}

class PetPost {
  final String id, ownerId, ownerName, petName, petSpecies, kind;

  /// Null when no pet is tagged; [petName] is then the owner's name (045).
  final String? petId;
  final String mediaPath;
  final String? ownerAvatar, thumbPath, caption;

  /// 'friends' (default) or 'public' (everyone in Kumpaw, tab Jelajah).
  final String visibility;
  final double? durationS;
  final DateTime createdAt;
  final int likeCount, commentCount;
  final bool likedByMe, hidden;

  /// My reaction code (null = none), when known.
  final String? myReaction;

  /// Count per reaction code, when known (empty = not loaded).
  final Map<String, int> reactions;

  /// Saved by me; null when the server does not support saving yet
  /// (migration 027), then the button is not shown.
  final bool? saved;

  /// Newest comment, shown under the caption in the feed.
  final String? previewAuthor, previewBody;
  const PetPost({
    required this.id,
    required this.ownerId,
    required this.ownerName,
    required this.petId,
    required this.petName,
    required this.petSpecies,
    required this.kind,
    required this.mediaPath,
    required this.createdAt,
    this.ownerAvatar,
    this.thumbPath,
    this.caption,
    this.durationS,
    this.likeCount = 0,
    this.commentCount = 0,
    this.likedByMe = false,
    this.hidden = false,
    this.visibility = 'friends',
    this.myReaction,
    this.reactions = const {},
    this.saved,
    this.previewAuthor,
    this.previewBody,
  });

  bool get isVideo => kind == 'video';
  bool get isPublic => visibility == 'public';

  factory PetPost.fromRow(Map<String, dynamic> r) => PetPost(
    id: '${r['id']}',
    ownerId: '${r['owner_id']}',
    ownerName: '${r['owner_name']}',
    ownerAvatar: r['owner_avatar'] as String?,
    petId: r['pet_id'] as String?,
    petName: '${r['pet_name']}',
    petSpecies: '${r['pet_species']}',
    kind: '${r['kind']}',
    mediaPath: '${r['media_path']}',
    thumbPath: r['thumb_path'] as String?,
    durationS: (r['duration_s'] as num?)?.toDouble(),
    caption: r['caption'] as String?,
    createdAt: DateTime.parse('${r['created_at']}'),
    likeCount: (r['like_count'] as num?)?.toInt() ?? 0,
    commentCount: (r['comment_count'] as num?)?.toInt() ?? 0,
    likedByMe: r['liked_by_me'] == true,
    hidden: r['hidden'] == true,
    visibility: r['visibility'] as String? ?? 'friends',
  );

  PetPost copyWith({
    bool? likedByMe,
    int? likeCount,
    int? commentCount,
    String? caption,
    String? visibility,
    String? Function()? myReaction,
    Map<String, int>? reactions,
    bool? saved,
    String? previewAuthor,
    String? previewBody,
  }) => PetPost(
    id: id,
    ownerId: ownerId,
    ownerName: ownerName,
    ownerAvatar: ownerAvatar,
    petId: petId,
    petName: petName,
    petSpecies: petSpecies,
    kind: kind,
    mediaPath: mediaPath,
    thumbPath: thumbPath,
    durationS: durationS,
    caption: caption ?? this.caption,
    createdAt: createdAt,
    likeCount: likeCount ?? this.likeCount,
    commentCount: commentCount ?? this.commentCount,
    likedByMe: likedByMe ?? this.likedByMe,
    hidden: hidden,
    visibility: visibility ?? this.visibility,
    myReaction: myReaction == null ? this.myReaction : myReaction(),
    reactions: reactions ?? this.reactions,
    saved: saved ?? this.saved,
    previewAuthor: previewAuthor ?? this.previewAuthor,
    previewBody: previewBody ?? this.previewBody,
  );

  /// My reaction, or 'love' for a like from an older summary.
  String? get currentReaction => myReaction ?? (likedByMe ? 'love' : null);

  /// Reaction codes with counts, most frequent first.
  List<MapEntry<String, int>> get topReactions =>
      reactions.entries.where((e) => e.value > 0).toList()
        ..sort((a, b) => b.value.compareTo(a.value));

  /// Applies my new reaction (null = removed) locally.
  PetPost withReaction(String? code) {
    final old = currentReaction;
    if (old == code) return this;
    final counts = Map<String, int>.of(reactions);
    if (old != null && counts.containsKey(old)) {
      counts[old] = counts[old]! - 1;
      if (counts[old]! <= 0) counts.remove(old);
    }
    if (code != null) counts[code] = (counts[code] ?? 0) + 1;
    final delta = (code != null ? 1 : 0) - (old != null ? 1 : 0);
    return copyWith(
      likedByMe: code != null,
      myReaction: () => code,
      likeCount: (likeCount + delta).clamp(0, 1 << 31),
      reactions: counts,
    );
  }

  /// Applies a like/unlike result locally.
  PetPost withLike(bool liked) => liked == likedByMe
      ? this
      : copyWith(
          likedByMe: liked,
          likeCount: (likeCount + (liked ? 1 : -1)).clamp(0, 1 << 31),
        );
}

/// Merges rows of post_reaction_summary (post_id, reaction, n, mine).
List<PetPost> applyReactionSummary(
  List<PetPost> posts,
  List<Map<String, dynamic>> summary,
) {
  final counts = <String, Map<String, int>>{};
  final mine = <String, String>{};
  for (final r in summary) {
    final id = '${r['post_id']}', code = '${r['reaction']}';
    (counts[id] ??= {})[code] = (r['n'] as num?)?.toInt() ?? 0;
    if (r['mine'] == true) mine[id] = code;
  }
  return [
    for (final p in posts)
      p.copyWith(
        reactions: counts[p.id] ?? const {},
        myReaction: () => mine[p.id],
        likedByMe: mine.containsKey(p.id),
      ),
  ];
}

/// Merges rows of post_extras (post_id, saved, comment_author, comment_body).
List<PetPost> applyPostExtras(
  List<PetPost> posts,
  List<Map<String, dynamic>> extras,
) {
  final byId = {for (final r in extras) '${r['post_id']}': r};
  return [
    for (final p in posts)
      if (byId[p.id] case final r?)
        p.copyWith(
          saved: r['saved'] == true,
          previewAuthor: r['comment_author'] as String?,
          previewBody: r['comment_body'] as String?,
        )
      else
        p,
  ];
}

/// Hashtag in a caption: letters, digits and _, 2-30 long (same rule as
/// private.caption_tags in the database).
final hashtagPattern = RegExp(r'#([\p{L}\p{N}_]{2,30})', unicode: true);

/// One row of the Activity list (migration 027).
class PostActivity {
  /// reaction | comment | reply | comment_like
  final String kind;
  final String actorId, actorName, postId;
  final String? actorAvatar, coverPath, reaction, body;
  final DateTime createdAt;
  final bool isNew;
  const PostActivity({
    required this.kind,
    required this.actorId,
    required this.actorName,
    required this.postId,
    required this.createdAt,
    this.actorAvatar,
    this.coverPath,
    this.reaction,
    this.body,
    this.isNew = false,
  });
  factory PostActivity.fromRow(Map<String, dynamic> r) => PostActivity(
    kind: '${r['kind']}',
    actorId: '${r['actor_id']}',
    actorName: '${r['actor_name']}',
    actorAvatar: r['actor_avatar'] as String?,
    postId: '${r['post_id']}',
    coverPath:
        (r['post_kind'] == 'video' ? r['thumb_path'] : r['media_path'])
            as String?,
    reaction: r['reaction'] as String?,
    body: r['body'] as String?,
    createdAt: DateTime.parse('${r['created_at']}'),
    isNew: r['is_new'] == true,
  );
}

class PostReactor {
  final String userId, displayName, reaction;
  final String? avatarPath;
  const PostReactor({
    required this.userId,
    required this.displayName,
    required this.reaction,
    this.avatarPath,
  });
  factory PostReactor.fromRow(Map<String, dynamic> r) => PostReactor(
    userId: '${r['user_id']}',
    displayName: '${r['display_name']}',
    reaction: '${r['reaction']}',
    avatarPath: r['avatar_path'] as String?,
  );
}

class PostStats {
  final int posts, likes;

  /// Null when the viewer may not see the profile (0.6.2: the server no
  /// longer tells strangers how many friends someone has).
  final int? friends;
  const PostStats({this.posts = 0, this.likes = 0, this.friends = 0});
  factory PostStats.fromRow(Map<String, dynamic> r) => PostStats(
    posts: (r['posts'] as num?)?.toInt() ?? 0,
    likes: (r['likes'] as num?)?.toInt() ?? 0,
    friends: (r['friends'] as num?)?.toInt(),
  );
}

class PostComment {
  final String id, authorId, authorName, body;
  final String? authorAvatar;
  final DateTime createdAt;
  final bool canDelete;

  /// The top-level comment this one replies to.
  final String? parentId;
  final int likeCount;
  final bool likedByMe;
  const PostComment({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.body,
    required this.createdAt,
    this.authorAvatar,
    this.canDelete = false,
    this.parentId,
    this.likeCount = 0,
    this.likedByMe = false,
  });
  factory PostComment.fromRow(Map<String, dynamic> r) => PostComment(
    id: '${r['id']}',
    authorId: '${r['author_id']}',
    authorName: '${r['author_name']}',
    authorAvatar: r['author_avatar'] as String?,
    body: '${r['body']}',
    createdAt: DateTime.parse('${r['created_at']}'),
    canDelete: r['can_delete'] == true,
    parentId: r['parent_id'] as String?,
    likeCount: (r['like_count'] as num?)?.toInt() ?? 0,
    likedByMe: r['liked_by_me'] == true,
  );
}

/// Report reasons (code, label). The server still accepts "not_pet" from older
/// versions; posts no longer have to show a pet.
List<(String, String)> get postReportReasons => <(String, String)>[
  ('animal_cruelty', tr('Kekerasan / penyiksaan hewan')),
  ('nudity', tr('Pornografi / tidak senonoh')),
  ('violence', tr('Kekerasan atau konten berbahaya')),
  ('spam', tr('Spam / iklan / penipuan')),
  ('other', tr('Lainnya')),
];

/// Thrown when a chosen file cannot be posted; [message] is shown as is.
class PostMediaError implements Exception {
  final String message;
  const PostMediaError(this.message);
  @override
  String toString() => message;
}

/// A photo or video ready for upload: metadata removed, size checked.
class PreparedMedia {
  final String kind; // photo | video
  final Uint8List bytes;
  final String contentType, extension;
  final Uint8List? thumb; // JPEG cover for videos, if the device made one
  final double? durationS;
  const PreparedMedia({
    required this.kind,
    required this.bytes,
    required this.contentType,
    required this.extension,
    this.thumb,
    this.durationS,
  });
  bool get isVideo => kind == 'video';
}

/// Photo: re-encoded JPEG, max 1280 px, all EXIF (incl. GPS) removed.
PreparedMedia preparePhotoPost(Uint8List raw) {
  final jpeg = preparePhoto(raw);
  if (jpeg == null) {
    throw PostMediaError(
      tr('Berkas ini bukan foto yang didukung (JPG/PNG/WebP).'),
    );
  }
  return PreparedMedia(
    kind: 'photo',
    bytes: jpeg,
    contentType: 'image/jpeg',
    extension: 'jpg',
  );
}

/// Video: MP4/MOV only, max [maxVideoSeconds] and [maxVideoBytes];
/// location/device metadata blanked; cover shrunk to 480 px.
PreparedMedia prepareVideoPost(Uint8List raw, {Uint8List? thumb}) {
  final info = inspectMp4(raw);
  if (info == null) {
    throw PostMediaError(tr('Video harus berformat MP4 atau MOV.'));
  }
  final d = info.durationS;
  if (d != null && d > maxVideoSeconds + 0.5) {
    throw PostMediaError(
      tr(
        'Video {0} terlalu panjang. Maksimal {1} detik; potong dulu di galeri ponsel.',
        [durationLabel(d), maxVideoSeconds],
      ),
    );
  }
  if (raw.length > maxVideoBytes) {
    throw PostMediaError(
      tr(
        'Video {0} terlalu besar. Maksimal 20 MB; potong atau rekam dengan resolusi lebih rendah.',
        [sizeLabel(raw.length)],
      ),
    );
  }
  final cover = thumb == null ? null : preparePhoto(thumb, maxEdge: 480);
  return PreparedMedia(
    kind: 'video',
    bytes: stripMp4Metadata(raw),
    contentType: info.contentType,
    extension: info.extension,
    thumb: cover,
    durationS: d,
  );
}

/// Server side of posts. Separate from Backend so screens and tests can use
/// it on its own.
abstract class PostsBackend {
  String get myId;

  /// One owner's grid; [petId] / [kind] ('photo' | 'video') filter it.
  Future<List<PetPost>> profilePosts(
    String ownerId, {
    DateTime? before,
    String? petId,
    String? kind,
  });
  Future<PostStats> postStats(String ownerId);

  /// Friends' posts and mine, ordered by my favourite animals (migration
  /// 029). [loaded] = the posts already shown; the next page skips them.
  Future<List<PetPost>> feed({List<PetPost> loaded = const []});

  /// Public posts of all users (tab "Jelajah"), ordered the same way.
  Future<List<PetPost>> explore({List<PetPost> loaded = const []});

  /// Species → 1 liked, 0 normal, -1 disliked. Empty = not chosen yet.
  Future<Map<String, int>> feedPreferences();
  Future<void> setFeedPreferences(Map<String, int> preferences);

  /// Whether the feed learns from what I view and react to (migration 032).
  Future<bool> feedLearning();

  /// Switching off also deletes my viewing data on the server.
  Future<void> setFeedLearning(bool enabled);

  /// Seconds I looked at each post (post id → seconds, at most 50 posts).
  Future<void> recordViews(Map<String, int> seconds);

  /// [petId] is optional (migration 045).
  Future<String> publishPost({
    String? petId,
    required PreparedMedia media,
    String? caption,
    bool public = false,
  });

  /// Changes caption and, if given, visibility ('friends' / 'public').
  Future<void> updatePost(String postId, String caption, {String? visibility});
  Future<void> deletePost(String postId);
  Future<bool> togglePostLike(String postId);

  /// Sets, changes or (null) removes my reaction; returns the new one.
  Future<String?> reactPost(String postId, String? reaction);

  /// Who reacted with what (owner of the post only).
  Future<List<PostReactor>> postReactors(String postId);
  Future<List<PostComment>> postComments(String postId);
  Future<void> addPostComment(String postId, String body, {String? parentId});

  /// Likes or unlikes a comment; returns whether it is liked now.
  Future<bool> toggleCommentLike(String commentId);

  /// Saves or unsaves a post (private); returns whether it is saved now.
  Future<bool> togglePostSave(String postId);
  Future<List<PetPost>> savedPosts({DateTime? before});
  Future<List<PetPost>> postsByTag(String tag, {DateTime? before});

  /// Popular hashtags, or those starting with [prefix], with post counts.
  Future<List<(String, int)>> searchTags([String prefix = '']);
  Future<PetPost> postById(String postId);
  Future<List<PostActivity>> activity({DateTime? before});
  Future<int> activityUnseen();
  Future<void> markActivitySeen();
  Future<void> deletePostComment(String commentId);
  Future<void> reportPost(String postId, String category, String? note);
  Future<String?> postMediaUrl(String? path);
  Future<int> cleanOrphanPostMedia();
}

class SupabasePosts implements PostsBackend {
  final SupabaseClient db;
  final String uid;
  SupabasePosts(this.db, this.uid);

  @override
  String get myId => uid;

  List<PetPost> _rows(Object? rows) =>
      List<Map<String, dynamic>>.from(rows as List)
          .map(PetPost.fromRow)
          .toList();

  /// Posts with reaction counts and my reaction (migration 019), saved state
  /// and newest comment (027). Without them the posts are returned as is.
  Future<List<PetPost>> _posts(Object? rows) async {
    final list = _rows(rows);
    if (list.isEmpty) return list;
    final ids = list.map((p) => p.id).toList();
    Future<List<Map<String, dynamic>>?> extra(String fn) async {
      try {
        return List<Map<String, dynamic>>.from(
          await db.rpc(fn, params: {'ids': ids}) as List,
        );
      } catch (_) {
        return null;
      }
    }

    final (summary, extras) = await (
      extra('post_reaction_summary'),
      extra('post_extras'),
    ).wait;
    var out = list;
    if (summary != null) out = applyReactionSummary(out, summary);
    if (extras != null) out = applyPostExtras(out, extras);
    return out;
  }

  @override
  Future<List<PetPost>> profilePosts(
    String ownerId, {
    DateTime? before,
    String? petId,
    String? kind,
  }) async => _posts(
    await db.rpc(
      'profile_posts',
      params: {
        'target': ownerId,
        'before': before?.toUtc().toIso8601String(),
        'lim': 30,
        // Sent only when used, so the app still works before migration 018.
        'only_pet': ?petId,
        'only_kind': ?kind,
      },
    ),
  );

  @override
  Future<PostStats> postStats(String ownerId) async {
    final rows = List<Map<String, dynamic>>.from(
      await db.rpc('profile_post_stats', params: {'target': ownerId}) as List,
    );
    return rows.isEmpty ? const PostStats() : PostStats.fromRow(rows.first);
  }

  @override
  Future<List<PetPost>> feed({List<PetPost> loaded = const []}) =>
      _ranked('friends', 'pet_feed', loaded);

  /// Before migration 029 the server has no ranked_feed: newest first.
  Future<List<PetPost>> _ranked(
    String scope,
    String oldFunction,
    List<PetPost> loaded,
  ) async {
    try {
      return await _posts(
        await db.rpc(
          'ranked_feed',
          params: {
            'scope': scope,
            'seen': [for (final p in loaded) p.id],
            'lim': 20,
          },
        ),
      );
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow; // function not found
    }
    final before = loaded.isEmpty ? null : loaded.last.createdAt;
    return _posts(
      await db.rpc(
        oldFunction,
        params: {'before': before?.toUtc().toIso8601String(), 'lim': 20},
      ),
    );
  }

  @override
  Future<List<PetPost>> explore({List<PetPost> loaded = const []}) =>
      _ranked('explore', 'explore_posts', loaded);

  @override
  Future<Map<String, int>> feedPreferences() async => {
    for (final r in List<Map<String, dynamic>>.from(
      await db.rpc('my_feed_preferences') as List,
    ))
      '${r['species']}': (r['preference'] as num).toInt(),
  };

  @override
  Future<void> setFeedPreferences(Map<String, int> preferences) {
    List<String> having(int v) => [
      for (final e in preferences.entries)
        if (e.value == v) e.key,
    ];
    return db.rpc(
      'set_feed_preferences',
      params: {'likes': having(1), 'dislikes': having(-1)},
    );
  }

  @override
  Future<bool> feedLearning() async => await db.rpc('my_feed_learning') == true;

  @override
  Future<void> setFeedLearning(bool enabled) =>
      db.rpc('set_feed_learning', params: {'enabled': enabled});

  @override
  Future<void> recordViews(Map<String, int> seconds) => db.rpc(
    'record_post_views',
    params: {'ids': seconds.keys.toList(), 'seconds': seconds.values.toList()},
  );

  @override
  Future<String> publishPost({
    String? petId,
    required PreparedMedia media,
    String? caption,
    bool public = false,
  }) async {
    tolakKataKasar(teks: [caption]); // sebelum unggah, agar file tidak terbuang
    final bucket = db.storage.from(postsBucket);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final mediaPath = '$uid/p/$stamp.${media.extension}';
    final uploaded = <String>[];
    try {
      await bucket.uploadBinary(
        mediaPath,
        media.bytes,
        fileOptions: FileOptions(contentType: media.contentType, upsert: false),
      );
      uploaded.add(mediaPath);
      if (!media.isVideo) await _requireAnimal(mediaPath);
      String? thumbPath;
      if (media.thumb != null) {
        thumbPath = '$uid/t/$stamp.jpg';
        await bucket.uploadBinary(
          thumbPath,
          media.thumb!,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: false,
          ),
        );
        uploaded.add(thumbPath);
      }
      return '${await db.rpc('create_pet_post', params: {'pet': petId, 'kind': media.kind, 'media_path': mediaPath, 'thumb_path': thumbPath, 'caption': caption?.trim(), 'duration_s': media.durationS, 'visibility': public ? 'public' : 'friends'})}';
    } catch (_) {
      if (uploaded.isNotEmpty) {
        try {
          await bucket.remove(uploaded);
        } catch (_) {} // left for my_orphan_post_media
      }
      rethrow;
    }
  }

  /// Photos must show an animal (migration 028, Edge Function
  /// check-post-photo). If the check itself fails, publishing goes on: the
  /// server keeps the post hidden for others until it has been checked.
  Future<void> _requireAnimal(String path) async {
    final Object? answer;
    try {
      final res = await db.functions
          .invoke('check-post-photo', body: {'path': path})
          .timeout(const Duration(seconds: 25));
      answer = res.data;
    } catch (_) {
      return;
    }
    if (answer is Map && answer['animal'] == false) {
      throw PostMediaError(
        tr(
          'Tidak ada hewan yang terlihat di foto ini. Pilih foto yang memperlihatkan hewan Anda dengan jelas. Foto Anda bersama hewan tetap boleh.',
        ),
      );
    }
  }

  @override
  Future<void> updatePost(
    String postId,
    String caption, {
    String? visibility,
  }) async {
    tolakKataKasar(teks: [caption]);
    await db.rpc(
      'update_pet_post',
      params: {
        'post': postId,
        'caption': caption.trim(),
        'visibility': visibility,
      },
    );
  }

  @override
  Future<void> deletePost(String postId) async {
    final paths = List<String>.from(
      await db.rpc('delete_pet_post', params: {'post': postId}) as List,
    );
    if (paths.isEmpty) return;
    try {
      await db.storage.from(postsBucket).remove(paths);
    } catch (_) {} // cleaned later by cleanOrphanPostMedia
  }

  @override
  Future<bool> togglePostLike(String postId) async =>
      await db.rpc('toggle_post_like', params: {'post': postId}) == true;

  @override
  Future<String?> reactPost(String postId, String? reaction) async =>
      await db.rpc('react_post', params: {'post': postId, 'reaction': reaction})
          as String?;

  @override
  Future<List<PostReactor>> postReactors(String postId) async =>
      List<Map<String, dynamic>>.from(
        await db.rpc('post_reactors', params: {'post': postId}) as List,
      ).map(PostReactor.fromRow).toList();

  @override
  Future<List<PostComment>> postComments(String postId) async =>
      List<Map<String, dynamic>>.from(
        await db.rpc('post_comments', params: {'post': postId}) as List,
      ).map(PostComment.fromRow).toList();

  @override
  Future<void> addPostComment(
    String postId,
    String body, {
    String? parentId,
  }) async {
    tolakKataKasar(teks: [body]);
    await db.rpc(
      'add_post_comment',
      // 'parent' only for replies, so comments work before migration 027.
      params: {'post': postId, 'body': body.trim(), 'parent': ?parentId},
    );
  }

  @override
  Future<bool> toggleCommentLike(String commentId) async =>
      await db.rpc('toggle_comment_like', params: {'comment': commentId}) ==
      true;

  @override
  Future<bool> togglePostSave(String postId) async =>
      await db.rpc('toggle_post_save', params: {'post': postId}) == true;

  @override
  Future<List<PetPost>> savedPosts({DateTime? before}) async => _posts(
    await db.rpc(
      'saved_posts',
      params: {'before': before?.toUtc().toIso8601String(), 'lim': 30},
    ),
  );

  @override
  Future<List<PetPost>> postsByTag(String tag, {DateTime? before}) async =>
      _posts(
        await db.rpc(
          'posts_by_tag',
          params: {
            'tag': tag,
            'before': before?.toUtc().toIso8601String(),
            'lim': 30,
          },
        ),
      );

  /// Used by SupabaseSearch (migration 033).
  Future<List<PetPost>> searchPosts(String query, {DateTime? before}) async =>
      _posts(
        await db.rpc(
          'search_posts',
          params: {
            'q': query,
            'before': before?.toUtc().toIso8601String(),
            'lim': 30,
          },
        ),
      );

  @override
  Future<List<(String, int)>> searchTags([String prefix = '']) async => [
    for (final r in List<Map<String, dynamic>>.from(
      await db.rpc('search_post_tags', params: {'prefix': prefix}) as List,
    ))
      ('${r['tag']}', (r['posts'] as num).toInt()),
  ];

  @override
  Future<PetPost> postById(String postId) async =>
      (await _posts(await db.rpc('pet_post', params: {'post': postId}))).first;

  @override
  Future<List<PostActivity>> activity({DateTime? before}) async =>
      List<Map<String, dynamic>>.from(
        await db.rpc(
          'my_activity',
          params: {'before': before?.toUtc().toIso8601String(), 'lim': 40},
        ) as List,
      ).map(PostActivity.fromRow).toList();

  @override
  Future<int> activityUnseen() async =>
      (await db.rpc('activity_unseen') as num?)?.toInt() ?? 0;

  @override
  Future<void> markActivitySeen() => db.rpc('mark_activity_seen');

  @override
  Future<void> deletePostComment(String commentId) =>
      db.rpc('delete_post_comment', params: {'comment': commentId});

  @override
  Future<void> reportPost(String postId, String category, String? note) =>
      db.rpc(
        'report_pet_post',
        params: {
          'post': postId,
          'category': category,
          'note': (note == null || note.trim().isEmpty) ? null : note.trim(),
        },
      );

  @override
  Future<String?> postMediaUrl(String? path) async {
    if (path == null) return null;
    try {
      return await db.storage.from(postsBucket).createSignedUrl(path, 3600);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<int> cleanOrphanPostMedia() async {
    final names = List<String>.from(
      await db.rpc('my_orphan_post_media') as List,
    );
    if (names.isEmpty) return 0;
    await db.storage.from(postsBucket).remove(names);
    return names.length;
  }
}
