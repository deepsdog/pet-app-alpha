import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/screens/merchant_listing_screens.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/screens/services_screens.dart';
import 'package:kumpaw/services/media.dart';
import 'package:kumpaw/services/pet_details.dart';
import 'package:kumpaw/services/lost_pets.dart';
import 'package:kumpaw/services/friend_suggestions.dart';
import 'package:kumpaw/services/search.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:kumpaw/services/live_location.dart';
import 'package:kumpaw/services/merchant_inbox.dart';
import 'package:kumpaw/services/phone.dart';
import 'package:kumpaw/services/notifications.dart';
import 'package:kumpaw/services/profile_links.dart';
import 'package:kumpaw/services/push.dart';
import 'package:kumpaw/services/flash.dart';
import 'package:kumpaw/services/backend.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/discovery_logic.dart';
import 'package:kumpaw/services/social.dart';
import 'package:kumpaw/services/member_discounts.dart';
import 'package:kumpaw/services/premium.dart';
import 'package:kumpaw/services/subscription.dart';
import 'package:kumpaw/services/community.dart';
import 'package:image/image.dart' as img;

/// In-memory stand-in for Supabase that records every call.
class FakeBackend implements Backend {
  @override
  PostsBackend? posts;
  @override
  FlashBackend? flash;
  @override
  LostPetsBackend? lostPets;
  @override
  SearchBackend? search;
  @override
  SuggestionsBackend? suggestions;
  @override
  ProfileLinkBackend? profileLinks;
  @override
  LiveLocationBackend? live;
  @override
  MerchantInboxBackend? merchantInbox;
  @override
  SubscriptionBackend? subscriptions;
  @override
  MemberDiscountBackend? memberDiscounts;
  @override
  PremiumService? premium;
  @override
  PhoneBackend? phone;
  @override
  PushBackend? push;
  @override
  NoticesBackend? notices;
  final calls = <String>[];
  String? name = 'Owner A';
  bool visible = false;
  ({double lat, double lng})? published;

  @override
  Future<String?> displayName() async => name;
  @override
  Future<void> saveProfile(String n) async => calls.add('saveProfile');
  @override
  Future<List<Map<String, dynamic>>> myPets() async => [];
  @override
  Future<void> addPet(String n, String s, String b) async =>
      calls.add('addPet');
  @override
  Future<void> deletePet(String id) async => calls.add('deletePet');
  @override
  Future<DiscoveryStatus> status() async => visible
      ? DiscoveryStatus(true, DateTime.now().add(const Duration(hours: 24)))
      : DiscoveryStatus.hidden;
  @override
  Future<void> publish(double lat, double lng) async {
    calls.add('publish');
    published = snapFinePosition(lat, lng);
    visible = true;
  }

  @override
  Future<void> hide() async {
    calls.add('hide');
    visible = false;
  }

  @override
  Future<List<NearbyPet>> nearby(double r, String? s) async {
    calls.add('nearby');
    return const [
      NearbyPet(
        petId: 'p1',
        ownerId: 'o1',
        petName: 'Luna',
        ownerName: 'Owner B',
        species: 'Cat',
        breed: null,
        latitude: -6.205,
        longitude: 106.845,
        distanceKm: 1.2,
      ),
    ];
  }

  @override
  Future<List<NearbyPet>> nearbyGroup(String? s) async {
    final rows = await nearby(1, s);
    calls
      ..removeLast() // recorded by nearby(); this test double reuses its rows
      ..add('nearbyGroup');
    return rows;
  }

  @override
  Future<List<FriendSpot>> friendsOnMap() async {
    calls.add('friendsOnMap');
    return const [
      FriendSpot(
        ownerId: 'f1',
        name: 'Citra',
        latitude: -7.25725,
        longitude: 112.75225,
      ),
    ];
  }

  List<Merchant> mapMerchantRows = const [
    Merchant(
      id: 'mv1',
      name: 'Klinik Hewan Sehat',
      category: 'vet',
      city: 'Surabaya',
      phone: '+62 21 0000 0101',
      description: 'Buka setiap hari',
      latitude: -7.26,
      longitude: 112.75,
      isDemo: true,
    ),
    Merchant(
      id: 'mg1',
      name: 'Salon Bulu',
      category: 'grooming',
      city: 'Jakarta',
      latitude: -6.21,
      longitude: 106.82,
    ),
  ];
  @override
  Future<List<Merchant>> mapMerchants(String? category, String? query) async {
    calls.add('mapMerchants:$category:$query');
    return mapMerchantRows
        .where((m) => category == null || m.category == category)
        .where(
          (m) =>
              query == null ||
              m.name.toLowerCase().contains(query.toLowerCase()),
        )
        .toList();
  }

  @override
  Future<void> block(String id) async => calls.add('block:$id');
  @override
  Future<void> report(String id, String reason) async =>
      calls.add('report:$id');
  @override
  bool hasAppleLogin = false;
  bool appleRevokes = true;
  @override
  Future<bool> revokeAppleAccess() async {
    calls.add('revokeApple');
    return appleRevokes;
  }

  @override
  Future<void> deleteAccount() async => calls.add('deleteAccount');
  @override
  Future<void> signOut() async => calls.add('signOut');

  String connection = 'none';
  List<Connection> conns = const [];
  final sent = <String>[];
  Uint8List? uploaded;

