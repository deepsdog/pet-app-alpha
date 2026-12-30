# Online payment through DOKU (migration 049)

Only the Pro plan, Kumpaw's own income, is paid here. Customers pay businesses directly (Pak D 2026-12-26: Kumpaw holds no users' money). Seller and owner of the DOKU account: PT Platform Legalindo Nusantara (Pak D 2026-12-31). **Off until switched on below.** Never tested against the real DOKU yet.

## How it works
1. Web > Layanan > plan > bill > "Bayar online" calls `payment-checkout`. The database checks the owner and the bill (`start_online_payment`); the amount comes from the bill, never from the app.
2. The function asks DOKU for a Checkout page (60 minutes) and sends the user there.
3. DOKU calls `payment-webhook`. Its HMAC signature is checked, then `apply_online_payment` confirms the bill and extends Pro, once.
4. If the call is late or lost, returning to the bill or "Cek pembayaran" asks DOKU for the status.

Wrong amount, second payment, refund, or a deleted owner: status `review`, shown to the administrator; the plan does not change.

`private.settings.payments_mode`: 0 off, 1 sandbox (only the administrator's Rp10,000 test; merchants see nothing), 2 live. It must agree with the secret `DOKU_ENV`, or no page is opened.

## Sandbox test
1. Edge Function secrets, entered by Pak D in the Supabase dashboard, never in chat or the repository: `DOKU_CLIENT_ID`, `DOKU_SECRET_KEY` (sandbox dashboard > API Keys). `DOKU_ENV` may stay empty: that means sandbox.
2. In the DOKU dashboard, Notification URL of each payment method: `https://betqztaxtkyzuxjurljy.supabase.co/functions/v1/payment-webhook`. The path must match the one the function sends.
3. `update private.settings set value = 1 where key = 'payments_mode';`
4. Administrator, Layanan > Langganan merchant > "Uji pembayaran Rp10.000"; pay in DOKU's simulator (https://sandbox.doku.com/integration/simulator/). "Uji terakhir: berhasil dan tercatat" means that the whole chain works.

## Going live (needs Pak D's explicit yes)
- [ ] Sandbox test passed, including the notification without "Cek hasil uji".
- [ ] DOKU has approved the production account and the payment methods for Kumpaw / kumpaw.id, not only for another PT Legalindo service.
- [ ] PT Platform Legalindo Nusantara: business classification and PSE registration cover Kumpaw; invoices and VAT decided; relation with PT Qode Tech Indonesia (operator in the policies) settled in writing.
- [ ] Policies v1.25 published.
- [ ] Production `DOKU_CLIENT_ID`, `DOKU_SECRET_KEY`, `DOKU_ENV` = `production`; production Notification URL.
- [ ] `payments_mode` = 2, then one real Rp10,000 test from the administrator card.

Stop at any time: `payments_mode` = 0. Pages that are already open can still be paid and are still counted.

DOKU documentation (read 2026-12-30): https://developers.doku.com/accept-payments/doku-checkout/integration-guide/backend-integration, https://developers.doku.com/get-started-with-doku-api/notification/override-notification-url
