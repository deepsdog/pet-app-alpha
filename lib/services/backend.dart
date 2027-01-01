import 'dart:async';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'commerce.dart';
import 'discovery_logic.dart';
import 'kata_kasar.dart';
import 'lost_pets.dart';
import 'pet_details.dart';
import 'flash.dart';
import 'pet_posts.dart';
import 'notifications.dart';
import 'push.dart';
import 'friend_suggestions.dart';
import 'profile_links.dart';
import 'search.dart';
import 'community.dart';
import 'social.dart';
import 'social_login.dart';
import 'live_location.dart';
import 'merchant_inbox.dart';
import 'premium.dart';
import 'subscription.dart';
import 'member_discounts.dart';
import 'phone.dart';
import '../l10n/language.dart';
import '../l10n/server_messages.dart';

/// Everything the connected screens need from the server. An interface so
/// the screens can be tested without a live Supabase project.
abstract class Backend {
  /// Search page (migration 033); null where not available (tests, demo).
  SearchBackend? get search;

  /// Friend suggestions, requests to closed profiles (046); null where not
  /// available.
  SuggestionsBackend? get suggestions;

  /// Unique profile links (048); null where not available.
  ProfileLinkBackend? get profileLinks;

  /// Pet photo/video posts (0.6.1); null where not available (tests, demo).
  PostsBackend? get posts;

  /// Flash: quick camera photos for friends (0.6.5); null where not available.
  FlashBackend? get flash;

  /// Lost-pet announcements (0.6.2); null where not available (tests, demo).
  LostPetsBackend? get lostPets;

  /// Live location for friends (0.7.1); null where not available.
  LiveLocationBackend? get live;

  /// Merchant application inbox for administrators (0.7.1); null where not
  /// available.
  MerchantInboxBackend? get merchantInbox;

  /// Monthly plan and promos of businesses (034); null where not available.
  SubscriptionBackend? get subscriptions;

  /// Merchant discounts for Premium users (037); null where not available.
  MemberDiscountBackend? get memberDiscounts;

  /// Kumpaw Premium of this user (041); null where not available.
  PremiumService? get premium;

  /// The user's own phone number and its verification; null where not
  /// available (tests, demo).
  PhoneBackend? get phone;

  /// Push notifications; null where not available (tests, demo).
  PushBackend? get push;

  /// Notification list and choices (042); null where not available.
  NoticesBackend? get notices;
  Future<String?> displayName();
  Future<void> saveProfile(String name);
  Future<List<Map<String, dynamic>>> myPets();
  Future<void> addPet(String name, String species, String breed);
  Future<void> deletePet(String id);
  Future<DiscoveryStatus> status();
  Future<void> publish(double lat, double lng);
  Future<void> hide();
  Future<List<NearbyPet>> nearby(double radiusKm, String? species);

  /// Strangers within ~100 m, as one group around the caller (0.5.5).
  Future<List<NearbyPet>> nearbyGroup(String? species);

  /// Friends sharing their area, any distance (~50 m approximate).
  Future<List<FriendSpot>> friendsOnMap();

  /// Verified merchants at any distance, by category and/or name.
  Future<List<Merchant>> mapMerchants(String? category, String? query);
  Future<void> block(String ownerId);
  Future<void> report(String ownerId, String reason);

  /// True when Sign in with Apple is linked to this account.
  bool get hasAppleLogin;

  /// Ends the app's Sign in with Apple access before the account is deleted
  /// (App Store guideline 5.1.1(v)). Shows the Apple sheet once more. False
  /// when it could not be done; the user can then end it in Apple settings.
  Future<bool> revokeAppleAccess();
  Future<void> deleteAccount();
  Future<void> signOut();

  // 0.4: owner profile, showcase, friends, chat
  String get myId;
  Future<void> saveBio(String bio);
  Future<void> savePetBio(String petId, String bio);
  Future<void> savePetSpecies(String petId, String species);
  Future<PetDetails> petDetails(String petId);
  Future<void> savePetDetails(String petId, PetDetails details);

  /// Writes only the chip number; its visibility stays as the owner set it.
  Future<void> savePetMicrochip(String petId, String number);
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

