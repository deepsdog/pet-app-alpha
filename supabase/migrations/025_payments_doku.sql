-- 025: online payments through DOKU Checkout (bookings and paid featured
-- listings). OFF by default: private.settings.payments_mode
--   0 = off (default)   1 = sandbox, administrators only   2 = live
-- The prices, the payer and what is being bought are decided here, never by
-- the app. Only the Edge Functions payment-checkout / payment-webhook
-- (service role) can attach a checkout page or mark an order paid.
-- Payment records keep no name, email or card data and survive account
-- deletion with the account link removed.
-- Premium is NOT sold here: digital features must use App Store / Google Play
-- billing. See docs/PAYMENTS.md.
begin;

insert into private.settings(key, value, note) values
  ('payments_mode',            0,      '0 off, 1 sandbox (administrators only), 2 live. Must match DOKU_ENV of the Edge Functions.'),
  ('listing_price_idr',        199000, 'Price of one featured listing period.'),
  ('listing_days',             30,     'Days per featured listing period.'),
  ('max_payment_orders_per_hour', 20,  'Checkout pages per account per hour.')
on conflict (key) do nothing;

alter table public.bookings drop constraint if exists bookings_payment_provider_check;
alter table public.bookings add constraint bookings_payment_provider_check
  check (payment_provider is null or payment_provider in ('midtrans','xendit','doku'));

create table if not exists public.payment_orders(
  id uuid primary key default gen_random_uuid(),
  invoice_number text not null unique,
  environment text not null check (environment in ('sandbox','production')),
  kind text not null check (kind in ('booking','listing')),
  payer_id uuid references public.profiles(id) on delete set null,
  merchant_id uuid references public.merchants(id) on delete set null,
  booking_id uuid references public.bookings(id) on delete set null,
  description text not null,
  amount_idr bigint not null check (amount_idr between 1000 and 100000000),
  commission_rate numeric(4,3) not null default 0 check (commission_rate between 0 and 0.15),
  listing_days int,
  status text not null default 'pending' check (status in ('pending','paid','expired','failed','refunded')),
  -- Set when money arrived but could not be applied: refund or fix by hand.
  review_reason text,
  checkout_url text,
  expires_at timestamptz,
  paid_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists payment_orders_payer on public.payment_orders(payer_id, created_at desc);
create unique index if not exists payment_orders_open_booking on public.payment_orders(booking_id)
  where status = 'pending' and kind = 'booking';
create unique index if not exists payment_orders_open_listing on public.payment_orders(merchant_id)
  where status = 'pending' and kind = 'listing';
alter table public.payment_orders enable row level security;
revoke all on public.payment_orders from anon, authenticated;
grant select on public.payment_orders to authenticated;
grant select on public.payment_orders to service_role;
drop policy if exists payment_orders_payer_read on public.payment_orders;
create policy payment_orders_payer_read on public.payment_orders for select to authenticated
  using (payer_id = auth.uid());
drop policy if exists no_anonymous_users on public.payment_orders;
create policy no_anonymous_users on public.payment_orders as restrictive for all to authenticated
  using (not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));

-- Every verified notification or status check, once per provider request.
create table if not exists private.payment_events(
  request_id text primary key,
  invoice_number text not null,
  environment text not null,
  status text not null,
  amount_idr bigint,
  outcome text not null,
  at timestamptz not null default now()
);

-- DOKU "Bank Settlement ID" per business. The business's share of a booking
-- goes straight from DOKU to its own bank account; Kumpaw never holds it.
create table if not exists private.merchant_settlement(
  merchant_id uuid primary key references public.merchants(id) on delete cascade,
  bank_settlement_id text not null check (bank_settlement_id ~ '^[A-Za-z0-9_-]{3,64}$'),
  added_at timestamptz not null default now()
);

create or replace function private.payment_environment(u uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case private.setting('payments_mode')::int
           when 2 then 'production'
           when 1 then case when private.is_admin(u) then 'sandbox' end
         end
$$;

-- What the caller can pay for now. Empty when payments are off.
create or replace function public.payment_options() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); env text := private.payment_environment(u);
begin
  if env is null then return jsonb_build_object('enabled', false); end if;
  return jsonb_build_object(
    'enabled', true,
    'sandbox', env = 'sandbox',
    'listing_price_idr', private.setting('listing_price_idr')::bigint,
    'listing_days', private.setting('listing_days')::int,
    'payable_bookings', coalesce((
      select jsonb_agg(b.id) from public.bookings b
        join private.merchant_settlement s on s.merchant_id = b.merchant_id
        join public.merchants m on m.id = b.merchant_id and m.verification_status = 'verified'
       where b.user_id = u and b.status = 'confirmed' and b.payment_status in ('unpaid','failed')), '[]'::jsonb),
    'pending_orders', coalesce((
      select jsonb_agg(o.id) from public.payment_orders o
       where o.payer_id = u and o.status = 'pending' and o.environment = env
         and o.checkout_url is not null and o.created_at > now() - interval '2 days'), '[]'::jsonb));
