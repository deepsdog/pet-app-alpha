# App Store Connect: Kumpaw (iOS) listing and forms

Bundle ID `com.qodetech.kumpaw` · SKU `kumpaw` · Developer: PT Qode Tech Indonesia.
Primary language: Indonesian; localization added: English (U.S.).
The iOS build hides demo merchants, "segera hadir" and Premium (guidelines 2.1/2.2), so nothing below mentions them.
Store text leads with Kumpaw's own features (lost pets, live location, map, communities, pet services) and never names other apps or their feature names (Instagram, Stories, Reels): guideline 4.1 and Pak D 2026-12-24.

## 1. App Information (once)
| Field | Value |
|---|---|
| Name (ID) | `Kumpaw: Komunitas Anabul` |
| Name (EN) | `Kumpaw: Pet Owner Community` |
| Subtitle (ID, max 30) | `Pet hilang, peta & komunitas` |
| Subtitle (EN, max 30) | `Lost pets, maps & communities` |
| Primary category | Social Networking |
| Secondary category | Lifestyle |
| Content rights | Does not contain, show, or access third-party content |
| Privacy Policy URL (ID) | https://kumpaw.pages.dev/legal/privacy.html |
| Privacy Policy URL (EN) | https://kumpaw.pages.dev/legal/en/privacy.html |

## 2. Version page (1.0.0)
| Field | ID | EN |
|---|---|---|
| Support URL | https://kumpaw.pages.dev/support.html | https://kumpaw.pages.dev/support-en.html |
| Marketing URL | https://kumpaw.pages.dev | https://kumpaw.pages.dev |
| Copyright | `2026 PT Qode Tech Indonesia` | same |

### Promotional text (max 170)
ID:
```
Anabul hilang? Umumkan ke pemilik hewan di sekitar dan bagikan lokasi live ke teman selama 15, 30, atau 60 menit saat mencarinya.
```
EN:
```
Lost your pet? Alert pet owners nearby and share your live location with friends for 15, 30 or 60 minutes while you search.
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
Kumpaw adalah tempat berkumpul pemilik anabul (anak bulu) di Indonesia: saling bantu, saling kenal, dan saling jaga.

ANABUL HILANG
Umumkan hewan yang hilang ke pemilik hewan di sekitar, lengkap dengan foto dan area terakhir terlihat. Warga sekitar bisa mengirim laporan "Saya melihatnya".

LOKASI LIVE UNTUK TEMAN
Bagikan lokasi tepatmu ke teman selama 15, 30, atau 60 menit, misalnya saat jalan pagi atau mencari hewan yang hilang. Teman melihatnya di peta dengan tombol rute. Hanya teman yang bisa melihat, tidak ada riwayat perjalanan, dan bisa dihentikan kapan saja.

PETA SEKITAR
Lihat kelompok pemilik hewan di dekatmu tanpa membuka lokasi tepat, serta usaha layanan hewan yang sudah terverifikasi. Berbagi area selalu atas pilihanmu dan mati otomatis setelah 24 jam.

KOMUNITAS
Gabung atau buat komunitas seperti "Kucing Bekasi" atau "Corgi Lovers", ngobrol, lalu atur kopdar bareng.

LAYANAN HEWAN
Klinik, grooming, pet shop, dan penitipan dapat mendaftar gratis dari tab Layanan dan tampil di peta setelah diverifikasi tim Kumpaw.

TEMAN & CHAT
Temukan teman yang sudah memakai Kumpaw lewat email, lalu ngobrol langsung.

ANABUL
Unggah foto dan video anabul, beri reaksi (Suka, Gemas, Lucu, Kagum, Sedih, Tos kaki), balas komentar, pakai tagar, dan simpan unggahan favorit. Pilih hewan kesukaanmu supaya feed mendahulukannya. Pilih siapa yang bisa melihat setiap unggahan: teman saja atau publik. Kirim Flash, foto instan dari kamera yang hilang setelah dibuka atau dalam 24 jam.

PRIVASI DIUTAMAKAN
Lokasi peta hanya berupa area perkiraan, buku kontak tidak disimpan, kamu bisa melapor dan memblokir pengguna, dan akun bisa dihapus kapan saja dari aplikasi.

Untuk usia 13 tahun ke atas; di bawah 18 tahun dengan izin orang tua atau wali. Tersedia dalam Bahasa Indonesia dan English.
```

### Description (EN)
```
Kumpaw is where pet owners in Indonesia meet, help each other and look out for each other's pets.

LOST PETS
Alert nearby pet owners when a pet goes missing, with a photo and the area where it was last seen. People nearby can send "I saw it" reports.

LIVE LOCATION FOR FRIENDS
Share your exact location with friends for 15, 30 or 60 minutes, for example on a morning walk or while searching for a lost pet. Friends see it on a map with a directions button. Only friends can see it, no travel history is kept, and you can stop at any time.

NEARBY MAP
See groups of pet owners near you without revealing your exact location, plus verified pet businesses. Sharing is always your choice and turns off automatically after 24 hours.

COMMUNITIES
Join or start communities such as "Kucing Bekasi" or "Corgi Lovers", chat and plan meetups together.

PET SERVICES
Clinics, groomers, pet shops and pet hotels can register for free from the Services tab and appear on the map once verified by the Kumpaw team.

FRIENDS & CHAT
Find friends who already use Kumpaw by email, then chat with them.

PETS
Post photos and videos of your pets, react (Like, Adorable, Funny, Amazed, Sad, Paw five), reply to comments, use hashtags and save your favourite posts. Pick your favourite animals and the feed shows them first. Choose who sees each post: friends only or public. Send a Flash, an instant camera photo that disappears once opened or within 24 hours.

PRIVACY FIRST
The nearby map only uses an approximate area, your address book is never stored, you can report and block users, and you can delete your account at any time in the app.

For ages 13 and over; under 18 with the consent of a parent or guardian. Available in Indonesian and English.
```