  // Contacts (opt-in, hashed) and communities — 0.5.0
  Future<bool> contactDiscoverable();
  Future<void> setContactDiscoverable(bool enabled);
  Future<List<ContactMatch>> matchContacts(List<String> hashes);
  Future<List<ContactMatch>> findContact(List<String> hashes);
  Future<List<Community>> communities(String search);

  /// The rule for creating communities, for the signed-in user (039).
  Future<CommunityCreation> communityCreation();
  Future<String> createCommunity(String name, String description);
  Future<void> updateCommunity(String id, String name, String description);

  /// [path] from [uploadPhoto] with kind 'community'; null removes the picture.
  Future<void> setCommunityPhoto(String id, String? path);
  Future<void> reportCommunityPhoto(String id, String reason);
  Future<void> joinCommunity(String id);
  Future<void> leaveCommunity(String id);
  Future<void> deleteCommunity(String id);
  Future<List<CommunityMember>> communityMembers(String id);
  Future<void> removeCommunityMember(String id, String userId, {bool ban});

  /// Newest last. [kind]: null = all, 'announcement', 'pinned' or 'media'.
  Future<List<CommunityMessage>> communityMessages(
    String id, {
    String? kind,
    DateTime? before,
  });

  /// Announcements of the communities I joined, newest first (043).
  Future<List<CommunityAnnouncement>> communityAnnouncements();

  /// [announcement] and [pin] are for the owner and admins.
  Future<void> sendCommunityMessage(
    String id,
    String body, {
    PreparedMedia? media,
    bool announcement,
    bool pin,
  });
  Future<void> deleteCommunityMessage(CommunityMessage message);
  Future<void> pinCommunityMessage(String messageId, bool pinned);
  Future<String?> communityMediaUrl(String? path);
  Future<void> setCommunityAdmin(String id, String userId, bool admin);
  Future<void> setCommunityRules(String id, String rules);

  // 040: calendar, meet-ups and polls
  Future<List<CommunityEvent>> communityEventList(String id);

  /// Creates a meet-up, or changes [eventId].
  Future<void> saveCommunityEvent(String id, EventDraft e, {String? eventId});
  Future<void> cancelCommunityEvent(String eventId);
  Future<void> answerCommunityEvent(String eventId, String answer);
  Future<List<EventGuest>> communityEventGuests(String eventId);
  Future<void> reportCommunityEvent(String eventId, String reason);
  Future<List<CommunityPoll>> communityPolls(List<String> ids);
  Future<void> createCommunityPoll(
    String id,
    String question,
    List<String> options, {
    bool multiple,
  });
  Future<void> voteCommunityPoll(String pollId, List<String> optionIds);
  Future<void> closeCommunityPoll(String pollId);
  Future<void> reportCommunityMessage(String messageId, String reason);
  Stream<void> communityEvents(String id);

  // 0.4.1: merchants, promos, bookings, premium
  Future<List<Merchant>> nearbyMerchants(
    double lat,
    double lng,
    double radiusKm,
    String? category,
  );
  Future<String> registerMerchant({
    required String name,
    required String category,
    required double lat,
    required double lng,
    String? description,
    String? phone,
    String? website,
    String? addressText,
    String? city,
  });
  Future<List<OwnMerchant>> myMerchants();
  Future<bool> promoConsent();
  Future<void> setPromoConsent(bool granted);
  Future<List<Promo>> promosForMe();
  Future<void> requestBooking(
    String merchantId,
    String service,
    DateTime slotAt,
    String? note,
  );
  Future<void> respondBooking(String bookingId, bool accept, int? priceIdr);
  Future<void> cancelBooking(String bookingId);
  Future<List<Booking>> bookings();
  Future<bool> isPremium();

  // 0.5.2: merchant pre-registration (directory "coming soon")
  Future<String> submitMerchantApplication(
    MerchantApplicationForm form,
    String documentPath,
  );
  Future<List<OwnApplication>> myMerchantApplications();
  Future<void> withdrawMerchantApplication(String id);

  // 024: real merchants on the map
  /// Location and consent to show the business once it is approved.
  Future<void> setMerchantListing(String applicationId, double lat, double lng);
  Future<void> removeMyMerchant(String merchantId);

  // 0.5.3: identity document (KTP / akta) in the private merchant-docs bucket
  Future<String> uploadMerchantDocument(PickedDocument doc);
  Future<void> deleteMerchantDocument(String path);

