import 'package:supabase_flutter/supabase_flutter.dart';

import 'social.dart' show OwnerProfile;

/// Version of the consent text next to the "show my pets" switch; change it
/// when that text changes in meaning.
const suggestPetsConsentVersion = '2026-12-29';

class SuggestedPet {
  final String name, species;

  /// Pet photo (only of people who allowed it) and newest public post.
  final String? photoPath, coverPath;
  const SuggestedPet({
    required this.name,
    required this.species,
    this.photoPath,
    this.coverPath,
  });
}

/// Somebody I am not connected with. [likes] = favourite animals (only of
/// people who allowed it), [shared] = animals we have in common.
class FriendSuggestion {
  final String userId, displayName;
  final String? avatarPath;
  final List<SuggestedPet> pets;
  final List<String> likes, shared;
  const FriendSuggestion({
    required this.userId,
    required this.displayName,
    this.avatarPath,
    this.pets = const [],
    this.likes = const [],
    this.shared = const [],
  });
  factory FriendSuggestion.fromRow(Map<String, dynamic> r) => FriendSuggestion(
    userId: '${r['user_id']}',
    displayName: '${r['display_name']}',
    avatarPath: r['avatar_path'] as String?,
    pets: [
      for (final p in (r['pets'] as List?) ?? const [])
        SuggestedPet(
          name: '${(p as Map)['name']}',
          species: '${p['species']}',
          photoPath: p['photo_path'] as String?,
          coverPath: p['cover_path'] as String?,
        ),
    ],
    likes: [for (final s in (r['likes'] as List?) ?? const []) '$s'],
    shared: [for (final s in (r['shared'] as List?) ?? const []) '$s'],
  );
}

/// Friend suggestions and requests to closed profiles (migration 046).
abstract class SuggestionsBackend {
  Future<List<FriendSuggestion>> suggestions();

  /// Name and request status of a profile I may not open; null when a request
  /// is not possible.
  Future<OwnerProfile?> closedProfile(String ownerId);

  /// Whether suggestions show my pets, photos and favourite animals (off
  /// until I switch it on; pets in my public posts are always shown).
  Future<bool> showsMyPets();
  Future<void> setShowsMyPets(bool enabled);
}

class SupabaseSuggestions implements SuggestionsBackend {
  final SupabaseClient db;
  SupabaseSuggestions(this.db);

  @override
  Future<List<FriendSuggestion>> suggestions() async => [
    for (final r in await db.rpc('friend_suggestions') as List)
      FriendSuggestion.fromRow(Map<String, dynamic>.from(r as Map)),
  ];

  @override
  Future<OwnerProfile?> closedProfile(String ownerId) async {
    final rows =
        await db.rpc('closed_profile', params: {'target': ownerId}) as List;
    return rows.isEmpty
        ? null
        : OwnerProfile.fromRow(Map<String, dynamic>.from(rows.first as Map));
  }

  @override
  Future<bool> showsMyPets() async => await db.rpc('my_suggest_pets') == true;

  @override
  Future<void> setShowsMyPets(bool enabled) => db.rpc(
    'set_suggest_pets',
    params: {'enabled': enabled, 'consent_version': suggestPetsConsentVersion},
  );
}
