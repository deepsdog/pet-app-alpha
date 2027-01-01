// Unique profile links, https://kumpaw.id/u/<code> (migration 048).
import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

const profileLinkBase = 'https://kumpaw.id/u/';
String profileUrl(String code) => '$profileLinkBase$code';

/// The same link for the installed app, also where the phone opens kumpaw.id
/// links in the browser.
Uri profileAppUri(String code) => Uri.parse('com.qodetech.kumpaw://u/$code');

final _code = RegExp(r'^[0-9a-f]{12}$');

/// The code in a profile link (web address or app link); null for any other.
String? profileLinkCode(Uri uri) {
  final parts = [
    if (uri.scheme == 'com.qodetech.kumpaw') uri.host,
    ...uri.pathSegments,
  ].where((s) => s.isNotEmpty).toList();
  if (parts.length < 2 || parts[parts.length - 2] != 'u') return null;
  final code = parts.last.toLowerCase();
  return _code.hasMatch(code) ? code : null;
}

abstract class ProfileLinkBackend {
  /// Code of my own link; [renew] replaces it and ends the old one.
  Future<String> myCode({bool renew = false});

  /// Owner of a link; null when it does not work (any more).
  Future<String?> open(String code);
}

class SupabaseProfileLinks implements ProfileLinkBackend {
  final SupabaseClient db;
  const SupabaseProfileLinks(this.db);

  @override
  Future<String> myCode({bool renew = false}) async =>
      '${await db.rpc('my_profile_link', params: {'renew': renew})}';

  @override
  Future<String?> open(String code) async =>
      await db.rpc('open_profile_link', params: {'code': code}) as String?;
}

/// The profile link that was tapped and still has to be opened. Kept on the
/// device for a day, so it survives signing up or signing in first.
class PendingProfileLink extends ChangeNotifier {
  static final instance = PendingProfileLink();
  static const prefsKey = 'pending_profile_link';
  static const keep = Duration(days: 1);

  String? _pending, _last;
  DateTime? _lastAt;
  StreamSubscription<Uri>? _sub;

  String? get code => _pending;

  /// Reads a waiting link and listens for new ones.
  Future<void> start({Future<Uri?>? initial, Stream<Uri>? links}) async {
    try {
      _sub ??= (links ?? AppLinks().uriLinkStream).listen(
        handle,
        onError: (_) {},
      );
      final first = await (initial ?? AppLinks().getInitialLink());
      if (first != null && handle(first)) return;
      if (_pending != null) return;
      final prefs = await SharedPreferences.getInstance();
      final saved = (prefs.getString(prefsKey) ?? '').split('|');
      final at = saved.length == 2 ? DateTime.tryParse(saved[1]) : null;
      if (at == null || !_code.hasMatch(saved[0])) return;
      if (DateTime.now().difference(at) > keep) {
        await prefs.remove(prefsKey);
      } else if (_pending == null) {
        _pending = saved[0];
        notifyListeners();
      }
    } catch (_) {} // a link must never keep the app from starting
  }

  /// True when [uri] is a profile link.
  bool handle(Uri uri) {
    final code = profileLinkCode(uri);
    if (code == null) return false;
    // The link that starts the app arrives twice: at the start and as an event.
    final now = DateTime.now();
    if (code == _last && now.difference(_lastAt!).inSeconds < 3) return true;
    _last = code;
    _lastAt = now;
    _pending = code;
    unawaited(_save('$code|${now.toIso8601String()}'));
    notifyListeners();
    return true;
  }

  /// Returns the waiting code once.
  String? take() {
    final code = _pending;
    if (code == null) return null;
    _pending = null;
    unawaited(_save(null));
    notifyListeners();
    return code;
  }

  Future<void> _save(String? value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      value == null
          ? await prefs.remove(prefsKey)
          : await prefs.setString(prefsKey, value);
    } catch (_) {}
  }

  @visibleForTesting
  Future<void> reset() async {
    await _sub?.cancel();
    _sub = null;
    _pending = _last = null;
    _lastAt = null;
  }
}
