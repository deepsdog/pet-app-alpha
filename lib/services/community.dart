import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart' show DateUtils;

import '../l10n/language.dart';

/// Someone from the user's contacts who opted in to being found.
class ContactMatch {
  final String userId, displayName, status;
  final String? avatarPath;
  const ContactMatch({
    required this.userId,
    required this.displayName,
    required this.status,
    this.avatarPath,
  });
  factory ContactMatch.fromRow(Map<String, dynamic> r) => ContactMatch(
    userId: '${r['user_id']}',
    displayName: '${r['display_name']}',
    status: '${r['status']}',
    avatarPath: r['avatar_path'] as String?,
  );
}

const communityMediaBucket = 'community-media';

class Community {
  final String id, name;
  final String? description;

  /// Storage path of the profile picture (migration 036), null when none.
  final String? photoPath;
  final int memberCount;
  final bool isMember, isOwner, isAdmin;

  /// House rules written by the owner or an admin (migration 040).
  final String? rules;

  /// Owner or admin: announcements, pins, rules, removing members.
  bool get isManager => isOwner || isAdmin;
  const Community({
    required this.id,
    required this.name,
    this.description,
    this.photoPath,
    this.memberCount = 0,
    this.isMember = false,
    this.isOwner = false,
    this.isAdmin = false,
    this.rules,
  });
  Community withRules(String? rules) => Community(
    id: id,
    name: name,
    description: description,
    photoPath: photoPath,
    memberCount: memberCount,
    isMember: isMember,
    isOwner: isOwner,
    isAdmin: isAdmin,
    rules: rules,
  );
  factory Community.fromRow(Map<String, dynamic> r) => Community(
    id: '${r['id']}',
    name: '${r['name']}',
    description: r['description'] as String?,
    photoPath: r['photo_path'] as String?,
    memberCount: (r['member_count'] as num?)?.toInt() ?? 0,
    isMember: r['is_member'] == true,
    isOwner: r['is_owner'] == true,
    isAdmin: r['is_admin'] == true,
    rules: r['rules'] as String?,
  );
}

/// Who may create a community (migration 039). The numbers live on the server
/// and can change without an app update.
class CommunityCreation {
  final bool allowed, premium, slotUsed;
  final int friends, minFriends, slotsLeft;
  const CommunityCreation({
    required this.allowed,
    this.premium = false,
    this.slotUsed = false,
    this.friends = 0,
    this.minFriends = 50,
    this.slotsLeft = 0,
  });
  factory CommunityCreation.fromJson(Map<String, dynamic> j) =>
      CommunityCreation(
        allowed: j['allowed'] == true,
        premium: j['premium'] == true,
        slotUsed: j['slot_used'] == true,
        friends: (j['friends'] as num?)?.toInt() ?? 0,
        minFriends: (j['min_friends'] as num?)?.toInt() ?? 0,
        slotsLeft: (j['slots_left'] as num?)?.toInt() ?? 0,
      );
}

class CommunityMessage {
  final String id, authorId, authorName, body;
  final DateTime createdAt;
  final bool mine, announcement, pinned;

  /// Hidden after reports; only its author still gets it.
  final bool hidden;

  /// Mine, or the caller manages this community and outranks the author.
  final bool canDelete;

  /// 'photo' or 'video' with its files, else null.
  final String? mediaKind, mediaPath, thumbPath;
  final double? durationS;

  /// The meet-up or poll this message carries.
  final String? eventId, pollId;
  const CommunityMessage({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.body,
    required this.createdAt,
    required this.mine,
    this.announcement = false,
    this.pinned = false,
    this.hidden = false,
    bool? canDelete,
    this.mediaKind,
    this.mediaPath,
    this.thumbPath,
    this.durationS,
    this.eventId,
    this.pollId,
  }) : canDelete = canDelete ?? mine;
  bool get hasMedia => mediaPath != null;
  bool get isVideo => mediaKind == 'video';

  /// One line for the pinned strip.
  String get summary => body.isNotEmpty
      ? body
      : isVideo
      ? tr('🎬 Video')
      : tr('📷 Foto');

  factory CommunityMessage.fromRow(Map<String, dynamic> r) => CommunityMessage(
    id: '${r['id']}',
    authorId: '${r['author']}',
    authorName: '${r['author_name']}',
    body: '${r['body']}',
    createdAt: DateTime.parse('${r['created_at']}'),
    mine: r['mine'] == true,
    announcement: r['announcement'] == true,
    pinned: r['pinned'] == true,
    hidden: r['hidden'] == true,
    canDelete: r['can_delete'] == true,
    mediaKind: r['media_kind'] as String?,
    mediaPath: r['media_path'] as String?,
    thumbPath: r['thumb_path'] as String?,
    durationS: (r['duration_s'] as num?)?.toDouble(),
    eventId: r['event_id'] as String?,
    pollId: r['poll_id'] as String?,
  );
}

