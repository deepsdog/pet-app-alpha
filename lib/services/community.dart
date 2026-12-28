import 'dart:convert';

import 'package:crypto/crypto.dart';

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

class Community {
  final String id, name;
  final String? description;

  /// Storage path of the profile picture (migration 036), null when none.
  final String? photoPath;
  final int memberCount;
  final bool isMember, isOwner;
  const Community({
    required this.id,
    required this.name,
    this.description,
    this.photoPath,
    this.memberCount = 0,
    this.isMember = false,
    this.isOwner = false,
  });
  factory Community.fromRow(Map<String, dynamic> r) => Community(
    id: '${r['id']}',
    name: '${r['name']}',
    description: r['description'] as String?,
    photoPath: r['photo_path'] as String?,
    memberCount: (r['member_count'] as num?)?.toInt() ?? 0,
    isMember: r['is_member'] == true,
    isOwner: r['is_owner'] == true,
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
  final bool mine;
  const CommunityMessage({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.body,
    required this.createdAt,
    required this.mine,
  });
  factory CommunityMessage.fromRow(Map<String, dynamic> r) => CommunityMessage(
    id: '${r['id']}',
    authorId: '${r['author']}',
    authorName: '${r['author_name']}',
    body: '${r['body']}',
    createdAt: DateTime.parse('${r['created_at']}'),
    mine: r['mine'] == true,
  );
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
  final months = [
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
  ];
  final y = local.year == n.year ? '' : ' ${local.year}';
  return '${local.day} ${months[local.month - 1]}$y $hm';
}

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
