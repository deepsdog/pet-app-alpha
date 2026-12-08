# Product roadmap (approved by product owner 2026-12-08)

Working title only; brand clearance pending. Identifiers (package, repository, database) stay unchanged until the brand is approved.

## Core (approved)
- Chat between owners
- Pet showcase (photos, bio, details)
- Owner profile
- Owners' locations on the map — opt-in, approximate area only

## Must-have for version 1
| Feature | Purpose | Privacy / safety gate |
| --- | --- | --- |
| Block, report | Safety baseline | Done in 0.3 (RPC, rate-limited, both directions) |
| Phone verification | Fewer fake accounts; makes rate limits and k-anonymity meaningful | Phone number never shown to other users; SMS provider cost needs owner approval |
| Lost & Found radius alerts | Retention, real-world usefulness | Last-seen location coarse (~1 km) unless owner opts in; alert radius limited; abuse reporting; auto-expiry |
| Playdate invites | Turns the map into real meetings | Only between accepted friends; meeting place is a public place chosen by the inviter, never the home location |
| Notifications | Chat, friend requests, lost-pet alerts | Opt-in per type; no location or message text in lock-screen previews by default |

## Retention priorities (approved 2026-12-08, after the v1 must-haves)
| Feature | Purpose | Privacy / safety gate |
| --- | --- | --- |
| Care reminders (vaccine, deworming, grooming, feeding) | Weekly reason to open the app; foundation for the health card | Health data private to the owner by default; local notifications preferred; no sharing without explicit consent |
| Pet diary and timeline (daily photos, weight, moments) | Personal data users do not want to leave | Private by default, per-entry visibility (only me / friends); EXIF stripped; export and deletion supported |
| Trusted neighbour pet sitter | Trust and practical value (e.g. mudik season) | Only between accepted friends at first; no home address in the app until both confirm; reviews and reporting; legal review of liability and payments before any paid sitting |

## Monetisation (approved 2026-12-08): users free, businesses pay
| Stage | Source | Mechanism | When | Compliance gate |
| --- | --- | --- | --- | --- |
| M1 | Merchant listing | Verified profile for vets, groomers, pet shops, cafés, hotels (~Rp199k/month); featured map placement; nearby promos | After ~5,000 active users in one city | Merchant verification; sponsored items clearly labelled; promos only to users who opted in (UU PDP) |
| M2 | Booking commission | 10–15% of grooming, hotel, vet and neighbour-sitter bookings | With the booking feature | Licensed payment gateway (Midtrans/Xendit, BI-licensed); PP 80/2019 e-commerce; PSE private-scope registration; refund policy |
| M3 | Brand sponsorship | Sponsored contests, events, challenges (no banner ads) | When the community is active | Sponsor disclosure; contest terms |
| M4 | Optional premium | ~Rp29–39k/month: unlimited diary, full health records, pedigree verification badge, statistics | After free features prove usage | Safety, chat and core discovery never behind a paywall; app-store billing rules |
| M5 | Affiliates and partnerships | Pet insurance, food subscriptions, health card export | Long term | Affiliate disclosure; insurance partner licensing |

Avoid: banner ads; charging for safety or chat; building a goods marketplace early.

Build status (0.4.1-dev): data model, RLS and app screens for M1–M5 foundations; payments are a stub (no gateway integration, no keys); featured placement, premium and payment status can only be set server-side by an administrator or a future verified payment webhook. Policies are drafted separately; the app links are placeholders.

## Backlog ideas (not approved for build yet)
Pet "bestie" friendships, playdate recap and rating, regular walk groups, daily challenges and streaks, weekly themed photo contests (sponsorable), area leaderboards, pet birthday reminders, ask-a-vet Q&A with verified vets, loyalty points with partner merchants.

## Next stage
- Communities and events (per species, per area)
- Pet-friendly place directory with reviews (merchant monetisation path)
- Adoption (shelter partnerships)
- Pet health card with vaccine reminders (retention)

## Implementation order
| Version | Scope | Depends on |
| --- | --- | --- |
| 0.4 | Owner profile, pet showcase with photos, friend requests, 1:1 chat for accepted friends | 0.3 hardening |
| 0.5 | Notifications (in-app + push via FCM/APNs), playdate invites | 0.4 friends; Firebase project |
| 0.6 | Lost & Found radius alerts | 0.5 notifications |
| 0.7 | Phone verification, CAPTCHA, moderation tools for reports | SMS provider (paid; approval) |
| 0.8 | Care reminders, pet diary and timeline | 0.5 notifications |
| 0.9 | Trusted neighbour pet sitter (free arrangement between friends) | 0.4 friends, 0.7 verification, legal review |
| Closed alpha | Real-device tests of 0.4–0.9, legal review (UU PDP, PSE registration) | Supabase project, Android build |
| Next stage | Communities, places directory, adoption, health card | Closed alpha feedback |

## Standing privacy gates (from the handoff, section 6)
Default invisible; explicit opt-in; coarse location only; no background tracking; live location only future opt-in with server-enforced expiry; never expose home address or precise coordinates; block/report everywhere users can contact each other; rate limits; retention and deletion; automated negative tests for every new table and RPC before release.
