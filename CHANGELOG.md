# Changelog

## 0.4.2-dev (2026-12-09) — Kumpaw display name, real-backend readiness
- Display name changed to "Kumpaw" in the app (demo and connected), Android launcher label and iOS display name (set by scripts/bootstrap.sh/.ps1). Package name `petaround`, Android application ID and iOS bundle ID unchanged pending approval.
- Connected mode now uses the same theme and Indonesian locale as demo mode.
- `supabase/setup_all.sql`: migrations 001–006 in one file for the Supabase SQL Editor on a new, empty project.
- `docs/SETUP_SUPABASE_ID.md`: step-by-step setup guide (Indonesian) for the product owner.
- CI: fixed empty mode in the APK file name; passes optional `AUTH_REDIRECT_URL` secret.
- Verified: flutter test 40/40, analyze 0 errors/warnings, setup_all.sql applied to an empty database then pgTAP 152/152.
- Not verified: hosted Supabase, devices.

## 0.4.1-dev (2026-12-08) — monetisation foundations
Approved model: users free, businesses pay (docs/ROADMAP.md M1–M5, docs/MONETISATION.md).

- `006_merchants_monetisation.sql`: merchants with verification; verified-only `nearby_merchants` with featured flag; promos with opt-in consent (default off, logged, withdrawable) and only for users sharing an area; bookings with server-side commission; premium subscriptions, sponsored campaigns and affiliate partners (administrator-managed). Clients cannot verify, feature, mark paid or grant premium.
- pgTAP `merchants.test.sql` (41 tests).
- App: new "Layanan" tab — nearby services (snapped position), "Sponsored" label, merchant detail and booking request, booking list (cancel; merchant confirm with price/decline), business registration with Merchant Terms checkbox, promo consent switch, premium "coming soon", policy links (placeholders via `LEGAL_BASE_URL`).
- Payment stub only: `PaymentsNotEnabled` and a 501 `payment-webhook` Edge Function skeleton. No gateway, no keys.
- Verified: flutter analyze 0 errors/warnings (8 deprecation infos), flutter test 40/40, migrations 001–006 apply and re-run cleanly, pgTAP 152/152.
- Not verified: hosted Supabase, devices, any payment flow.

## 0.4.0-dev (2026-12-08) — first v1 features
Product owner approved the feature roadmap (docs/ROADMAP.md) on 2026-12-08. App name decision "Kumpaw" is recorded, but identifiers stay unchanged until the trademark filing and an explicit go-ahead.

### Backend
- `004_social.sql`: owner bio and photo; pet showcase (bio, photo); private `pet-media` storage bucket (JPEG/PNG/WebP, 5 MB) with owner-only writes and reads limited to friends or nearby sharers; friend requests (`request_connection`, `respond_connection`, `remove_connection`, `my_connections`, declines are not revealed); 1:1 chat for accepted friends only (`send_message`, `mark_read`, 300 messages/hour, Realtime); blocking ends friendships, chat and profile/photo access (history kept as evidence).
- `005_pet_details.sql`: detailed pet profile — registered (stamboom) name, registry, registration number, sex, birth date, colour/markings, microchip number, sire, dam, neutered, weight, temperament, titles. Microchip and registration numbers are hidden from other users unless the owner turns them on per pet.
- pgTAP: `social.test.sql` (42 tests), `pet_details.test.sql` (13 tests); `privacy_security.test.sql` (56) still passes.

### App
- Two tabs: Beranda/Home (profile, pets, discovery) and Teman & Chat (requests, friends, unread counts, chat).
- Owner profile screen with pet showcase cards and pedigree details; add friend / accept / chat actions.
- Pet editor: photo upload, short bio, detailed profile form with date picker and privacy switches (default off).
- Photos are re-encoded on the device: orientation applied, max 1280 px, ALL metadata including GPS removed before upload.
- Fixed layout overflows on narrow phones found by tests.
- New dependencies: image 4.13.1, image_picker 1.2.4.

### Verified (2026-12-08, Flutter 3.50.2, PostgreSQL 16.16 + PostGIS 3.4.2 Supabase simulation)
- `flutter analyze`: 0 errors, 0 warnings, 7 infos (Flutter `material.dart` deprecation only).
- `flutter test`: 32/32. Migrations 001–005 apply cleanly and re-run cleanly. pgTAP 111/111.

### Not verified
- Hosted Supabase (Storage upload/signed URLs, Realtime delivery, auth), Android/iOS builds, image picker on devices.

## 0.3.0-dev (2026-12-08) — security and privacy hardening (closed-alpha candidate)
Based on the Alpha 0.2.0 audit (findings D1–D16). No package, repository or database identifier was renamed.

### Backend (`supabase/migrations/003_hardening.sql`, run after 001 and 002)
- `nearby_pets(radius_km, species_filter)` replaces `nearby_pets(lat, lng, radius_km)`. The search centre is the caller's own shared cell, chosen by the server; users must share their approximate area to search (D1).
- k-anonymity: a ~1 km cell is shown only when it holds at least k other owners (default 3); otherwise owners fall back to the ~5.5 km parent cell, or are hidden (D2).
- Results ordered by distance, nearest 50 owners; max 10 pets per owner; species filter (D3).
- Rate limits: 10 area shares/day, 120 searches/hour, 50 blocks/day, 20 reports/day (D4). Limits live in `private.settings`.
- Expired areas deleted (on every share and every 15 minutes when pg_cron is enabled); `my_discovery_status()` returns visibility and expiry (D5, D7).
- `delete_my_account()`, `report_user()`, `block_user()` (no account-existence oracle); direct writes to blocks, reports and visibility revoked (D6, D15).
- Length/character/species constraints on profiles and pets (D8).
- Restrictive policies and checks reject Supabase anonymous sign-in sessions.
- `supabase/config.toml`: anonymous sign-ins off, 10-character passwords with mixed case and digits (D10).
- 56 pgTAP tests in `supabase/tests/privacy_security.test.sql` (D13).

### App
- Precise GPS is snapped to the cell centre on the device; low accuracy, foreground only (D9).
- Visibility shows the real expiry; sign-out hides the shared area first (D5, D7).
- Report, block via RPC, account deletion with confirmation, species filter, grouped map markers (D6, D16).
- Optional `AUTH_REDIRECT_URL` define for email confirmation links (D10).
- Demo mode now defaults to invisible.
- `.gitignore` for local config and keys (D11).
- Dependencies: supabase_flutter 2.18.4, google_maps_flutter 2.20.1, geolocator 14.2.0, flutter_lints 6.0.0; `pubspec.lock` committed. Requires Flutter >= 3.47 / Dart >= 3.14 (D12).
- Connected screens depend on a `Backend` interface; 13 new tests (18 total).

### Verified (2026-12-08, Linux, Flutter 3.50.2, PostgreSQL 16.16 + PostGIS 3.4.2)
- `flutter analyze`: 0 errors, 0 warnings, 6 infos (Flutter's `material.dart` → `material_ui` deprecation).
- `flutter test`: 18/18 passed. `dart format --set-exit-if-changed`: clean.
- Migrations 001 → 002 → 003 apply cleanly; 003 re-runs cleanly; pgTAP 56/56 passed.
- Database tests ran against a local Supabase-like simulation, not hosted Supabase.

### Not verified
- Android/iOS builds, Google Maps, device GPS, hosted Supabase Auth/email, `delete_my_account` on hosted Supabase (auth.users permissions), pg_cron scheduling.

## 0.2.0 — connected alpha (original delivery, unchanged in git history)
