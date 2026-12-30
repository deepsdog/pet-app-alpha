# Kumpaw Premium (migration 041)

Decided by Pak D 2026-12-28: Rp29,000 per month or Rp290,000 per year (12 months for the price of 10), sold through Google Play and the App Store first; QRIS on kumpaw.id may follow. New subscribers of the monthly plan pay Rp9,000 for each of the first 3 months, then Rp29,000; of the yearly plan Rp230,000 for the first year, then Rp290,000 (Pak D, same day). **Sales are off.**

## How it works
1. The app reads `my_premium()`: price, sales switches, own subscription.
2. The user buys in the store sheet. The user id is passed to the store (`appAccountToken` / `obfuscatedAccountId`).
3. The app sends the transaction id (Apple) or purchase token (Google) to the Edge Function `premium-verify`, which asks the store and writes the answer with `admin_apply_subscription` (service role only). Only then does the app tell the store that the purchase was delivered. Google refunds purchases that are not confirmed within 3 days.
4. Renewals, cancellations and refunds: there are no store webhooks. The app asks the server to check again once a day while Premium runs and hourly after it ends (up to 60 days), when it is opened.

One store subscription serves one Kumpaw account. Test purchases (TestFlight, App Review, Google licence testers) also give Premium and are marked `is_test`.

## Before opening sales
- [ ] Pull requests #60 (community rule, 039) merged: the page promises "Buat komunitas kapan saja" to members.
- [ ] Store accounts in the name of PT Platform Legalindo Nusantara ("PT Legalindo"), the seller of everything Kumpaw sells (Pak D 2026-12-31, replaces PT Qode Tech Indonesia). The policies still name PT Qode Tech Indonesia as operator. The Google Play account is personal today.
- [ ] Policies updated and new version published: legal/payments.md ("Pengguna tidak membayar apa pun kepada Kumpaw"), terms (subscription, renewal, refunds through the store, buyers aged 13-17), privacy (store, product, purchase reference, dates). Store privacy declarations: purchase history.
- [ ] App Store Connect: Paid Apps agreement, bank and tax; Small Business Program; subscription group "Kumpaw Premium" with the products below; a link to the terms in the app description. On the monthly product, an introductory offer "Pay as you go": Rp9,000, 1 month, 3 periods. On the yearly product, an introductory offer of Rp230,000 for the first year. The first subscription is submitted together with an app version.
- [ ] Google Play Console: payments profile; the two subscriptions below, each with one auto-renewing base plan. On the monthly base plan also one offer for new customers: a recurring price of Rp9,000 for 3 monthly payments; on the yearly one Rp230,000 for 1 yearly payment. No other offers.
- [ ] Repository secrets, then run the Supabase workflow (mode "jalankan"):
  - `APPSTORE_IAP_ISSUER_ID`, `APPSTORE_IAP_KEY_ID`, `APPSTORE_IAP_KEY_P8`: App Store Connect > Users and Access > Integrations > In-App Purchase. Not the App Store Connect API key.
  - `PLAY_SERVICE_ACCOUNT_JSON`: Google Cloud service account, invited in Play Console with permission to view financial data and manage orders and subscriptions.
- [ ] Test purchase, renewal, cancellation and restore on a real Android phone and iPhone. Nothing has been tested against the real stores yet.

| Product id (both stores) | Period | Price |
| --- | --- | --- |
| `kumpaw_premium_monthly` | 1 month | Rp29,000 |
| `kumpaw_premium_yearly` | 1 year | Rp290,000 |

The page shows the offer that the store returns for this user, so someone who already used it sees the normal prices. `premium_intro_month_idr`, `premium_intro_year_idr` (0 = none) and `premium_intro_months` in `private.settings` are only shown while the store has not answered; change them together with the offers in both stores.

Rp29,000 and Rp290,000 have never been charged. The page therefore calls them normal prices after the introductory period, never earlier prices.

In the first year a new monthly subscriber pays Rp288,000 (3 x 9,000 + 9 x 29,000). The first year on the yearly plan costs Rp230,000 (3 x 9,000 + 7 x 29,000), so two months stay free.

## Switches (SQL editor)
```sql
update private.settings set value = 1 where key = 'premium_sales_android';
update private.settings set value = 1 where key = 'premium_sales_ios';
```
0 closes sales again; running subscriptions stay. For App Review the iOS switch must be on, otherwise the iPhone app hides Premium.
