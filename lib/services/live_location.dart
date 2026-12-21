// Live location for friends (0.7.1, migration 020). Opt-in sessions of 15,
// 30 or 60 minutes; only accepted friends see the latest position, no history.
import 'package:supabase_flutter/supabase_flutter.dart';

/// Session lengths offered (the server accepts only these).
const liveDurations = [15, 30, 60];

/// Seconds between position updates while sharing (server minimum is 5 s).
const liveUpdateSeconds = 15;

class LiveSession {
  final DateTime startedAt, expiresAt;
  final DateTime? updatedAt;
  const LiveSession({
    required this.startedAt,
    required this.expiresAt,
    this.updatedAt,
  });
  bool get active => expiresAt.isAfter(DateTime.now());
  Duration get remaining {
    final d = expiresAt.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  factory LiveSession.fromRow(Map<String, dynamic> r) => LiveSession(
    startedAt: DateTime.parse('${r['started_at']}'),
    expiresAt: DateTime.parse('${r['expires_at']}'),
    updatedAt: r['updated_at'] == null
        ? null
        : DateTime.parse('${r['updated_at']}'),
  );
}

class LiveFriend {
  final String ownerId, name;
  final String? avatarPath;
  final double latitude, longitude;
  final double? accuracyM;
  final DateTime updatedAt, expiresAt;
  const LiveFriend({
    required this.ownerId,
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.updatedAt,
    required this.expiresAt,
    this.avatarPath,
    this.accuracyM,
  });
  factory LiveFriend.fromRow(Map<String, dynamic> r) => LiveFriend(
    ownerId: '${r['owner_id']}',
    name: '${r['display_name']}',
    avatarPath: r['avatar_path'] as String?,
    latitude: (r['latitude'] as num).toDouble(),
    longitude: (r['longitude'] as num).toDouble(),
    accuracyM: (r['accuracy_m'] as num?)?.toDouble(),
    updatedAt: DateTime.parse('${r['updated_at']}'),
    expiresAt: DateTime.parse('${r['expires_at']}'),
  );
}

/// "3 mnt lalu" style age of a live position.
String liveAgeMinutes(DateTime updatedAt, [DateTime? now]) {
  final m = (now ?? DateTime.now()).difference(updatedAt).inMinutes;
  return m < 1 ? '<1' : '$m';
}

abstract class LiveLocationBackend {
  Future<LiveSession?> mine();
  Future<DateTime> start(int minutes);

  /// False when the session has ended (the app then stops sending).
  Future<bool> update(double lat, double lng, double? accuracyM);
  Future<void> stop();
  Future<List<LiveFriend>> friends();
}

class SupabaseLiveLocation implements LiveLocationBackend {
  final SupabaseClient db;
  SupabaseLiveLocation(this.db);

  @override
  Future<LiveSession?> mine() async {
    final rows = await db.rpc('my_live_location') as List;
    if (rows.isEmpty) return null;
    return LiveSession.fromRow(Map<String, dynamic>.from(rows.first as Map));
  }

  @override
  Future<DateTime> start(int minutes) async {
    final r = await db.rpc('start_live_location', params: {'minutes': minutes});
    return DateTime.parse('$r');
  }

  @override
  Future<bool> update(double lat, double lng, double? accuracyM) async {
    final r = await db.rpc(
      'update_live_location',
      params: {'lat': lat, 'lng': lng, 'accuracy': accuracyM},
    );
    return r == true;
  }

  @override
  Future<void> stop() => db.rpc('stop_live_location');

  @override
  Future<List<LiveFriend>> friends() async {
    final rows = await db.rpc('friends_live_locations') as List;
    return rows
        .map((r) => LiveFriend.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }
}
