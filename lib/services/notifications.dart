// The notification list and the choice of where each kind of news arrives:
// in the app, on the phone, by email (migration 042).
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

/// Categories a user can choose for; the names are those of the database.
enum NoticeCategory {
  posts,
  community,
  lost,
  friends,
  chat,
  flash,
  activity;

  /// Listed in the app and possible by email. The others have their own place
  /// in the app, so only the phone can be switched.
  bool get hasTargets => this == posts || this == community || this == lost;
}

/// Where the news of one category arrives.
class NoticeChoice {
  final bool app, push, email;
  const NoticeChoice({this.app = true, this.push = true, this.email = false});

  /// Phone and email also list the news in the app; without the app nothing
  /// arrives anywhere.
  NoticeChoice withApp(bool v) =>
      NoticeChoice(app: v, push: v && push, email: v && email);
  NoticeChoice withPush(bool v) =>
      NoticeChoice(app: app || v, push: v, email: email);
  NoticeChoice withEmail(bool v) =>
      NoticeChoice(app: app || v, push: push, email: v);

  factory NoticeChoice.fromJson(Map<String, dynamic> r) => NoticeChoice(
    app: r['app'] != false,
    push: r['push'] != false,
    email: r['email'] == true,
  );
}

class NoticeSettings {
  /// Confirmed address of the account; null when there is none.
  final String? email;

  /// False while Kumpaw does not send notification emails yet.
  final bool emailReady;
  final Map<NoticeCategory, NoticeChoice> choices;
  const NoticeSettings({
    this.email,
    this.emailReady = false,
    this.choices = const {},
  });

  NoticeChoice of(NoticeCategory c) => choices[c] ?? const NoticeChoice();

  NoticeSettings change(NoticeCategory c, NoticeChoice v) => NoticeSettings(
    email: email,
    emailReady: emailReady,
    choices: {...choices, c: v},
  );

  factory NoticeSettings.fromJson(Map<String, dynamic> r) {
    final rows = Map<String, dynamic>.from(r['categories'] as Map? ?? {});
    return NoticeSettings(
      email: r['email'] as String?,
      emailReady: r['email_ready'] == true,
      choices: {
        for (final c in NoticeCategory.values)
          if (rows[c.name] is Map)
            c: NoticeChoice.fromJson(
              Map<String, dynamic>.from(rows[c.name] as Map),
            ),
      },
    );
  }
}

/// One row of the list.
class Notice {
  final String kind, actorId, actorName, ref;
  final String? actorAvatar, communityId, communityName, petName, detail;
  final int events;
  final DateTime createdAt;
  final bool isNew;
  const Notice({
    required this.kind,
    required this.actorId,
    required this.actorName,
    required this.ref,
    required this.createdAt,
    this.actorAvatar,
    this.communityId,
    this.communityName,
    this.petName,
    this.detail,
    this.events = 1,
    this.isNew = false,
  });

  factory Notice.fromRow(Map<String, dynamic> r) => Notice(
    kind: '${r['kind']}',
    actorId: '${r['actor_id']}',
    actorName: '${r['actor_name'] ?? ''}',
    actorAvatar: r['actor_avatar'] as String?,
    ref: '${r['ref']}',
    communityId: r['community_id'] as String?,
    communityName: r['community_name'] as String?,
    petName: r['pet_name'] as String?,
    detail: r['detail'] as String?,
    events: (r['events'] as num?)?.toInt() ?? 1,
    createdAt: DateTime.parse('${r['created_at']}').toLocal(),
    isNew: r['is_new'] == true,
  );
}

abstract class NoticesBackend {
  /// Rows per page of [list].
  static const pageSize = 40;

  Future<List<Notice>> list({DateTime? before});
  Future<int> unread();

  /// Everything up to [until], or the news of one community.
  Future<void> markRead({DateTime? until, String? communityId});
  Future<NoticeSettings> settings();
  Future<void> choose(NoticeCategory c, NoticeChoice v, String locale);
}

class SupabaseNotices implements NoticesBackend {
  final SupabaseClient db;
  SupabaseNotices(this.db);

  @override
  Future<List<Notice>> list({DateTime? before}) async => [
    for (final r in await db.rpc(
      'my_notifications',
      params: {
        'before': before?.toUtc().toIso8601String(),
        'lim': NoticesBackend.pageSize,
      },
    ) as List)
      Notice.fromRow(Map<String, dynamic>.from(r as Map)),
  ];

  @override
  Future<int> unread() async =>
      (await db.rpc('notifications_unread') as num?)?.toInt() ?? 0;

  @override
  Future<void> markRead({DateTime? until, String? communityId}) => db.rpc(
    'mark_notifications_read',
    params: {
      'until': until?.toUtc().toIso8601String(),
      'community': communityId,
    },
  );

  @override
  Future<NoticeSettings> settings() async => NoticeSettings.fromJson(
    Map<String, dynamic>.from(await db.rpc('my_notification_settings') as Map),
  );

  @override
  Future<void> choose(NoticeCategory c, NoticeChoice v, String locale) =>
      db.rpc(
        'set_notification_choice',
        params: {
          'category': c.name,
          'app': v.app,
          'push': v.push,
          'email': v.email,
          'locale': locale,
        },
      );
}
