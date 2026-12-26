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

## Open question: may DOKU pay merchants directly?
**Not confirmed. Do not switch on booking payments before DOKU confirms it in writing.** Read on 2026-12-26:
- The code uses DOKU [Split Settlement](https://developers.doku.com/accept-payments/finance-and-settlement/split-settlement), which DOKU suggests for marketplaces, but that page has no rule about accounts owned by third parties.
- DOKU's [account rules](https://docs.doku.com/get-started/manage-business/manage-finances) say a settlement account must be in the name of the registered business (Kumpaw's) or an owner in its documents. Otherwise a fund transfer authorisation letter is needed, and rejection is "highly likely".
- Other DOKU routes to ask about: [Bulk Registration Bank](https://developers.doku.com/accept-payments/finance-and-settlement/bulk-registration-bank) (uses an instruction letter), Sub-Account V2 and Partnership (each merchant onboarded). Both of the last two are activated through DOKU sales.
- The split is calculated after DOKU's fee, so with percentages the merchant shares the fee. Whether Kumpaw can bear all of it is not documented.
- If a settlement ID is wrong, DOKU still takes the payment and sends **all** of it to Kumpaw's main account.

## Merchant bank account form (migration 031)
Hidden until `payout_form_open = 1`. The owner of a verified business enters bank, account number, holder name and holder type (Layanan > Terima pembayaran). An administrator checks it in Layanan > Rekening merchant, registers it with the provider and enters the settlement ID, or asks for a correction. Any change to the account stops online payment for that business until it is checked again. Owners see only the last four digits.

These are the bank fields DOKU asks for; bank code, currency (IDR) and country (ID) are filled in when registering. If DOKU requires each merchant to be onboarded, more documents are needed and the form must be extended.

Before opening it: the provider is chosen, the privacy policy names bank data and the provider, and the merchant terms state the commission.
```sql
update private.settings set value = 1 where key = 'payout_form_open';
```

## Sandbox
1. Create a DOKU sandbox account; note Client ID and Secret Key.
2. Set Edge Function secrets: `DOKU_ENV=sandbox`, `DOKU_CLIENT_ID`, `DOKU_SECRET_KEY`, `DOKU_PLATFORM_SETTLEMENT_ID` (needed for bookings). Never in the app or this public repository.
3. Deploy: `supabase functions deploy payment-checkout` and `supabase functions deploy payment-webhook --no-verify-jwt`.
4. `update private.settings set value = 1 where key = 'payments_mode';` Only accounts in `private.admins` see it.
5. The directory must be open (`MERCHANTS_LIVE=true`) to see the buttons. Pay in https://sandbox.doku.com/integration/simulator/.

Not verified until a sandbox account exists: a real DOKU checkout page, a real notification, the split. The tests use a simulated DOKU.

## Going live
DOKU's written confirmation (see above), activated DOKU business account, production secrets, `DOKU_ENV=production`, then `payments_mode = 2`. Both must match or checkout is refused. Before that: update `legal/payments.md` and `legal/merchant.md` (they say payment is not active), and settle tax invoices and record retention.

## Operations (SQL editor)
```sql
-- Normally done in the app (Rekening merchant); by hand if needed
select private.admin_set_merchant_settlement('<merchant uuid>', '<id>');
-- Money received that could not be applied: refund or fix
select * from public.payment_orders where review_reason is not null;
-- After refunding in the DOKU dashboard
select private.admin_mark_refunded('<invoice number>');
-- Stop all new payments immediately
update private.settings set value = 0 where key = 'payments_mode';
```
A refund of a featured listing does not shorten `featured_until`; change it by hand.

Tests: `supabase/tests/payments.test.sql`, `supabase/tests/payout_accounts.test.sql`, `test/payout_test.dart`, `deno test supabase/functions/tests`, `test/payments_test.dart`.
