# Profile links (kumpaw.id/u/<code>)

Database: migration 048. App: `lib/services/profile_links.dart`, `lib/screens/profile_link_host.dart`.

- Cloudflare Pages has no `404.html`, so `/u/<code>` serves the web app, which opens the profile. Do not add a `404.html` there.
- In a phone browser the sign-in page offers "Buka di aplikasi Kumpaw" (`com.qodetech.kumpaw://u/<code>`). This needs an app version with this feature.

## Open the installed app straight from the https link (not done yet)
Android (the app already asks for it, `scripts/bootstrap.sh`):
1. Play Console > Test and release > App integrity > App signing: copy the SHA-256 of the **app signing key** (not the upload key).
2. Add `branding/web/.well-known/assetlinks.json`:
   `[{"relation":["delegate_permission/common.handle_all_urls"],"target":{"namespace":"android_app","package_name":"com.qodetech.kumpaw","sha256_cert_fingerprints":["<SHA-256>"]}}]`
3. Release the web version. Check that the web zip contains the `.well-known` folder.

iPhone: switch on "Associated Domains" for the App ID, add `applinks:kumpaw.id` to `Runner.entitlements` in `scripts/bootstrap.sh` (signing fails without the first step), add `.well-known/apple-app-site-association` with the Team ID and serve it as `application/json` through `_headers`.
