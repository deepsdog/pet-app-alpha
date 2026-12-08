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
| Closed alpha | Real-device tests of 0.4–0.7, legal review (UU PDP, PSE registration) | Supabase project, Android build |
| Next stage | Communities, places directory, adoption, health card | Closed alpha feedback |

## Standing privacy gates (from the handoff, section 6)
Default invisible; explicit opt-in; coarse location only; no background tracking; live location only future opt-in with server-enforced expiry; never expose home address or precise coordinates; block/report everywhere users can contact each other; rate limits; retention and deletion; automated negative tests for every new table and RPC before release.
