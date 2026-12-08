import 'package:supabase_flutter/supabase_flutter.dart';

import 'discovery_logic.dart';

/// Everything the connected screens need from the server. An interface so
/// the screens can be tested without a live Supabase project.
abstract class Backend {
  Future<String?> displayName();
  Future<void> saveProfile(String name);
  Future<List<Map<String, dynamic>>> myPets();
  Future<void> addPet(String name, String species, String breed);
  Future<void> deletePet(String id);
  Future<DiscoveryStatus> status();
  Future<void> publish(double lat, double lng);
  Future<void> hide();
  Future<List<NearbyPet>> nearby(double radiusKm, String? species);
  Future<void> block(String ownerId);
  Future<void> report(String ownerId, String reason);
  Future<void> deleteAccount();
  Future<void> signOut();
}

class SupabaseBackend implements Backend {
  final SupabaseClient db;
  final String uid;
  SupabaseBackend(this.db, this.uid);

  @override
  Future<String?> displayName() async {
    final p = await db
        .from('profiles')
        .select('display_name')
        .eq('id', uid)
        .maybeSingle();
    return p?['display_name'] as String?;
  }

  @override
  Future<void> saveProfile(String name) =>
      db.from('profiles').upsert({'id': uid, 'display_name': name.trim()});

  @override
  Future<List<Map<String, dynamic>>> myPets() async =>
      List<Map<String, dynamic>>.from(
        await db
            .from('pets')
            .select('id,name,species,breed')
            .eq('owner_id', uid)
            .order('created_at'),
      );

  @override
  Future<void> addPet(String name, String species, String breed) =>
      db.from('pets').insert({
        'owner_id': uid,
        'name': name.trim(),
        'species': species,
        'breed': breed.trim().isEmpty ? null : breed.trim(),
      });

  @override
  Future<void> deletePet(String id) => db.from('pets').delete().eq('id', id);

  @override
  Future<DiscoveryStatus> status() async {
    final rows = List<Map<String, dynamic>>.from(
      await db.rpc('my_discovery_status') as List,
    );
    if (rows.isEmpty) return DiscoveryStatus.hidden;
    final exp = rows.first['expires_at'] as String?;
    return DiscoveryStatus(
      rows.first['visible'] == true,
      exp == null ? null : DateTime.parse(exp),
    );
  }

  @override
  Future<void> publish(double lat, double lng) {
    final cell = snapPosition(lat, lng); // precise GPS never leaves the device
    return db.rpc(
      'publish_discovery',
      params: {'lat': cell.lat, 'lng': cell.lng},
    );
  }

  @override
  Future<void> hide() => db.rpc('hide_discovery');

  @override
  Future<List<NearbyPet>> nearby(double radiusKm, String? species) async {
    final rows = await db.rpc(
      'nearby_pets',
      params: {'radius_km': radiusKm, 'species_filter': species},
    );
    return (rows as List)
        .map((r) => NearbyPet.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  @override
  Future<void> block(String ownerId) =>
      db.rpc('block_user', params: {'target': ownerId});

  @override
  Future<void> report(String ownerId, String reason) => db.rpc(
    'report_user',
    params: {'target': ownerId, 'reason': reason.trim()},
  );

  @override
  Future<void> deleteAccount() => db.rpc('delete_my_account');

  @override
  Future<void> signOut() => db.auth.signOut();
}

/// Maps server errors to safe user messages (audit D16). Only messages raised
/// deliberately by our SQL functions (code P0001) are shown verbatim.
String friendlyError(Object e) {
  if (e is PostgrestException && e.code == 'P0001') return e.message;
  if (e is AuthException) return e.message;
  return 'Operasi gagal, coba lagi / Operation failed, please retry';
}
