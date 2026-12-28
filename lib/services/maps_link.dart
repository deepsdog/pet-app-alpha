import 'package:latlong2/latlong.dart';

/// A location pasted by a merchant: a Google Maps link, or bare coordinates
/// such as "-6.2441, 106.8003" (copied by holding a point in Google Maps).
class MapsLink {
  final Uri url;

  /// Position written in the link, or null. Short links from the Google Maps
  /// app (maps.app.goo.gl) do not contain one. Only points in Indonesia.
  final LatLng? point;
  const MapsLink._(this.url, this.point);

  /// Same addresses as private.is_google_maps_url (migration 030).
  static final _allowed = RegExp(
    r'^https://((www\.)?google\.(com|co\.id)/maps([/?].*)?|maps\.google\.(com|co\.id)/(maps[/?].*|\?.*)|maps\.app\.goo\.gl/.+|goo\.gl/maps/.+)$',
  );
  static const _number = r'(-?\d{1,3}(?:\.\d+)?)';
  static final _bare = RegExp('^\\(?$_number\\s*,\\s*$_number\\)?\$');

  /// Returns null when [input] holds no Google Maps location. The text that
  /// Google Maps shares ("Name\nhttps://maps.app.goo.gl/…") also works.
  static MapsLink? tryParse(String input) {
    final text = input.trim();
    final bare = _bare.firstMatch(text);
    if (bare != null) {
      final p = _point(bare[1]!, bare[2]!);
      return p == null ? null : MapsLink._(pointUrl(p), p);
    }
    final found = RegExp(
      r'''(?:https?://)?(?:[a-z]+\.)*(?:google\.(?:com|co\.id)|goo\.gl)/[^\s<>"\\]*''',
      caseSensitive: false,
    ).firstMatch(text);
    // The address must start the text or follow a space, so that
    // "evil.example/google.com/maps" is not read as a Google link.
    if (found == null ||
        (found.start > 0 && !RegExp(r'\s').hasMatch(text[found.start - 1]))) {
      return null;
    }
    var link = found[0]!.replaceFirst(
      RegExp(r'^https?://', caseSensitive: false),
      '',
    );
    final slash = link.indexOf('/');
    link =
        'https://${link.substring(0, slash).toLowerCase()}'
        '${link.substring(slash)}';
    final url = Uri.tryParse(link);
    if (url == null || link.length > 1000 || !_allowed.hasMatch('$url')) {
      return null;
    }
    return MapsLink._(url, _pointIn(link));
  }

  /// Opens [p] as a pin in Google Maps.
  static Uri pointUrl(LatLng p) => Uri.https(
    'www.google.com',
    '/maps/search/',
    {'api': '1', 'query': '${p.latitude},${p.longitude}'},
  );

  static LatLng? _pointIn(String link) {
    var text = link;
    try {
      text = Uri.decodeFull(link).replaceAll('%2C', ',');
    } on ArgumentError {
      // Keep the link as it is.
    }
    for (final pattern in [
      '!3d$_number!4d$_number', // the place itself
      '[?&](?:q|query|ll|destination)=(?:loc:)?$_number,[+ ]?$_number',
      '/(?:search|place)/$_number,[+ ]?$_number',
      '@$_number,$_number', // centre of the map view
    ]) {
      final m = RegExp(pattern).firstMatch(text);
      if (m != null) return _point(m[1]!, m[2]!);
    }
    return null;
  }

  /// Same bounds as set_merchant_listing (migration 024).
  static LatLng? _point(String lat, String lng) {
    final a = double.parse(lat), b = double.parse(lng);
    return a >= -11.5 && a <= 6.5 && b >= 94.5 && b <= 141.5
        ? LatLng(a, b)
        : null;
  }
}
