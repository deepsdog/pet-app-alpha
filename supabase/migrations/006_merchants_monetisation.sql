-- 006_merchants_monetisation.sql — foundations for monetisation stages M1–M5.
-- Run once AFTER 005. Re-runnable.
-- What clients can do: register/edit their own business, request bookings,
-- confirm bookings for their own business, opt in/out of nearby promos,
-- read verified merchants, active campaigns and partners.
-- What ONLY an administrator or a future verified payment webhook (service
-- role / SQL) can do: verify merchants, set featured placement, change
-- payment status, grant premium, manage campaigns and affiliate partners.
-- No payment provider is integrated; no keys are stored here.
begin;

insert into private.settings(key, value, note) values
  ('max_merchant_search_per_hour', 120, 'nearby_merchants calls per account per hour.'),
  ('max_booking_requests_per_day', 10,  'Booking requests per account per 24 h.'),
  ('max_promo_radius_km',          10,  'Maximum promo reach.'),
  ('commission_rate_default',      0.10,'Commission on confirmed bookings (10-15% approved range).'),
  ('max_active_promos_per_merchant', 3, 'Active promos per merchant.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- M1. Merchants (business profiles are public business information)
------------------------------------------------------------------------------
create table if not exists public.merchants(
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 2 and 80 and name !~ '[[:cntrl:]]'),
  category text not null check (category in ('vet','grooming','pet_shop','cafe','hotel','trainer','other')),
  description text check (description is null or char_length(description) <= 1000),
  phone text check (phone is null or phone ~ '^\+?[0-9 ()-]{6,20}$'),
  website text check (website is null or website ~ '^https://[^ ]{4,200}$'),
  address_text text check (address_text is null or char_length(address_text) <= 300),
  city text check (city is null or char_length(city) <= 80),
  location extensions.geography(Point, 4326) not null,
  verification_status text not null default 'pending'
    check (verification_status in ('pending','verified','rejected','suspended')),
  featured_until timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists merchants_location on public.merchants using gist(location);
create index if not exists merchants_owner on public.merchants(owner_id);
alter table public.merchants enable row level security;
revoke all on public.merchants from anon, authenticated;
grant select on public.merchants to authenticated;
-- Owners may edit descriptive fields only (not status, featuring or location).
grant update (name, category, description, phone, website, address_text, city) on public.merchants to authenticated;
drop policy if exists merchants_owner_read on public.merchants;
drop policy if exists merchants_owner_update on public.merchants;
create policy merchants_owner_read on public.merchants for select to authenticated using (owner_id = auth.uid());
create policy merchants_owner_update on public.merchants for update to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create or replace function public.register_merchant(
  name text, category text, lat double precision, lng double precision,
  description text default null, phone text default null, website text default null,
  address_text text default null, city text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid;
begin
  if not exists (select 1 from public.profiles where id = u) then raise exception 'Save profile first / Simpan profil terlebih dahulu'; end if;
  if (select count(*) from public.merchants m where m.owner_id = u) >= 3 then
    raise exception 'Maximum 3 businesses per account / Maksimal 3 bisnis per akun';
  end if;
  if lat is null or lng is null or not (lat between -90 and 90 and lng between -180 and 180) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  insert into public.merchants(owner_id, name, category, description, phone, website, address_text, city, location)
  values (u, btrim(name), category, nullif(btrim(description), ''), nullif(btrim(phone), ''),
          nullif(btrim(website), ''), nullif(btrim(address_text), ''), nullif(btrim(city), ''),
          private.point(lat, lng))
  returning id into new_id;
  return new_id;
end $$;

-- Verified merchants near a point. The point is the user's snapped
-- position (sent by the app) and is not stored. Featured listings are
-- flagged so the app labels them "Bersponsor / Sponsored".
create or replace function public.nearby_merchants(lat double precision, lng double precision,
                                                   radius_km double precision, category_filter text default null)
returns table(id uuid, name text, category text, description text, phone text, website text,
              address_text text, city text, latitude double precision, longitude double precision,
              distance_km double precision, is_featured boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); here extensions.geography;
begin
  if lat is null or lng is null or radius_km is null
     or not (lat between -90 and 90 and lng between -180 and 180 and radius_km between 1 and 50) then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  perform private.consume('merchant_search', private.setting('max_merchant_search_per_hour'), interval '1 hour');
  here := private.point(private.snap(lat, 0.01, 90), private.snap(lng, 0.01, 180));
  return query
  select m.id, m.name, m.category, m.description, m.phone, m.website, m.address_text, m.city,
         extensions.st_y(m.location::extensions.geometry), extensions.st_x(m.location::extensions.geometry),
         round((extensions.st_distance(m.location, here) / 1000)::numeric, 1)::double precision,
         coalesce(m.featured_until > now(), false)
    from public.merchants m
   where m.verification_status = 'verified'
     and (category_filter is null or m.category = category_filter)
     and extensions.st_dwithin(m.location, here, radius_km * 1000)
     and not private.are_blocked(u, m.owner_id)
   order by coalesce(m.featured_until > now(), false) desc, extensions.st_distance(m.location, here)
   limit 50;
end $$;

------------------------------------------------------------------------------
-- M1. Promos — delivered only to users who opted in (UU PDP consent)
------------------------------------------------------------------------------
create table if not exists public.marketing_consents(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  nearby_promos boolean not null default false,
  consent_version text not null default '2026-12-draft',
  updated_at timestamptz not null default now()
);
-- Audit trail of every consent change (evidence of consent).
create table if not exists private.consent_log(
  user_id uuid not null, purpose text not null, granted boolean not null,
  consent_version text not null, at timestamptz not null default now()
);
alter table public.marketing_consents enable row level security;
revoke all on public.marketing_consents from anon, authenticated;
grant select on public.marketing_consents to authenticated;
drop policy if exists own_consent on public.marketing_consents;
create policy own_consent on public.marketing_consents for select to authenticated using (user_id = auth.uid());

create or replace function public.set_promo_consent(granted boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if granted is null then raise exception 'Invalid value'; end if;
  insert into public.marketing_consents(user_id, nearby_promos, updated_at) values (u, granted, now())
    on conflict (user_id) do update set nearby_promos = excluded.nearby_promos, updated_at = now();
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'nearby_promos', granted, '2026-12-draft');
end $$;

create table if not exists public.merchant_promos(
  id uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 3 and 80),
  body text check (body is null or char_length(body) <= 500),
  radius_km double precision not null default 3 check (radius_km between 0.5 and 10),
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at and ends_at <= starts_at + interval '31 days')
);
alter table public.merchant_promos enable row level security;
revoke all on public.merchant_promos from anon, authenticated;
grant select on public.merchant_promos to authenticated;
drop policy if exists promos_owner_read on public.merchant_promos;
create policy promos_owner_read on public.merchant_promos for select to authenticated
  using (exists (select 1 from public.merchants m where m.id = merchant_id and m.owner_id = auth.uid()));