/// An announcement with the community it was posted in (043).
class CommunityAnnouncement {
  final String communityId, communityName;
  final CommunityMessage message;
  const CommunityAnnouncement({
    required this.communityId,
    required this.communityName,
    required this.message,
  });
  factory CommunityAnnouncement.fromRow(Map<String, dynamic> r) =>
      CommunityAnnouncement(
        communityId: '${r['community_id']}',
        communityName: '${r['community_name']}',
        message: CommunityMessage.fromRow(r),
      );
}

/// A meet-up in the community calendar.
class CommunityEvent {
  final String id, creatorId, creatorName, title, place;
  final String? description;
  final DateTime startsAt;
  final DateTime? endsAt;
  final bool cancelled, moved, ended, mine, canCancel;
  final int going, maybe;

  /// 'going', 'maybe', 'no' or null (not answered).
  final String? myAnswer;
  const CommunityEvent({
    required this.id,
    required this.creatorId,
    required this.creatorName,
    required this.title,
    required this.place,
    required this.startsAt,
    this.endsAt,
    this.description,
    this.cancelled = false,
    this.moved = false,
    this.ended = false,
    this.mine = false,
    this.canCancel = false,
    this.going = 0,
    this.maybe = 0,
    this.myAnswer,
  });
  bool get open => !cancelled && !ended;
  factory CommunityEvent.fromRow(Map<String, dynamic> r) => CommunityEvent(
    id: '${r['id']}',
    creatorId: '${r['creator']}',
    creatorName: '${r['creator_name']}',
    title: '${r['title']}',
    place: '${r['place']}',
    description: r['description'] as String?,
    startsAt: DateTime.parse('${r['starts_at']}'),
    endsAt: r['ends_at'] == null ? null : DateTime.parse('${r['ends_at']}'),
    cancelled: r['cancelled'] == true,
    moved: r['moved'] == true,
    ended: r['ended'] == true,
    mine: r['mine'] == true,
    canCancel: r['can_cancel'] == true,
    going: (r['going'] as num?)?.toInt() ?? 0,
    maybe: (r['maybe'] as num?)?.toInt() ?? 0,
    myAnswer: r['my_answer'] as String?,
  );
}

/// What the meet-up form sends.
class EventDraft {
  final String title, place, description;
  final DateTime startsAt;
  final DateTime? endsAt;
  const EventDraft({
    required this.title,
    required this.place,
    required this.startsAt,
    this.endsAt,
    this.description = '',
  });
}

/// Someone who answered 'going' or 'maybe'.
class EventGuest {
  final String userId, displayName, answer;
  const EventGuest({
    required this.userId,
    required this.displayName,
    required this.answer,
  });
  factory EventGuest.fromRow(Map<String, dynamic> r) => EventGuest(
    userId: '${r['user_id']}',
    displayName: '${r['display_name']}',
    answer: '${r['answer']}',
  );
}

class PollOption {
  final String id, label;
  final int votes;
  final bool mine;
  const PollOption({
    required this.id,
    required this.label,
    this.votes = 0,
    this.mine = false,
  });
}

/// A poll: numbers only, never who chose what.
class CommunityPoll {
  final String id, question;
  final bool multiple, closed, canClose;
  final DateTime? closesAt;
  final int voters;
  final List<PollOption> options;
  const CommunityPoll({
    required this.id,
    required this.question,
    required this.options,
    this.multiple = false,
    this.closed = false,
    this.canClose = false,
    this.closesAt,
    this.voters = 0,
  });
  factory CommunityPoll.fromRow(Map<String, dynamic> r) => CommunityPoll(
    id: '${r['id']}',
    question: '${r['question']}',
    multiple: r['multiple'] == true,
    closed: r['closed'] == true,
    canClose: r['can_close'] == true,
    closesAt: r['closes_at'] == null
        ? null
        : DateTime.parse('${r['closes_at']}'),
    voters: (r['voters'] as num?)?.toInt() ?? 0,
    options: [
      for (final o in (r['options'] as List? ?? const []))
        PollOption(
          id: '${(o as Map)['id']}',
          label: '${o['label']}',
          votes: (o['votes'] as num?)?.toInt() ?? 0,
          mine: o['mine'] == true,
        ),
    ],
  );

  /// Choices to send after tapping [optionId]: a second tap takes it back.
  List<String> choicesAfter(String optionId) {
    final mine = {
      for (final o in options)
        if (o.mine) o.id,
    };
    if (mine.contains(optionId)) return [...mine]..remove(optionId);
    return multiple ? [...mine, optionId] : [optionId];
  }
}

class CommunityMember {
  final String userId, displayName, role;
  final String? avatarPath;
  const CommunityMember({
    required this.userId,
    required this.displayName,
    required this.role,
    this.avatarPath,
  });
  bool get isOwner => role == 'owner';
  bool get isAdmin => role == 'admin';
  factory CommunityMember.fromRow(Map<String, dynamic> r) => CommunityMember(
    userId: '${r['user_id']}',
    displayName: '${r['display_name']}',
    role: '${r['role']}',
    avatarPath: r['avatar_path'] as String?,
  );
}

