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
}
