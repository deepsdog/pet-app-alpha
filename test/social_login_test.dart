import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/services/social_login.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('web sign-in returns to the address it started from', () {
    expect(
      webAuthReturn(Uri.parse('https://kumpaw.id/?code=abc#x')),
      'https://kumpaw.id/',
    );
    expect(
      webAuthReturn(Uri.parse('https://kumpaw.pages.dev/')),
      'https://kumpaw.pages.dev/',
    );
  });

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

  test('Apple login is recognised, also next to other providers', () {
    User user(Map<String, dynamic> meta, [String? identity]) => User.fromJson({
      'id': 'u',
      'aud': 'authenticated',
      'created_at': '2026-12-23T00:00:00Z',
      'app_metadata': meta,
      'user_metadata': <String, dynamic>{},
      if (identity != null)
        'identities': [
          {
            'id': 'sub',
            'identity_id': 'i',
            'user_id': 'u',
            'provider': identity,
            'identity_data': <String, dynamic>{},
            'created_at': '2026-12-23T00:00:00Z',
            'last_sign_in_at': '2026-12-23T00:00:00Z',
          },
        ],
    })!;
    expect(userHasAppleLogin(null), isFalse);
    expect(userHasAppleLogin(user({}, 'google')), isFalse);
    expect(userHasAppleLogin(user({}, 'apple')), isTrue);
    expect(
      userHasAppleLogin(
        user({
          'provider': 'google',
          'providers': ['google', 'apple'],
        }),
      ),
      isTrue,
    );
  });
}
