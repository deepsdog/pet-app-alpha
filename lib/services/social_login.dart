import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Deep link the mobile app receives after Google/Facebook/Apple sign-in.
/// Must also be listed in Supabase > Authentication > URL Configuration.
const mobileAuthCallback = 'com.qodetech.kumpaw://login-callback';

/// Web address a sign-in returns to: the one it started from (kumpaw.id or
/// the older kumpaw.pages.dev). The browser keeps the sign-in secret per
/// address, so returning to another one can not complete the sign-in.
String webAuthReturn([Uri? base]) {
  final u = base ?? Uri.base;
  // A tapped profile link waits on the device (PendingProfileLink), so the
  // sign-in returns to the plain address, which the server allows.
  final path = u.path.replaceFirst(RegExp(r'(?<=/)u/[^/]+/?$'), '');
  return '${u.origin}$path';
}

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

/// True when Sign in with Apple is linked to [user], also next to other
/// sign-in methods (Supabase links accounts with the same verified email).
bool userHasAppleLogin(User? user) {
  if (user == null) return false;
  final providers = user.appMetadata['providers'];
  return (providers is List && providers.contains('apple')) ||
      (user.identities ?? const []).any((i) => i.provider == 'apple');
}

/// Asks Apple for a fresh authorization code and lets the apple-revoke Edge
/// Function revoke the app's access with it. Apple tokens are never stored,
/// which is why the sheet is shown again. Returns false when the user closed
/// the sheet, the device is not an iPhone, or Apple/the server failed:
/// account deletion must stay possible in all of those cases.
Future<bool> revokeAppleNative(SupabaseClient client) async {
  if (!isIosApp) return false;
  try {
    final credential = await SignInWithApple.getAppleIDCredential(
      scopes: const [],
    );
    final res = await client.functions
        .invoke('apple-revoke', body: {'code': credential.authorizationCode})
        .timeout(const Duration(seconds: 40));
    final data = res.data;
    return data is Map && data['revoked'] == true;
  } catch (e) {
    debugPrint('Apple access not revoked: ${e.runtimeType}');
    return false;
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
