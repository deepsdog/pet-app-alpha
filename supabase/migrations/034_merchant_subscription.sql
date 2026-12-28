-- 034_merchant_subscription.sql — monthly plan for businesses (Pak D 2026-12-26:
-- "gimana kalau langganan bulanan saja?" / "ok setuju"). Replaces the booking
-- commission. Run once AFTER 001-024 (does not need 025-033). Re-runnable.
--
--   Dasar (free)  on the map and in its category, call and route buttons.
--   Pro           shown first (labelled "Bersponsor"), promos and bookings.
--   Every business gets Pro free for 3 months from its first listing.
--
--   * Pro lasts until merchants.featured_until; afterwards the business is on
--     Dasar again without any job having to run.
--   * private.merchant_plans survives removal of the listing, so removing and
--     registering again neither repeats the trial nor loses paid time.
--   * Payment is a bank transfer to Kumpaw's own account, confirmed by an
--     administrator. No renewal is automatic. Customers pay businesses
--     directly; their money never passes through Kumpaw.
--   * No invoice can be made until an administrator has entered the account.
begin;

insert into private.settings(key, value, note) values
  ('pro_price_idr',    199000, 'Pro plan: price per month (Rp).'),
  ('pro_trial_months', 3,      'Pro plan: free months from the first listing.'),
  ('max_pro_invoices_per_day', 10, 'Pro invoices per account per 24 h.')
on conflict (key) do nothing;
-- The subscription replaces the commission.
update private.settings set value = 0, note = 'Commission on bookings: none since the Pro plan (034).'
 where key = 'commission_rate_default';

------------------------------------------------------------------------------
-- Plans
------------------------------------------------------------------------------
create table if not exists private.merchant_plans(
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  merchant_id uuid unique references public.merchants(id) on delete set null,
  application_id uuid,
  name_key text not null,
  trial_ends_at timestamptz not null,
  pro_until timestamptz not null,
  created_at timestamptz not null default now()
);
create index if not exists merchant_plans_owner on private.merchant_plans(owner_id);

create or replace function private.start_merchant_plan(m public.merchants) returns void
language plpgsql security definer set search_path = '' as $$
declare p private.merchant_plans; trial timestamptz;
begin
  if m.owner_id is null or exists (select 1 from private.merchant_plans x where x.merchant_id = m.id) then
    return;
  end if;
  -- Listed before by the same owner: continue that plan.
  select * into p from private.merchant_plans x
   where x.merchant_id is null and x.owner_id = m.owner_id
     and (x.application_id = m.application_id or x.name_key = lower(btrim(m.name)))
   order by coalesce(x.application_id = m.application_id, false) desc, x.pro_until desc limit 1 for update;
  if found then
    update private.merchant_plans x set merchant_id = m.id where x.id = p.id;
    update public.merchants x set featured_until = p.pro_until where x.id = m.id;
  else
    trial := now() + make_interval(months => private.setting('pro_trial_months')::int);
    insert into private.merchant_plans(owner_id, merchant_id, application_id, name_key, trial_ends_at, pro_until)
      values (m.owner_id, m.id, m.application_id, lower(btrim(m.name)), trial, greatest(trial, m.featured_until));
    update public.merchants x set featured_until = greatest(trial, x.featured_until) where x.id = m.id;
  end if;
end $$;

create or replace function private.on_merchant_verified() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.start_merchant_plan(new);
  return null;
end $$;
drop trigger if exists merchant_plan_start on public.merchants;
create trigger merchant_plan_start after insert or update of verification_status on public.merchants
  for each row when (new.verification_status = 'verified') execute function private.on_merchant_verified();

-- Keeps the plan equal to featured_until, whoever changes it.
create or replace function private.on_merchant_featured() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update private.merchant_plans p set pro_until = coalesce(new.featured_until, now())
   where p.merchant_id = new.id;
  return null;
end $$;
drop trigger if exists merchant_plan_sync on public.merchants;
create trigger merchant_plan_sync after update of featured_until on public.merchants
  for each row when (old.featured_until is distinct from new.featured_until)
  execute function private.on_merchant_featured();

-- Businesses that are already listed get the free months from today.
do $$ declare m public.merchants; begin
  for m in select * from public.merchants where verification_status = 'verified' loop
    perform private.start_merchant_plan(m);
  end loop;
end $$;

create or replace function private.is_pro(merchant uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.merchants m
                  where m.id = merchant and m.verification_status = 'verified' and m.featured_until > now())
$$;

