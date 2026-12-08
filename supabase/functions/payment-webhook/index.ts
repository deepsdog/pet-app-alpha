// payment-webhook — STUB. Not deployed, no keys, no provider integrated.
//
// Purpose (future): receive payment notifications from a BI-licensed gateway
// (Midtrans or Xendit), verify them, and update public.bookings.payment_status
// / public.subscriptions using the service role. Clients can never set these
// fields themselves (enforced by migration 006).
//
// Required before enabling (needs product-owner approval and a signed
// merchant agreement with the gateway):
//   1. Store the gateway secret ONLY as a Supabase Edge Function secret
//      (supabase secrets set ...). Never in the app or the repository.
//   2. Verify every notification:
//        Midtrans: signature_key = SHA512(order_id + status_code + gross_amount + ServerKey)
//        Xendit:   x-callback-token header equals the dashboard callback token
//      and re-check the transaction status with the gateway API before trusting it.
//   3. Make updates idempotent (same payment_ref processed once) and log them.
//   4. Map statuses: settlement/capture/PAID -> 'paid'; pending -> 'pending';
//      deny/cancel/expire/FAILED -> 'failed'; refund -> 'refunded'.
//   5. Add pgTAP + integration tests with the gateway sandbox.
//
// Until then this endpoint refuses everything.
Deno.serve(() =>
  new Response(JSON.stringify({ error: "payments_not_enabled" }), {
    status: 501,
    headers: { "content-type": "application/json" },
  })
);
