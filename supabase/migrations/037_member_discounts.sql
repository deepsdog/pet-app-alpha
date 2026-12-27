-- 037_member_discounts.sql — discounts from merchants for Premium users
-- (Pak D 2026-12-27: "untuk pengguna premium, tawarkan diskon dari merchant,
-- berarti siapkan juga bentuk kerjasama tersebut").
-- Run once AFTER 001-034 (035 and 036 are separate and not needed). Re-runnable.
--
--   * Any verified business may offer discounts, on Dasar or Pro, free of
--     charge. The business bears the discount; no money passes through Kumpaw.
--   * Agreement: each offer records which version of the member discount terms
--     the owner accepted, and when (also in private.consent_log).
--   * Only users for whom is_premium() is true see the offers and get a code.
--     Others only learn how many there are.
--   * At the till the member shows a 6-digit code (15 minutes). The business
--     checks it in the app, which uses it up. The business never learns who
--     the member is; the member's use is stored to apply the usage limit.
begin;

insert into private.settings(key, value, note) values
  ('max_member_offers_per_merchant', 3,   'Member discounts: running offers per business.'),
  ('max_member_codes_per_day',       20,  'Member discounts: codes per member per 24 h.'),
  ('max_member_code_checks_per_day', 300, 'Member discounts: codes checked per business owner per 24 h.')
on conflict (key) do nothing;

create table if not exists private.member_offers(
  id uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  kind text not null check (kind in ('percent','amount')),
  value int not null,
  applies_to text not null check (char_length(applies_to) between 3 and 80 and applies_to !~ '[[:cntrl:]]'),
  terms text check (char_length(terms) <= 500),
  min_spend_idr int check (min_spend_idr between 1000 and 100000000),
  usage text not null check (usage in ('once','monthly','unlimited')),
  terms_version text not null check (char_length(terms_version) between 3 and 60),
  accepted_at timestamptz not null default now(),
  ends_at timestamptz not null,
  stopped_at timestamptz,
  stop_note text check (char_length(stop_note) <= 300),
  check (case kind when 'percent' then value between 5 and 100 else value between 1000 and 100000000 end),
  -- "Rp50.000 off from Rp20.000" would be no real offer.
  check (kind <> 'amount' or min_spend_idr is null or min_spend_idr >= value)
);
create index if not exists member_offers_merchant on private.member_offers(merchant_id);
drop trigger if exists tolak_kata_kasar on private.member_offers;
create trigger tolak_kata_kasar before insert or update on private.member_offers
  for each row execute function private.tolak_kata_kasar('applies_to:nama', 'terms:teks');

create table if not exists private.member_codes(
  id uuid primary key default gen_random_uuid(),
  offer_id uuid not null references private.member_offers(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  code text not null check (code ~ '^[0-9]{6}$'),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  used_at timestamptz
);
create index if not exists member_codes_offer on private.member_codes(offer_id, user_id);
create index if not exists member_codes_user on private.member_codes(user_id);

create or replace function private.member_offer_live(o private.member_offers) returns boolean
language sql stable security definer set search_path = '' as $$
  select o.stopped_at is null and o.ends_at > now()
     and exists (select 1 from public.merchants m where m.id = o.merchant_id and m.verification_status = 'verified')
$$;

-- Used up by this member? "monthly" follows the calendar month in Jakarta.
create or replace function private.member_offer_used(o private.member_offers, member uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select o.usage <> 'unlimited' and exists (
    select 1 from private.member_codes c
     where c.offer_id = o.id and c.user_id = member and c.used_at is not null
       and (o.usage = 'once' or date_trunc('month', c.used_at at time zone 'Asia/Jakarta')
                              = date_trunc('month', now() at time zone 'Asia/Jakarta')))
$$;

create or replace function private.member_offer_json(o private.member_offers) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('id', o.id, 'kind', o.kind, 'value', o.value, 'applies_to', o.applies_to,
    'terms', o.terms, 'min_spend_idr', o.min_spend_idr, 'usage', o.usage, 'ends_at', o.ends_at)
$$;

------------------------------------------------------------------------------
-- Premium users
------------------------------------------------------------------------------
create or replace function public.member_offers() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); premium boolean := public.is_premium(); me extensions.geography;
begin
  if premium then
    select d.cell_center into me from public.discovery_cells d where d.owner_id = u and d.expires_at > now();
  end if;
  return jsonb_build_object(
    'premium', premium,
    'count', (select count(*) from private.member_offers o join public.merchants m on m.id = o.merchant_id
               where private.member_offer_live(o) and m.owner_id is distinct from u
                 and not private.are_blocked(u, m.owner_id)),
    'offers', case when not premium then '[]'::jsonb else coalesce((
      select jsonb_agg(z.j order by z.distance nulls last, z.name, z.ends_at) from (
        select private.member_offer_json(o) || jsonb_build_object(
                 'merchant_id', m.id, 'merchant_name', m.name, 'category', m.category,
                 'city', m.city, 'address', m.address_text, 'phone', m.phone,
                 'distance_km', round((extensions.st_distance(m.location, me) / 1000)::numeric, 1),
                 'used', private.member_offer_used(o, u)) as j,
               extensions.st_distance(m.location, me) as distance, m.name, o.ends_at
          from private.member_offers o join public.merchants m on m.id = o.merchant_id
         where private.member_offer_live(o) and m.owner_id is distinct from u
           and not private.are_blocked(u, m.owner_id)
         order by distance nulls last, m.name, o.ends_at limit 200) z), '[]'::jsonb) end);
end $$;

-- Code to show at the till. Asking again while it is valid gives the same one.
create or replace function public.member_offer_code(offer uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); o private.member_offers; c private.member_codes; owner uuid; n text;
begin
  if not public.is_premium() then
    raise exception 'For Premium members only / Khusus anggota Premium';
  end if;
  select * into o from private.member_offers x where x.id = offer;
  select m.owner_id into owner from public.merchants m where m.id = o.merchant_id;
  if o.id is null or not private.member_offer_live(o) or private.are_blocked(u, owner) then
    raise exception 'This discount is no longer available / Diskon ini sudah tidak tersedia';
  end if;
  if owner = u then
    raise exception 'Not for your own business / Tidak berlaku di usaha sendiri';
  end if;
  -- One at a time per business, so that a code is unique there.
  perform pg_advisory_xact_lock(hashtextextended('member_code:' || o.merchant_id::text, 0));
  if private.member_offer_used(o, u) then
    raise exception 'You have used this discount / Diskon ini sudah Anda pakai';
  end if;
  select * into c from private.member_codes x
   where x.offer_id = o.id and x.user_id = u and x.used_at is null and x.expires_at > now() limit 1;
  if c.id is null then
    perform private.consume('member_code', private.setting('max_member_codes_per_day'), interval '1 day');
    delete from private.member_codes x where x.user_id = u and x.used_at is null and x.expires_at < now() - interval '1 day';
    loop
      -- 24 random bits from a version 4 UUID (cryptographically strong).
      n := lpad(((('x' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 7))::bit(28)::int) % 1000000)::text, 6, '0');
      exit when not exists (
        select 1 from private.member_codes x join private.member_offers y on y.id = x.offer_id
         where y.merchant_id = o.merchant_id and x.code = n and x.created_at > now() - interval '1 day');
    end loop;
    insert into private.member_codes(offer_id, user_id, code, expires_at)
      values (o.id, u, n, now() + interval '15 minutes') returning * into c;
  end if;
  return jsonb_build_object('code', c.code, 'expires_at', c.expires_at);
end $$;

------------------------------------------------------------------------------
-- Businesses
------------------------------------------------------------------------------
create or replace function public.my_member_offers() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('merchant_id', m.id, 'name', m.name, 'offers', coalesce((
             select jsonb_agg(private.member_offer_json(o) || jsonb_build_object(
                      'stop_note', o.stop_note,
                      'used_count', (select count(*) from private.member_codes c
                                      where c.offer_id = o.id and c.used_at is not null)) order by o.ends_at, o.id)
               from private.member_offers o
              where o.merchant_id = m.id and o.ends_at > now()
                and (o.stopped_at is null or o.stop_note is not null)), '[]'::jsonb)) order by m.name, m.id)
      from public.merchants m where m.owner_id = u and m.verification_status = 'verified'), '[]'::jsonb);
