# Push notifications

Event in the database -> `private.push_outbox` -> (pg_net) Edge Function `send-push` -> Firebase Cloud Messaging -> Android, or Apple Push -> iPhone. Supabase stays the backend; Firebase only delivers.

## Setup (once)
1. Firebase project (Spark plan, Analytics off) with an Android app and an Apple app, both `com.qodetech.kumpaw`.
2. Put the public client values in `config/connected.json`:
   `FIREBASE_PROJECT_ID`, `FIREBASE_SENDER_ID` (project number), `FIREBASE_ANDROID_APP_ID`, `FIREBASE_ANDROID_API_KEY`, `FIREBASE_IOS_APP_ID`, `FIREBASE_IOS_API_KEY`. Empty = push off.
3. Apple Developer: enable **Push Notifications** on the App ID, create an APNs key (.p8) and upload it in Firebase > Project settings > Cloud Messaging.
4. Firebase > Project settings > Service accounts > generate a private key. Paste the whole JSON as the Supabase Edge Function secret `FCM_SERVICE_ACCOUNT`. Never commit it.
5. Merge: the Supabase workflow applies migration 023 and deploys `send-push`. The token between database and function (`push_hook_token`) is created in Vault by the migration.
6. Build and install new Android and iOS versions.

## Checks
- Waiting rows: `select kind, attempts, created_at from private.push_outbox;` (normally empty)
- Last calls: `select status_code, content, created from net._http_response order by created desc limit 10;`
  - 200 `{"sent":1,...}` = delivered to Google; 503 = secret missing; 502 = service account key rejected; `retry` for iOS only = APNs key missing or wrong.
- Devices: `select platform, count(*) from public.push_devices group by 1;`

## Adding a new kind of notification
Add the kind to the check in `push_outbox`, to `push_wanted` and `push_on_event` (new migration), to `TEXT` in `send-push/message.ts`, and to `PushHost.screenFor` in the app. Never put user-written text in a notification.
