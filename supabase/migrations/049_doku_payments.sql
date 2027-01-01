-- 049_doku_payments.sql — pay the Pro plan online through DOKU Checkout
-- (Pak D 2026-12-30: "doku saya sudah daftar atas nama pt legalindo,
-- integrasikan"). Run once AFTER 034. Re-runnable.
--
--   * Only Kumpaw's own income (the Pro plan of 034) is paid here. Customers
--     keep paying businesses directly; their money never passes through Kumpaw.
--   * private.settings.payments_mode: 0 = off, 1 = DOKU sandbox, 2 = real money;
--     in 1 and 2 only the administrator's test payment works and businesses see
--     nothing. 3 = real money, open to businesses. The Edge Functions refuse to
--     work when it does not agree with their DOKU_ENV secret.
--   * Only the Edge Functions (service_role) can record a payment. A payment is
--     counted once; anything unexpected is kept with status 'review' for the
--     administrator instead of changing a plan.
--   * Bank transfer (034) stays available next to it.
begin;

insert into private.settings(key, value, note) values
  ('payments_mode', 0, 'DOKU: 0 off, 1 sandbox test, 2 real-money test (both administrator only), 3 open to businesses.'),
  ('max_online_payments_per_day', 20, 'DOKU payment pages per account per 24 h.')
on conflict (key) do nothing;

-- Kept when the business or the account is deleted (bookkeeping).
create table if not exists private.online_payments(
  id uuid primary key default gen_random_uuid(),
  payment_id uuid references private.pro_payments(id),  -- null: administrator's test
  environment text not null check (environment in ('sandbox', 'production')),
  invoice text not null unique,
  amount_idr bigint not null check (amount_idr > 0),
  status text not null default 'pending' check (status in ('pending', 'failed', 'paid', 'review')),
  checkout_url text,
  expires_at timestamptz,
  note text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  paid_at timestamptz,
  check (payment_id is not null or invoice like 'KMPUJI%')
);
create index if not exists online_payments_bill on private.online_payments(payment_id);
alter table private.online_payments enable row level security;
revoke all on private.online_payments from public, anon, authenticated;

create or replace function private.payments_environment() returns text
language sql stable security definer set search_path = '' as $$
  select case private.setting('payments_mode')::int when 1 then 'sandbox' when 2 then 'production' when 3 then 'production' end
$$;

create or replace function private.payments_open() returns boolean
language sql stable security definer set search_path = '' as $$
  select private.setting('payments_mode')::int = 3
$$;

-- Marks a bill as paid and extends Pro. False when the owner is gone.
create or replace function private.confirm_pro_payment(payment uuid, by_admin uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare y private.pro_payments; p private.merchant_plans; starts timestamptz; ends timestamptz;
begin
  select * into y from private.pro_payments x where x.id = payment for update;
  select * into p from private.merchant_plans x where x.id = y.plan_id for update;
  if not found then return false; end if;
  starts := greatest(p.pro_until, now());
  ends := starts + make_interval(months => y.months);
  update private.merchant_plans x set pro_until = ends where x.id = p.id;
  update public.merchants m set featured_until = ends where m.id = p.merchant_id;
  update private.pro_payments x
     set status = 'confirmed', confirmed_at = now(), confirmed_by = by_admin, note = null,
         period_start = starts, period_end = ends
   where x.id = payment;
  return true;
end $$;

create or replace function public.admin_review_pro_payment(payment uuid, received boolean, note text default null)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_admin(); y private.pro_payments;
begin
  select * into y from private.pro_payments x where x.id = payment for update;
  if not found or received is null or y.status not in ('awaiting','reported') then
    raise exception 'Bill not found or already handled / Tagihan tidak ditemukan atau sudah diproses';
  end if;
  if not received then
    update private.pro_payments x
       set status = 'awaiting', note = coalesce(nullif(left(btrim(note), 300), ''), 'Transfer belum ditemukan.')
     where x.id = payment;
  elsif not private.confirm_pro_payment(payment, u) then
    raise exception 'The owner deleted the account / Pemilik sudah menghapus akunnya';
  end if;
end $$;

------------------------------------------------------------------------------
-- Payer
------------------------------------------------------------------------------
-- A page for my open bill, or (administrators, payment = null) a Rp10,000 test.
-- Returns the online payment; a page that is still open is used again.
create or replace function public.start_online_payment(payment uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); env text := private.payments_environment();
        y private.pro_payments; result uuid;
begin
  if env is null or (payment is not null and not private.payments_open()) then
    raise exception 'Online payment is not active yet / Pembayaran online belum aktif';
  end if;
  if payment is null then
    perform private.require_admin();
  else
    select x.* into y from private.pro_payments x join private.merchant_plans p on p.id = x.plan_id
     where x.id = payment and p.owner_id = u and x.status = 'awaiting' for update of x;
    if not found then raise exception 'Bill not found / Tagihan tidak ditemukan'; end if;
    select o.id into result from private.online_payments o
     where o.payment_id = payment and o.environment = env and o.status = 'pending'
       and o.checkout_url is not null and o.expires_at > now() + interval '5 minutes'
     order by o.created_at desc limit 1;
    if result is not null then return result; end if;
  end if;
  perform private.consume('online_payment', private.setting('max_online_payments_per_day'), interval '1 day');
  insert into private.online_payments(payment_id, environment, invoice, amount_idr, created_by)
    values (payment, env,
            case when payment is null then 'KMPUJI' || upper(substr(md5(gen_random_uuid()::text), 1, 10))
                 else y.reference || 'D' || upper(substr(md5(gen_random_uuid()::text), 1, 6)) end,
            case when payment is null then 10000 else y.amount_idr end, u)
    returning id into result;
  return result;
end $$;

-- Invoices the Edge Function may ask DOKU about, newest first.
create or replace function public.my_pending_online_payments(payment uuid) returns setof text
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user();
begin
  if payment is null then perform private.require_admin(); end if;
  return query
  select o.invoice from private.online_payments o
   where o.payment_id is not distinct from payment and o.status = 'pending'
     and o.environment = private.payments_environment()
     and o.checkout_url is not null and o.created_at > now() - interval '3 days'
     and (payment is null or exists (
       select 1 from private.pro_payments y join private.merchant_plans p on p.id = y.plan_id
        where y.id = payment and p.owner_id = u))
   order by o.created_at desc limit 5;
end $$;

------------------------------------------------------------------------------
-- Edge Functions only (service_role)
------------------------------------------------------------------------------
create or replace function public.online_payment_details(p_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('invoice', o.invoice, 'environment', o.environment,
                            'amount_idr', o.amount_idr, 'checkout_url', o.checkout_url)
    from private.online_payments o where o.id = p_id
$$;

create or replace function public.attach_online_checkout(p_id uuid, p_url text, p_minutes int) returns void
language sql security definer set search_path = '' as $$
  update private.online_payments o
     set checkout_url = p_url, expires_at = now() + make_interval(mins => p_minutes),
         status = case when p_url is null then 'failed' else 'pending' end
   where o.id = p_id and o.status = 'pending'
$$;

-- A verified message from DOKU. Outcomes: applied, duplicate, ignored, review,
-- unknown_order, wrong_environment.
create or replace function public.apply_online_payment(
  p_invoice text, p_environment text, p_status text, p_amount numeric) returns text
language plpgsql security definer set search_path = '' as $$
declare o private.online_payments; y private.pro_payments; problem text;
begin
  select * into o from private.online_payments x where x.invoice = p_invoice for update;
  if not found then return 'unknown_order'; end if;
  if o.environment is distinct from p_environment then return 'wrong_environment'; end if;
  if o.status in ('paid', 'review') then
    if p_status in ('SUCCESS', 'PENDING', 'FAILED', 'EXPIRED', 'TIMEOUT', 'REDIRECT') then return 'duplicate'; end if;
    -- REFUNDED, VOIDED and the like: a person decides what happens to the plan.
    update private.online_payments x set status = 'review', note = 'DOKU: ' || left(p_status, 40) where x.id = o.id;
    return 'review';
  end if;
  if p_status is distinct from 'SUCCESS' then return 'ignored'; end if;
  if p_amount is distinct from o.amount_idr then
    problem := 'Jumlah berbeda: ' || coalesce(p_amount::text, '-');
  elsif o.payment_id is not null then
    -- A bill cancelled after the page was opened still counts: it was paid.
    select * into y from private.pro_payments x where x.id = o.payment_id for update;
    if y.status = 'confirmed' then
      problem := 'Tagihan sudah lunas sebelumnya';
    elsif not private.confirm_pro_payment(y.id, null) then
      problem := 'Pemilik sudah menghapus akunnya';
    end if;
  end if;
  update private.online_payments x
     set status = case when problem is null then 'paid' else 'review' end, note = problem, paid_at = now()
   where x.id = o.id;
  return case when problem is null then 'applied' else 'review' end;
end $$;

------------------------------------------------------------------------------
-- Existing screens: what is open for payment
------------------------------------------------------------------------------
create or replace function public.my_merchant_plans() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return jsonb_build_object(
    'price_idr', private.setting('pro_price_idr')::bigint,
    'trial_months', private.setting('pro_trial_months')::int,
    'online', private.payments_open(),
    'account', (select jsonb_build_object('bank_name', a.bank_name, 'account_number', a.account_number,
                                          'holder_name', a.holder_name) from private.pro_account a),
    'businesses', coalesce((
      select jsonb_agg(jsonb_build_object(
               'merchant_id', m.id, 'name', m.name,
               'plan', case when m.featured_until > now() then
                         case when p.trial_ends_at > now() then 'trial' else 'pro' end else 'basic' end,
               'until', m.featured_until,
               'payment', (select jsonb_build_object('id', y.id, 'months', y.months, 'amount_idr', y.amount_idr,
                                    'reference', y.reference, 'status', y.status, 'note', y.note,
                                    'online_pending', exists (select 1 from private.online_payments o
                                       where o.payment_id = y.id and o.status = 'pending' and o.checkout_url is not null))
                             from private.pro_payments y
                            where y.plan_id = p.id and y.status in ('awaiting','reported')))
             order by m.name, m.id)
        from public.merchants m join private.merchant_plans p on p.merchant_id = m.id
       where m.owner_id = u and m.verification_status = 'verified'), '[]'::jsonb));
end $$;

create or replace function public.create_pro_payment(merchant uuid, months int) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); plan uuid; business text;
begin
  select p.id, m.name into plan, business
    from public.merchants m join private.merchant_plans p on p.merchant_id = m.id
   where m.id = merchant and m.owner_id = u and m.verification_status = 'verified' for update of p;
  if plan is null then raise exception 'Business not found / Usaha tidak ditemukan'; end if;
  if months is null or months not in (1, 3, 6, 12) then raise exception 'Invalid period / Periode tidak valid'; end if;
  if not exists (select 1 from private.pro_account)
     and not private.payments_open() then
    raise exception 'Payment is not open yet / Pembayaran belum dibuka';
  end if;
  if exists (select 1 from private.pro_payments y where y.plan_id = plan and y.status in ('awaiting','reported')) then
    raise exception 'Finish or cancel the current bill first / Selesaikan atau batalkan tagihan yang ada dahulu';
  end if;
  perform private.consume('pro_invoice', private.setting('max_pro_invoices_per_day'), interval '1 day');
  insert into private.pro_payments(plan_id, business_name, months, amount_idr, reference)
    values (plan, business, months, months * private.setting('pro_price_idr')::bigint,
            'KMP' || upper(substr(md5(gen_random_uuid()::text), 1, 7)));
end $$;

create or replace function public.admin_pro_overview() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_admin();
  return jsonb_build_object(
    'online_mode', private.setting('payments_mode')::int,
    'last_test', (select jsonb_build_object('invoice', o.invoice, 'environment', o.environment, 'status', o.status,
                                            'created_at', o.created_at)
                    from private.online_payments o where o.payment_id is null and o.status <> 'failed'
                   order by o.created_at desc limit 1),
    'online_review', coalesce((
      select jsonb_agg(jsonb_build_object('invoice', o.invoice, 'amount_idr', o.amount_idr, 'note', o.note,
                                          'business_name', y.business_name) order by o.created_at desc)
        from private.online_payments o left join private.pro_payments y on y.id = o.payment_id
       where o.status = 'review'), '[]'::jsonb),
    'account', (select jsonb_build_object('bank_name', a.bank_name, 'account_number', a.account_number,
                                          'holder_name', a.holder_name) from private.pro_account a),
    'payments', coalesce((
      select jsonb_agg(to_jsonb(z) - 'rank' order by z.rank, z.created_at desc) from (
        select y.id, y.business_name, y.months, y.amount_idr, y.reference, y.status, y.sender_name, y.note,
               y.created_at, y.reported_at, y.confirmed_at, y.period_end,
               exists (select 1 from private.online_payments o where o.payment_id = y.id and o.status = 'paid') as online,
               array_position(array['reported','awaiting','confirmed'], y.status) as rank
          from private.pro_payments y where y.status <> 'cancelled'
         order by rank, y.created_at desc limit 200) z), '[]'::jsonb),
    'businesses', coalesce((
      select jsonb_agg(jsonb_build_object('merchant_id', m.id, 'name', m.name, 'phone', m.phone,
               'plan', case when m.featured_until > now() then
                         case when p.trial_ends_at > now() then 'trial' else 'pro' end else 'basic' end,
               'until', m.featured_until) order by m.featured_until, m.name)
        from public.merchants m join private.merchant_plans p on p.merchant_id = m.id
       where m.verification_status = 'verified'), '[]'::jsonb));
end $$;

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function private.payments_environment(), private.payments_open(), private.confirm_pro_payment(uuid, uuid)
  from public, anon, authenticated;
revoke all on function
  public.start_online_payment(uuid), public.my_pending_online_payments(uuid),
  public.online_payment_details(uuid), public.attach_online_checkout(uuid, text, int),
  public.apply_online_payment(text, text, text, numeric)
from public, anon, authenticated;
grant execute on function public.start_online_payment(uuid), public.my_pending_online_payments(uuid) to authenticated;
grant execute on function
  public.online_payment_details(uuid), public.attach_online_checkout(uuid, text, int),
  public.apply_online_payment(text, text, text, numeric)
to service_role;

commit;