end $$;

create or replace function public.create_member_offer(
  merchant uuid, kind text, value int, applies_to text, terms text, min_spend_idr int,
  usage text, months int, terms_version text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid;
begin
  perform 1 from public.merchants m
    where m.id = merchant and m.owner_id = u and m.verification_status = 'verified' for update;
  if not found then
    raise exception 'Only verified businesses can offer this / Hanya usaha terverifikasi';
  end if;
  if char_length(btrim(coalesce(terms_version, ''))) < 3 then
    raise exception 'Accept the member discount terms first / Setujui dahulu ketentuan diskon anggota';
  end if;
  if months is null or months not in (1, 3, 6, 12) then
    raise exception 'Invalid period / Periode tidak valid';
  end if;
  if kind is null or value is null or usage is null or usage not in ('once','monthly','unlimited')
     or not coalesce(case kind when 'percent' then value between 5 and 100
                               when 'amount' then value between 1000 and 100000000 end, false) then
    raise exception 'Discount must be 5-100%% or at least Rp1,000 / Diskon harus 5-100%% atau minimal Rp1.000';
  end if;
  if min_spend_idr is not null and (min_spend_idr not between 1000 and 100000000
     or (kind = 'amount' and min_spend_idr < value)) then
    raise exception 'Minimum spend is not valid / Minimal belanja tidak valid';
  end if;
  if char_length(btrim(coalesce(applies_to, ''))) not between 3 and 80 or char_length(coalesce(terms, '')) > 500 then
    raise exception 'Say what the discount is for / Isi diskon berlaku untuk apa';
  end if;
  if (select count(*) from private.member_offers o
       where o.merchant_id = merchant and o.stopped_at is null and o.ends_at > now())
     >= private.setting('max_member_offers_per_merchant') then
    raise exception 'Too many running discounts / Terlalu banyak diskon yang berjalan';
  end if;
  insert into private.member_offers(merchant_id, kind, value, applies_to, terms, min_spend_idr, usage, terms_version, ends_at)
    values (merchant, kind, value, btrim(applies_to), nullif(btrim(terms), ''), min_spend_idr, usage,
            btrim(terms_version), now() + make_interval(months => months))
    returning id into new_id;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'member_discount', true, btrim(terms_version));
  return new_id;