  /// 0.5.10: removes the caller's own uploaded documents that are no longer
  /// attached to an application (older than 24 h). Returns how many.
  Future<int> cleanOrphanMerchantDocuments();
}

class SupabaseBackend implements Backend {
  final SupabaseClient db;
  final String uid;
  SupabaseBackend(this.db, this.uid);

  @override
  late final SupabasePosts posts = SupabasePosts(db, uid);
  @override
  late final SearchBackend search = SupabaseSearch(db, uid, posts);
  @override
  late final SuggestionsBackend suggestions = SupabaseSuggestions(db);
  @override
  late final ProfileLinkBackend profileLinks = SupabaseProfileLinks(db);
  @override
  late final LostPetsBackend lostPets = SupabaseLostPets(db, uid);

  @override
  late final FlashBackend flash = SupabaseFlash(db, uid);

  @override
  late final LiveLocationBackend live = SupabaseLiveLocation(db);

  @override
  late final MerchantInboxBackend merchantInbox = SupabaseMerchantInbox(db);
  @override
  late final SubscriptionBackend subscriptions = SupabaseSubscriptions(db);
  @override
  late final MemberDiscountBackend memberDiscounts = SupabaseMemberDiscounts(
    db,
  );
  @override
  late final PremiumService premium = PremiumService(
    SupabasePremium(db),
    DevicePremiumStore.forDevice(),
    uid,
  );

  @override
  late final PhoneBackend phone = SupabasePhone(db);

  @override
  late final PushBackend push = SupabasePush(db);