### Screenshots
iPhone 6.9" display, 1290x2796 PNG, upload in this order: `screenshots/id/*.png` for Indonesian, `screenshots/en/*.png` for English.
Current set (27 Dec, 1.0.0): 1 lost pets · 2 live location · 4 communities · 5 pet feed · 6 pet profile. `3_services` (verified clinics) is left out while production has no verified merchants: it would show businesses that do not exist (guideline 2.3.3); it is still generated in tool/appstore/raw, so add its caption back in tool/appstore_frames.py once real merchants are listed. A map screenshot is left out because map tiles cannot be drawn in the offline screenshot test.
Regenerate: `flutter test tool/appstore_test.dart --update-goldens && python3 tool/appstore_frames.py`.
iPad screenshots are not needed (iPhone only, TARGETED_DEVICE_FAMILY = 1).

### App Review Information
- Sign-in required: Yes. User name / password: demo account `appreview@kumpaw.example` (email login; not a real mailbox), with sample pets, one friend and a chat. The password is only in App Store Connect, never in this repository.
- Contact: Pak D's name, phone, and goodsamaritanscompany@gmail.com.
- Notes (EN):
```
Kumpaw is a social app for pet owners in Indonesia, for users aged 13 and over (13 to 17 with the consent of a parent or guardian). Sign in with the demo account above (email login) or with Sign in with Apple. The demo account has sample pets, one friend ("Sari Demo") and a chat.
- First sign-in: a new account must accept the Terms and the Privacy Policy before the app opens.
- Language: the app starts in Indonesian; switch to English with the globe button at the top right.
- Account deletion: Home tab > scroll down > "Delete account".
- Report/block: post menu, chat menu or profile menu > "Report" / "Block". Reports are reviewed by our team; abusive words are filtered.
- Live location: Home tab > "Live location" card. Opt-in for 15/30/60 minutes, foreground only, visible only to accepted friends. No background location.
- Services tab: businesses can submit a registration form; our team contacts them by phone/WhatsApp. No payments or purchases in the app.
```

## 3. Age Rating questionnaire (2025 format)
- Parental controls: No. Age assurance: No.
- Unrestricted web access: No. In-app purchases: No. Gambling / contests / loot boxes: No.
- User-generated content: Yes. Messaging and chat: Yes. Social media: Yes. Shared location: Yes. Advertising: No.
- Violence, sexual content, nudity, profanity, horror, drugs/alcohol/tobacco, simulated gambling, medical/treatment info: None.
- Health or wellness topics: No.
- Minimum age decided by Pak D 2026-12-27: 13+ (under 18 with parent/guardian consent, per Terms, Privacy and sign-up checkbox). The questionnaire gives 13+ (UGC and chat); no override needed.

## 4. App Privacy (nutrition label)
Tracking: **No** (no data used for tracking, no third-party ads or analytics SDKs).

| Data type | Collected | Linked to user | Purpose |
|---|---|---|---|
| Contact Info > Name | Yes | Yes | App Functionality |
| Contact Info > Email Address | Yes (incl. Apple relay address with Hide My Email) | Yes | App Functionality (sign-in, friend matching) |
| Contact Info > Phone Number | Yes (optional) | Yes | App Functionality |
| Contacts | Yes (optional, hashed, deleted within 24 h) | Yes | App Functionality |
| User Content > Photos or Videos | Yes | Yes | App Functionality |
| User Content > Emails or Text Messages | Yes (in-app chat) | Yes | App Functionality |
| User Content > Other User Content | Yes (pet profiles incl. microchip number, posts, comments, Flash reactions, communities, lost pet reports) | Yes | App Functionality |
| Location > Precise Location | Yes (live location, opt-in; business pin for merchants who choose "Show on map") | Yes | App Functionality |
| Location > Coarse Location | Yes (nearby map, opt-in) | Yes | App Functionality |
| Identifiers > User ID | Yes | Yes | App Functionality |
| Other Data | Yes (merchant applicants only: business details, KTP/deed document) | Yes | App Functionality |
| Usage Data > Product Interaction | Yes (saved posts, posts viewed in the feed and for how long, when Activity was last opened) | Yes | App Functionality, Product Personalization |
| Identifiers > Device ID (notification installation ID, only with phone notifications) | Yes | Yes | App Functionality |
| Health, Financial, Purchases, Browsing/Search history, Advertising data, Diagnostics, Sensitive info | No | | |

Checked against Privacy Policy v1.19 (28 Dec 2026). Search words are sent to the server but not stored, so Search History stays No. Server access logs (IP, device type) kept by the hosting provider for security only are not linked to an account profile and are not used for analytics, so Diagnostics stays No; switch to Diagnostics > Other Diagnostic Data, Not linked, if Apple asks.

## 5. Pricing, availability, export
- Price: Free. Availability: Indonesia (add more countries later).
- Encryption: already declared in the build (`ITSAppUsesNonExemptEncryption = false`), so no question in App Store Connect.
- Build: pick the latest TestFlight build of 1.0.0.
