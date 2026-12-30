# Monetisation foundations (0.4.1-dev)

Model approved 2026-12-08: users free, businesses pay. See docs/ROADMAP.md (M1–M5).

## Merchant plan (2026-12-26, migration 034)
Pak D replaced the booking commission with a monthly plan. Customers pay businesses directly; Kumpaw never holds their money.

| Plan | Price | Contents |
| --- | --- | --- |
| First 3 months | free, once per business | everything in Pro |
| Dasar | free | map, category list, call and route buttons |
| Pro | Rp199,000 per month | shown first ("Bersponsor"), promos, bookings |

- Pro = `merchants.featured_until` in the future. It ends by itself; nothing has to run.
- The merchant makes a bill on the web (Layanan > Paket usaha saya), transfers with the code and presses "Saya sudah transfer". An administrator checks the bank statement and presses "Uang sudah masuk" in Layanan > Langganan merchant. No bill can be made until the administrator has entered Kumpaw's bank account there.
- Sold on the web only. The mobile apps show no price, bill or hint to pay elsewhere (App Store 3.1.1/3.1.3, Google Play Payments). iOS also has no promo tools; bookings (real-world services) are available everywhere.
- Paid by bank transfer (confirmed by an administrator) or online through DOKU (migration 049, off until `payments_mode` = 2): docs/PAYMENTS.md.
- Price and free months: `pro_price_idr`, `pro_trial_months` in `private.settings`.
- Not built: tax invoices, reminders to merchants by email (administrators can send a WhatsApp from the plan list), paying by gateway.

## Merchant discounts for Premium users (2026-12-27, migration 037)
- Any verified business can offer up to 3 discounts to Premium users, on Dasar or Pro, without fee or commission. The business bears the discount and is paid directly.
- Agreement: legal/merchant.md section 5, accepted in the app with every offer. When that text changes, change `memberDiscountTermsVersion` in lib/services/member_discounts.dart.
- The member shows a 6-digit code (15 minutes, one use); the business checks it in the app. Limits in `private.settings`: `max_member_offers_per_merchant`, `max_member_codes_per_day`, `max_member_code_checks_per_day`.
- Premium is built but not on sale yet (docs/PREMIUM.md). For a test account, in the SQL editor:
```sql
insert into public.subscriptions(user_id, plan, status, current_period_end)
values ('<user uuid>', 'premium', 'active', now() + interval '30 days')
on conflict (user_id) do update set status = 'active', current_period_end = excluded.current_period_end;
```

## What is built
| Stage | Built | Not built (needs approval/contracts) |
| --- | --- | --- |
| M1 Merchant listing | Business registration (max 3 per account), verification status, verified-only map listing, "Sponsored" label for featured listings, promos (max 3 active, ≤10 km, ≤31 days) delivered only to users who opted in and currently share an area; consent changes logged | Paid featuring checkout; merchant web portal |
| M2 Booking commission | Booking request → merchant confirms with price → commission 0 since migration 034; cancellation of unpaid bookings | Online payment (Midtrans/Xendit), payouts, refunds, invoices |
| M3 Sponsorship | `sponsored_campaigns` table (administrator-managed, read-only for users) | Contest/event screens |
| M4 Premium | `subscriptions` table, `is_premium()`; Premium page and store purchases, switched off (041); merchant discounts (037) | Opening sales in the stores (docs/PREMIUM.md) |
| M5 Affiliates | `affiliate_partners` table with mandatory disclosure text | Partner screens |

## Server-only operations (SQL editor or service role)
```sql
-- Verify / reject / suspend a business after checking documents (NIB, address, licence for vets)
select private.admin_set_merchant_status('<merchant uuid>', 'verified');
-- Featured placement for N days (only after payment is received outside the app for now)
select private.admin_feature_merchant('<merchant uuid>', 30);
-- Price of the Pro plan per month (new bills only)
update private.settings set value = 199000 where key = 'pro_price_idr';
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
