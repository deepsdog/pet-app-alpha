import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Deep link the mobile app receives after Google/Facebook/Apple sign-in.
/// Must also be listed in Supabase > Authentication > URL Configuration.
const mobileAuthCallback = 'com.qodetech.kumpaw://login-callback';

/// Providers enabled for this build, from the OAUTH_PROVIDERS define
/// (comma separated, e.g. "google,facebook,apple"). A button is shown only
/// for providers switched on in the Supabase dashboard, so users never hit
/// a "provider is not enabled" page.
const _configured = String.fromEnvironment('OAUTH_PROVIDERS');

const supportedSocialProviders = {
  'google': OAuthProvider.google,
  'facebook': OAuthProvider.facebook,
  'apple': OAuthProvider.apple,
};

List<OAuthProvider> parseProviders(String raw) {
  final out = <OAuthProvider>[];
  for (final part in raw.split(',')) {
    final p = supportedSocialProviders[part.trim().toLowerCase()];
    if (p != null && !out.contains(p)) out.add(p);
  }
  return out;
}

/// True in the iOS app (not iOS Safari on the web build).
bool get isIosApp => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Providers for a platform. The iOS app always offers Apple, first: App
/// Store guideline 4.8 requires it when Google/Facebook sign-in is offered,
/// and it uses the native Apple sheet (no Services ID or secret needed).
List<OAuthProvider> providersFor(String raw, {required bool iosApp}) {
  final list = parseProviders(raw);
  if (!iosApp) return list;
  return [OAuthProvider.apple, ...list.where((p) => p != OAuthProvider.apple)];
}

List<OAuthProvider> enabledSocialProviders() =>
    providersFor(_configured, iosApp: isIosApp);

/// Native "Sign in with Apple" on iOS, exchanged for a Supabase session.
/// Supabase > Authentication > Providers > Apple must be enabled with the
/// bundle ID (com.qodetech.kumpaw) listed under Client IDs.
Future<void> signInWithAppleNative(SupabaseClient client) async {
  final rawNonce = client.auth.generateRawNonce();
  final hashedNonce = sha256.convert(utf8.encode(rawNonce)).toString();
  final credential = await SignInWithApple.getAppleIDCredential(
    scopes: [
      AppleIDAuthorizationScopes.email,
      AppleIDAuthorizationScopes.fullName,
    ],
    nonce: hashedNonce,
  );
  final idToken = credential.identityToken;
  if (idToken == null) {
    throw const AuthException('Apple tidak mengirim token masuk.');
  }
  await client.auth.signInWithIdToken(
    provider: OAuthProvider.apple,
    idToken: idToken,
    nonce: rawNonce,
  );
  // Apple sends the name only on the first sign-in: keep it in user metadata.
  final name = [
    credential.givenName,
    credential.familyName,
  ].whereType<String>().where((s) => s.trim().isNotEmpty).join(' ');
  if (name.isNotEmpty) {
    await client.auth.updateUser(UserAttributes(data: {'full_name': name}));
  }
}

/// True when the user closed the Apple sheet (not an error to show).
bool isAppleCancel(Object e) =>
    e is SignInWithAppleAuthorizationException &&
    e.code == AuthorizationErrorCode.canceled;

String providerLabel(OAuthProvider p) => switch (p) {
  OAuthProvider.google => 'Google',
  OAuthProvider.facebook => 'Facebook',
  OAuthProvider.apple => 'Apple',
  _ => p.name,
};
