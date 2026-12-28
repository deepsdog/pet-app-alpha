-- 024_real_merchants.sql — real merchants on the map (Pak D 2026-12-22:
-- "pasang semua fitur itu agar bisa bekerja real").
-- Run once AFTER 001-022 (the Supabase deploy workflow applies it). Re-runnable.
--
--   1. The applicant marks the business location and consents to being shown
--      publicly (set_merchant_listing). This consent is separate from the
--      consent to process the form and is recorded in private.consent_log.
--   2. An administrator approves the application (inbox in the app, or the
--      status column in the dashboard).
--   3. As soon as BOTH are true, a verified row in public.merchants is
--      created and the business appears on the map. The order does not matter.
--   * Changing the status away from "approved" hides the listing (suspended).
--   * Withdrawing the application deletes the listing too.
--   * When the application row is purged after 12 months, the listing stays;
--     the owner can remove it any time with remove_my_merchant.
--   * The 15 fictional demo businesses of migration 012 are removed.
--   * Never copied to the listing: contact name, email, identity document.
begin;

delete from public.merchants where is_demo;

alter table public.merchant_applications
  add column if not exists listing_location extensions.geography(Point, 4326),
  add column if not exists listing_consented_at timestamptz,
  add column if not exists listing_consent_version text
    check (listing_consent_version is null or char_length(listing_consent_version) <= 40);
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'merchant_applications_listing_complete') then
    alter table public.merchant_applications add constraint merchant_applications_listing_complete
      check ((listing_consented_at is null) = (listing_location is null)
         and (listing_consented_at is null) = (listing_consent_version is null));
  end if;
end $$;
grant select (listing_consented_at) on public.merchant_applications to authenticated;

alter table public.merchants
  add column if not exists application_id uuid references public.merchant_applications(id) on delete set null,
  add column if not exists categories text[] not null default '{}';
create unique index if not exists merchants_application on public.merchants(application_id)
  where application_id is not null;

------------------------------------------------------------------------------
-- Application -> listing
------------------------------------------------------------------------------
-- Form categories that have no map category of their own become 'other'.
create or replace function private.map_categories(cats text[]) returns text[]
language sql immutable set search_path = '' as $$
  select coalesce(array_agg(k.key order by k.pos), array['other'])
    from unnest(array['vet','hotel','grooming','pet_shop','trainer','cafe','other']) with ordinality k(key, pos)
   where k.key = any(cats) or (k.key = 'other' and cats && array['sitter','transport'])
$$;

-- "@name" (Instagram) or an https link; anything else is not shown.
create or replace function private.listing_website(social text) returns text
language sql immutable set search_path = '' as $$
  select case
    when btrim(social) ~ '^@[A-Za-z0-9_.]{1,30}$' then 'https://www.instagram.com/' || substr(btrim(social), 2)
    when btrim(social) ~ '^https://[^ ]{4,190}$' then btrim(social)
  end
$$;

create or replace function private.sync_merchant_listing() returns trigger
language plpgsql security definer set search_path = '' as $$
declare cats text[];
begin
  if new.status = 'approved' and new.listing_consented_at is not null then
    -- Hidden earlier and approved again: show it, keep the owner's edits.
    update public.merchants m set verification_status = 'verified' where m.application_id = new.id;
    if not found then
      cats := private.map_categories(new.categories);
      insert into public.merchants(owner_id, application_id, name, category, categories, description, phone,
                                   website, address_text, city, location, verification_status)
      values (new.user_id, new.id, left(btrim(new.business_name), 80), cats[1],
              array(select distinct c from unnest(new.categories || cats) c order by c), new.description, new.phone,
              private.listing_website(new.social), coalesce(new.address, new.area), new.city,
              new.listing_location, 'verified');
    end if;
  else
    update public.merchants m set verification_status = 'suspended'
     where m.application_id = new.id and m.verification_status = 'verified';
  end if;
  return new;
end $$;

drop trigger if exists merchant_application_listing on public.merchant_applications;
create trigger merchant_application_listing
  after update of status, listing_consented_at on public.merchant_applications
  for each row
  when (old.status is distinct from new.status or old.listing_consented_at is distinct from new.listing_consented_at)
  execute function private.sync_merchant_listing();

-- Applicant: business location + consent to publish the business data.
create or replace function public.set_merchant_listing(application uuid, lat double precision,
                                                       lng double precision, consent_version text)
returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text := btrim(coalesce(consent_version, ''));
begin
  if v = '' or char_length(v) > 40 then
    raise exception 'Consent required / Persetujuan wajib diberikan';
  end if;
  -- Indonesia only (bounding box); also rejects null, NaN and 0,0.
  if lat is null or lng is null or not (lat between -11.5 and 6.5 and lng between 94.5 and 141.5) then
    raise exception 'Mark a location in Indonesia / Tandai lokasi usaha di Indonesia';
  end if;
  if exists (select 1 from public.merchants m where m.application_id = application and m.owner_id = u) then
    raise exception 'Already listed; contact Kumpaw to move it / Usaha sudah tercantum; hubungi Kumpaw untuk memindahkan lokasi';
  end if;
  update public.merchant_applications a
     set listing_location = private.point(lat, lng), listing_consented_at = now(),
         listing_consent_version = v, updated_at = now()
   where a.id = application and a.user_id = u;
  if not found then raise exception 'Application not found / Pendaftaran tidak ditemukan'; end if;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_listing', true, v);
