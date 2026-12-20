import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/services/social_login.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('parses enabled providers, ignores unknown and duplicates', () {
    expect(parseProviders(''), isEmpty);
    expect(parseProviders('google, Facebook ,apple,google,github'), [
      OAuthProvider.google,
      OAuthProvider.facebook,
      OAuthProvider.apple,
    ]);
  });
  test('labels and mobile callback', () {
    expect(providerLabel(OAuthProvider.apple), 'Apple');
    expect(mobileAuthCallback, 'com.qodetech.kumpaw://login-callback');
  });
  test('iOS app always offers Apple first, other platforms follow config', () {
    expect(providersFor('google,facebook', iosApp: true), [
      OAuthProvider.apple,
      OAuthProvider.google,
      OAuthProvider.facebook,
    ]);
    expect(providersFor('google,apple', iosApp: true), [
      OAuthProvider.apple,
      OAuthProvider.google,
    ]);
    expect(providersFor('', iosApp: true), [OAuthProvider.apple]);
    expect(providersFor('google,facebook', iosApp: false), [
      OAuthProvider.google,
      OAuthProvider.facebook,
    ]);
  });
}
