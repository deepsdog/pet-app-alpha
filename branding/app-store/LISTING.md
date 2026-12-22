# App Store Connect: Kumpaw (iOS) listing and forms

Bundle ID `com.qodetech.kumpaw` · SKU `kumpaw` · Developer: PT Qode Tech Indonesia.
Primary language: Indonesian; localization added: English (U.S.).
The iOS build hides demo merchants, "segera hadir" and Premium (guidelines 2.1/2.2), so nothing below mentions them.

## 1. App Information (once)
| Field | Value |
|---|---|
| Name (ID) | `Kumpaw: Komunitas Anabul` |
| Name (EN) | `Kumpaw: Pet Owner Community` |
| Subtitle (ID, max 30) | `Teman, peta & komunitas hewan` |
| Subtitle (EN, max 30) | `Pet friends, chat & community` |
| Primary category | Social Networking |
| Secondary category | Lifestyle |
| Content rights | Does not contain, show, or access third-party content |
| Privacy Policy URL (ID) | https://kumpaw.pages.dev/legal/privacy.html |
| Privacy Policy URL (EN) | https://kumpaw.pages.dev/legal/en/privacy.html |

## 2. Version page (1.0 / 0.7.1)
| Field | ID | EN |
|---|---|---|
| Support URL | https://kumpaw.pages.dev/support.html | https://kumpaw.pages.dev/support-en.html |
| Marketing URL | https://kumpaw.pages.dev | https://kumpaw.pages.dev |
| Copyright | `2026 PT Qode Tech Indonesia` | same |

### Promotional text (max 170)
ID:
```
Baru: bagikan lokasi live ke teman selama 15, 30, atau 60 menit saat jalan-jalan dengan anabul. Hanya teman yang bisa melihat, dan bisa dihentikan kapan saja.
```
EN:
```
New: share your live location with friends for 15, 30 or 60 minutes while walking your pet. Only friends can see it, and you can stop at any time.
```

### Keywords (max 100, comma-separated, no spaces after commas)
ID:
```
kucing,anjing,hewan peliharaan,anabul,pet,komunitas,kopdar,hewan hilang,adopsi,grooming,kelinci
```
EN:
```
pet,cat,dog,pets,community,lost pet,pet owners,meetup,puppy,kitten,pet chat,rabbit,animal lovers
```

### Description (ID)
```
Kumpaw adalah tempat berkumpul pemilik anabul (anak bulu) di Indonesia.

ANABUL
Unggah foto dan video anabul, beri reaksi (Suka, Gemas, Lucu, Kagum, Sedih, Tos kaki) dan komentar. Pilih siapa yang bisa melihat setiap unggahan: teman saja atau publik.

FLASH
Kirim foto instan dari kamera ke teman. Flash hilang setelah dibuka atau dalam 24 jam.

PROFIL ANABUL
Pamerkan kucing, anjing, kelinci, dan hewan kesayanganmu, lengkap dengan sorotan per hewan.

LOKASI LIVE UNTUK TEMAN
Bagikan lokasi tepatmu ke teman selama 15, 30, atau 60 menit, misalnya saat jalan pagi atau mencari hewan yang hilang. Teman melihatnya di peta dengan tombol rute. Hanya teman yang bisa melihat, tidak ada riwayat perjalanan, dan bisa dihentikan kapan saja.

ANABUL HILANG
Umumkan hewan yang hilang ke pemilik hewan di sekitar dan terima laporan "Saya melihatnya".

TEMAN & CHAT
Temukan teman yang sudah memakai Kumpaw lewat email atau nomor HP, lalu ngobrol langsung.

KOMUNITAS
Gabung atau buat komunitas seperti "Kucing Bekasi" atau "Corgi Lovers", lalu atur kopdar bareng.

PETA SEKITAR
Lihat kelompok pemilik hewan di dekatmu tanpa membuka lokasi tepat. Berbagi area selalu atas pilihanmu dan mati otomatis setelah 24 jam.

PUNYA USAHA LAYANAN HEWAN?
Klinik, grooming, pet shop, dan penitipan dapat mendaftar gratis dari tab Layanan. Tim Kumpaw akan menghubungi Anda.

PRIVASI DIUTAMAKAN
Lokasi peta hanya berupa area perkiraan, buku kontak tidak disimpan, kamu bisa melapor dan memblokir pengguna, dan akun bisa dihapus kapan saja dari aplikasi.

Tersedia dalam Bahasa Indonesia dan English.
```

