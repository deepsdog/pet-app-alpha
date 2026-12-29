# Notifications: in the app, on the phone, by email

Migration `042_notifications.sql`. An event (friend's post, community news, lost pet, friend request, chat, Flash, comment) calls the trigger function `private.notify_on_event`. Each user chooses per category in Beranda > Menu > Notifikasi, or with the gear in the notification list.

| Target | Path | Works when |
| --- | --- | --- |
| App | `public.notifications` -> bell on the Anabul tab | migration applied |
| Phone | `private.push_outbox` -> `send-push` -> Firebase (delivery only) -> Android / Apple Push | setup below done |
| Email | `send-email` -> Resend | sender domain verified and `email_from` set |

A community counts as one row until it is read, with at most one phone alert per 30 minutes; announcements and meet-ups (040) come one by one. A lost-pet chat (044) also counts as one row, with at most one phone alert per 5 minutes, for the pet's owner and everybody who wrote in it. Lost pets reach friends anywhere and people who share a map area within `lost_radius_km`. Both functions are called with a token that the migration creates in Vault (`push_hook_token`); the cron job `kumpaw-notify` retries every 5 minutes.

## Email setup (once)
1. Resend: add the domain `kumpaw.id` and put its DNS records (DKIM, SPF, MX for `send`) at the DNS host. The key in Vault `resend_api_key` is used.
2. Deploy the web version, so that https://kumpaw.id/berhenti-email.html exists.
3. SQL Editor: `update private.notify_config set email_from = 'Kumpaw <notifikasi@kumpaw.id>';` Before this the app shows that email is not open yet. Stop all email: set it to null.
4. "Sign in with Apple" relay addresses only receive mail after the domain is registered at Apple Developer > Services > Sign in with Apple for Email Communication.

Timing: lost pets and sightings at once, the rest in one summary at 18.00 WIB (`notify_email_hour_utc`), only what is still unread. Limits in `private.settings`: `notify_email_per_hour` 50, `notify_email_per_day` 90 (Resend Free allows 100 a day).

## Phone setup (once)
1. Firebase project (Spark plan, Analytics off) with an Android app and an Apple app, both `com.qodetech.kumpaw`.
2. Put the public client values in `config/connected.json`:
   `FIREBASE_PROJECT_ID`, `FIREBASE_SENDER_ID` (project number), `FIREBASE_ANDROID_APP_ID`, `FIREBASE_ANDROID_API_KEY`, `FIREBASE_IOS_APP_ID`, `FIREBASE_IOS_API_KEY`. Empty = phone notifications off.
3. Apple Developer: enable **Push Notifications** on the App ID, create an APNs key (.p8) and upload it in Firebase > Project settings > Cloud Messaging.
4. Firebase > Project settings > Service accounts > generate a private key. Paste the whole JSON as the Supabase Edge Function secret `FCM_SERVICE_ACCOUNT`. Never commit it.
5. Build and install new Android and iOS versions.

## Checks
- Phone queue: `select kind, attempts, created_at from private.push_outbox;` (normally empty)
- Emails sent: `select count(*) from private.email_sends where sent_at > now() - interval '1 day';`
- Last calls: `select status_code, content, created from net._http_response order by created desc limit 10;`
  - send-push: 200 `{"sent":1,...}` = delivered to Google; 503 = secret missing; 502 = service account key rejected; `retry` for iOS only = APNs key missing or wrong.
  - send-email: `{"sent":0,"off":true}` = no sender set; `failed` above 0 = see the function log for the HTTP status of Resend.
- Devices: `select platform, count(*) from public.push_devices group by 1;`

## Adding a new kind
New migration: the checks on `notifications` and `push_outbox`, `notify_category`, `notify_on_event`, `notification_valid`. Then `TEXT` in `send-push/message.ts`, `line` in `send-email/email.ts`, `_screenFor` in `push_screens.dart` and `text` in `notification_screens.dart`. Never put user-written text in a phone or email notification.
