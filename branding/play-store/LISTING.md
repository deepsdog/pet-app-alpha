# Google Play: store listing and forms (Kumpaw 0.7.0, testing)

Package: `com.qodetech.kumpaw` (permanent once uploaded). Developer: PT Qode Tech Indonesia.
Default language: Indonesian (id-ID); English (en-US) added.

## URLs
- Privacy policy: https://kumpaw.pages.dev/legal/privacy.html
- Account deletion: https://kumpaw.pages.dev/legal/delete-account.html
- Website: https://kumpaw.pages.dev
- Contact email: goodsamaritanscompany@gmail.com

## Store listing (id-ID)
- App name (max 30): `Kumpaw - Komunitas Anabul`
- Short description (max 80): `Kenalan dengan pemilik anabul di sekitarmu, ngobrol, dan gabung komunitas.`
- Full description:

Kumpaw adalah tempat berkumpul pemilik anabul (anak bulu) di Indonesia.

- Anabul: unggah foto dan video anabul, beri reaksi (Gemas, Lucu, Kagum, Tos kaki), dan komentar. Atur siapa yang bisa melihat: teman saja atau publik.
- Profil hewan: pamerkan kucing, anjing, kelinci, dan hewan kesayanganmu.
- Anabul hilang: umumkan hewan yang hilang ke pemilik hewan di sekitar.
- Teman & chat: temukan teman yang juga memakai Kumpaw, lalu ngobrol langsung.
- Komunitas: gabung atau buat komunitas, misalnya "Kucing Bekasi" atau "Corgi Lovers".
- Peta sekitar: lihat kelompok pemilik hewan di dekatmu tanpa membuka lokasi tepat. Berbagi area selalu atas pilihanmu dan bisa dimatikan kapan saja.
- Layanan hewan: dokter hewan, pet shop, dan grooming (segera hadir).

Privasi diutamakan: lokasi hanya berupa area perkiraan, buku kontak tidak disimpan, dan akun bisa dihapus kapan saja dari aplikasi.

Tersedia dalam Bahasa Indonesia dan English. Kumpaw sedang dalam tahap uji coba. Masukan Anda sangat membantu.

## Store listing (en-US)
- App name: `Kumpaw - Pet Owner Community`
- Short description: `Meet pet owners near you, chat, and join pet communities.`
- Full description:

Kumpaw is where pet owners in Indonesia meet.

- Anabul feed: post photos and videos of your pets, react (Cute, Funny, Wow, Paw five) and comment. Choose who sees each post: friends only or public.
- Pet profiles: show off your cats, dogs, rabbits and other pets.
- Lost pets: alert nearby pet owners when a pet goes missing.
- Friends & chat: find friends who already use Kumpaw and chat with them.
- Communities: join or start communities such as "Kucing Bekasi" or "Corgi Lovers".
- Nearby map: see groups of pet owners near you without revealing your exact location. Sharing is always your choice and can be turned off anytime.
- Pet services: vets, pet shops and grooming (coming soon).

Privacy first: location is only an approximate area, your address book is never stored, and you can delete your account anytime in the app.

Available in Indonesian and English. Kumpaw is in testing. Your feedback helps a lot.

## Graphics (branding/play-store/)
- App icon 512x512: `icon-512.png`
- Feature graphic 1024x500: `feature-graphic-1024x500.png`
- Phone screenshots 1080x1920: `screenshots/1..7_*.png`

## App category and tags
- Category: Social (alternative: Lifestyle). Tags: pets, community.

## App content answers
- App access: login required. Provide a reviewer test account (email + password) in "App access".
- Ads: No ads.
- Content rating (IARC): category "Social / Communication". Users can interact/exchange messages: Yes. Shares user location with other users: Yes (approximate area only). No violence, sexual content, gambling, drugs. Expected result: Teen / 12+ class (because of user chat).
- Target audience: 18 and over (policy says 18+). Not designed for children.
- News app: No. COVID app: No. Government app: No. Financial features: None. Health: None.
- Data safety: see below.

## Data safety form
Encrypted in transit: Yes. Users can request deletion: Yes (in app and the URL above). No data sold. No data shared with third parties for their own use (Supabase hosting, Google/Facebook sign-in and CARTO map tiles act as service providers).

| Data type | Collected | Optional? | Purpose |
|---|---|---|---|
| Name | Yes | Required (display name) | App functionality, account management |
| Email address | Yes | Required (login) | Account management, app functionality (friend matching, hashed; notification emails if the user chooses them) |
| Phone number | Yes | Optional | Account management |
| User IDs | Yes | Required | Account management |
| Government ID (Other personal info) | Yes | Optional, merchants only | App functionality (merchant verification) |
| Approximate location | Yes | Optional | App functionality (nearby map) |
| Precise location | No | | Device only, never sent |
| Photos | Yes | Optional | App functionality (profile, pets) |
| Videos | Yes | Optional | App functionality (pet posts) |
| Messages (in-app) | Yes | Optional | App functionality (chat, communities) |
| Contacts | Yes (hashed, matched then discarded within 24 h) | Optional | App functionality (find friends) |
| Other user-generated content (pet profiles, community posts) | Yes | Optional | App functionality |
| Device or other IDs (Firebase installation ID) | Yes | Optional | App functionality (notifications) |
| Crash logs / analytics | No | | |

Data processed ephemerally: contacts (hash only, kept up to 24 h).

## Permissions to justify
- `ACCESS_COARSE_LOCATION`: nearby map, opt-in, approximate only.
- `ACCESS_FINE_LOCATION` (0.7.1): "Share live location" with friends, opt-in for 15/30/60 min, foreground only, visible to accepted friends only. Data safety: Location > Precise location = collected, shared with other users (friends) at the user's request, optional, app functionality.
- `READ_CONTACTS`: find friends after in-app consent screen; only hashes leave the device. Prominent disclosure is the in-app consent screen.
- `POST_NOTIFICATIONS`: chat, friend, post, community and lost-pet notifications, asked in the app after sign-in; no message text in notifications.
- `INTERNET`.

## Testing track plan
- Internal testing first (up to 100 testers by email, no review wait).
- Personal developer accounts created after Nov 2023: closed test with at least 12 testers opted in for 14 continuous days before production access. Organization accounts are exempt.
