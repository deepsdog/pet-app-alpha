# Changelog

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
