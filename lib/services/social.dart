// Data classes for profiles, friends and chat (0.4).
import 'pet_details.dart';
import '../l10n/language.dart';

const mediaBucket = 'pet-media';

class ShowcasePet {
  final String id, name, species;
  final String? breed, bio, photoPath;
  final int? ageYears;
  final PetDetails details;
  const ShowcasePet({
    this.details = const PetDetails(),
    required this.id,
    required this.name,
    required this.species,
    this.breed,
    this.bio,
    this.photoPath,
    this.ageYears,
  });
  factory ShowcasePet.fromJson(Map<String, dynamic> j) => ShowcasePet(
    id: '${j['id']}',
    name: '${j['name']}',
    species: '${j['species']}',
    breed: j['breed'] as String?,
    bio: j['bio'] as String?,
    photoPath: (j['photo_path'] as String?),
    ageYears: (j['age_years'] as num?)?.toInt(),
    details: PetDetails.fromRow(j),
  );
}

/// Relationship from the viewer's side: self, none, pending_sent,
/// pending_received, accepted.
class OwnerProfile {
  final String ownerId, displayName, connection;
  final String? bio, avatarPath;
  final List<ShowcasePet> pets;
  const OwnerProfile({
    required this.ownerId,
    required this.displayName,
    required this.connection,
    required this.pets,
    this.bio,
    this.avatarPath,
  });
  factory OwnerProfile.fromRow(Map<String, dynamic> r) => OwnerProfile(
    ownerId: '${r['owner_id']}',
    displayName: '${r['display_name']}',
    connection: '${r['connection']}',
    bio: r['bio'] as String?,
    avatarPath: r['avatar_path'] as String?,
    pets: ((r['pets'] as List?) ?? const [])
        .map((p) => ShowcasePet.fromJson(Map<String, dynamic>.from(p as Map)))
        .toList(),
  );
}

class Connection {
  final String otherId, displayName, status;
  final String? avatarPath;
  final int unread;
  const Connection({
    required this.otherId,
    required this.displayName,
    required this.status,
    this.avatarPath,
    this.unread = 0,
  });
  factory Connection.fromRow(Map<String, dynamic> r) => Connection(
    otherId: '${r['other_id']}',
    displayName: '${r['display_name']}',
    status: '${r['status']}',
    avatarPath: r['avatar_path'] as String?,
    unread: (r['unread'] as num?)?.toInt() ?? 0,
  );
}

class ChatMessage {
  final String id, body;
  final bool mine;
  final DateTime createdAt;
  final bool read;
  const ChatMessage({
    required this.id,
    required this.body,
    required this.mine,
    required this.createdAt,
    this.read = false,
  });
  factory ChatMessage.fromRow(Map<String, dynamic> r, String me) => ChatMessage(
    id: '${r['id']}',
    body: '${r['body']}',
    mine: r['sender'] == me,
    createdAt: DateTime.parse('${r['created_at']}'),
    read: r['read_at'] != null,
  );
}

/// Validates free text (bio, message) before sending; mirrors DB limits.
String? validateText(String value, int max, {bool required = false}) {
  final v = value.trim();
  if (required && v.isEmpty) return tr('Wajib diisi');
  if (v.length > max) return tr('Maksimal {0} karakter', [max]);
  return null;
}
