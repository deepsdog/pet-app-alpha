// Lost-pet announcements ("Pengumuman pet hilang", migration 016) and their
// chat (044). No phone numbers: people reach the owner in the chat.
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/language.dart' show tr;
import 'pet_posts.dart' show PostMediaError;

const lostPetsBucket = 'lost-pets';

/// Limits mirrored from the server (which checks them again).
const lostRadiusKm = 10;
const maxLostDescription = 500;
const maxSightingNote = 300;
const lostActiveDays = 30;
const maxLostMessage = 1000;
const lostChatPage = 50;

class LostPetAlert {
  final String id, ownerId, ownerName, petId, petName, species, areaText;
  final String status; // active | found | closed
  final String? breed, photoPath, description;

  /// Centre of the ~220 m area where the pet was last seen (never a point).
  final double areaLat, areaLng;
  final DateTime lastSeenAt, expiresAt, createdAt;

  /// From the search point, rounded up to 0.5 km; null without one.
  final double? distanceKm;
  final bool isMine, isFriend, hidden;
  final int sightingCount;
  const LostPetAlert({
    required this.id,
    required this.ownerId,
    required this.ownerName,
    required this.petId,
    required this.petName,
    required this.species,
    required this.areaText,
    required this.areaLat,
    required this.areaLng,
    required this.lastSeenAt,
    required this.expiresAt,
    required this.createdAt,
    this.status = 'active',
    this.breed,
    this.photoPath,
    this.description,
    this.distanceKm,
    this.isMine = false,
    this.isFriend = false,
    this.hidden = false,
    this.sightingCount = 0,
  });

  /// A friend's, or within [lostRadiusKm] of the search point.
  bool get isNear =>
      isFriend || (distanceKm ?? double.infinity) <= lostRadiusKm;

  bool get isActive => status == 'active';
  bool expired([DateTime? now]) => expiresAt.isBefore(now ?? DateTime.now());

  /// Shown to other users (active, not hidden, not expired).
  bool live([DateTime? now]) => isActive && !hidden && !expired(now);

  factory LostPetAlert.fromRow(Map<String, dynamic> r) => LostPetAlert(
    id: '${r['id']}',
    ownerId: '${r['owner_id']}',
    ownerName: '${r['owner_name']}',
    petId: '${r['pet_id']}',
    petName: '${r['pet_name']}',
    species: '${r['species']}',
    breed: r['breed'] as String?,
    photoPath: r['photo_path'] as String?,
    areaLat: (r['area_lat'] as num).toDouble(),
    areaLng: (r['area_lng'] as num).toDouble(),
    areaText: '${r['area_text']}',
    lastSeenAt: DateTime.parse('${r['last_seen_at']}'),
    description: r['description'] as String?,
    status: r['status'] as String? ?? 'active',
    expiresAt: DateTime.parse('${r['expires_at']}'),
    createdAt: DateTime.parse('${r['created_at']}'),
    distanceKm: (r['distance_km'] as num?)?.toDouble(),
    isMine: r['is_mine'] == true,
    isFriend: r['is_friend'] == true,
    sightingCount: (r['sighting_count'] as num?)?.toInt() ?? 0,
    hidden: r['hidden'] == true,
  );
}

class LostPetSighting {
  final String id, reporterId, reporterName, note;
  final double? lat, lng;

  /// Only on sightings from before 044; new ones have none.
  final String? contactPhone;
  final DateTime seenAt, createdAt;
  const LostPetSighting({
    required this.id,
    required this.reporterId,
    required this.reporterName,
    required this.note,
    required this.seenAt,
    required this.createdAt,
    this.lat,
    this.lng,
    this.contactPhone,
  });
  factory LostPetSighting.fromRow(Map<String, dynamic> r) => LostPetSighting(
    id: '${r['id']}',
    reporterId: '${r['reporter_id']}',
    reporterName: '${r['reporter_name']}',
    note: '${r['note']}',
    lat: (r['lat'] as num?)?.toDouble(),
    lng: (r['lng'] as num?)?.toDouble(),
    contactPhone: r['contact_phone'] as String?,
    seenAt: DateTime.parse('${r['seen_at']}'),
    createdAt: DateTime.parse('${r['created_at']}'),
  );
}