  @override
  late final NoticesBackend notices = SupabaseNotices(db);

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
  Future<void> saveProfile(String name) async {
    tolakKataKasar(nama: [name]);
    await db.from('profiles').upsert({'id': uid, 'display_name': name.trim()});
  }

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
  Future<void> addPet(String name, String species, String breed) async {
    tolakKataKasar(nama: [name, breed]);
    await db.from('pets').insert({
      'owner_id': uid,
      'name': name.trim(),
      'species': species,
      'breed': breed.trim().isEmpty ? null : breed.trim(),
    });
  }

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
    // Precise GPS never leaves the device: only the ~55 m grid centre.
    final cell = snapFinePosition(lat, lng);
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
  Future<List<NearbyPet>> nearbyGroup(String? species) async {
    final rows = await db.rpc(
      'nearby_group',
      params: {'species_filter': species},
    );
    return (rows as List)
        .map((r) => NearbyPet.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  @override
  Future<List<FriendSpot>> friendsOnMap() async {
    final rows = await db.rpc('friends_on_map');
    return (rows as List)
        .map((r) => FriendSpot.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  @override
  Future<List<Merchant>> mapMerchants(String? category, String? query) async {
    final rows = await db.rpc(
      'map_merchants',
      params: {'category_filter': category, 'search': query},
    );
    return (rows as List)
        .map((r) => Merchant.fromRow(Map<String, dynamic>.from(r as Map)))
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
  bool get hasAppleLogin => userHasAppleLogin(db.auth.currentUser);

  @override
  Future<bool> revokeAppleAccess() => revokeAppleNative(db);

  @override
  Future<void> deleteAccount() async {
    // Photos first: storage files are removed through the Storage API.
    // list() returns at most `limit` files, so page until a folder is empty.
    final bucket = db.storage.from(mediaBucket);
    for (final folder in ['$uid/pets', '$uid/avatar', '$uid/community']) {
      for (var round = 0; round < 50; round++) {
        final files = await bucket.list(
          path: folder,
          searchOptions: const SearchOptions(limit: 100),
        );
        if (files.isEmpty) break;
        await bucket.remove(files.map((f) => '$folder/${f.name}').toList());
      }
    }
    // Pet photo/video posts (rows are deleted with the account).
    final postFiles = db.storage.from(postsBucket);
    for (final folder in ['$uid/p', '$uid/t']) {
      for (var round = 0; round < 50; round++) {
        final files = await postFiles.list(
          path: folder,
          searchOptions: const SearchOptions(limit: 100),
        );
        if (files.isEmpty) break;
        await postFiles.remove(files.map((f) => '$folder/${f.name}').toList());
      }
    }
    // Photos and videos in communities (messages go with the account).
    final communityFiles = db.storage.from(communityMediaBucket);
    for (final folder in ['$uid/c', '$uid/t']) {
      for (var round = 0; round < 20; round++) {
        final files = await communityFiles.list(
          path: folder,
          searchOptions: const SearchOptions(limit: 100),
        );
        if (files.isEmpty) break;
        await communityFiles.remove(
          files.map((f) => '$folder/${f.name}').toList(),
        );
      }
    }
    // Flash photos (rows are deleted with the account).
    final flashFiles = db.storage.from(flashBucket);
    for (var round = 0; round < 20; round++) {
      final files = await flashFiles.list(
        path: '$uid/f',
        searchOptions: const SearchOptions(limit: 100),
      );
      if (files.isEmpty) break;
      await flashFiles.remove(files.map((f) => '$uid/f/${f.name}').toList());
    }
    // Photos in lost-pet announcements (l) and their chats (m); the rows are
    // deleted with the account.
    final lostFiles = db.storage.from(lostPetsBucket);
    for (final folder in ['$uid/l', '$uid/m']) {
      for (var round = 0; round < 10; round++) {
        final files = await lostFiles.list(
          path: folder,
          searchOptions: const SearchOptions(limit: 100),
        );
        if (files.isEmpty) break;
        await lostFiles.remove(files.map((f) => '$folder/${f.name}').toList());
      }
    }
    // Merchant identity documents (KTP / akta), if any.
    final docs = db.storage.from(merchantDocsBucket);
    for (var round = 0; round < 20; round++) {
      final files = await docs.list(
        path: uid,
        searchOptions: const SearchOptions(limit: 100),
      );
      if (files.isEmpty) break;
      await docs.remove(files.map((f) => '$uid/${f.name}').toList());
    }
    await db.rpc('delete_my_account');
  }

  @override
  Future<void> signOut() async {
    await PushSession.current?.signOut();
    await db.auth.signOut();
  }

  @override
  String get myId => uid;

  @override
  Future<void> saveBio(String bio) async {
    tolakKataKasar(teks: [bio]);
    await db
        .from('profiles')
        .update({'bio': bio.trim().isEmpty ? null : bio.trim()})
        .eq('id', uid);
  }

  @override
  Future<void> savePetBio(String petId, String bio) async {
    tolakKataKasar(teks: [bio]);
    await db
        .from('pets')
        .update({'bio': bio.trim().isEmpty ? null : bio.trim()})
        .eq('id', petId);
  }

  @override
  Future<void> savePetSpecies(String petId, String species) =>
      db.from('pets').update({'species': species}).eq('id', petId);

  @override
  Future<PetDetails> petDetails(String petId) async => PetDetails.fromRow(
    await db.from('pets').select().eq('id', petId).single(),
  );

  @override
  Future<void> savePetDetails(String petId, PetDetails details) async {
    tolakKataKasar(
      nama: [details.registeredName, details.sireName, details.damName],
      teks: [details.colorMarkings, details.temperament, details.titles],
    );
    await db.from('pets').update(details.toRow()).eq('id', petId);
  }

  @override
  Future<void> savePetMicrochip(String petId, String number) async {
    // select().single() fails when no row changed (deleted or not my pet).
    await db
        .from('pets')
        .update({'microchip_number': number})
        .eq('id', petId)
        .select('id')
        .single();
  }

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

  /// Fires when a message visible to this user arrives or is read (Realtime
  /// respects RLS, so only the user's own conversations are delivered).
  ///
  /// One shared channel: the friends list and an open chat listen at the same
  /// time, and a second channel with the same topic would close the first.
  @override
  Stream<void> messageEvents() => _messageEvents.stream;

  RealtimeChannel? _messageChannel;
  var _messageChannelNo = 0;
  late final StreamController<void> _messageEvents =
      StreamController<void>.broadcast(
        onListen: () {
          void notify(PostgresChangePayload _) => _messageEvents.add(null);
          _messageChannel = db.channel('messages-$uid-${_messageChannelNo++}')
            ..onPostgresChanges(
              event: PostgresChangeEvent.insert,
              schema: 'public',
              table: 'messages',
              callback: notify,
            )
            ..onPostgresChanges(
              event: PostgresChangeEvent.update, // read receipts
              schema: 'public',
              table: 'messages',
              callback: notify,
            )
            ..subscribe();
        },
        onCancel: () {
          final channel = _messageChannel;
          _messageChannel = null;
          if (channel != null) db.removeChannel(channel);
        },
      );

  @override
  Future<bool> contactDiscoverable() async {
    final row = await db
        .from('profiles')
        .select('contact_discoverable')
        .eq('id', uid)
        .maybeSingle();
    return row?['contact_discoverable'] == true;
  }

  @override
  Future<void> setContactDiscoverable(bool enabled) =>
      db.rpc('set_contact_discoverable', params: {'enabled': enabled});

  @override
  Future<List<ContactMatch>> matchContacts(List<String> hashes) async {
    if (hashes.isEmpty) return [];
    final rows = await db.rpc('match_contacts', params: {'hashes': hashes});
    return (rows as List)
        .map((r) => ContactMatch.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  @override
  Future<List<ContactMatch>> findContact(List<String> hashes) async {
    if (hashes.isEmpty) return [];
    final rows = await db.rpc('find_contact', params: {'hashes': hashes});
    return (rows as List)
        .map((r) => ContactMatch.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  @override
  Future<List<Community>> communities(String search) async =>
      (await db.rpc('list_communities', params: {'search': search}) as List)
          .map((r) => Community.fromRow(Map<String, dynamic>.from(r as Map)))
          .toList();

  @override
  Future<CommunityCreation> communityCreation() async =>
      CommunityCreation.fromJson(
        Map<String, dynamic>.from(
          await db.rpc('community_creation_status') as Map,
        ),
      );

  @override
  Future<String> createCommunity(String name, String description) async {
    tolakKataKasar(nama: [name], teks: [description]);
    return '${await db.rpc('create_community', params: {'name': name.trim(), 'description': description.trim()})}';
  }

  @override
  Future<void> updateCommunity(
    String id,
    String name,
    String description,
  ) async {
    tolakKataKasar(nama: [name], teks: [description]);
    await db.rpc(
      'update_community',
      params: {
        'community': id,
        'name': name.trim(),
        'description': description.trim(),
      },
    );
  }

  Future<void> _removeMedia(String path) async {
    try {
      await db.storage.from(mediaBucket).remove([path]);
    } catch (_) {} // no longer shown; removed with the account at the latest
  }

  @override
  Future<void> setCommunityPhoto(String id, String? path) async {
    final old = await db.rpc(
      'set_community_photo',
      params: {'community': id, 'path': path},
    );
    if (old is String) await _removeMedia(old);
  }

  @override
  Future<void> reportCommunityPhoto(String id, String reason) => db.rpc(
    'report_community_photo',
    params: {'community': id, 'reason': reason},
  );

  @override
  Future<void> joinCommunity(String id) =>
      db.rpc('join_community', params: {'community': id});

  @override
  Future<void> leaveCommunity(String id) =>
      db.rpc('leave_community', params: {'community': id});

  @override
  Future<void> deleteCommunity(String id) async {
    final row = await db
        .from('communities')
        .select('photo_path')
        .eq('id', id)
        .maybeSingle();
    await db.rpc('delete_community', params: {'community': id});
    if (row?['photo_path'] case final String path) await _removeMedia(path);
  }

  @override
  Future<List<CommunityMember>> communityMembers(String id) async =>
      (await db.rpc('community_member_list', params: {'community': id}) as List)
          .map(
            (r) => CommunityMember.fromRow(Map<String, dynamic>.from(r as Map)),
          )
          .toList();

  @override
  Future<void> removeCommunityMember(
    String id,
    String userId, {
    bool ban = true,
  }) => db.rpc(
    'remove_community_member',
    params: {'community': id, 'member': userId, 'ban': ban},
  );

  List<T> _list<T>(Object? rows, T Function(Map<String, dynamic>) read) => [
    for (final r in rows as List) read(Map<String, dynamic>.from(r as Map)),
  ];

  @override
  Future<List<CommunityMessage>> communityMessages(
    String id, {
    String? kind,
    DateTime? before,
  }) async => _list(
    await db.rpc(
      'community_feed',
      params: {
        'community': id,
        'max_rows': kind == 'media' ? 60 : 200,
        'only_kind': kind,
        'before': before?.toUtc().toIso8601String(),
      },
    ),
    CommunityMessage.fromRow,
  );

  @override
  Future<List<CommunityAnnouncement>> communityAnnouncements() async => _list(
    await db.rpc('my_community_announcements', params: {'max_rows': 50}),
    CommunityAnnouncement.fromRow,
  );

  @override
  Future<void> sendCommunityMessage(
    String id,
    String body, {
    PreparedMedia? media,
    bool announcement = false,
    bool pin = false,
  }) async {
    tolakKataKasar(teks: [body]); // before uploading
    final bucket = db.storage.from(communityMediaBucket);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final uploaded = <String>[];
    Future<String> upload(String path, Uint8List bytes, String type) async {
      await bucket.uploadBinary(
        path,
        bytes,
        fileOptions: FileOptions(contentType: type, upsert: false),
      );
      uploaded.add(path);
      return path;
    }

    final Object? post;
    try {
      String? file, cover;
      if (media != null) {
        file = await upload(
          '$uid/c/$stamp.${media.extension}',
          media.bytes,
          media.contentType,
        );
        if (media.thumb case final thumb?) {
          cover = await upload('$uid/t/$stamp.jpg', thumb, 'image/jpeg');
        }
      }
      post = await db.rpc(
        'send_community_post',
        params: {
          'community': id,
          'body': body.trim(),
          'announcement': announcement,
          'media_kind': media?.kind,
          'media_path': file,
          'thumb_path': cover,
          'duration_s': media?.durationS,
        },
      );
    } catch (e) {
      await _removeCommunityFiles(uploaded);
      if (e is StorageException && e.statusCode == '403') {
        throw PostMediaError(
          tr(
            'Batas unggahan komunitas tercapai. Hapus foto atau video lama Anda, atau coba lagi nanti.',
          ),
        );
      }
      rethrow;
    }
    if (pin) await pinCommunityMessage('$post', true);
  }

  Future<void> _removeCommunityFiles(List<String> paths) async {
    if (paths.isEmpty) return;
    try {
      await db.storage.from(communityMediaBucket).remove(paths);
    } catch (_) {} // left for the daily cleanup
  }

  /// A manager cannot remove somebody else's files; the daily cleanup does.
  @override
  Future<void> deleteCommunityMessage(CommunityMessage message) async {
    await db.rpc('delete_community_message', params: {'post': message.id});
    if (message.mine) {
      await _removeCommunityFiles([?message.mediaPath, ?message.thumbPath]);
    }
  }

  @override
  Future<void> pinCommunityMessage(String messageId, bool pinned) => db.rpc(
    'pin_community_message',
    params: {'post': messageId, 'pinned': pinned},
  );

  @override
  Future<String?> communityMediaUrl(String? path) async {
    if (path == null) return null;
    try {
      return await db.storage
          .from(communityMediaBucket)
          .createSignedUrl(path, 3600);
    } catch (_) {
      return null; // not allowed or missing: show placeholder
    }
  }

  @override
  Future<void> setCommunityAdmin(String id, String userId, bool admin) =>
      db.rpc(
        'set_community_admin',
        params: {'community': id, 'member': userId, 'admin': admin},
      );

  @override
  Future<void> setCommunityRules(String id, String rules) async {
    tolakKataKasar(teks: [rules]);
    await db.rpc(
      'set_community_rules',
      params: {'community': id, 'rules': rules.trim()},
    );
  }

  @override
  Future<List<CommunityEvent>> communityEventList(String id) async => _list(
    await db.rpc('community_event_list', params: {'community': id}),
    CommunityEvent.fromRow,
  );

  @override
  Future<void> saveCommunityEvent(
    String id,
    EventDraft e, {
    String? eventId,
  }) async {
    tolakKataKasar(nama: [e.title], teks: [e.place, e.description]);
    await db.rpc(
      eventId == null ? 'create_community_event' : 'update_community_event',
      params: {
        if (eventId == null) 'community': id else 'event': eventId,
        'title': e.title.trim(),
        'place': e.place.trim(),
        'starts_at': e.startsAt.toUtc().toIso8601String(),
        'ends_at': e.endsAt?.toUtc().toIso8601String(),
        'description': e.description.trim(),
      },
    );
  }

  @override
  Future<void> cancelCommunityEvent(String eventId) =>
      db.rpc('cancel_community_event', params: {'event': eventId});

  @override
  Future<void> answerCommunityEvent(String eventId, String answer) => db.rpc(
    'answer_community_event',
    params: {'event': eventId, 'answer': answer},
  );

  @override
  Future<List<EventGuest>> communityEventGuests(String eventId) async => _list(
    await db.rpc('community_event_guests', params: {'event': eventId}),
    EventGuest.fromRow,
  );

  @override
  Future<void> reportCommunityEvent(String eventId, String reason) => db.rpc(
    'report_community_event',
    params: {'event': eventId, 'reason': reason},
  );

  @override
  Future<List<CommunityPoll>> communityPolls(List<String> ids) async =>
      ids.isEmpty
      ? const []
      : _list(
          await db.rpc('community_poll_list', params: {'ids': ids}),
          CommunityPoll.fromRow,
        );

  @override
  Future<void> createCommunityPoll(
    String id,
    String question,
    List<String> options, {
    bool multiple = false,
  }) async {
    tolakKataKasar(teks: [question, ...options]);
    await db.rpc(
      'create_community_poll',
      params: {
        'community': id,
        'question': question.trim(),
        'options': options,
        'multiple': multiple,
      },
    );
  }

  @override
  Future<void> voteCommunityPoll(String pollId, List<String> optionIds) =>
      db.rpc(
        'vote_community_poll',
        params: {'poll': pollId, 'choices': optionIds},
      );

  @override
  Future<void> closeCommunityPoll(String pollId) =>
      db.rpc('close_community_poll', params: {'poll': pollId});

  @override
  Future<void> reportCommunityMessage(String messageId, String reason) =>
      db.rpc(
        'report_community_message',
        params: {'post': messageId, 'reason': reason.trim()},
      );

  @override
  Stream<void> communityEvents(String id) {
    final controller = StreamController<void>.broadcast();
    final channel = db.channel('community-$id');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'community_posts',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'community_id',
            value: id,
          ),
          callback: (_) => controller.add(null),
        )
        // Realtime does not deliver filtered DELETE events, so deletions are
        // announced as inserts into community_post_deletions (008).
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'community_post_deletions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'community_id',
            value: id,
          ),
          callback: (_) => controller.add(null),
        )
        .subscribe();
    controller.onCancel = () => db.removeChannel(channel);
    return controller.stream;
  }

  @override
  Future<List<Merchant>> nearbyMerchants(
    double lat,
    double lng,
    double radiusKm,
    String? category,
  ) async {
    final c = snapPosition(lat, lng); // precise GPS never leaves the device
    final rows = await db.rpc(
      'nearby_merchants',
      params: {
        'lat': c.lat,
        'lng': c.lng,
        'radius_km': radiusKm,
        'category_filter': category,
      },
    );
    return (rows as List)
        .map((r) => Merchant.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  @override
  Future<String> registerMerchant({
    required String name,
    required String category,
    required double lat,
    required double lng,
    String? description,
    String? phone,
    String? website,
    String? addressText,
    String? city,
  }) async {
    tolakKataKasar(nama: [name], teks: [description]);
    return '${await db.rpc('register_merchant', params: {'name': name, 'category': category, 'lat': lat, 'lng': lng, 'description': description, 'phone': phone, 'website': website, 'address_text': addressText, 'city': city})}';
  }

  @override
  Future<List<OwnMerchant>> myMerchants() async =>
      (await db
              .from('merchants')
              .select('id,name,verification_status')
              .eq('owner_id', uid))
          .map(OwnMerchant.fromRow)
          .toList();

  @override
  Future<bool> promoConsent() async {
    final r = await db
        .from('marketing_consents')
        .select('nearby_promos')
        .eq('user_id', uid)
        .maybeSingle();
    return r?['nearby_promos'] == true;
  }

  @override
  Future<void> setPromoConsent(bool granted) =>
      db.rpc('set_promo_consent', params: {'granted': granted});

  @override
  Future<List<Promo>> promosForMe() async =>
      (await db.rpc('promos_for_me') as List)
          .map((r) => Promo.fromRow(Map<String, dynamic>.from(r as Map)))
          .toList();

  @override
  Future<void> requestBooking(
    String merchantId,
    String service,
    DateTime slotAt,
    String? note,
  ) => db.rpc(
    'request_booking',
    params: {
      'merchant': merchantId,
      'service': service.trim(),
      'slot_at': slotAt.toUtc().toIso8601String(),
      'note': note,
    },
  );

  @override
  Future<void> respondBooking(String bookingId, bool accept, int? priceIdr) =>
      db.rpc(
        'respond_booking',
        params: {'booking': bookingId, 'accept': accept, 'price_idr': priceIdr},
      );

  @override
  Future<void> cancelBooking(String bookingId) =>
      db.rpc('cancel_booking', params: {'booking': bookingId});

  @override
  Future<List<Booking>> bookings() async =>
      (await db.rpc('my_bookings') as List)
          .map((r) => Booking.fromRow(Map<String, dynamic>.from(r as Map), uid))
          .toList();

  @override
  Future<bool> isPremium() async => (await db.rpc('is_premium')) == true;

  String? _opt(String? v) => v == null || v.trim().isEmpty ? null : v.trim();

  @override
  Future<String> submitMerchantApplication(
    MerchantApplicationForm f,
    String documentPath,
  ) async {
    tolakKataKasar(nama: [f.businessName], teks: [f.description]);
    return '${await db.rpc('submit_merchant_application', params: {'applicant_type': f.applicantType, 'document_path': documentPath, 'business_name': f.businessName.trim(), 'categories': f.categories, 'contact_name': f.contactName.trim(), 'phone': f.phone.trim(), 'city': f.city.trim(), 'area': f.area.trim(), 'email': _opt(f.email), 'address': _opt(f.address), 'social': _opt(f.social), 'description': _opt(f.description), 'consent_version': merchantFormConsentVersion, 'maps_url': f.mapsLink?.url.toString()})}';
  }

  @override
  Future<List<OwnApplication>> myMerchantApplications() async =>
      (await db
              .from('merchant_applications')
              .select(
                'id,business_name,categories,city,area,status,created_at,listing_consented_at,maps_url',
              )
              .order('created_at', ascending: false)
              .limit(20))
          .map(OwnApplication.fromRow)
          .toList();

  @override
  Future<void> withdrawMerchantApplication(String id) async {
    final path = await db.rpc(
      'withdraw_merchant_application',
      params: {'application': id},
    );
    if (path is String && path.isNotEmpty) await deleteMerchantDocument(path);
  }

  @override
  Future<void> setMerchantListing(
    String applicationId,
    double lat,
    double lng,
  ) => db.rpc(
    'set_merchant_listing',
    params: {
      'application': applicationId,
      'lat': lat,
      'lng': lng,
      'consent_version': merchantListingConsentVersion,
    },
  );

  @override
  Future<void> removeMyMerchant(String merchantId) =>
      db.rpc('remove_my_merchant', params: {'merchant': merchantId});

  static const merchantDocsBucket = 'merchant-docs';

  @override
  Future<String> uploadMerchantDocument(PickedDocument doc) async {
    final rand = Random.secure();
    final id = List.generate(
      16,
      (_) => rand.nextInt(16).toRadixString(16),
    ).join();
    final path =
        '$uid/${DateTime.now().millisecondsSinceEpoch}-$id.${doc.extension}';
    await db.storage
        .from(merchantDocsBucket)
        .uploadBinary(
          path,
          doc.bytes,
          fileOptions: FileOptions(contentType: doc.contentType, upsert: false),
        );
    return path;
  }

  @override
  Future<void> deleteMerchantDocument(String path) =>
      db.storage.from(merchantDocsBucket).remove([path]);

  @override
  Future<int> cleanOrphanMerchantDocuments() async {
    final rows = await db.rpc('my_orphan_merchant_documents');
    final paths = (rows as List)
        .map((r) => '$r')
        .where((p) => p.isNotEmpty)
        .toList();
    if (paths.isEmpty) return 0;
    await db.storage.from(merchantDocsBucket).remove(paths);
    return paths.length;
  }
}

/// Maps server errors to safe user messages (audit D16). Only messages raised
/// deliberately by our SQL functions (code P0001) are shown verbatim.
String friendlyError(Object e) {
  if (e is KataKasarException) return e.message;
  if (e is FlashError) return e.message;
  if (e is PostMediaError) return e.message;
  if (e is PostgrestException && e.code == 'P0001') {
    return serverMessage(e.message);
  }
  if (e is AuthException) return authMessage(e.code, e.message);
  return tr('Operasi gagal, coba lagi');
}