  @override
  String get myId => 'me';
  @override
  Future<void> saveBio(String bio) async => calls.add('saveBio');
  PetDetails? savedDetails;
  @override
  Future<PetDetails> petDetails(String petId) async =>
      const PetDetails(registry: 'PERKIN');
  @override
  Future<void> savePetDetails(String petId, PetDetails details) async =>
      savedDetails = details;
  @override
  Future<void> savePetSpecies(String petId, String species) async =>
      calls.add('species:$petId:$species');
  @override
  Future<void> savePetMicrochip(String petId, String number) async =>
      calls.add('chip:$petId:$number');
  @override
  Future<void> savePetBio(String petId, String bio) async =>
      calls.add('savePetBio');
  @override
  Future<String> uploadPhoto(String kind, Uint8List jpeg) async {
    uploaded = jpeg;
    return 'me/$kind/1.jpg';
  }

  @override
  Future<void> setPetPhoto(String petId, String path) async =>
      calls.add('setPetPhoto:$path');
  @override
  Future<void> setAvatar(String path) async => calls.add('setAvatar');
  @override
  Future<String?> photoUrl(String? path) async => null;
  @override
  Future<OwnerProfile> ownerProfile(String ownerId) async {
    if (ownerId == 'me') throw StateError('no profile');
    return OwnerProfile(
      ownerId: ownerId,
      displayName: 'Owner B',
      connection: connection,
      bio: 'Cat person',
      pets: const [
        ShowcasePet(
          id: 'p1',
          name: 'Luna',
          species: 'Cat',
          bio: 'Sleeps all day',
          details: PetDetails(
            registeredName: 'Luna of Menteng',
            damName: 'Bella',
          ),
        ),
      ],
    );
  }

  @override
  Future<String> requestConnection(String ownerId) async {
    calls.add('request:$ownerId');
    connection = 'pending_sent';
    return 'pending';
  }

  @override
  Future<void> respondConnection(String ownerId, bool accept) async =>
      calls.add('respond:$ownerId:$accept');
  @override
  Future<void> removeConnection(String ownerId) async =>
      calls.add('remove:$ownerId');
  @override
  Future<List<Connection>> connections() async => conns;
  @override
  Future<List<ChatMessage>> conversation(String otherId) async => [
    for (final (i, b) in sent.indexed)
      ChatMessage(
        id: '$i',
        body: b,
        mine: true,
        createdAt: DateTime(2026, 12, 8),
      ),
  ];
  @override
  Future<void> sendMessage(String otherId, String body) async =>
      sent.add(body.trim());
  @override
  Future<void> markRead(String otherId) async => calls.add('markRead');
  @override
  Stream<void> messageEvents() => const Stream.empty();

  // Contacts and communities
  bool discoverable = false;
  List<String> lastHashes = [];
  List<ContactMatch> contactResults = [];
  List<Community> communityList = [];
  List<CommunityMessage> communityPosts = [];
  @override
  Future<bool> contactDiscoverable() async => discoverable;
  @override
  Future<void> setContactDiscoverable(bool enabled) async {
    calls.add('discoverable:$enabled');
    discoverable = enabled;
  }

  @override
  Future<List<ContactMatch>> matchContacts(List<String> hashes) async {
    calls.add('matchContacts');
    lastHashes = hashes;
    return contactResults;
  }

  @override
  Future<List<ContactMatch>> findContact(List<String> hashes) async {
    calls.add('findContact');
    lastHashes = hashes;
    return contactResults;
  }

  List<CommunityMember> members = const [
    CommunityMember(userId: 'me', displayName: 'Owner A', role: 'owner'),
    CommunityMember(userId: 'u2', displayName: 'Troll', role: 'member'),
  ];
  @override
  Future<List<CommunityMember>> communityMembers(String id) async => members;
  @override
  Future<void> removeCommunityMember(
    String id,
    String userId, {
    bool ban = true,
  }) async {
    calls.add('remove:$userId:$ban');
    members = members.where((m) => m.userId != userId).toList();
  }

  @override
  Future<List<Community>> communities(String search) async => communityList
      .where((c) => c.name.toLowerCase().contains(search.toLowerCase()))
      .toList();
  String? communityError;
  bool communityPhotoFails = false;
  @override
  Future<void> setCommunityPhoto(String id, String? path) async {
    calls.add('setCommunityPhoto:$id:$path');
    if (communityPhotoFails) throw StateError('offline');
  }

  @override
  Future<void> reportCommunityPhoto(String id, String reason) async =>
      calls.add('reportCommunityPhoto:$id:$reason');
  @override
  Future<void> updateCommunity(
    String id,
    String name,
    String description,
  ) async {
    calls.add('updateCommunity:$id:$name:$description');
    final i = communityList.indexWhere((c) => c.id == id);
    final c = communityList[i];
    communityList[i] = Community(
      id: c.id,
      name: name,
      description: description,
      memberCount: c.memberCount,
      isMember: c.isMember,
      isOwner: c.isOwner,
    );
  }

  CommunityCreation creation = const CommunityCreation(
    allowed: true,
    slotsLeft: 10,
  );
  bool creationFails = false;
  @override
  Future<CommunityCreation> communityCreation() async {
    if (creationFails) throw StateError('offline');
    return creation;
  }

  @override
  Future<String> createCommunity(String name, String description) async {
    if (communityError != null) throw Exception(communityError);
    calls.add('createCommunity:$name');
    communityList.add(
      Community(
        id: 'c${communityList.length}',
        name: name,
        description: description,
        memberCount: 1,
        isMember: true,
        isOwner: true,
      ),
    );
    return 'c${communityList.length - 1}';
  }

  @override
  Future<void> joinCommunity(String id) async {
    calls.add('join:$id');
    communityList = [
      for (final c in communityList)
        c.id == id
            ? Community(
                id: c.id,
                name: c.name,
                memberCount: c.memberCount + 1,
                isMember: true,
              )
            : c,
    ];
  }

