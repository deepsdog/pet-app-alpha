// Push notifications (migration 023). Firebase Cloud Messaging is used
// for delivery only; the events, preferences and devices live in Supabase.
import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

/// What the user wants to be notified about.
class PushPreferences {
  final bool chat, friends, flash, activity;
  const PushPreferences({
    this.chat = true,
    this.friends = true,
    this.flash = true,
    this.activity = true,
  });

  PushPreferences copyWith({
    bool? chat,
    bool? friends,
    bool? flash,
    bool? activity,
  }) => PushPreferences(
    chat: chat ?? this.chat,
    friends: friends ?? this.friends,
    flash: flash ?? this.flash,
    activity: activity ?? this.activity,
  );

  factory PushPreferences.fromRow(Map<String, dynamic> r) => PushPreferences(
    chat: r['chat'] != false,
    friends: r['friends'] != false,
    flash: r['flash'] != false,
    activity: r['activity'] != false,
  );
}

/// The event behind a notification (the "data" part sent by send-push).
class PushEvent {
  final String kind, actorId, actorName;
  final String? ref;

  /// Text shown to the user; null when the notification had none.
  final String? text;
  const PushEvent({
    required this.kind,
    required this.actorId,
    required this.actorName,
    this.ref,
    this.text,
  });

  /// Null for anything that is not a Kumpaw event.
  static PushEvent? fromData(Map<String, dynamic> d, {String? text}) {
    final kind = d['kind'], actor = d['actor_id'];
    if (kind is! String || actor is! String || actor.isEmpty) return null;
    final ref = d['ref'];
    return PushEvent(
      kind: kind,
      actorId: actor,
      actorName: '${d['actor_name'] ?? ''}',
      ref: ref is String && ref.isNotEmpty ? ref : null,
      text: text,
    );
  }
}

/// Server side: this account's devices and choices.
abstract class PushBackend {
  Future<void> register(String deviceId, String platform, String locale);
  Future<void> unregister(String deviceId);
  Future<PushPreferences> preferences();
  Future<void> savePreferences(PushPreferences p);
}

class SupabasePush implements PushBackend {
  final SupabaseClient db;
  SupabasePush(this.db);

  @override
  Future<void> register(String deviceId, String platform, String locale) =>
      db.rpc(
        'register_push_device',
        params: {'device_id': deviceId, 'platform': platform, 'locale': locale},
      );

  @override
  Future<void> unregister(String deviceId) =>
      db.rpc('unregister_push_device', params: {'device_id': deviceId});

  @override
  Future<PushPreferences> preferences() async {
    final rows = await db.rpc('my_push_preferences') as List;
    if (rows.isEmpty) return const PushPreferences();
    return PushPreferences.fromRow(
      Map<String, dynamic>.from(rows.first as Map),
    );
  }

  @override
  Future<void> savePreferences(PushPreferences p) => db.rpc(
    'set_push_preferences',
    params: {
      'chat': p.chat,
      'friends': p.friends,
      'flash': p.flash,
      'activity': p.activity,
    },
  );
}

enum PushPermission { granted, denied, notAsked }

/// Device side: permission, registration and incoming notifications.
abstract class PushDevice {
  String get platform;

  /// False when this build has no push setup (web, demo, missing values).
  Future<bool> start();
  Future<PushPermission> permission();
  Future<PushPermission> askPermission();

  /// Asks for a device ID; it arrives on [deviceIds].
  Future<void> register();
  Stream<String> get deviceIds;
  Stream<PushEvent> get received;
  Stream<PushEvent> get opened;
  Future<PushEvent?> openedAtLaunch();
}

const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
const _androidAppId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
const _androidApiKey = String.fromEnvironment('FIREBASE_ANDROID_API_KEY');
const _iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
const _iosApiKey = String.fromEnvironment('FIREBASE_IOS_API_KEY');

class FirebasePushDevice implements PushDevice {
  static const _askedKey = 'push_permission_asked';
  static Future<bool>? _started;

  bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;
  FirebaseMessaging get _fcm => FirebaseMessaging.instance;

  @override
  String get platform => _ios ? 'ios' : 'android';

  /// Public client values from config/connected.json, null when incomplete.
  static FirebaseOptions? optionsFor(TargetPlatform p) {
    final (appId, apiKey) = switch (p) {
      TargetPlatform.android => (_androidAppId, _androidApiKey),
      TargetPlatform.iOS => (_iosAppId, _iosApiKey),
      _ => ('', ''),
    };
    if ([appId, apiKey, _projectId, _senderId].any((v) => v.isEmpty)) {
      return null;
    }
    return FirebaseOptions(
      appId: appId,
      apiKey: apiKey,
      projectId: _projectId,
      messagingSenderId: _senderId,
      iosBundleId: p == TargetPlatform.iOS ? 'com.qodetech.kumpaw' : null,
    );
  }