end $$;

-- Owner: take the business off the map for good. The publication consent on
-- the application is withdrawn with it, so approval alone cannot restore it.
create or replace function public.remove_my_merchant(merchant uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); app uuid; v text;
begin
  delete from public.merchants m where m.id = merchant and m.owner_id = u returning m.application_id into app;
  if not found then raise exception 'Business not found / Usaha tidak ditemukan'; end if;
  select a.listing_consent_version into v from public.merchant_applications a where a.id = app;
  update public.merchant_applications a
     set listing_location = null, listing_consented_at = null, listing_consent_version = null, updated_at = now()
   where a.id = app;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_listing', false, coalesce(v, 'unknown'));
end $$;

-- As in 010, and the listing goes too (consent withdrawn).
create or replace function public.withdraw_merchant_application(application uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text; doc text;
begin
  delete from public.merchants m where m.application_id = application and m.owner_id = u;
  delete from public.merchant_applications a where a.id = application and a.user_id = u
    returning a.consent_version, a.document_path into v, doc;
  if v is null then raise exception 'Application not found / Pendaftaran tidak ditemukan'; end if;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', false, v);
  return doc;
end $$;

------------------------------------------------------------------------------
-- Administrator inbox: also returns the marked location and listing state
------------------------------------------------------------------------------
drop function if exists public.admin_merchant_applications(text);
create function public.admin_merchant_applications(status_filter text default null)
returns table(id uuid, business_name text, categories text[], contact_name text, phone text,
              email text, city text, area text, address text, social text, description text,
              applicant_type text, document_type text, document_path text,
              status text, admin_note text, created_at timestamptz, updated_at timestamptz,
              listing_latitude double precision, listing_longitude double precision, is_listed boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform private.require_admin();
  if status_filter is not null and status_filter not in ('new','contacted','approved','rejected') then
    raise exception 'Invalid status';
  end if;
  return query
  select a.id, a.business_name, a.categories, a.contact_name, a.phone, a.email, a.city, a.area,
         a.address, a.social, a.description, a.applicant_type, a.document_type, a.document_path,
         a.status, a.admin_note, a.created_at, a.updated_at,
         extensions.st_y(a.listing_location::extensions.geometry),
         extensions.st_x(a.listing_location::extensions.geometry),
         exists (select 1 from public.merchants m
                  where m.application_id = a.id and m.verification_status = 'verified')
    from public.merchant_applications a
   where status_filter is null or a.status = status_filter
   order by a.created_at desc
   limit 500;
end $$;

------------------------------------------------------------------------------
-- Map search: a business is found under every category it offers
------------------------------------------------------------------------------
create or replace function public.map_merchants(category_filter text default null, search text default null)
returns table(id uuid, name text, category text, description text, phone text, website text,
              address_text text, city text, latitude double precision, longitude double precision,
              distance_km double precision, is_featured boolean, is_demo boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  u uuid := private.require_user();
  me extensions.geography := private.my_position(u);
  q text := nullif(btrim(coalesce(search, '')), '');
begin
  if category_filter is not null and category_filter not in
     ('vet','grooming','pet_shop','cafe','hotel','trainer','sitter','transport','other') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  if q is not null and (char_length(q) > 60 or q ~ '[[:cntrl:]]') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  perform private.consume('merchant_search', private.setting('max_merchant_search_per_hour'), interval '1 hour');
  q := replace(replace(replace(q, '\', '\\'), '%', '\%'), '_', '\_');
  return query
  select m.id, m.name, m.category, m.description, m.phone, m.website, m.address_text, m.city,
         extensions.st_y(m.location::extensions.geometry), extensions.st_x(m.location::extensions.geometry),
         case when me is null then null
              else round((extensions.st_distance(m.location, me) / 1000)::numeric, 1)::double precision end,
         coalesce(m.featured_until > now(), false),
         m.is_demo
    from public.merchants m
   where m.verification_status = 'verified'
     and (category_filter is null or m.category = category_filter or category_filter = any(m.categories))
     and (q is null or m.name ilike '%' || q || '%' or m.city ilike '%' || q || '%'
          or m.address_text ilike '%' || q || '%')
     and (m.owner_id is null or not private.are_blocked(u, m.owner_id))
   order by coalesce(m.featured_until > now(), false) desc,
            case when me is null then 0 else extensions.st_distance(m.location, me) end,
            m.name, m.id
   limit private.setting('max_map_merchants')::int;
end $$;

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function
  public.set_merchant_listing(uuid, double precision, double precision, text),
  public.remove_my_merchant(uuid), public.withdraw_merchant_application(uuid),
  public.admin_merchant_applications(text), public.map_merchants(text, text)
from public, anon;
grant execute on function
  public.set_merchant_listing(uuid, double precision, double precision, text),
  public.remove_my_merchant(uuid), public.withdraw_merchant_application(uuid),
  public.admin_merchant_applications(text), public.map_merchants(text, text)
to authenticated;
revoke all on function private.map_categories(text[]), private.listing_website(text),
  private.sync_merchant_listing() from public, anon, authenticated;

commit;