------------------------------------------------------------------------------
-- Payments by bank transfer
------------------------------------------------------------------------------
create table if not exists private.pro_account(
  one boolean primary key default true check (one),
  bank_name text not null check (char_length(bank_name) between 2 and 60 and bank_name !~ '[[:cntrl:]]'),
  account_number text not null check (account_number ~ '^[0-9]{6,20}$'),
  holder_name text not null check (char_length(holder_name) between 2 and 100 and holder_name !~ '[[:cntrl:]]'),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);

-- Kept when the business or the account is deleted (bookkeeping).
create table if not exists private.pro_payments(
  id uuid primary key default gen_random_uuid(),
  plan_id uuid references private.merchant_plans(id) on delete set null,
  business_name text not null,
  months int not null check (months in (1, 3, 6, 12)),
  amount_idr bigint not null check (amount_idr > 0),
  reference text not null unique,
  status text not null default 'awaiting' check (status in ('awaiting','reported','confirmed','cancelled')),
  sender_name text check (char_length(sender_name) between 2 and 100 and sender_name !~ '[[:cntrl:]]'),
  note text check (char_length(note) <= 300),
  created_at timestamptz not null default now(),
  reported_at timestamptz,
  confirmed_at timestamptz,
  confirmed_by uuid references auth.users(id) on delete set null,
  period_start timestamptz,
  period_end timestamptz
);
create unique index if not exists pro_payments_one_open on private.pro_payments(plan_id)
  where status in ('awaiting','reported');