  @override
  Future<void> leaveCommunity(String id) async => calls.add('leave:$id');
  @override
  Future<void> deleteCommunity(String id) async =>
      calls.add('deleteCommunity:$id');
  @override
  Future<List<CommunityMessage>> communityMessages(
    String id, {
    String? kind,
    DateTime? before,
  }) async => [
    for (final m in communityPosts)
      if (switch (kind) {
        'announcement' => m.announcement,
        'pinned' => m.pinned,
        'media' => m.hasMedia,
        _ => true,
      })
        if (before == null || m.createdAt.isBefore(before)) m,
  ];
  List<CommunityAnnouncement> announcements = [];
  @override
  Future<List<CommunityAnnouncement>> communityAnnouncements() async {
    calls.add('announcements');
    return announcements;
  }

  PreparedMedia? sentMedia;
  @override
  Future<void> sendCommunityMessage(
    String id,
    String body, {
    PreparedMedia? media,
    bool announcement = false,
    bool pin = false,
  }) async {
    calls.add('post:$body');
    sentMedia = media;
    communityPosts = [
      ...communityPosts,
      CommunityMessage(
        id: 'm${communityPosts.length}',
        authorId: 'me',
        authorName: 'Owner A',
        body: body,
        createdAt: DateTime.now(),
        mine: true,
        announcement: announcement,
        pinned: pin,
        mediaKind: media?.kind,
        mediaPath: media == null ? null : 'me/c/1.${media.extension}',
      ),
    ];
  }

  @override
  Future<void> deleteCommunityMessage(CommunityMessage message) async =>
      calls.add('deletePost:${message.id}');
  @override
  Future<void> pinCommunityMessage(String messageId, bool pinned) async =>
      calls.add('pin:$messageId:$pinned');
  @override
  Future<String?> communityMediaUrl(String? path) async => null;
  @override
  Future<void> setCommunityAdmin(String id, String userId, bool admin) async {
    calls.add('admin:$userId:$admin');
    members = [
      for (final m in members)
        m.userId == userId
            ? CommunityMember(
                userId: m.userId,
                displayName: m.displayName,
                role: admin ? 'admin' : 'member',
              )
            : m,
    ];
  }

  @override
  Future<void> setCommunityRules(String id, String rules) async =>
      calls.add('rules:$rules');
  List<CommunityEvent> eventList = [];
  EventDraft? savedEvent;
  @override
  Future<List<CommunityEvent>> communityEventList(String id) async => eventList;
  @override
  Future<void> saveCommunityEvent(
    String id,
    EventDraft e, {
    String? eventId,
  }) async {
    calls.add('saveEvent:$eventId');
    savedEvent = e;
  }

  @override
  Future<void> cancelCommunityEvent(String eventId) async =>
      calls.add('cancelEvent:$eventId');
  @override
  Future<void> answerCommunityEvent(String eventId, String answer) async =>
      calls.add('answer:$eventId:$answer');
  List<EventGuest> guests = [];
  @override
  Future<List<EventGuest>> communityEventGuests(String eventId) async => guests;
  @override
  Future<void> reportCommunityEvent(String eventId, String reason) async =>
      calls.add('reportEvent:$eventId:$reason');
  List<CommunityPoll> pollList = [];
  @override
  Future<List<CommunityPoll>> communityPolls(List<String> ids) async =>
      pollList.where((p) => ids.contains(p.id)).toList();
  @override
  Future<void> createCommunityPoll(
    String id,
    String question,
    List<String> options, {
    bool multiple = false,
  }) async => calls.add('poll:$question:${options.join('|')}:$multiple');
  @override
  Future<void> voteCommunityPoll(String pollId, List<String> optionIds) async =>
      calls.add('vote:$pollId:${optionIds.join('|')}');
  @override
  Future<void> closeCommunityPoll(String pollId) async =>
      calls.add('closePoll:$pollId');
  @override
  Future<void> reportCommunityMessage(String messageId, String reason) async =>
      calls.add('reportPost:$messageId:$reason');
  @override
  Stream<void> communityEvents(String id) => const Stream.empty();

  bool consent = false;
  List<Booking> bookingList = [];
  ({double lat, double lng})? merchantSearchAt;
  @override
  Future<List<Merchant>> nearbyMerchants(
    double lat,
    double lng,
    double r,
    String? c,
  ) async {
    merchantSearchAt = snapPosition(lat, lng);
    return const [
      Merchant(
        id: 'm1',
        name: 'Klinik Sehat',
        category: 'vet',
        distanceKm: 1.2,
        isFeatured: true,
      ),
      Merchant(
        id: 'm2',
        name: 'Groom Bersih',
        category: 'grooming',
        distanceKm: 2.5,
      ),
    ];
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
    calls.add('registerMerchant:$name:$category');
    return 'm9';
  }

  List<OwnMerchant> ownMerchants = [];
  @override
  Future<List<OwnMerchant>> myMerchants() async => List.of(ownMerchants);
  @override
  Future<void> setMerchantListing(String id, double lat, double lng) async {
    calls.add('listing:$id:$lat:$lng');
    final i = applicationList.indexWhere((a) => a.id == id);
    final a = applicationList[i];
    applicationList[i] = OwnApplication(
      id: a.id,
      businessName: a.businessName,
      categories: a.categories,
      city: a.city,
      area: a.area,
      status: a.status,
      createdAt: a.createdAt,
      listingConsented: true,
    );
  }

  @override
  Future<void> removeMyMerchant(String id) async {
    calls.add('removeMerchant:$id');
    ownMerchants.removeWhere((m) => m.id == id);
  }