/// One message in the chat of an announcement.
class LostPetMessage {
  final String id, authorId, authorName, body;
  final String? photoPath;
  final double? lat, lng;
  final DateTime createdAt;
  final bool mine, byOwner, hidden, canDelete;
  const LostPetMessage({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.createdAt,
    this.body = '',
    this.photoPath,
    this.lat,
    this.lng,
    this.mine = false,
    this.byOwner = false,
    this.hidden = false,
    this.canDelete = false,
  });
  factory LostPetMessage.fromRow(Map<String, dynamic> r) => LostPetMessage(
    id: '${r['id']}',
    authorId: '${r['author']}',
    authorName: '${r['author_name']}',
    body: r['body'] as String? ?? '',
    photoPath: r['photo_path'] as String?,
    lat: (r['lat'] as num?)?.toDouble(),
    lng: (r['lng'] as num?)?.toDouble(),
    createdAt: DateTime.parse('${r['created_at']}'),
    mine: r['mine'] == true,
    byOwner: r['by_owner'] == true,
    hidden: r['hidden'] == true,
    canDelete: r['can_delete'] == true,
  );
}

/// Report reasons (code, label).
List<(String, String)> get lostReportReasons => <(String, String)>[
  ('fake', tr('Palsu / penipuan (mis. minta uang)')),
  ('not_pet', tr('Bukan hewan peliharaan')),
  ('spam', tr('Spam / iklan')),
  ('other', tr('Lainnya')),
];

/// Data for a new announcement.
class LostPetForm {
  final String petId, areaText;
  final double lat, lng;
  final DateTime lastSeenAt;
  final String? description;
  final Uint8List? photoJpeg; // already re-encoded (no EXIF/GPS)
  const LostPetForm({
    required this.petId,
    required this.areaText,
    required this.lat,
    required this.lng,
    required this.lastSeenAt,
    this.description,
    this.photoJpeg,
  });
}

/// WhatsApp link for an Indonesian or international number:
/// 0812… → 62812…, +62… → 62…, 62… stays.
Uri whatsappUri(String phone, [String? text]) {
  var d = phone.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.startsWith('0')) d = '62${d.substring(1)}';
  return Uri.https('wa.me', '/$d', text == null ? null : {'text': text});
}

Uri telUri(String phone) => Uri(scheme: 'tel', path: phone);

/// Google Maps link to an approximate area (centre of the snapped cell).
Uri mapsUri(double lat, double lng) => Uri.https(
  'www.google.com',
  '/maps/search/',
  {'api': '1', 'query': '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}'},
);

Map<String, String> get _speciesId => {
  'Dog': tr('Anjing'),
  'Cat': tr('Kucing'),
  'Bird': tr('Burung'),
  'Rabbit': tr('Kelinci'),
  'Hamster': 'Hamster',
  'Hedgehog': tr('Landak'),
  'SugarGlider': 'Sugar glider',
  'Turtle': tr('Kura-kura'),
  'Fish': tr('Ikan'),
  'Reptile': tr('Reptil'),
  'Other': tr('Hewan'),
};
String speciesLabel(String s) => _speciesId[s] ?? s;

String _two(int v) => v.toString().padLeft(2, '0');
List<String> get _months => [
  'Jan', 'Feb', 'Mar', 'Apr', tr('Mei'), 'Jun', //
  'Jul', tr('Agu'), 'Sep', tr('Okt'), 'Nov', tr('Des'),
];

/// "11 Des 2026, 14.05" in local time.
String dateTimeLabel(DateTime t) {
  final l = t.toLocal();
  return '${l.day} ${_months[l.month - 1]} ${l.year}, ${_two(l.hour)}.${_two(l.minute)}';
}

/// "baru saja", "15 menit lalu", "3 jam lalu", "2 hari lalu".
String agoLabel(DateTime t, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return tr('baru saja');
  if (d.inHours < 1) return tr('{0} menit lalu', [d.inMinutes]);
  if (d.inDays < 1) return tr('{0} jam lalu', [d.inHours]);
  return tr('{0} hari lalu', [d.inDays]);
}

String distanceLabel(double? km) {
  if (km == null) return '';
  final v = km == km.roundToDouble()
      ? km.toStringAsFixed(0)
      : km.toStringAsFixed(1);
  return '±${v.replaceAll('.', ',')} km';
}

