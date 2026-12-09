import 'dart:convert';

import 'package:crypto/crypto.dart';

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
  final int memberCount;
  final bool isMember, isOwner;
  const Community({
    required this.id,
    required this.name,
    this.description,
    this.memberCount = 0,
    this.isMember = false,
    this.isOwner = false,
  });
  factory Community.fromRow(Map<String, dynamic> r) => Community(
    id: '${r['id']}',
    name: '${r['name']}',
    description: r['description'] as String?,
    memberCount: (r['member_count'] as num?)?.toInt() ?? 0,
    isMember: r['is_member'] == true,
    isOwner: r['is_owner'] == true,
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

/// Mirrors the database limits for community names and descriptions.
String? validateCommunityName(String v) {
  final t = v.trim();
  if (t.length < 3 || t.length > 60)
    return 'Nama 3-60 karakter / Name 3-60 characters';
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
