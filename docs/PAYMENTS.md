# Online payment through DOKU (migration 049)

Only the Pro plan, Kumpaw's own income, is paid here. Customers pay businesses directly (Pak D 2026-12-26: Kumpaw holds no users' money). Seller and owner of the DOKU account: PT Platform Legalindo Nusantara (Pak D 2026-12-31). **Off until switched on below.** Never tested against the real DOKU yet.

## How it works
1. Web > Layanan > plan > bill > "Bayar online" calls `payment-checkout`. The database checks the owner and the bill (`start_online_payment`); the amount comes from the bill, never from the app.
2. The function asks DOKU for a Checkout page (60 minutes) and sends the user there.
3. DOKU calls `payment-webhook`. Its HMAC signature is checked, then `apply_online_payment` confirms the bill and extends Pro, once.
4. If the call is late or lost, returning to the bill or "Cek pembayaran" asks DOKU for the status.

Wrong amount, second payment, refund, or a deleted owner: status `review`, shown to the administrator; the plan does not change.

`private.settings.payments_mode`: 0 off; 1 sandbox and 2 real money, both only for the administrator's Rp10,000 test while merchants see nothing; 3 real money, open to merchants. It must agree with the secret `DOKU_ENV`, or no page is opened.

## Setup
Pak D chose on 2027-01-01 to skip the sandbox: the first payment is a real one of Rp10,000 by the administrator (mode 2). The sandbox stays possible: sandbox keys, no `DOKU_ENV`, mode 1.

1. DOKU has approved the account of PT Platform Legalindo Nusantara for Kumpaw / kumpaw.id, and payment methods (QRIS, virtual account) are active. DOKU wants the website to show products, policies, terms and contact without signing in: https://kumpaw.id/paket-usaha.html (`branding/web/paket-usaha.html`; keep its price and terms equal to the app and legal/merchant.md). Nothing the store apps show may link to it (store rules).
2. This code is merged (migration 049, functions deployed) and the web app is updated; the test button is in the app.
3. Edge Function secrets, entered by Pak D in the Supabase dashboard, never in chat or the repository: `DOKU_CLIENT_ID`, `DOKU_SECRET_KEY` (DOKU dashboard, Settings > Account > API Keys) and `DOKU_ENV` = `production`.
4. DOKU dashboard, Settings > Payment Settings, Notification URL of each active payment method: `https://betqztaxtkyzuxjurljy.supabase.co/functions/v1/payment-webhook`. **Do not overwrite a URL that another PT Legalindo service uses.** In that case give Kumpaw its own business in DOKU. (The function also sends the URL with each payment, but DOKU documents that its path must match the configured one.)
5. `update private.settings set value = 2 where key = 'payments_mode';`
6. Administrator, Layanan > Langganan merchant > "Uji dengan uang sungguhan Rp10.000", and pay. Wait a few minutes and reopen the page: "Uji terakhir: berhasil dan tercatat" without pressing "Cek hasil uji" proves the notification. If only "Cek hasil uji" works, the Notification URL is wrong.
7. Check that the payment and settlement appear in the DOKU dashboard. A refund of the test is made there.

## Opening to merchants (needs Pak D's explicit yes): `payments_mode` = 3
- [ ] Step 6 passed with the notification.
- [ ] Policies v1.25 published.
- [ ] PT Platform Legalindo Nusantara: business classification and PSE registration cover Kumpaw; invoices and VAT decided; relation with PT Qode Tech Indonesia (operator in the policies) settled in writing.

Stop at any time: `payments_mode` = 0. Pages that are already open can still be paid and are still counted.

DOKU documentation (read 2026-12-30): https://developers.doku.com/accept-payments/doku-checkout/integration-guide/backend-integration, https://developers.doku.com/get-started-with-doku-api/notification/override-notification-url
