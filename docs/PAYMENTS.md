# Online payments (DOKU Checkout)

Status: built, **off**. No DOKU account, keys or deployment yet. Turning it on needs Pak D's approval.

## What is sold where
| Item | Payment | iOS app | Android app | Web |
| --- | --- | --- | --- | --- |
| Booking of a real-world service | DOKU | yes (guideline 3.1.3(e)) | yes (physical services must not use Play billing) | yes |
| Featured listing ("Tampil utama") | DOKU | **no**, not shown | **no**, not shown | yes |
| Premium | App Store / Play billing only | not built | not built | not built |

Apple 3.1.3(g) requires in-app purchase for ads displayed in the same app. Google's policy does not name such ads, so the app takes the cautious reading. Do not add text or links about the web price to the mobile apps (Apple 3.1.1(a), Google Payments policy section 4).

## Flow
1. The app calls `payment-checkout` with the user's session. `create_payment_order` checks ownership and takes the price from the database.
2. The function asks DOKU for a checkout page (60 minutes) and the app opens it.
3. DOKU calls `payment-webhook`. The signature, environment and amount must match; `apply_payment` then marks the booking paid or extends `featured_until`. Repeats are harmless.
4. When the Layanan tab loads, open orders are re-checked with DOKU, in case a notification was lost.

Booking money is split by DOKU Split Settlement: the business's share goes to its own bank account, so Kumpaw does not hold it. The split applies to the amount after DOKU's fee, so both sides bear the fee in proportion. **If a settlement ID is wrong, DOKU still takes the payment and sends all of it to Kumpaw's main account**: check the ID before enabling a business.

## Sandbox
1. Create a DOKU sandbox account; note Client ID and Secret Key.
2. Set Edge Function secrets: `DOKU_ENV=sandbox`, `DOKU_CLIENT_ID`, `DOKU_SECRET_KEY`, `DOKU_PLATFORM_SETTLEMENT_ID` (needed for bookings). Never in the app or this public repository.
3. Deploy: `supabase functions deploy payment-checkout` and `supabase functions deploy payment-webhook --no-verify-jwt`.
4. `update private.settings set value = 1 where key = 'payments_mode';` Only accounts in `private.admins` see it.
5. The directory must be open (`MERCHANTS_LIVE=true`) to see the buttons. Pay in https://sandbox.doku.com/integration/simulator/.

Not verified until a sandbox account exists: a real DOKU checkout page, a real notification, the split. The tests use a simulated DOKU.

## Going live
Activated DOKU business account, production secrets, `DOKU_ENV=production`, then `payments_mode = 2`. Both must match or checkout is refused. Before that: update `legal/payments.md` and `legal/merchant.md` (they say payment is not active), and settle tax invoices and record retention.

## Operations (SQL editor)
```sql
-- Let a business receive booking payments (Bank Settlement ID from DOKU)
select private.admin_set_merchant_settlement('<merchant uuid>', '<id>');
-- Money received that could not be applied: refund or fix
select * from public.payment_orders where review_reason is not null;
-- After refunding in the DOKU dashboard
select private.admin_mark_refunded('<invoice number>');
-- Stop all new payments immediately
update private.settings set value = 0 where key = 'payments_mode';
```
A refund of a featured listing does not shorten `featured_until`; change it by hand.

Tests: `supabase/tests/payments.test.sql`, `deno test supabase/functions/tests`, `test/payments_test.dart`.
