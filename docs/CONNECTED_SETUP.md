# Connected Alpha setup (Windows, Android first) — v0.4.1-dev

1. Install the current stable Flutter (3.47 or later; verified with 3.50.2), Android Studio and Git. Run `flutter doctor` and `flutter doctor --android-licenses`. Run `powershell -ExecutionPolicy Bypass -File scripts/bootstrap.ps1` (macOS: `bash scripts/bootstrap.sh`). Then `flutter analyze` and `flutter test` (expect 40 tests passing).
2. Create a development project at https://supabase.com/dashboard. Store the database password privately. Authentication: enable email/password, keep email confirmation on, keep **anonymous sign-ins off**, set minimum password length 10, enable CAPTCHA protection before inviting testers outside the team. Set Site URL to an HTTPS page you control.
3. SQL Editor: run `001_foundation.sql` through `006_merchants_monetisation.sql` once each, in order (skip the ones already applied). 004 creates the private `pet-media` storage bucket and enables Realtime on `messages`. PostGIS must be in the `extensions` schema. Optional: enable the `pg_cron` extension **before** running 003 so expired areas are purged every 15 minutes.
4. Testing with only two or three accounts: privacy protection hides an area until at least 3 other owners share nearby. In a private dev project only, run `update private.settings set value = 1 where key = 'k_min_owners_per_cell';` and set it back to 3 before wider testing.
5. Database tests (optional, needs Supabase CLI + Docker): `supabase start`, `supabase db reset`, `supabase test db` → expect 152 passing tests (4 files).
6. Project Settings → API Keys: copy the Project URL and the publishable key. Copy `config.example.json` to `config.local.json` (ignored by git) and fill `SUPABASE_URL`, `SUPABASE_KEY`. Keep `MAPS_ENABLED` "false" until native setup is done. Run `flutter run --dart-define-from-file=config.local.json`. Without the file, `flutter run` opens the demo. Never put the service_role/secret key or database password in the app.
7. Google Cloud Console https://console.cloud.google.com/ : create a project, attach billing (charges possible; budgets are alerts, not caps), enable Maps SDK for Android and iOS, create separate restricted keys (Android: package + SHA-1 from `cd android; .\gradlew signingReport`; iOS: bundle ID). Restrict each key to its Maps SDK.
8. Android: in `android/app/src/main/AndroidManifest.xml`, directly inside `<manifest>`:
   `<uses-permission android:name="android.permission.INTERNET" />` and
   `<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />`.
   Do **not** add ACCESS_FINE_LOCATION or background location: the app only needs an approximate area. Inside `<application>`: `<meta-data android:name="com.google.android.geo.API_KEY" android:value="YOUR_ANDROID_RESTRICTED_KEY" />` — keep the real key out of git (manifest placeholder from `android/local.properties`).
9. iOS (Mac + Xcode): `ios/Runner/Info.plist`: `NSLocationWhenInUseUsageDescription` ("Find nearby pets when you choose to share your area") and `NSLocationDefaultAccuracyReduced` = YES (approximate location), `NSPhotoLibraryUsageDescription` ("Choose photos of your pet"). `AppDelegate.swift`: `import GoogleMaps` and `GMSServices.provideAPIKey("YOUR_IOS_RESTRICTED_KEY")`. Follow https://developers.google.com/maps/flutter-package/config and https://pub.dev/packages/geolocator if the template differs. No background permission.
10. Set `MAPS_ENABLED` to "true", rebuild. Debug APK: `flutter build apk --debug --dart-define-from-file=config.local.json`.

## Businesses
New businesses start as pending. Verify them from the SQL editor (see docs/MONETISATION.md). Online payment is not enabled.

## Manual acceptance (two or more real accounts)
Register and confirm; save profile and pets; status shows "Tidak terlihat"; "Bagikan area & cari" asks for consent; after sharing, status shows the expiry time; other accounts see only the approximate area; Hide removes you immediately; Block hides both directions; Report sends; Sign-out hides you; Delete account removes everything; deny GPS and disable network and check messages. Use test locations away from homes.

## Known limits
No chat, friends or live location yet. Rate limits are per account, so many fake accounts can still scrape slowly: keep CAPTCHA and email confirmation on and monitor `reports`. k-anonymity can be defeated by an attacker who places several fake accounts in the same cell. Reports are deleted if the reported account deletes itself (decide a legal retention rule). Supabase API logs must still be reviewed, although the app now only sends cell centres.