end $$;

-- Creates (or reuses) the order for a booking or a featured listing.
create or replace function public.create_payment_order(order_kind text, target uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  env text := private.payment_environment(u);
  b public.bookings;
  m public.merchants;
  existing public.payment_orders;
  new_id uuid := gen_random_uuid();
  amount bigint;
begin
  if env is null then raise exception 'Online payment is not active yet / Pembayaran online belum aktif'; end if;
  if target is null or order_kind is null or order_kind not in ('booking','listing') then
    raise exception 'Invalid payment / Pembayaran tidak valid';
  end if;
  perform private.consume('payment_order', private.setting('max_payment_orders_per_hour'), interval '1 hour');
  perform pg_advisory_xact_lock(hashtextextended('payment:' || order_kind || ':' || target::text, 0));

  if order_kind = 'booking' then
    select * into b from public.bookings x
     where x.id = target and x.user_id = u and x.status = 'confirmed' and x.payment_status in ('unpaid','failed');
    if b.id is null then raise exception 'This booking cannot be paid / Booking ini tidak dapat dibayar'; end if;
    if not exists (select 1 from private.merchant_settlement s where s.merchant_id = b.merchant_id) then
      raise exception 'This business does not accept online payment yet / Bisnis ini belum menerima pembayaran online';
    end if;
    select * into m from public.merchants x where x.id = b.merchant_id and x.verification_status = 'verified';
    if m.id is null then raise exception 'This business is not available / Bisnis ini tidak tersedia'; end if;
    amount := b.price_idr;
  else
    select * into m from public.merchants x
     where x.id = target and x.owner_id = u and x.verification_status = 'verified';
    if m.id is null then raise exception 'Only verified businesses / Hanya bisnis terverifikasi'; end if;
    amount := private.setting('listing_price_idr')::bigint;
  end if;

  select * into existing from public.payment_orders o
   where o.status = 'pending' and o.kind = order_kind
     and case when order_kind = 'booking' then o.booking_id = target else o.merchant_id = target end;
  if existing.id is not null then
    if existing.checkout_url is not null and existing.expires_at > now() + interval '5 minutes'
       and existing.amount_idr = amount and existing.environment = env and existing.payer_id = u then
      return existing.id;
    end if;
    -- A payment that still arrives for the old page is recorded and applied
    -- (or flagged for review) by apply_payment.
    update public.payment_orders set status = 'expired' where id = existing.id;
  end if;

  insert into public.payment_orders(id, invoice_number, environment, kind, payer_id, merchant_id, booking_id,
                                    description, amount_idr, commission_rate, listing_days)
  values (new_id, 'KMP' || upper(left(replace(new_id::text, '-', ''), 24)), env, order_kind, u, m.id, b.id,
          case when order_kind = 'booking' then left('Booking ' || b.service || ' - ' || m.name, 200)
               else left('Tampil utama ' || private.setting('listing_days')::int || ' hari - ' || m.name, 200) end,
          amount,
          case when order_kind = 'booking' then b.commission_rate else 0 end,
          case when order_kind = 'listing' then private.setting('listing_days')::int end);
  return new_id;
end $$;

------------------------------------------------------------------------------
-- Service role only (Edge Functions)
------------------------------------------------------------------------------
create or replace function public.payment_checkout_details(p_order uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'invoice_number', o.invoice_number, 'environment', o.environment, 'kind', o.kind,
    'amount_idr', o.amount_idr, 'commission_rate', o.commission_rate, 'status', o.status,
    'checkout_url', o.checkout_url, 'merchant_settlement_id', s.bank_settlement_id)
    from public.payment_orders o
    left join private.merchant_settlement s on s.merchant_id = o.merchant_id and o.kind = 'booking'
   where o.id = p_order
$$;

-- Stores the checkout page, or marks the order failed when p_url is null.
create or replace function public.attach_payment_checkout(p_order uuid, p_url text, p_expires_at timestamptz)
returns void language sql security definer set search_path = '' as $$
  update public.payment_orders
     set checkout_url = p_url, expires_at = p_expires_at,
         status = case when p_url is null then 'failed' else status end
   where id = p_order and status = 'pending'
$$;

-- Applies one verified payment result. Safe to repeat. Returns the outcome:
-- applied, review, duplicate, ignored, unknown_order, wrong_environment,
-- amount_mismatch.
create or replace function public.apply_payment(p_request_id text, p_invoice text, p_environment text,
                                                p_status text, p_amount bigint) returns text
language plpgsql security definer set search_path = '' as $$
declare o public.payment_orders; result text; reason text;
begin
  select * into o from public.payment_orders x where x.invoice_number = p_invoice for update;
  if exists (select 1 from private.payment_events e where e.request_id = p_request_id) then
    return 'duplicate';
  end if;
  if o.id is null then
    result := 'unknown_order';
  elsif o.environment is distinct from p_environment then
    result := 'wrong_environment';
  elsif p_status is distinct from 'SUCCESS' then
    -- On DOKU Checkout a FAILED attempt is not final: the customer can pick
    -- another method on the same page.
    result := 'ignored';
  elsif o.status in ('paid','refunded') then
    result := 'duplicate';
  elsif o.amount_idr is distinct from p_amount then
    update public.payment_orders set review_reason = 'amount_mismatch' where id = o.id;
    result := 'amount_mismatch';
  else
    if o.kind = 'booking' then
      update public.bookings b
         set payment_status = 'paid', payment_provider = 'doku', payment_ref = o.invoice_number, updated_at = now()
       where b.id = o.booking_id and b.status = 'confirmed' and b.payment_status in ('unpaid','pending','failed');
      if not found then reason := 'booking_not_payable'; end if;
    else
      update public.merchants m
         set featured_until = greatest(coalesce(m.featured_until, now()), now()) + make_interval(days => o.listing_days)
       where m.id = o.merchant_id and m.verification_status = 'verified';
      if not found then reason := 'merchant_not_verified'; end if;
    end if;
    update public.payment_orders set status = 'paid', paid_at = now(), review_reason = reason where id = o.id;
    result := case when reason is null then 'applied' else 'review' end;
  end if;
  insert into private.payment_events(request_id, invoice_number, environment, status, amount_idr, outcome)
    values (p_request_id, coalesce(p_invoice, '?'), p_environment, coalesce(p_status, '?'), p_amount, result)
    on conflict (request_id) do nothing;
  return result;
end $$;

------------------------------------------------------------------------------
-- Administrator helpers (SQL editor)
------------------------------------------------------------------------------
create or replace function private.admin_set_merchant_settlement(merchant uuid, settlement_id text) returns void
language sql security definer set search_path = '' as $$
  insert into private.merchant_settlement(merchant_id, bank_settlement_id) values (merchant, btrim(settlement_id))
  on conflict (merchant_id) do update set bank_settlement_id = excluded.bank_settlement_id, added_at = now()
$$;

-- Record a refund AFTER the money was returned in the DOKU dashboard.
create or replace function private.admin_mark_refunded(invoice text) returns void
language plpgsql security definer set search_path = '' as $$
declare o public.payment_orders;
begin
  update public.payment_orders set status = 'refunded', review_reason = null
   where invoice_number = invoice and status = 'paid' returning * into o;
  if o.id is null then raise exception 'No paid order %', invoice; end if;
  if o.kind = 'booking' then
    update public.bookings set payment_status = 'refunded', status = 'cancelled', updated_at = now()
     where id = o.booking_id and payment_ref = o.invoice_number;
  end if;
end $$;

revoke all on function public.payment_options(), public.create_payment_order(text, uuid) from public, anon;
grant execute on function public.payment_options(), public.create_payment_order(text, uuid) to authenticated;
revoke all on function
  public.payment_checkout_details(uuid), public.attach_payment_checkout(uuid, text, timestamptz),
  public.apply_payment(text, text, text, text, bigint)
from public, anon, authenticated;
grant execute on function
  public.payment_checkout_details(uuid), public.attach_payment_checkout(uuid, text, timestamptz),
  public.apply_payment(text, text, text, text, bigint)
to service_role;
revoke all on function private.payment_environment(uuid), private.admin_set_merchant_settlement(uuid, text),
  private.admin_mark_refunded(text) from public, anon, authenticated;
revoke all on private.payment_events, private.merchant_settlement from public, anon, authenticated;

commit;