/// Text for sharing an announcement (WhatsApp, email, copy). Contains only
/// what the owner put in the announcement.
String lostShareMessage(LostPetAlert a, {String appUrl = 'https://kumpaw.id'}) {
  final b = StringBuffer()
    ..writeln(
      tr('PENGUMUMAN: {0} HILANG', [speciesLabel(a.species).toUpperCase()]),
    )
    ..writeln(
      tr('Nama: {0} ({1}{2})', [
        a.petName,
        speciesLabel(a.species),
        a.breed == null ? '' : ', ${a.breed}',
      ]),
    )
    ..writeln(tr('Terakhir terlihat: sekitar {0}', [a.areaText]))
    ..writeln(tr('Waktu: {0}', [dateTimeLabel(a.lastSeenAt)]));
  if ((a.description ?? '').isNotEmpty) {
    b.writeln(tr('Ciri-ciri: {0}', [a.description]));
  }
  b.write(tr('Lihat foto & kabari pemilik lewat Kumpaw: {0}', [appUrl]));
  return b.toString();
}

/// Server side of lost-pet announcements.
abstract class LostPetsBackend {
  String get myId;

  /// Own announcements, friends' active ones (any distance) and active ones
  /// within [lostRadiusKm] of [lat]/[lng] (or the shared map area if null).
  Future<List<LostPetAlert>> near({double? lat, double? lng});
  Future<LostPetAlert> alert(String id);
  Future<String> create(LostPetForm form);
  Future<void> update(
    String id, {
    required String areaText,
    String? description,
  });
  Future<void> resolve(String id, String outcome); // found | closed
  Future<void> extend(String id);
  Future<void> delete(String id);
  Future<List<LostPetSighting>> sightings(String id);
  Future<void> addSighting(String id, String note, {double? lat, double? lng});
  Future<void> report(String id, String category, String? note);
  Future<String?> photoUrl(String? path);
  Future<int> cleanOrphans();

  /// The newest [lostChatPage] messages (before a time), oldest first.
  Future<List<LostPetMessage>> messages(String alertId, {DateTime? before});
  Future<void> sendMessage(
    String alertId, {
    String body = '',
    Uint8List? photoJpeg,
    double? lat,
    double? lng,
  });
  Future<void> deleteMessage(String id);
  Future<void> reportMessage(String id, String reason);
  Future<void> blockUser(String userId);
}

class SupabaseLostPets implements LostPetsBackend {
  final SupabaseClient db;
  final String uid;
  SupabaseLostPets(this.db, this.uid);

  @override
  String get myId => uid;

  List<LostPetAlert> _rows(Object? rows) =>
      List<Map<String, dynamic>>.from(rows as List)
          .map(LostPetAlert.fromRow)
          .toList();

  @override
  Future<List<LostPetAlert>> near({double? lat, double? lng}) async =>
      _rows(await db.rpc('lost_pets_near', params: {'lat': lat, 'lng': lng}));

  @override
  Future<LostPetAlert> alert(String id) async {
    final rows = _rows(await db.rpc('lost_pet_alert', params: {'alert': id}));
    if (rows.isEmpty) throw StateError('not found');
    return rows.first;
  }

