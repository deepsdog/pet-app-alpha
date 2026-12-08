# Backend configuration and integration
Install Supabase CLI and Docker separately. From repository root run `supabase start` then `supabase db reset` (local only; reset deletes local DB data). Use `supabase status` for local URL and public key. For a hosted development project, review migration and run `supabase link --project-ref YOUR_DEV_REF` then `supabase db push` only after review. Never run reset against a shared or production database. Verify PostgreSQL/PostGIS version and CLI config compatibility. No SQL has been executed by the author.

The demo is intentionally disconnected; .env.example is a configuration contract, not loaded by the Flutter client. Next iteration: add supabase_flutter, initialize from compile-time configuration, implement verified auth and session handling, replace DemoStore with repository-backed state. Add Google Maps and geolocation SDKs after platform-specific permission setup and restricted keys. Do not add background permission for MVP. Do not put service-role keys in the app, Git or public build logs.

## Proposed APIs (not implemented)
- POST /location/preferences: owner only; default invisible; revocation immediate.
- POST /discovery/cell: server converts consented position to stable coarse cell, discards raw coordinate; server-only storage; TTL.
- GET /discovery: server enforces blocks in both directions, visibility and accepted connections; bounded queries, stable coarse areas, distance bands, rate limits, anti-triangulation; never expose private coordinates or raw cell rows.
- POST /connections and /connections/{id}/accept: enforce actor identity and permitted transitions; no client-selected sender.
- POST /messages: accepted connection, both-way block checks, length limits, rate limits and moderation; realtime membership checks before subscribing.
- POST /live/start and /live/stop: explicit selected accepted friends, 15/30/60-minute server expiry, revocation, no home/history disclosure; precise location transport and retention require separate threat review. Not implemented in current schema beyond session metadata.
- POST /reports: authenticated reporter and moderation queue.

RLS is enabled for all proposed tables. Direct access to connections, messages, discovery and live tables is denied to ordinary clients. Self-only profiles/pets/posts are not a social feed. Service-role endpoints must implement authorization independently because that role bypasses RLS. Storage buckets, public photos, realtime publication, account deletion flows and retention jobs are not configured. Use isolated development accounts to test RLS before enabling any endpoint.
