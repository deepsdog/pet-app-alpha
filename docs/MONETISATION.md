# Monetisation foundations (0.4.1-dev)

Model approved 2026-12-08: users free, businesses pay. See docs/ROADMAP.md (M1–M5).

## What is built
| Stage | Built | Not built (needs approval/contracts) |
| --- | --- | --- |
| M1 Merchant listing | Business registration (max 3 per account), verification status, verified-only map listing, "Sponsored" label for featured listings, promos (max 3 active, ≤10 km, ≤31 days) delivered only to users who opted in and currently share an area; consent changes logged | Paid featuring checkout; merchant web portal |
| M2 Booking commission | Booking request → merchant confirms with price → commission computed server-side (default 10%, range 0–15%); cancellation of unpaid bookings | Online payment (Midtrans/Xendit), payouts, refunds, invoices |
| M3 Sponsorship | `sponsored_campaigns` table (administrator-managed, read-only for users) | Contest/event screens |
| M4 Premium | `subscriptions` table, `is_premium()`; "coming soon" card | Purchase flow (app-store billing rules apply) |
| M5 Affiliates | `affiliate_partners` table with mandatory disclosure text | Partner screens |

## Server-only operations (SQL editor or service role)
```sql
-- Verify / reject / suspend a business after checking documents (NIB, address, licence for vets)
select private.admin_set_merchant_status('<merchant uuid>', 'verified');
-- Featured placement for N days (only after payment is received outside the app for now)
select private.admin_feature_merchant('<merchant uuid>', 30);
-- Commission rate for new bookings (0.10–0.15 approved)
update private.settings set value = 0.12 where key = 'commission_rate_default';
```
Clients can never verify, feature, mark paid or grant premium (tested in supabase/tests/merchants.test.sql).

## Payments (stub)
- `supabase/functions/payment-webhook/index.ts` returns 501; it documents signature verification for Midtrans/Xendit. Not deployed.
- `lib/services/payments.dart`: `PaymentsNotEnabled`. The app tells users to pay the business directly.
- Before enabling: product-owner approval, gateway merchant agreement, secrets stored only as Edge Function secrets, sandbox tests.

## Compliance items to settle before charging money
- PSE private-scope registration (Kominfo/Komdigi) and e-commerce rules (PP 80/2019): business identity, transaction records, complaint channel.
- Payment only via BI-licensed gateway; no funds held by the company without the proper licence.
- UU PDP: promos are opt-in (default off), withdrawable, logged; merchants never see which users received a promo.
- Sponsored and affiliate content clearly labelled.
- Transaction record retention: account deletion currently deletes the user's bookings (cascade). Before payments go live, paid bookings must be retained/anonymised for the legally required period instead of deleted. Decision needed.
- Vet listings: consider requiring a practice licence (SIP drh) at verification.
- Policies (privacy, terms, community, merchant, promotions, payments/refunds) are drafted separately; set `LEGAL_BASE_URL` once published.