create or replace function public.create_promo(merchant uuid, title text, body text, radius_km double precision, days int)
returns uuid language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid;
begin
  if not exists (select 1 from public.merchants m where m.id = merchant and m.owner_id = u and m.verification_status = 'verified') then
    raise exception 'Only verified businesses can run promos / Hanya bisnis terverifikasi';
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

-- Promos for the caller: requires opt-in AND an actively shared area; the
-- merchant learns nothing about who received it.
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
     and m.verification_status = 'verified'
     and extensions.st_dwithin(m.location, me, p.radius_km * 1000)
     and not private.are_blocked(u, m.owner_id)
   order by 7
   limit 20;
end $$;

------------------------------------------------------------------------------
-- M2. Bookings with commission (payment fields are server-only)
------------------------------------------------------------------------------
create table if not exists public.bookings(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  service text not null check (char_length(btrim(service)) between 2 and 80),
  note text check (note is null or char_length(note) <= 500),
  slot_at timestamptz not null,
  status text not null default 'requested' check (status in ('requested','confirmed','declined','cancelled','completed')),
  price_idr bigint check (price_idr is null or price_idr between 1000 and 100000000),
  commission_rate numeric(4,3) not null check (commission_rate between 0 and 0.15),
  commission_idr bigint generated always as (case when price_idr is null then null else round(price_idr * commission_rate)::bigint end) stored,
  payment_status text not null default 'not_required' check (payment_status in ('not_required','unpaid','pending','paid','refunded','failed')),
  payment_provider text check (payment_provider is null or payment_provider in ('midtrans','xendit')),
  payment_ref text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists bookings_user on public.bookings(user_id, created_at desc);
create index if not exists bookings_merchant on public.bookings(merchant_id, slot_at);
alter table public.bookings enable row level security;
revoke all on public.bookings from anon, authenticated;
grant select on public.bookings to authenticated;
drop policy if exists bookings_parties_read on public.bookings;
create policy bookings_parties_read on public.bookings for select to authenticated
  using (user_id = auth.uid()
         or exists (select 1 from public.merchants m where m.id = merchant_id and m.owner_id = auth.uid()));

create or replace function public.request_booking(merchant uuid, service text, slot_at timestamptz, note text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid; owner uuid;
begin
  select m.owner_id into owner from public.merchants m where m.id = merchant and m.verification_status = 'verified';
  if owner is null or private.are_blocked(u, owner) then raise exception 'Business not available / Bisnis tidak tersedia'; end if;
  if owner = u then raise exception 'Cannot book your own business / Tidak bisa memesan bisnis sendiri'; end if;
  if slot_at is null or slot_at < now() + interval '1 hour' or slot_at > now() + interval '90 days' then
    raise exception 'Choose a time between 1 hour and 90 days ahead / Pilih waktu 1 jam - 90 hari ke depan';
  end if;
  perform private.consume('booking', private.setting('max_booking_requests_per_day'), interval '1 day');
  insert into public.bookings(user_id, merchant_id, service, note, slot_at, commission_rate)
    values (u, merchant, btrim(service), nullif(btrim(note), ''), slot_at, private.setting('commission_rate_default'))
    returning id into new_id;
  return new_id;
end $$;

-- Merchant confirms with a price (or declines). Payment becomes 'unpaid'
-- but stays inactive until a gateway is integrated.
create or replace function public.respond_booking(booking uuid, accept boolean, price_idr bigint default null)
returns void language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user();
begin
  if accept and (price_idr is null or price_idr not between 1000 and 100000000) then
    raise exception 'Price required (Rp1.000 - Rp100.000.000) / Harga wajib';
  end if;
  update public.bookings b
     set status = case when accept then 'confirmed' else 'declined' end,
         price_idr = case when accept then respond_booking.price_idr else null end,
         payment_status = case when accept then 'unpaid' else 'not_required' end,
         updated_at = now()
   where b.id = booking and b.status = 'requested'
     and exists (select 1 from public.merchants m where m.id = b.merchant_id and m.owner_id = u);
  if not found then raise exception 'Booking not found / Booking tidak ditemukan'; end if;
end $$;

create or replace function public.cancel_booking(booking uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.bookings b set status = 'cancelled', updated_at = now()
   where b.id = booking and b.user_id = u and b.status in ('requested','confirmed')
     and b.payment_status in ('not_required','unpaid','failed');
  if not found then raise exception 'Cannot cancel this booking / Booking tidak dapat dibatalkan'; end if;
end $$;

------------------------------------------------------------------------------
-- M3–M5. Campaigns, premium, affiliates (administrator-managed)
------------------------------------------------------------------------------
create table if not exists public.sponsored_campaigns(
  id uuid primary key default gen_random_uuid(),
  sponsor_name text not null check (char_length(sponsor_name) between 2 and 80),
  kind text not null check (kind in ('contest','event','challenge')),
  title text not null check (char_length(title) between 3 and 120),
  description text check (description is null or char_length(description) <= 2000),
  terms_url text check (terms_url is null or terms_url ~ '^https://'),
  starts_at timestamptz not null, ends_at timestamptz not null check (ends_at > starts_at),
  active boolean not null default false
);
create table if not exists public.subscriptions(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  plan text not null check (plan in ('premium')),
  status text not null check (status in ('active','cancelled','expired')),
  current_period_end timestamptz not null,
  provider text check (provider in ('midtrans','xendit','app_store','play_store')),
  provider_ref text,
  updated_at timestamptz not null default now()
);
create table if not exists public.affiliate_partners(
  id uuid primary key default gen_random_uuid(),
  name text not null, category text not null check (category in ('insurance','food','health','other')),
  url text not null check (url ~ '^https://'),
  disclosure text not null default 'Tautan afiliasi: kami dapat menerima komisi. / Affiliate link: we may earn a commission.',
  active boolean not null default false
);
alter table public.sponsored_campaigns enable row level security;
alter table public.subscriptions enable row level security;
alter table public.affiliate_partners enable row level security;
revoke all on public.sponsored_campaigns, public.subscriptions, public.affiliate_partners from anon, authenticated;
grant select on public.sponsored_campaigns, public.subscriptions, public.affiliate_partners to authenticated;
drop policy if exists campaigns_read on public.sponsored_campaigns;
drop policy if exists own_subscription on public.subscriptions;
drop policy if exists partners_read on public.affiliate_partners;
create policy campaigns_read on public.sponsored_campaigns for select to authenticated using (active and ends_at > now());
create policy own_subscription on public.subscriptions for select to authenticated using (user_id = auth.uid());
create policy partners_read on public.affiliate_partners for select to authenticated using (active);

-- Entitlement check for future premium-only features. Safety, chat and
-- discovery must never call this.
create or replace function public.is_premium() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.subscriptions s
                  where s.user_id = auth.uid() and s.status = 'active' and s.current_period_end > now())
$$;

------------------------------------------------------------------------------
-- Administrator helpers (private schema: SQL editor / service role only)
------------------------------------------------------------------------------
create or replace function private.admin_set_merchant_status(merchant uuid, new_status text) returns void
language sql security definer set search_path = '' as $$
  update public.merchants set verification_status = new_status where id = merchant
$$;
create or replace function private.admin_feature_merchant(merchant uuid, days int) returns void
language sql security definer set search_path = '' as $$
  update public.merchants set featured_until = greatest(coalesce(featured_until, now()), now()) + make_interval(days => days)
   where id = merchant and verification_status = 'verified'
$$;

-- Anonymous-sign-in sessions get nothing from the new tables either.
do $$
declare t text;
begin
  foreach t in array array['merchants','marketing_consents','merchant_promos','bookings','sponsored_campaigns','subscriptions','affiliate_partners'] loop
    execute format('drop policy if exists no_anonymous_users on public.%I', t);
    execute format('create policy no_anonymous_users on public.%I as restrictive for all to authenticated
                      using (not coalesce((auth.jwt() ->> ''is_anonymous'')::boolean, false))', t);
  end loop;
end $$;

revoke all on function
  public.register_merchant(text, text, double precision, double precision, text, text, text, text, text),
  public.nearby_merchants(double precision, double precision, double precision, text),
  public.set_promo_consent(boolean), public.create_promo(uuid, text, text, double precision, int),
  public.promos_for_me(), public.request_booking(uuid, text, timestamptz, text),
  public.respond_booking(uuid, boolean, bigint), public.cancel_booking(uuid), public.is_premium()
from public, anon;
grant execute on function
  public.register_merchant(text, text, double precision, double precision, text, text, text, text, text),
  public.nearby_merchants(double precision, double precision, double precision, text),
  public.set_promo_consent(boolean), public.create_promo(uuid, text, text, double precision, int),
  public.promos_for_me(), public.request_booking(uuid, text, timestamptz, text),
  public.respond_booking(uuid, boolean, bigint), public.cancel_booking(uuid), public.is_premium()
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;