/// Reasons offered when reporting a message; sent as the report text
/// (always Indonesian, for the moderators; shown translated with tr()).
const reportReasons = <String>[
  'Spam atau promosi',
  'Pelecehan atau ujaran kebencian',
  'Penipuan',
  'Kekerasan atau penyiksaan hewan',
  'Konten tidak pantas',
  'Lainnya',
];

/// "08.15" for today, "Kemarin 08.15", or "12 Des 08.15" for older messages.
String chatTime(DateTime t, {DateTime? now}) {
  final local = t.toLocal();
  final n = (now ?? DateTime.now()).toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  final hm = '${two(local.hour)}.${two(local.minute)}';
  final day = DateTime(local.year, local.month, local.day);
  final today = DateTime(n.year, n.month, n.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return hm;
  if (diff == 1) return tr('Kemarin {0}', [hm]);
  final y = local.year == n.year ? '' : ' ${local.year}';
  return '${local.day} ${monthShort(local.month)}$y $hm';
}

/// Month 1-12, short, in the app language.
String monthShort(int month) => [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  tr('Mei'),
  'Jun',
  'Jul',
  tr('Agu'),
  'Sep',
  tr('Okt'),
  'Nov',
  tr('Des'),
][month - 1];

/// Weekday 1 (Monday) - 7, short, in the app language.
String weekdayShort(int weekday) => [
  tr('Sen'),
  tr('Sel'),
  tr('Rab'),
  tr('Kam'),
  tr('Jum'),
  tr('Sab'),
  tr('Min'),
][weekday - 1];

String clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';

/// "Sab, 3 Jan 2027".
String dayLabel(DateTime t) =>
    '${weekdayShort(t.weekday)}, ${t.day} ${monthShort(t.month)} ${t.year}';

/// "Sab, 3 Jan 2027, 16.00-18.00" in the phone's time zone.
String eventWhen(DateTime startsAt, DateTime? endsAt) {
  final a = startsAt.toLocal(), b = endsAt?.toLocal();
  final start = '${dayLabel(a)}, ${clock(a)}';
  if (b == null) return start;
  return DateUtils.isSameDay(a, b)
      ? '$start-${clock(b)}'
      : '$start - ${dayLabel(b)}, ${clock(b)}';
}

/// Google Calendar form with the meet-up filled in; the phone then reminds.
Uri googleCalendarUri(CommunityEvent e, String community) {
  String stamp(DateTime t) =>
      '${t.toUtc().toIso8601String().split('.').first.replaceAll(RegExp('[-:]'), '')}Z';
  final end = e.endsAt ?? e.startsAt.add(const Duration(hours: 2));
  return Uri.https('calendar.google.com', '/calendar/render', {
    'action': 'TEMPLATE',
    'text': e.title,
    'dates': '${stamp(e.startsAt)}/${stamp(end)}',
    'location': e.place,
    'details': '$community (Kumpaw)\n${e.description ?? ''}'.trim(),
  });
}

Uri placeMapUri(String place) =>
    Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': place});

/// Mirrors the database limits for community names and descriptions.
String? validateCommunityName(String v) {
  final t = v.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (t.length < 3 || t.length > 60) return tr('Nama 3-60 karakter');
  return null;
}

/// Lower-cased, trimmed email, or null if it does not look like an email.
String? normalizeEmail(String raw) {
  final v = raw.trim().toLowerCase();
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) return null;
  return v;
}

/// Digits-only international form, Indonesia by default:
/// "0812-3456-7890" -> "6281234567890", "+62 812..." -> "62812...".
String? normalizePhone(String raw) {
  var d = raw.replaceAll(RegExp(r'[^0-9+]'), '');
  if (d.startsWith('+')) {
    d = d.substring(1);
  } else if (d.startsWith('00')) {
    d = d.substring(2);
  } else if (d.startsWith('0')) {
    d = '62${d.substring(1)}';
  } else if (d.startsWith('8')) {
    d = '62$d';
  }
  d = d.replaceAll('+', '');
  if (d.length < 9 || d.length > 15) return null;
  return d;
}

String contactHash(String normalized) =>
    sha256.convert(utf8.encode(normalized)).toString();

/// Hashes of a set of emails/phone numbers. Raw values never leave the device.
List<String> contactHashes(
  Iterable<String> emails,
  Iterable<String> phones, {
  int max = 2000,
}) {
  final out = <String>{};
  for (final e in emails) {
    final n = normalizeEmail(e);
    if (n != null) out.add(contactHash(n));
  }
  for (final p in phones) {
    final n = normalizePhone(p);
    if (n != null) out.add(contactHash(n));
  }
  return out.take(max).toList();
}

/// One search box value (email or phone) to hashes; empty if invalid.
List<String> hashesForQuery(String query) {
  final q = query.trim();
  if (q.contains('@')) return contactHashes([q], const []);
  return contactHashes(const [], [q]);
}