create or replace function public.my_merchant_plans() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return jsonb_build_object(
    'price_idr', private.setting('pro_price_idr')::bigint,
    'trial_months', private.setting('pro_trial_months')::int,
    'account', (select jsonb_build_object('bank_name', a.bank_name, 'account_number', a.account_number,
                                          'holder_name', a.holder_name) from private.pro_account a),
    'businesses', coalesce((
      select jsonb_agg(jsonb_build_object(
               'merchant_id', m.id, 'name', m.name,
               'plan', case when m.featured_until > now() then
                         case when p.trial_ends_at > now() then 'trial' else 'pro' end else 'basic' end,
               'until', m.featured_until,
               'payment', (select jsonb_build_object('id', y.id, 'months', y.months, 'amount_idr', y.amount_idr,
                                    'reference', y.reference, 'status', y.status, 'note', y.note)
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
  if not exists (select 1 from private.pro_account) then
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

-- "I have transferred". Tells the administrator; changes nothing on the plan.
create or replace function public.report_pro_payment(payment uuid, sender_name text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); s text := btrim(coalesce(sender_name, ''));
begin
  if char_length(s) not between 2 and 100 or s ~ '[[:cntrl:]]' then
    raise exception 'Enter the sender name / Isi nama pengirim transfer';
  end if;
  update private.pro_payments y set status = 'reported', sender_name = s, reported_at = now(), note = null
   where y.id = payment and y.status = 'awaiting'
     and exists (select 1 from private.merchant_plans p where p.id = y.plan_id and p.owner_id = u);
  if not found then raise exception 'Bill not found / Tagihan tidak ditemukan'; end if;
end $$;

create or replace function public.cancel_pro_payment(payment uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update private.pro_payments y set status = 'cancelled'
   where y.id = payment and y.status = 'awaiting'
     and exists (select 1 from private.merchant_plans p where p.id = y.plan_id and p.owner_id = u);
  if not found then raise exception 'Bill not found / Tagihan tidak ditemukan'; end if;
end $$;

------------------------------------------------------------------------------
-- Administrator
------------------------------------------------------------------------------
create or replace function public.admin_pro_overview() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_admin();
  return jsonb_build_object(
    'account', (select jsonb_build_object('bank_name', a.bank_name, 'account_number', a.account_number,
                                          'holder_name', a.holder_name) from private.pro_account a),
    'payments', coalesce((
      select jsonb_agg(to_jsonb(z) - 'rank' order by z.rank, z.created_at desc) from (
        select y.id, y.business_name, y.months, y.amount_idr, y.reference, y.status, y.sender_name, y.note,
               y.created_at, y.reported_at, y.confirmed_at, y.period_end,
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

create or replace function public.admin_set_pro_account(bank_name text, account_number text, holder_name text)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_admin(); n text := regexp_replace(coalesce($2, ''), '[ .-]', '', 'g');
begin
  if n !~ '^[0-9]{6,20}$' or char_length(btrim(coalesce($1, ''))) < 2 or char_length(btrim(coalesce($3, ''))) < 2 then
    raise exception 'Complete the bank account / Lengkapi data rekening';
  end if;
  insert into private.pro_account(bank_name, account_number, holder_name, updated_by)
    values (btrim($1), n, btrim($3), u)
    on conflict (one) do update set bank_name = excluded.bank_name, account_number = excluded.account_number,
      holder_name = excluded.holder_name, updated_at = now(), updated_by = excluded.updated_by;
end $$;

-- received = true: the money is in the account; Pro is extended.
-- received = false: not found; the business sees the note and can report again.
create or replace function public.admin_review_pro_payment(payment uuid, received boolean, note text default null)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_admin(); y private.pro_payments; p private.merchant_plans; starts timestamptz; ends timestamptz;
begin
  select * into y from private.pro_payments x where x.id = payment for update;
  if not found or received is null or y.status not in ('awaiting','reported') then
    raise exception 'Bill not found or already handled / Tagihan tidak ditemukan atau sudah diproses';
  end if;
  if not received then
    update private.pro_payments x
       set status = 'awaiting', note = coalesce(nullif(left(btrim(note), 300), ''), 'Transfer belum ditemukan.')
     where x.id = payment;
    return;
  end if;
  select * into p from private.merchant_plans x where x.id = y.plan_id for update;
  if not found then raise exception 'The owner deleted the account / Pemilik sudah menghapus akunnya'; end if;
  starts := greatest(p.pro_until, now());
  ends := starts + make_interval(months => y.months);
  update private.merchant_plans x set pro_until = ends where x.id = p.id;
  update public.merchants m set featured_until = ends where m.id = p.merchant_id;
  update private.pro_payments x
     set status = 'confirmed', confirmed_at = now(), confirmed_by = u, note = null,
         period_start = starts, period_end = ends
   where x.id = payment;
end $$;

-- Email to the administrator, same Vault secrets as 021; silent without them.
create or replace function private.notify_pro_payment() returns trigger
language plpgsql security definer set search_path = '' as $$
declare api_key text; recipient text;
begin
  if to_regclass('vault.decrypted_secrets') is null
     or to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then
    return null;
  end if;
  execute $q$select max(decrypted_secret) filter (where name = 'resend_api_key'),
                    max(decrypted_secret) filter (where name in ('kumpaw_notify_email', 'merchant_notify_email'))
             from vault.decrypted_secrets$q$ into api_key, recipient;
  if coalesce(api_key, '') = '' or coalesce(recipient, '') = '' then return null; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 10000)'
    using 'https://api.resend.com/emails',
          jsonb_build_object(
            'from', 'Kumpaw <onboarding@resend.dev>',
            'to', jsonb_build_array(recipient),
            'subject', 'Transfer langganan Pro: ' || left(new.business_name, 80),
            'html', '<p><b>' || private.html_escape(new.business_name) || '</b> melaporkan transfer Rp'
              || replace(to_char(new.amount_idr, 'FM999,999,999'), ',', '.') || ' untuk ' || new.months || ' bulan.</p>'
              || '<p>Pengirim: ' || private.html_escape(new.sender_name) || '<br>Berita transfer: ' || new.reference || '</p>'
              || '<p>Cocokkan dengan mutasi rekening, lalu konfirmasi di Kumpaw &gt; Layanan &gt; Langganan merchant.</p>'),
          jsonb_build_object('Authorization', 'Bearer ' || api_key, 'Content-Type', 'application/json');
  return null;
exception when others then
  return null;  -- the report itself must never fail because of the email
end $$;
drop trigger if exists pro_payment_notify on private.pro_payments;
create trigger pro_payment_notify after update of status on private.pro_payments
  for each row when (new.status = 'reported' and old.status <> 'reported')
  execute function private.notify_pro_payment();

------------------------------------------------------------------------------
-- What Pro unlocks: promos and bookings (as in 006, plus the plan check)
------------------------------------------------------------------------------
create or replace function public.create_promo(merchant uuid, title text, body text, radius_km double precision, days int)
returns uuid language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid;
begin
  if not exists (select 1 from public.merchants m where m.id = merchant and m.owner_id = u and m.verification_status = 'verified') then
    raise exception 'Only verified businesses can run promos / Hanya bisnis terverifikasi';
  end if;
  if not private.is_pro(merchant) then
    raise exception 'Promos are not available for this business / Promo tidak tersedia untuk usaha ini';
  end if;
  if days is null or days not between 1 and 31 then raise exception 'Promo length 1-31 days / Durasi 1-31 hari'; end if;
  if radius_km > private.setting('max_promo_radius_km') then raise exception 'Radius too large / Radius terlalu besar'; end if;
  if (select count(*) from public.merchant_promos p where p.merchant_id = merchant and p.active and p.ends_at > now())
     >= private.setting('max_active_promos_per_merchant') then
    raise exception 'Too many active promos / Terlalu banyak promo aktif';
  end if;
  insert into public.merchant_promos(merchant_id, title, body, radius_km, ends_at)
    values (merchant, btrim(title), nullif(btrim(body), ''), radius_km, now() + make_interval(days => days))
    returning id into new_id;
  return new_id;
end $$;

create or replace function public.end_promo(promo uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.merchant_promos p set active = false
   where p.id = promo and p.active
     and exists (select 1 from public.merchants m where m.id = p.merchant_id and m.owner_id = u);
  if not found then raise exception 'Promo not found / Promo tidak ditemukan'; end if;
end $$;

create or replace function public.promos_for_me()
returns table(promo_id uuid, merchant_id uuid, merchant_name text, title text, body text,
              ends_at timestamptz, distance_km double precision)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); me extensions.geography;
begin
  if not coalesce((select c.nearby_promos from public.marketing_consents c where c.user_id = u), false) then
    return;  -- no consent: nothing
  end if;
  select d.cell_center into me from public.discovery_cells d where d.owner_id = u and d.expires_at > now();
  if me is null then return; end if;
  return query
  select p.id, m.id, m.name, p.title, p.body, p.ends_at,
         round((extensions.st_distance(m.location, me) / 1000)::numeric, 1)::double precision
    from public.merchant_promos p join public.merchants m on m.id = p.merchant_id
   where p.active and p.starts_at <= now() and p.ends_at > now()
     and m.verification_status = 'verified' and m.featured_until > now()
     and extensions.st_dwithin(m.location, me, p.radius_km * 1000)
     and not private.are_blocked(u, m.owner_id)
   order by 7
   limit 20;
end $$;

create or replace function public.request_booking(merchant uuid, service text, slot_at timestamptz, note text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid; owner uuid;
begin
  select m.owner_id into owner from public.merchants m where m.id = merchant and m.verification_status = 'verified';
  if owner is null or private.are_blocked(u, owner) then raise exception 'Business not available / Bisnis tidak tersedia'; end if;
  if owner = u then raise exception 'Cannot book your own business / Tidak bisa memesan bisnis sendiri'; end if;
  if not private.is_pro(merchant) then
    raise exception 'This business does not take bookings here; please call / Usaha ini belum menerima booking di Kumpaw; silakan telepon';
  end if;
  if slot_at is null or slot_at < now() + interval '1 hour' or slot_at > now() + interval '90 days' then
    raise exception 'Choose a time between 1 hour and 90 days ahead / Pilih waktu 1 jam - 90 hari ke depan';
  end if;
  perform private.consume('booking', private.setting('max_booking_requests_per_day'), interval '1 day');
  insert into public.bookings(user_id, merchant_id, service, note, slot_at, commission_rate)
    values (u, merchant, btrim(service), nullif(btrim(note), ''), slot_at, private.setting('commission_rate_default'))
    returning id into new_id;
  return new_id;
end $$;

-- Bookings I made and bookings for my businesses, with the names both sides
-- need. Bookings already made stay visible when a business leaves Pro.
create or replace function public.my_bookings()
returns table(id uuid, user_id uuid, merchant_id uuid, merchant_name text, merchant_phone text, customer_name text,
              service text, note text, slot_at timestamptz, status text, price_idr bigint, payment_status text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  return query
  select b.id, b.user_id, b.merchant_id, m.name, m.phone, c.display_name, b.service, b.note, b.slot_at,
         b.status, b.price_idr, b.payment_status
    from public.bookings b
    join public.merchants m on m.id = b.merchant_id
    join public.profiles c on c.id = b.user_id
   where b.user_id = u or m.owner_id = u
   order by b.created_at desc
   limit 50;
end $$;

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function
  public.my_merchant_plans(), public.create_pro_payment(uuid, int), public.report_pro_payment(uuid, text),
  public.cancel_pro_payment(uuid), public.admin_pro_overview(), public.admin_set_pro_account(text, text, text),
  public.admin_review_pro_payment(uuid, boolean, text), public.end_promo(uuid), public.my_bookings()
from public, anon;
grant execute on function
  public.my_merchant_plans(), public.create_pro_payment(uuid, int), public.report_pro_payment(uuid, text),
  public.cancel_pro_payment(uuid), public.admin_pro_overview(), public.admin_set_pro_account(text, text, text),
  public.admin_review_pro_payment(uuid, boolean, text), public.end_promo(uuid), public.my_bookings()
to authenticated;
revoke all on private.merchant_plans, private.pro_account, private.pro_payments from public, anon, authenticated;
revoke all on function private.start_merchant_plan(public.merchants), private.on_merchant_verified(),
  private.on_merchant_featured(), private.is_pro(uuid), private.notify_pro_payment() from public, anon, authenticated;

commit;