end $$;

-- Codes already handed out stay valid for their 15 minutes.
create or replace function public.stop_member_offer(offer uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user();
begin
  update private.member_offers o set stopped_at = now()
   where o.id = offer and o.stopped_at is null
     and exists (select 1 from public.merchants m where m.id = o.merchant_id and m.owner_id = u);
  if not found then raise exception 'Discount not found / Diskon tidak ditemukan'; end if;
end $$;

-- Checks a member's code and uses it up. result: ok, used, expired, unknown.
-- Wrong codes are an answer, not an error, so that they count for the limit.
create or replace function public.redeem_member_code(merchant uuid, code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); c private.member_codes; o private.member_offers; r text;
begin
  if not exists (select 1 from public.merchants m
                  where m.id = merchant and m.owner_id = u and m.verification_status = 'verified') then
    raise exception 'Business not found / Usaha tidak ditemukan';
  end if;
  perform private.consume('member_code_check', private.setting('max_member_code_checks_per_day'), interval '1 day');
  select x.* into c from private.member_codes x join private.member_offers y on y.id = x.offer_id
   where y.merchant_id = merchant and x.code = regexp_replace(coalesce(code, ''), '[^0-9]', '', 'g')
     and x.created_at > now() - interval '1 day'
   order by x.created_at desc limit 1 for update of x;
  if c.id is null then return jsonb_build_object('result', 'unknown'); end if;
  select * into o from private.member_offers y where y.id = c.offer_id;
  if c.used_at is not null then
    r := 'used';
  elsif c.expires_at <= now() then
    r := 'expired';
  else
    r := 'ok';
    update private.member_codes x set used_at = now() where x.id = c.id returning * into c;
  end if;
  return jsonb_build_object('result', r, 'used_at', c.used_at, 'offer', private.member_offer_json(o));
end $$;

------------------------------------------------------------------------------
-- Administrator: see all running offers, stop one with a reason
------------------------------------------------------------------------------
create or replace function public.admin_member_offers() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_admin();
  return coalesce((
    select jsonb_agg(private.member_offer_json(o) || jsonb_build_object('merchant_id', m.id, 'merchant_name', m.name,
             'category', m.category, 'city', m.city, 'terms_version', o.terms_version, 'accepted_at', o.accepted_at,
             'used_count', (select count(*) from private.member_codes c where c.offer_id = o.id and c.used_at is not null))
             order by m.name, o.ends_at)
      from private.member_offers o join public.merchants m on m.id = o.merchant_id
     where private.member_offer_live(o)), '[]'::jsonb);
end $$;

create or replace function public.admin_stop_member_offer(offer uuid, note text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
begin
  perform private.require_admin();
  if char_length(btrim(coalesce(note, ''))) not between 3 and 300 then
    raise exception 'Enter the reason / Isi alasannya';
  end if;
  update private.member_offers o set stopped_at = now(), stop_note = btrim(note)
   where o.id = offer and o.stopped_at is null;
  if not found then raise exception 'Discount not found / Diskon tidak ditemukan'; end if;
end $$;

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on private.member_offers, private.member_codes from public, anon, authenticated;
revoke all on function private.member_offer_live(private.member_offers),
  private.member_offer_used(private.member_offers, uuid), private.member_offer_json(private.member_offers)
from public, anon, authenticated;
revoke all on function
  public.member_offers(), public.member_offer_code(uuid), public.my_member_offers(),
  public.create_member_offer(uuid, text, int, text, text, int, text, int, text), public.stop_member_offer(uuid),
  public.redeem_member_code(uuid, text), public.admin_member_offers(), public.admin_stop_member_offer(uuid, text)
from public, anon;
grant execute on function
  public.member_offers(), public.member_offer_code(uuid), public.my_member_offers(),
  public.create_member_offer(uuid, text, int, text, text, int, text, int, text), public.stop_member_offer(uuid),
  public.redeem_member_code(uuid, text), public.admin_member_offers(), public.admin_stop_member_offer(uuid, text)
to authenticated;

commit;