### Description (EN)
```
Kumpaw is where pet owners in Indonesia meet.

PETS
Post photos and videos of your pets, react (Like, Adorable, Funny, Amazed, Sad, Paw five) and comment. Choose who sees each post: friends only or public.

FLASH
Send instant camera photos to friends. A Flash disappears once opened or within 24 hours.

PET PROFILES
Show off your cats, dogs, rabbits and other pets, with highlights for each pet.

LIVE LOCATION FOR FRIENDS
Share your exact location with friends for 15, 30 or 60 minutes, for example on a morning walk or while searching for a lost pet. Friends see it on a map with a directions button. Only friends can see it, no travel history is kept, and you can stop at any time.

LOST PETS
Alert nearby pet owners when a pet goes missing and receive "I saw it" reports.

FRIENDS & CHAT
Find friends who already use Kumpaw by email or phone number, then chat with them.

COMMUNITIES
Join or start communities such as "Kucing Bekasi" or "Corgi Lovers" and plan meetups together.

NEARBY MAP
See groups of pet owners near you without revealing your exact location. Sharing is always your choice and turns off automatically after 24 hours.

RUN A PET BUSINESS?
Clinics, groomers, pet shops and pet hotels can register for free from the Services tab. The Kumpaw team will contact you.

PRIVACY FIRST
The nearby map only uses an approximate area, your address book is never stored, you can report and block users, and you can delete your account at any time in the app.

Available in Indonesian and English.
```

### Screenshots
iPhone 6.9" display, 1290x2796 PNG, upload in this order: `screenshots/id/*.png` for Indonesian, `screenshots/en/*.png` for English.
1 feed · 2 profile · 3 live location · 4 communities · 5 community chat · 6 friends.
Regenerate: `flutter test tool/appstore_test.dart --update-goldens && python3 tool/appstore_frames.py`.
iPad screenshots are not needed (iPhone only, TARGETED_DEVICE_FAMILY = 1).

### App Review Information
- Sign-in required: Yes. User name / password: a reviewer test account (email login) created by Pak D, with a sample pet and one friend.
- Contact: Pak D's name, phone, and goodsamaritanscompany@gmail.com.
- Notes (EN):
```
Kumpaw is a social app for pet owners in Indonesia. Sign in with the demo account above (email login) or with Sign in with Apple.
- Account deletion: Home tab > scroll down > "Delete account".
- Report/block: post menu or profile menu > "Report" / "Block". Reports are reviewed by our team; abusive words are filtered.
- Live location: Home tab > "Live location" card. Opt-in for 15/30/60 minutes, foreground only, visible only to accepted friends. No background location.
- Services tab: businesses can submit a registration form; our team contacts them by phone/WhatsApp. No payments or purchases in the app.
- The app is set to "Indonesian" by default; switch to English with the globe button at the top right.
```

## 3. Age Rating questionnaire (2025 format)
- Parental controls: No. Age assurance: No.
- Unrestricted web access: No. In-app purchases: No. Gambling / contests / loot boxes: No.
- User-generated content: Yes. Messaging and chat: Yes. Advertising: No.
- Violence, sexual content, nudity, profanity, horror, drugs/alcohol/tobacco, simulated gambling, medical/treatment info: None.
- Health or wellness topics: No.
- Expected result: 13+ (because of UGC and chat). The Terms say 18+ or with a parent; if Apple offers "override to a higher age", choose 16+ only if Pak D prefers.

## 4. App Privacy (nutrition label)
Tracking: **No** (no data used for tracking, no third-party ads or analytics SDKs).

| Data type | Collected | Linked to user | Purpose |
|---|---|---|---|
| Contact Info > Name | Yes | Yes | App Functionality |
| Contact Info > Email Address | Yes | Yes | App Functionality (sign-in, friend matching) |
| Contact Info > Phone Number | Yes (optional) | Yes | App Functionality |
| Contacts | Yes (optional, hashed, deleted within 24 h) | Yes | App Functionality |
| User Content > Photos or Videos | Yes | Yes | App Functionality |
| User Content > Emails or Text Messages | Yes (in-app chat) | Yes | App Functionality |
| User Content > Other User Content | Yes (posts, comments, communities, lost pet reports) | Yes | App Functionality |
| Location > Precise Location | Yes (only live location, opt-in) | Yes | App Functionality |
| Location > Coarse Location | Yes (nearby map, opt-in) | Yes | App Functionality |
| Identifiers > User ID | Yes | Yes | App Functionality |
| Other Data | Yes (merchant applicants only: business details, KTP/deed document) | Yes | App Functionality |
| Health, Financial, Purchases, Browsing/Search history, Usage data, Diagnostics, Sensitive info | No | | |
| Device ID (notification installation ID) | Yes | Yes | App functionality |

## 5. Pricing, availability, export
- Price: Free. Availability: Indonesia (add more countries later).
- Encryption: already declared in the build (`ITSAppUsesNonExemptEncryption = false`), so no question in App Store Connect.
- Build: pick the latest TestFlight build (0.7.1, 10xx).