  @override
  Future<String> create(LostPetForm f) async {
    final bucket = db.storage.from(lostPetsBucket);
    String? path;
    try {
      if (f.photoJpeg != null) {
        path = '$uid/l/${DateTime.now().millisecondsSinceEpoch}.jpg';
        await bucket.uploadBinary(
          path,
          f.photoJpeg!,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: false,
          ),
        );
      }
      return '${await db.rpc('create_lost_pet_alert', params: {'pet': f.petId, 'lat': f.lat, 'lng': f.lng, 'area_text': f.areaText.trim(), 'last_seen_at': f.lastSeenAt.toUtc().toIso8601String(), 'description': f.description?.trim(), 'photo_path': path})}';
    } catch (_) {
      if (path != null) {
        try {
          await bucket.remove([path]);
        } catch (_) {} // left for cleanOrphans
      }
      rethrow;
    }
  }

  @override
  Future<void> update(
    String id, {
    required String areaText,
    String? description,
  }) => db.rpc(
    'update_lost_pet_alert',
    params: {
      'alert': id,
      'area_text': areaText.trim(),
      'description': description?.trim(),
      'contact_phone': null, // still a parameter of 016
    },
  );

  @override
  Future<void> resolve(String id, String outcome) => db.rpc(
    'resolve_lost_pet_alert',
    params: {'alert': id, 'outcome': outcome},
  );

  @override
  Future<void> extend(String id) =>
      db.rpc('extend_lost_pet_alert', params: {'alert': id});

  @override
  Future<void> delete(String id) async {
    final paths = List<String>.from(
      await db.rpc('delete_lost_pet_alert', params: {'alert': id}) as List,
    );
    if (paths.isEmpty) return;
    try {
      await db.storage.from(lostPetsBucket).remove(paths);
    } catch (_) {} // cleaned later by cleanOrphans
  }

  @override
  Future<List<LostPetSighting>> sightings(String id) async =>
      List<Map<String, dynamic>>.from(
        await db.rpc('lost_pet_sightings', params: {'alert': id}) as List,
      ).map(LostPetSighting.fromRow).toList();

  @override
  Future<void> addSighting(
    String id,
    String note, {
    double? lat,
    double? lng,
  }) => db.rpc(
    'add_lost_pet_sighting',
    params: {'alert': id, 'note': note.trim(), 'lat': lat, 'lng': lng},
  );

  @override
  Future<void> report(String id, String category, String? note) => db.rpc(
    'report_lost_pet_alert',
    params: {
      'alert': id,
      'category': category,
      'note': (note == null || note.trim().isEmpty) ? null : note.trim(),
    },
  );

  @override
  Future<String?> photoUrl(String? path) async {
    if (path == null) return null;
    try {
      return await db.storage.from(lostPetsBucket).createSignedUrl(path, 3600);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<int> cleanOrphans() async {
    final names = List<String>.from(
      await db.rpc('my_orphan_lost_media') as List,
    );
    if (names.isEmpty) return 0;
    await db.storage.from(lostPetsBucket).remove(names);
    return names.length;
  }

  @override
  Future<List<LostPetMessage>> messages(
    String alertId, {
    DateTime? before,
  }) async => List<Map<String, dynamic>>.from(
    await db.rpc(
      'lost_pet_messages',
      params: {
        'alert': alertId,
        'max_rows': lostChatPage,
        'before': before?.toUtc().toIso8601String(),
      },
    ) as List,
  ).map(LostPetMessage.fromRow).toList();

  @override
  Future<void> sendMessage(
    String alertId, {
    String body = '',
    Uint8List? photoJpeg,
    double? lat,
    double? lng,
  }) async {
    final bucket = db.storage.from(lostPetsBucket);
    String? path;
    if (photoJpeg != null) {
      path = '$uid/m/${DateTime.now().millisecondsSinceEpoch}.jpg';
      try {
        await bucket.uploadBinary(
          path,
          photoJpeg,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: false,
          ),
        );
      } on StorageException catch (e) {
        if (e.statusCode != '403') rethrow;
        throw PostMediaError(
          tr('Batas foto di chat tercapai. Coba lagi nanti.'),
        );
      }
    }
    try {
      await db.rpc(
        'send_lost_pet_message',
        params: {
          'alert': alertId,
          'body': body.trim(),
          'photo_path': path,
          'lat': lat,
          'lng': lng,
        },
      );
    } catch (_) {
      if (path != null) {
        try {
          await bucket.remove([path]);
        } catch (_) {} // left for cleanOrphans
      }
      rethrow;
    }
  }

  @override
  Future<void> deleteMessage(String id) async {
    final paths = List<String>.from(
      await db.rpc('delete_lost_pet_message', params: {'message': id}) as List,
    );
    if (paths.isEmpty) return;
    try {
      await db.storage.from(lostPetsBucket).remove(paths);
    } catch (_) {} // cleaned later by cleanOrphans
  }

  @override
  Future<void> reportMessage(String id, String reason) => db.rpc(
    'report_lost_pet_message',
    params: {'message': id, 'reason': reason.trim()},
  );

  @override
  Future<void> blockUser(String userId) =>
      db.rpc('block_user', params: {'target': userId});
}