  final applicationList = <OwnApplication>[];
  MerchantApplicationForm? lastApplication;
  @override
  Future<String> submitMerchantApplication(
    MerchantApplicationForm f,
    String documentPath,
  ) async {
    lastApplication = f;
    if (failSubmit) throw Exception('server down');
    calls.add(
      'apply:${f.businessName}:${f.categories.join(',')}:${f.applicantType}:$documentPath',
    );
    applicationList.add(
      OwnApplication(
        id: 'app${applicationList.length + 1}',
        businessName: f.businessName,
        categories: f.categories,
        city: f.city,
        area: f.area,
        status: 'new',
        createdAt: DateTime(2026, 12, 10),
        mapsUrl: f.mapsLink?.url.toString(),
      ),
    );
    return 'app${applicationList.length}';
  }

  @override
  Future<List<OwnApplication>> myMerchantApplications() async =>
      List.of(applicationList);
  bool failSubmit = false;
  @override
  Future<String> uploadMerchantDocument(PickedDocument doc) async {
    calls.add('upload:${doc.extension}:${doc.bytes.length}');
    return 'me/doc1.${doc.extension}';
  }

  @override
  Future<void> deleteMerchantDocument(String path) async =>
      calls.add('deleteDoc:$path');

  @override
  Future<int> cleanOrphanMerchantDocuments() async {
    calls.add('cleanOrphans');
    return 0;
  }

  @override
  Future<void> withdrawMerchantApplication(String id) async {
    calls.add('withdraw:$id');
    applicationList.removeWhere((a) => a.id == id);
  }

  @override
  Future<bool> promoConsent() async => consent;
  @override
  Future<void> setPromoConsent(bool granted) async {
    calls.add('consent:$granted');
    consent = granted;
  }

  @override
  Future<List<Promo>> promosForMe() async => consent
      ? const [
          Promo(
            id: 'p',
            merchantName: 'Klinik Sehat',
            title: 'Vaksin diskon 10%',
          ),
        ]
      : const [];
  @override
  Future<void> requestBooking(
    String merchantId,
    String service,
    DateTime slotAt,
    String? note,
  ) async => calls.add('book:$merchantId:${service.trim()}');
  @override
  Future<void> respondBooking(
    String bookingId,
    bool accept,
    int? priceIdr,
  ) async => calls.add('respondBooking:$bookingId:$accept:$priceIdr');
  @override
  Future<void> cancelBooking(String bookingId) async =>
      calls.add('cancelBooking:$bookingId');
  @override
  Future<List<Booking>> bookings() async => bookingList;
  @override
  Future<bool> isPremium() async => false;
}

Future<LocateResult> fakeGps() async =>
    (lat: -6.20881, lng: 106.84561, error: null);
Future<LocateResult> deniedGps() async =>
    (lat: null, lng: null, error: 'Izin lokasi ditolak');

Future<Uint8List?> fakePicker() async {
  final image = img.Image(width: 3000, height: 2000);
  image.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational(6, 1);
  return img.encodeJpg(image);
}