  @override
  Future<bool> start() => _started ??= _start();

  Future<bool> _start() async {
    if (kIsWeb) return false;
    final options = optionsFor(defaultTargetPlatform);
    if (options == null) return false;
    try {
      await Firebase.initializeApp(options: options);
      return true;
    } catch (_) {
      return false; // the app works without notifications
    }
  }

  PushPermission _map(AuthorizationStatus s, bool asked) => switch (s) {
    AuthorizationStatus.authorized ||
    AuthorizationStatus.provisional => PushPermission.granted,
    AuthorizationStatus.notDetermined => PushPermission.notAsked,
    // Android 13+ says "denied" also before the first question.
    _ => asked ? PushPermission.denied : PushPermission.notAsked,
  };

  @override
  Future<PushPermission> permission() async {
    final s = await _fcm.getNotificationSettings();
    final asked =
        (await SharedPreferences.getInstance()).getBool(_askedKey) ?? false;
    return _map(s.authorizationStatus, asked);
  }

  @override
  Future<PushPermission> askPermission() async {
    final s = await _fcm.requestPermission();
    await (await SharedPreferences.getInstance()).setBool(_askedKey, true);
    return _map(s.authorizationStatus, true);
  }

  @override
  Future<void> register() async {
    if (_ios) {
      // Apple's own token arrives a moment after start; FCM needs it first.
      for (var i = 0; i < 20 && await _fcm.getAPNSToken() == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    await _fcm.register();
  }

  @override
  Stream<String> get deviceIds => _fcm.onRegistered;

  static Stream<PushEvent> _events(Stream<RemoteMessage> s) =>
      s.map(_event).where((e) => e != null).cast<PushEvent>();

  static PushEvent? _event(RemoteMessage? m) =>
      m == null ? null : PushEvent.fromData(m.data, text: m.notification?.body);

  @override
  Stream<PushEvent> get received => _events(FirebaseMessaging.onMessage);
  @override
  Stream<PushEvent> get opened => _events(FirebaseMessaging.onMessageOpenedApp);
  @override
  Future<PushEvent?> openedAtLaunch() async =>
      _event(await _fcm.getInitialMessage());
}

/// Connects the device to the signed-in account. One per signed-in session.
class PushSession {
  final PushBackend backend;
  final PushDevice device;
  final String Function() locale;
  PushSession({
    required this.backend,
    required this.device,
    required this.locale,
  });

  static const _laterKey = 'push_prompt_later';

  /// The session of the signed-in account, for sign-out.
  static PushSession? current;

  StreamSubscription<String>? _ids;
  String? _deviceId;
  bool _closed = false;

  @visibleForTesting
  String? get deviceId => _deviceId;

  /// Starts push. True when the user should be asked for permission now.
  Future<bool> start() async {
    if (!await device.start() || _closed) return false;
    current = this;
    _ids = device.deviceIds.listen((id) {
      _deviceId = id;
      unawaited(_send(id));
    });
    final p = await device.permission();
    if (_closed) return false;
    if (p == PushPermission.granted) {
      await _register();
      return false;
    }
    if (p == PushPermission.denied) return false;
    return !((await SharedPreferences.getInstance()).getBool(_laterKey) ??
        false);
  }

  /// "Nanti": not asked again; the menu "Notifikasi" stays available.
  Future<void> later() async =>
      (await SharedPreferences.getInstance()).setBool(_laterKey, true);

  Future<PushPermission> enable() async {
    final p = await device.askPermission();
    if (p == PushPermission.granted) await _register();
    return p;
  }

  /// After a language change: notifications follow the app language.
  Future<void> refreshLocale() async {
    final id = _deviceId;
    if (id != null) await _send(id);
  }

  Future<void> _register() async {
    try {
      await device.register();
    } catch (_) {
      // No Google Play services or offline: tried again at the next start.
    }
  }

  Future<void> _send(String id) async {
    if (_closed) return;
    try {
      await backend.register(id, device.platform, locale());
    } catch (_) {
      // Offline: sent again at the next start.
    }
  }

  /// Before signing out: this phone stops receiving the account's alerts.
  Future<void> signOut() async {
    final id = _deviceId;
    dispose();
    if (id == null) return;
    try {
      await backend.unregister(id).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Sign-out must still succeed offline.
    }
  }

  void dispose() {
    _closed = true;
    unawaited(_ids?.cancel());
    if (current == this) current = null;
  }
}
