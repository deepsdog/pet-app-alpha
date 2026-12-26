import 'package:supabase_flutter/supabase_flutter.dart';

import 'pet_posts.dart';

/// Limits of one search text (the server checks them again).
const minSearch = 2, maxSearch = 60;

/// Version of the consent text next to the "findable by name" switch; change
/// it when that text changes in meaning.
const nameSearchConsentVersion = '2026-12-26';

/// A person found by name: a friend, or somebody who allowed it.
class FoundPerson {
  final String userId, displayName;
  final String? avatarPath;

  /// none | pending_sent | pending_received | accepted
  final String status;
  const FoundPerson({
    required this.userId,
    required this.displayName,
    this.avatarPath,
    this.status = 'none',
  });
  factory FoundPerson.fromRow(Map<String, dynamic> r) => FoundPerson(
    userId: '${r['user_id']}',
    displayName: '${r['display_name']}',
    avatarPath: r['avatar_path'] as String?,
    status: '${r['status']}',
  );
  FoundPerson withStatus(String s) => FoundPerson(
    userId: userId,
    displayName: displayName,
    avatarPath: avatarPath,
    status: s,
  );
}

class FoundPet {
  final String petId, petName, species, ownerId, ownerName;

  /// Profile photo (own and friends' pets only) and newest visible post.
  final String? photoPath, coverPath;
  const FoundPet({
    required this.petId,
    required this.petName,
    required this.species,
    required this.ownerId,
    required this.ownerName,
    this.photoPath,
    this.coverPath,
  });
  factory FoundPet.fromRow(Map<String, dynamic> r) => FoundPet(
    petId: '${r['pet_id']}',
    petName: '${r['pet_name']}',
    species: '${r['species']}',
    ownerId: '${r['owner_id']}',
    ownerName: '${r['owner_name']}',
    photoPath: r['photo_path'] as String?,
    coverPath: r['cover_path'] as String?,
  );
}

/// Search page (migration 033). The server decides what may be found.
abstract class SearchBackend {
  Future<List<FoundPerson>> people(String query);
  Future<List<FoundPet>> pets(String query);

  /// Newest first; [before] = time of the last post already shown.
  Future<List<PetPost>> posts(String query, {DateTime? before});

  /// Whether others can find me by name (off until I switch it on).
  Future<bool> nameSearchable();
  Future<void> setNameSearchable(bool enabled);
}

class SupabaseSearch implements SearchBackend {
  final SupabaseClient db;
  final String uid;
  final SupabasePosts _posts;
  SupabaseSearch(this.db, this.uid, this._posts);

  Future<List<Map<String, dynamic>>> _rows(String fn, String query) async =>
      List<Map<String, dynamic>>.from(
        await db.rpc(fn, params: {'q': query}) as List,
      );

  @override
  Future<List<FoundPerson>> people(String query) async =>
      (await _rows('search_people', query)).map(FoundPerson.fromRow).toList();

  @override
  Future<List<FoundPet>> pets(String query) async =>
      (await _rows('search_pets', query)).map(FoundPet.fromRow).toList();

  @override
  Future<List<PetPost>> posts(String query, {DateTime? before}) =>
      _posts.searchPosts(query, before: before);

  @override
  Future<bool> nameSearchable() async {
    final row = await db
        .from('profiles')
        .select('name_searchable')
        .eq('id', uid)
        .maybeSingle();
    return row?['name_searchable'] == true;
  }

  @override
  Future<void> setNameSearchable(bool enabled) => db.rpc(
    'set_name_searchable',
    params: {'enabled': enabled, 'consent_version': nameSearchConsentVersion},
  );
}