Future<void> tapVisible(WidgetTester tester, Finder f) async {
  // Lazy lists only build what is near the screen: scroll to it first.
  if (f.evaluate().isEmpty) {
    final list = find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first;
    try {
      await tester.scrollUntilVisible(f, 300, scrollable: list, maxScrolls: 30);
    } on StateError {
      await tester.scrollUntilVisible(
        f,
        -300,
        scrollable: list,
        maxScrolls: 30,
      );
    }
  }
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> enterVisible(WidgetTester tester, String key, String text) async {
  final f = find.byKey(Key(key));
  if (f.evaluate().isEmpty) {
    await tapVisible(tester, f);
  }
  await tester.ensureVisible(f);
  await tester.enterText(f, text);
  await tester.pumpAndSettle();
}

Future<FakeBackend> pumpHome(
  WidgetTester tester, {
  Locator locator = fakeGps,
  FakeBackend? backend,
  // Most service tests exercise the full directory; the default build shows
  // "coming soon" (see the merchant pre-registration tests).
  bool merchantsLive = true,
}) async {
  final api = backend ?? FakeBackend();
  tester.view.physicalSize = const Size(1200, 9000);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      home: ConnectedHome(
        backend: api,
        locator: locator,
        picker: fakePicker,
        mapsEnabled: false,
        merchantsLive: merchantsLive,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('starts invisible and searching requires explicit consent', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    expect(find.textContaining('Tidak terlihat'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('share-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(api.calls, isNot(contains('publish')));
  });

  testWidgets('sharing sends only the ~55 m grid centre and shows expiry', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    await tapVisible(tester, find.byKey(const Key('share-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bagikan'));
    await tester.pumpAndSettle();
    // ~55 m grid centre; the precise reading never leaves the device.
    expect(api.published, (lat: -6.20875, lng: 106.84575));
    expect(
      find.textContaining('Terlihat (area perkiraan) sampai'),
      findsOneWidget,
    );
    expect(find.text('Luna • Kucing'), findsOneWidget);
  });

  testWidgets(
    'map: strangers as one group, friends listed, search by category',
    (tester) async {
      final api = await pumpHome(tester);
      await tapVisible(tester, find.byKey(const Key('share-switch')));
      await tester.pumpAndSettle();
      expect(find.textContaining('sekitar 100 m'), findsWidgets);
      await tester.tap(find.text('Bagikan'));
      await tester.pumpAndSettle();
      expect(
        api.calls,
        containsAllInOrder(['publish', 'nearbyGroup', 'friendsOnMap']),
      );
      expect(api.calls, isNot(contains('nearby')));
      expect(
        find.textContaining('1 orang di sekitar Anda (±100 m)'),
        findsOneWidget,
      );
      expect(find.textContaining('di sekitar Anda (±100 m)'), findsWidgets);
      await tapVisible(tester, find.byKey(const Key('friend-row-f1')));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
      await tester.pumpAndSettle();

      // Typing "dokter hewan" shows vets only (any distance).
      await enterVisible(tester, 'map-search', 'dokter hewan');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(api.calls, contains('mapMerchants:vet:null'));
      expect(find.byKey(const Key('merchant-row-mv1')), findsOneWidget);
      expect(find.byKey(const Key('merchant-row-mg1')), findsNothing);
      expect(find.byKey(const Key('friend-row-f1')), findsNothing);
      expect(find.text('Luna • Kucing'), findsNothing);

      // Text without a category keyword searches merchant name/city.
      await enterVisible(tester, 'map-search', 'bulu');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(api.calls, contains('mapMerchants:null:bulu'));
      expect(find.byKey(const Key('merchant-row-mg1')), findsOneWidget);

      // Empty category says so.
      api.mapMerchantRows = const [];
      await tapVisible(tester, find.byKey(const Key('map-filter-hotel')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('map-note'))).data,
        'Belum ada pet hotel terverifikasi di Kumpaw.',
      );

      // "Semua" brings back the group and friends.
      await tapVisible(tester, find.byKey(const Key('map-filter-all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('friend-row-f1')), findsOneWidget);
    },
  );

  testWidgets('share switch: on asks consent and searches, off hides', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    expect(
      find.text('Bagikan area & cari / Share area & search'),
      findsNothing,
    );
    expect(find.text('Cari ulang / Refresh'), findsNothing);
    await tapVisible(tester, find.byKey(const Key('share-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bagikan'));
    await tester.pumpAndSettle();
    expect(api.calls, containsAllInOrder(['publish', 'nearbyGroup']));
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const Key('share-switch')))
          .value,
      isTrue,
    );
    await tapVisible(tester, find.byKey(const Key('share-switch')));
    await tester.pumpAndSettle();
    expect(api.calls.last, 'hide');
  });

  testWidgets('GPS denial shows a message and publishes nothing', (
    tester,
  ) async {
    final api = await pumpHome(tester, locator: deniedGps);
    await tapVisible(tester, find.byKey(const Key('share-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bagikan'));
    await tester.pumpAndSettle();
    expect(find.text('Izin lokasi ditolak'), findsOneWidget);
    expect(api.calls, isNot(contains('publish')));
  });

  testWidgets('sign-out hides the shared area first', (tester) async {
    final api = await pumpHome(tester);
    await tester.tap(find.byKey(const ValueKey('home-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keluar'));
    await tester.pumpAndSettle();
    expect(api.calls, containsAllInOrder(['hide', 'signOut']));
  });

  testWidgets('block and report call the server RPCs', (tester) async {
    final api = await pumpHome(tester);
    await tapVisible(tester, find.byKey(const Key('share-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bagikan'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Laporkan'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Alasan'), 'spam');
    await tester.pump();
    await tester.tap(find.text('Kirim'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Blokir'));
    await tester.pumpAndSettle();
    expect(api.calls, containsAllInOrder(['report:o1', 'block:o1']));
  });

  testWidgets('account deletion requires confirmation, then signs out', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    await tester.tap(find.text('Hapus akun'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    expect(api.calls, containsAllInOrder(['deleteAccount', 'signOut']));
    expect(api.calls, isNot(contains('revokeApple')));
  });

  testWidgets('Apple access is revoked before the account is deleted', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    api.hasAppleLogin = true;
    await tester.tap(find.text('Hapus akun'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    expect(
      api.calls,
      containsAllInOrder(['revokeApple', 'deleteAccount', 'signOut']),
    );
    expect(find.text('Akses Apple belum dicabut'), findsNothing);
  });

  testWidgets('failed Apple revocation never blocks deletion', (tester) async {
    final api = await pumpHome(tester);
    api.hasAppleLogin = true;
    api.appleRevokes = false;
    Future<void> attempt(String answer) async {
      await tester.tap(find.text('Hapus akun'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hapus'));
      // The busy indicator keeps spinning behind the dialog: no settle.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('account.apple.com'), findsOneWidget);
      await tester.tap(find.text(answer));
      await tester.pumpAndSettle();
    }

    await attempt('Batal');
    expect(api.calls, isNot(contains('deleteAccount')));
    await attempt('Tetap hapus');
    expect(api.calls, containsAllInOrder(['deleteAccount', 'signOut']));
  });

  testWidgets('invalid pet name is rejected before reaching the server', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    await tester.tap(find.text('Tambah pet'));
    await tester.pumpAndSettle();
    expect(api.calls, isNot(contains('addPet')));
    expect(find.text('Wajib diisi'), findsOneWidget);
  });

  testWidgets('owner profile shows pet showcase and sends a friend request', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    await tapVisible(tester, find.byKey(const Key('share-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bagikan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Luna • Kucing'));
    await tester.pumpAndSettle();
    expect(find.text('Cat person'), findsOneWidget);
    expect(find.text('Sleeps all day'), findsOneWidget);
    await tester.tap(find.text('Tambah teman'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('request:o1'));
    expect(find.text('Permintaan terkirim'), findsOneWidget);
  });

  testWidgets('incoming friend request can be accepted', (tester) async {
    final api = FakeBackend()
      ..conns = const [
        Connection(
          otherId: 'o2',
          displayName: 'Owner C',
          status: 'pending_received',
        ),
      ];
    await pumpHome(tester, backend: api);
    await tester.tap(find.text('Teman'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Terima'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('respond:o2:true'));
  });

  testWidgets('chat sends trimmed messages and rejects empty ones', (
    tester,
  ) async {
    final api = FakeBackend()
      ..conns = const [
        Connection(otherId: 'o3', displayName: 'Owner D', status: 'accepted'),
      ];
    await pumpHome(tester, backend: api);
    await tester.tap(find.text('Teman'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Owner D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Kirim'));
    await tester.pumpAndSettle();
    expect(api.sent, isEmpty);
    await tester.enterText(find.byType(TextField).last, '  Halo!  ');
    await tester.tap(find.byTooltip('Kirim'));
    await tester.pumpAndSettle();
    expect(api.sent, ['Halo!']);
    expect(find.text('Halo!'), findsOneWidget);
  });

  testWidgets('pet photo is uploaded without location metadata', (
    tester,
  ) async {
    final api = FakeBackend();
    await pumpHome(tester, backend: api);
    // Simulate an existing pet in the list by opening the editor directly.
    await tester.pumpWidget(
      MaterialApp(
        home: PetEditorScreen(
          backend: api,
          picker: fakePicker,
          petId: 'p9',
          name: 'Milo',
        ),
      ),
    );
    await tester.tap(find.text('Pilih foto'));
    await tester.pumpAndSettle();
    final out = img.decodeJpg(api.uploaded!)!;
    expect(out.exif.gpsIfd.isEmpty, isTrue);
    expect(out.width, maxPhotoEdge);
    expect(api.calls, contains('setPetPhoto:me/pets/1.jpg'));
  });

  testWidgets('owner profile shows pedigree details', (tester) async {
    final api = await pumpHome(tester);
    await tapVisible(tester, find.byKey(const Key('share-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bagikan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Luna • Kucing'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Luna of Menteng'), findsOneWidget);
    expect(find.textContaining('Bella'), findsOneWidget);
    expect(api.calls, isNot(contains('anything')));
  });

  testWidgets(
    'pet details: invalid microchip rejected, valid saved privately',
    (tester) async {
      final api = FakeBackend();
      tester.view.physicalSize = const Size(1200, 9000);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          home: PetEditorScreen(
            backend: api,
            picker: fakePicker,
            petId: 'p9',
            name: 'Milo',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('PERKIN'),
        findsOneWidget,
        reason: 'existing details loaded',
      );
      await tester.enterText(
        find.byKey(const Key('pet-registered_name')),
        'Milo von Kemang',
      );
      await tester.enterText(
        find.byKey(const Key('pet-microchip_number')),
        '12',
      );
      await tester.tap(find.text('Simpan detail'));
      await tester.pumpAndSettle();
      expect(api.savedDetails, isNull);
      expect(find.textContaining('Nomor mikrocip 9-23'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('pet-microchip_number')),
        '360 098 765 432 109',
      );
      await tester.tap(find.text('Simpan detail'));
      await tester.pumpAndSettle();
      expect(api.savedDetails!.registeredName, 'Milo von Kemang');
      expect(api.savedDetails!.microchipNumber, '360098765432109');
      expect(api.savedDetails!.microchipPublic, isFalse);
    },
  );

  Future<void> openServices(WidgetTester tester) async {
    await tester.tap(find.text('Layanan'));
    await tester.pumpAndSettle();
  }

  testWidgets('promo consent is off by default and can be turned on', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    await openServices(tester);
    final sw = tester.widget<SwitchListTile>(
      find.byKey(const Key('promo-consent')),
    );
    expect(sw.value, isFalse);
    expect(find.text('Vaksin diskon 10%'), findsNothing);
    await tester.tap(find.byKey(const Key('promo-consent')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('consent:true'));
    expect(find.text('Vaksin diskon 10%'), findsOneWidget);
  });

  testWidgets(
    'services search sends snapped position and labels sponsored listings',
    (tester) async {
      final api = await pumpHome(tester);
      await openServices(tester);
      await tester.tap(find.text('Cari layanan'));
      await tester.pumpAndSettle();
      expect(api.merchantSearchAt, (lat: -6.205, lng: 106.845));
      expect(find.text('Klinik Sehat'), findsOneWidget);
      expect(find.textContaining('Bersponsor'), findsOneWidget);
      await tester.tap(find.text('Groom Bersih'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Grooming lengkap');
      await tester.tap(find.text('Kirim permintaan'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('book:m2:Grooming lengkap'));
    },
  );

  testWidgets('business owner confirms a booking with a price', (tester) async {
    final api = FakeBackend()
      ..bookingList = [
        Booking(
          id: 'b1',
          merchantId: 'm9',
          service: 'Vaksin',
          status: 'requested',
          paymentStatus: 'not_required',
          slotAt: DateTime(2026, 12, 10, 10),
          mine: false,
        ),
      ];
    await pumpHome(tester, backend: api);
    await openServices(tester);
    await tester.tap(find.byTooltip('Konfirmasi'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Harga (Rp)'), '500');
    await tester.tap(find.text('Konfirmasi'));
    await tester.pumpAndSettle();
    expect(find.text('Rp1.000 - Rp100.000.000'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Harga (Rp)'),
      '150.000',
    );
    await tester.tap(find.text('Konfirmasi'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('respondBooking:b1:true:150000'));
  });

  testWidgets('business registration requires terms acceptance', (
    tester,
  ) async {
    final api = await pumpHome(tester);
    await openServices(tester);
    await tester.tap(find.text('Daftarkan bisnis'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('merchant-name')),
      'Klinik Baru',
    );
    await tester.tap(find.text('Kirim untuk verifikasi'));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('registerMerchant')), isEmpty);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.tap(find.text('Kirim untuk verifikasi'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('registerMerchant:Klinik Baru:vet'));
  });

  testWidgets('categories open the list of verified merchants', (tester) async {
    final api = await pumpHome(tester, merchantsLive: false);
    api.mapMerchantRows = const [
      Merchant(
        id: 'r1',
        name: 'Uji Klinik',
        category: 'vet',
        phone: '0812-0000-1111',
        city: 'Jakarta Selatan',
        latitude: -6.23,
        longitude: 106.85,
      ),
    ];
    await openServices(tester);
    expect(find.text('Layanan hewan di Kumpaw'), findsOneWidget);
    for (final c in merchantApplicationCategories) {
      expect(find.byKey(ValueKey('category-${c.key}')), findsOneWidget);
    }
    // Only Premium is still "coming soon".
    expect(find.text('Segera hadir'), findsOneWidget);
    // No live directory: no radius search. Promos are open since the Pro plan
    // (034) but stay off until the user agrees.
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const Key('promo-consent')))
          .value,
      isFalse,
    );
    expect(find.text('Cari layanan'), findsNothing);
    expect(api.calls.where((c) => c.startsWith('consent')), isEmpty);

    await tapVisible(tester, find.byKey(const ValueKey('category-vet')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('mapMerchants:vet:null'));
    await tester.tap(find.byKey(const Key('category-merchant-r1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('merchant-call')), findsOneWidget);
    expect(find.byKey(const Key('merchant-directions')), findsOneWidget);
    expect(find.byKey(const Key('merchant-demo-badge')), findsNothing);
  });

  testWidgets('empty category invites businesses to register', (tester) async {
    final api = FakeBackend()..mapMerchantRows = const [];
    await tester.pumpWidget(
      MaterialApp(
        home: MerchantCategoryScreen(backend: api, category: 'sitter'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('category-empty')), findsOneWidget);
  });

  testWidgets('point picker needs street zoom, then returns the map centre', (
    tester,
  ) async {
    LatLng? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async =>
                picked = await pickPointOnMap(c, fakeGps, null),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('point-confirm')));
    await tester.pump();
    expect(picked, isNull);
    expect(find.textContaining('Perbesar peta'), findsOneWidget);
    await tester.tap(find.byKey(const Key('go-to-my-location')));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('point-confirm')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final gps = await fakeGps();
    expect(picked!.latitude, closeTo(gps.lat!, 0.0001));
    expect(picked!.longitude, closeTo(gps.lng!, 0.0001));
    await tester.pumpWidget(const SizedBox());
  });

  final pickerOpenedAt = <LatLng?>[];
  Future<FakeBackend> pumpServices(
    WidgetTester tester, {
    FakeBackend? backend,
    DocumentPicker? picker,
  }) async {
    final api = backend ?? FakeBackend();
    tester.view.physicalSize = const Size(1200, 9000);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: ServicesTab(
          backend: api,
          locator: fakeGps,
          merchantsLive: false,
          pickPoint: (_, _, initial) async {
            pickerOpenedAt.add(initial);
            return const LatLng(-6.23, 106.85);
          },
          pickDocument:
              picker ??
              () async => PickedDocument(
                Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31]),
                'akta.pdf',
                'pdf',
              ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> fillValidForm(WidgetTester tester) async {
    await enterVisible(tester, 'apply-business', 'Groom Ceria');
    await tapVisible(tester, find.byKey(const ValueKey('apply-cat-grooming')));
    await tapVisible(tester, find.byKey(const ValueKey('apply-cat-vet')));
    await enterVisible(tester, 'apply-contact', 'Budi');
    await enterVisible(tester, 'apply-phone', '0812 3456 7890');
    await enterVisible(tester, 'apply-city', 'Jakarta Selatan');
    await enterVisible(tester, 'apply-area', 'Cilandak');
  }

  testWidgets('merchant form validates, needs document and consent', (
    tester,
  ) async {
    final api = await pumpServices(tester);
    await tapVisible(tester, find.byKey(const Key('open-merchant-form')));
    Future<void> send() =>
        tapVisible(tester, find.byKey(const Key('apply-submit')));

    await send();
    expect(find.text('Isi nama usaha.'), findsOneWidget);
    await enterVisible(tester, 'apply-business', 'Groom Ceria');
    await send();
    expect(find.text('Pilih minimal satu kategori.'), findsOneWidget);
    await fillValidForm(tester);
    await enterVisible(tester, 'apply-phone', 'abc');
    await send();
    expect(
      find.textContaining('Nomor WhatsApp/telepon tidak valid'),
      findsOneWidget,
    );
    await enterVisible(tester, 'apply-phone', '0812 3456 7890');
    await enterVisible(tester, 'apply-email', 'bukan-email');
    await send();
    expect(find.text('Alamat email tidak valid.'), findsOneWidget);
    await enterVisible(tester, 'apply-email', 'halo@groom.id');
    await enterVisible(tester, 'apply-maps', 'https://contoh.id/maps');
    await send();
    expect(
      find.textContaining('Link Google Maps tidak dikenali'),
      findsOneWidget,
    );
    await enterVisible(
      tester,
      'apply-maps',
      'https://www.google.com/maps/place/Groom/@-6.2,106.8,17z/data=!3d-6.29!4d106.79',
    );
    await send();
    expect(find.textContaining('Pilih jenis pendaftar'), findsWidgets);
    await tapVisible(tester, find.byKey(const ValueKey('apply-type-company')));
    await send();
    expect(find.text('Unggah Akta pendirian terlebih dahulu.'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('apply-document')));
    expect(find.textContaining('akta.pdf'), findsOneWidget);
    await send();
    // Consent boxes start unticked; nothing is uploaded without both.
    expect(find.textContaining('Centang kedua pernyataan'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('apply-authorised')));
    await send();
    expect(api.calls.where((c) => c.startsWith('upload')), isEmpty);
    expect(find.text('Pemberitahuan pelindungan data pribadi'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('apply-consent')));
    await send();
    // Category order follows the list, not the tap order.
    expect(api.calls, contains('upload:pdf:6'));
    expect(
      api.calls,
      contains('apply:Groom Ceria:vet,grooming:company:me/doc1.pdf'),
    );
    expect(api.lastApplication!.email, 'halo@groom.id');
    expect(find.text('Terima kasih!'), findsOneWidget);
    // Straight on to the location and the separate publication consent.
    await tester.tap(find.byKey(const Key('sent-mark-location')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('listing-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Tandai lokasi usaha di peta.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('listing-point')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('listing-submit')));
    await tester.pumpAndSettle();
    // The map opens at the place in the pasted link.
    expect(pickerOpenedAt, [const LatLng(-6.29, 106.79)]);
    expect(api.calls.where((c) => c.startsWith('listing')), isEmpty);
    await tester.tap(find.byKey(const Key('listing-consent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('listing-submit')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('listing:app1:-6.23:106.85'));
    expect(
      find.textContaining('tampil di peta setelah disetujui'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('list-application-app1')), findsNothing);
    await tester.scrollUntilVisible(
      find.textContaining('menunggu dihubungi'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Pendaftaran usaha saya'), findsOneWidget);
  });

  testWidgets('invalid documents are refused; failed submit removes upload', (
    tester,
  ) async {
    var file = PickedDocument(Uint8List(6 * 1024 * 1024), 'besar.jpg', 'jpg');
    final api = FakeBackend()..failSubmit = true;
    await pumpServices(tester, backend: api, picker: () async => file);
    await tapVisible(tester, find.byKey(const Key('open-merchant-form')));
    await fillValidForm(tester);
    await tapVisible(
      tester,
      find.byKey(const ValueKey('apply-type-individual')),
    );
    await tapVisible(tester, find.byKey(const Key('apply-document')));
    expect(find.text('Ukuran dokumen maksimal 5 MB.'), findsOneWidget);
    file = PickedDocument(Uint8List.fromList([1, 2, 3, 4, 5]), 'x.pdf', 'pdf');
    await tapVisible(tester, find.byKey(const Key('apply-document')));
    expect(find.text('File PDF tidak valid.'), findsOneWidget);
    file = PickedDocument(Uint8List.fromList([1, 2, 3]), 'ktp.jpg', 'jpg');
    await tapVisible(tester, find.byKey(const Key('apply-document')));
    await tapVisible(tester, find.byKey(const Key('apply-authorised')));
    await tapVisible(tester, find.byKey(const Key('apply-consent')));
    await tapVisible(tester, find.byKey(const Key('apply-submit')));
    expect(api.calls, contains('upload:jpg:3'));
    expect(api.calls, contains('deleteDoc:me/doc1.jpg'));
    expect(api.lastApplication!.applicantType, 'individual');
    expect(find.text('Terima kasih!'), findsNothing);
  });

  testWidgets('approved without consent asks for it; owner can remove', (
    tester,
  ) async {
    final api = FakeBackend()
      ..ownMerchants = [const OwnMerchant('m7', 'Uji Lama', 'verified')]
      ..applicationList.add(
        OwnApplication(
          id: 'a2',
          businessName: 'Uji Baru',
          categories: const ['vet'],
          city: 'Depok',
          area: 'Beji',
          status: 'approved',
          createdAt: DateTime(2026, 12, 10),
        ),
      );
    await pumpServices(tester, backend: api);
    expect(find.textContaining('agar usaha Anda muncul'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('list-application-a2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('listing-point')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('listing-consent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('listing-submit')));
    await tester.pumpAndSettle();
    // The notice sits at the top of the Layanan list: scroll back up.
    await tester.drag(find.byType(ListView).last, const Offset(0, 5000));
    await tester.pumpAndSettle();
    expect(find.text('Usaha Anda sekarang tampil di peta.'), findsOneWidget);

    await tapVisible(tester, find.byKey(const Key('remove-merchant-m7')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('removeMerchant:m7'));
    expect(find.text('Uji Lama'), findsNothing);
  });

  testWidgets('applicant can withdraw a merchant application', (tester) async {
    final api = FakeBackend()
      ..applicationList.add(
        OwnApplication(
          id: 'a1',
          businessName: 'Hotel Meong',
          categories: const ['hotel'],
          city: 'Depok',
          area: 'Beji',
          status: 'contacted',
          createdAt: DateTime(2026, 12, 10),
        ),
      );
    await pumpHome(tester, backend: api, merchantsLive: false);
    await openServices(tester);
    await tester.scrollUntilVisible(
      find.textContaining('Sudah dihubungi'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tapVisible(tester, find.byTooltip('Tarik pendaftaran'));
    await tester.tap(find.text('Tarik & hapus'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('withdraw:a1'));
    expect(find.text('Hotel Meong'), findsNothing);
  });

  testWidgets('all six policies open inside the app from Layanan', (
    tester,
  ) async {
    await pumpHome(tester);
    await openServices(tester);
    for (final slug in [
      'privacy',
      'terms',
      'community',
      'merchant',
      'promotions',
      'payments',
    ]) {
      expect(find.byKey(ValueKey('legal-$slug')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('legal-privacy')));
    await tester.pumpAndSettle();
    expect(find.text('Kebijakan Privasi Kumpaw'), findsOneWidget);
    expect(find.textContaining('UU PDP'), findsWidgets);
  });

  testWidgets('home menu opens policies; footer links are on the home tab', (
    tester,
  ) async {
    await pumpHome(tester);
    expect(find.byKey(const ValueKey('footer-privacy')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kebijakan & privasi'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('policy-terms')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('policy-terms')));
    await tester.pumpAndSettle();
    expect(find.text('Syarat & Ketentuan Kumpaw'), findsOneWidget);
  });
}
