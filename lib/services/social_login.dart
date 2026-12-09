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

List<OAuthProvider> enabledSocialProviders() => parseProviders(_configured);

String providerLabel(OAuthProvider p) => switch (p) {
  OAuthProvider.google => 'Google',
  OAuthProvider.facebook => 'Facebook',
  OAuthProvider.apple => 'Apple',
  _ => p.name,
};
