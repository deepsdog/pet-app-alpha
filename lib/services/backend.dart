import 'dart:async';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'discovery_logic.dart';
import 'pet_details.dart';
import 'social.dart';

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

  // 0.4: owner profile, showcase, friends, chat
  String get myId;
  Future<void> saveBio(String bio);
  Future<void> savePetBio(String petId, String bio);
  Future<PetDetails> petDetails(String petId);
  Future<void> savePetDetails(String petId, PetDetails details);
  Future<String> uploadPhoto(String kind, Uint8List jpeg);
  Future<void> setPetPhoto(String petId, String path);
  Future<void> setAvatar(String path);
  Future<String?> photoUrl(String? path);
  Future<OwnerProfile> ownerProfile(String ownerId);
  Future<String> requestConnection(String ownerId);
  Future<void> respondConnection(String ownerId, bool accept);
  Future<void> removeConnection(String ownerId);
  Future<List<Connection>> connections();
  Future<List<ChatMessage>> conversation(String otherId);
  Future<void> sendMessage(String otherId, String body);
  Future<void> markRead(String otherId);
  Stream<void> messageEvents();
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
            .select('id,name,species,breed,bio,photo_path')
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
  Future<void> deleteAccount() async {
    // Photos first: storage files are removed through the Storage API.
    final bucket = db.storage.from(mediaBucket);
    for (final folder in ['$uid/pets', '$uid/avatar']) {
      final files = await bucket.list(path: folder);
      if (files.isNotEmpty) {
        await bucket.remove(files.map((f) => '$folder/${f.name}').toList());
      }
    }
    await db.rpc('delete_my_account');
  }

  @override
  Future<void> signOut() => db.auth.signOut();

  @override
  String get myId => uid;

  @override
  Future<void> saveBio(String bio) => db
      .from('profiles')
      .update({'bio': bio.trim().isEmpty ? null : bio.trim()})
      .eq('id', uid);

  @override
  Future<void> savePetBio(String petId, String bio) => db
      .from('pets')
      .update({'bio': bio.trim().isEmpty ? null : bio.trim()})
      .eq('id', petId);

  @override
  Future<PetDetails> petDetails(String petId) async => PetDetails.fromRow(
    await db.from('pets').select().eq('id', petId).single(),
  );

  @override
  Future<void> savePetDetails(String petId, PetDetails details) =>
      db.from('pets').update(details.toRow()).eq('id', petId);

  @override
  Future<String> uploadPhoto(String kind, Uint8List jpeg) async {
    final path = '$uid/$kind/${DateTime.now().millisecondsSinceEpoch}.jpg';
    await db.storage
        .from(mediaBucket)
        .uploadBinary(
          path,
          jpeg,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: false,
          ),
        );
    return path;
  }

  @override
  Future<void> setPetPhoto(String petId, String path) =>
      db.from('pets').update({'photo_path': path}).eq('id', petId);

  @override
  Future<void> setAvatar(String path) =>
      db.from('profiles').update({'avatar_path': path}).eq('id', uid);

  @override
  Future<String?> photoUrl(String? path) async {
    if (path == null) return null;
    try {
      return await db.storage.from(mediaBucket).createSignedUrl(path, 3600);
    } catch (_) {
      return null; // not allowed or missing: show placeholder
    }
  }

  @override
  Future<OwnerProfile> ownerProfile(String ownerId) async {
    final rows = List<Map<String, dynamic>>.from(
      await db.rpc('owner_profile', params: {'target': ownerId}) as List,
    );
    if (rows.isEmpty) throw StateError('not found');
    return OwnerProfile.fromRow(rows.first);
  }

  @override
  Future<String> requestConnection(String ownerId) async =>
      '${await db.rpc('request_connection', params: {'target': ownerId})}';

  @override
  Future<void> respondConnection(String ownerId, bool accept) => db.rpc(
    'respond_connection',
    params: {'requester': ownerId, 'accept': accept},
  );

  @override
  Future<void> removeConnection(String ownerId) =>
      db.rpc('remove_connection', params: {'other': ownerId});

  @override
  Future<List<Connection>> connections() async =>
      (await db.rpc('my_connections') as List)
          .map((r) => Connection.fromRow(Map<String, dynamic>.from(r as Map)))
          .toList();

  @override
  Future<List<ChatMessage>> conversation(String otherId) async {
    final rows = await db
        .from('messages')
        .select('id,sender,receiver,body,created_at,read_at')
        .or(
          'and(sender.eq.$uid,receiver.eq.$otherId),and(sender.eq.$otherId,receiver.eq.$uid)',
        )
        .order('created_at', ascending: false)
        .limit(200);
    return rows
        .map((r) => ChatMessage.fromRow(r, uid))
        .toList()
        .reversed
        .toList();
  }

  @override
  Future<void> sendMessage(String otherId, String body) => db.rpc(
    'send_message',
    params: {'receiver': otherId, 'body': body.trim()},
  );

  @override
  Future<void> markRead(String otherId) =>
      db.rpc('mark_read', params: {'other': otherId});

  /// Fires whenever a message visible to this user is inserted (Realtime
  /// respects RLS, so only the user's own conversations are delivered).
  @override
  Stream<void> messageEvents() {
    final controller = StreamController<void>.broadcast();
    final channel = db.channel('messages-$uid');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (_) => controller.add(null),
        )
        .subscribe();
    controller.onCancel = () => db.removeChannel(channel);
    return controller.stream;
  }
}

/// Maps server errors to safe user messages (audit D16). Only messages raised
/// deliberately by our SQL functions (code P0001) are shown verbatim.
String friendlyError(Object e) {
  if (e is PostgrestException && e.code == 'P0001') return e.message;
  if (e is AuthException) return e.message;
  return 'Operasi gagal, coba lagi / Operation failed, please retry';
}
