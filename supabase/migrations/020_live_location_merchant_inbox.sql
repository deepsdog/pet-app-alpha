-- 020_live_location_merchant_inbox.sql — Version 0.7.1: live location for
-- friends + merchant application inbox for administrators.
-- Run once AFTER 001-019 (the Supabase deploy workflow applies it). Re-runnable.
--
-- 1. Live location (Pak D 2026-12-21: "lokasi live saya perlu diaktifkan").
--    * Opt-in, per session of 15, 30 or 60 minutes; stops by itself.
--    * Only accepted friends who are not blocked see it. Strangers never do.
--    * Only the latest position is kept (no history). The row is removed when
--      the owner stops, when it expires, and with the account (cascade).
--    * Updates at most every 5 s (extra calls are ignored, not errors).
--
-- 2. Merchant application inbox (Pak D 2026-12-21: "pastikan merchant2 bisa
--    daftar beneran, setidaknya formnya masuk ke saya").
--    * private.admins lists administrator accounts. Add one in the SQL editor:
--        insert into private.admins(user_id) values ('<auth user id>');
--    * Administrators read all applications (with contact details and the
--      identity document) and set their status inside the app.
begin;

insert into private.settings(key, value, note) values
  ('live_min_update_seconds', 5, 'Minimum seconds between live location updates.'),
  ('live_stale_minutes', 10, 'Friends stop seeing a live position not updated for this long.'),
  ('max_live_starts_per_day', 30, 'Live location sessions started per account per 24 h.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Live location
------------------------------------------------------------------------------
create table if not exists public.live_locations(
  owner_id uuid primary key references public.profiles(id) on delete cascade,
  latitude double precision check (latitude between -90 and 90),
  longitude double precision check (longitude between -180 and 180),
  accuracy_m real check (accuracy_m is null or accuracy_m between 0 and 100000),
  started_at timestamptz not null default now(),
  expires_at timestamptz not null,
  updated_at timestamptz,
  check (expires_at > started_at and expires_at <= started_at + interval '60 minutes'),
  check ((latitude is null) = (longitude is null))
);
alter table public.live_locations enable row level security;
revoke all on public.live_locations from public, anon, authenticated;

create or replace function public.start_live_location(minutes integer)
returns timestamptz
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); e timestamptz;
begin
  if minutes is null or minutes not in (15, 30, 60) then
    raise exception 'Choose 15, 30 or 60 minutes / Pilih 15, 30, atau 60 menit';
  end if;
  if not exists (select 1 from public.profiles p where p.id = u) then
    raise exception 'Save your profile first / Simpan profil Anda terlebih dahulu';
  end if;
  perform private.consume('live_start', private.setting('max_live_starts_per_day'), interval '24 hours');
  delete from public.live_locations l where l.expires_at < now();
  e := now() + make_interval(mins => minutes);
  insert into public.live_locations(owner_id, started_at, expires_at)
       values (u, now(), e)
  on conflict (owner_id) do update
     set started_at = excluded.started_at, expires_at = excluded.expires_at,
         latitude = null, longitude = null, accuracy_m = null, updated_at = null;
  return e;
end $$;

-- Returns false when no session is active (the app then stops sending).
create or replace function public.update_live_location(lat double precision, lng double precision,
                                                       accuracy double precision default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if lat is null or lng is null or lat not between -90 and 90 or lng not between -180 and 180
     or lat = 'NaN'::double precision or lng = 'NaN'::double precision then
    raise exception 'Invalid location / Lokasi tidak valid';
  end if;
  if not exists (select 1 from public.live_locations l where l.owner_id = u and l.expires_at > now()) then
    delete from public.live_locations l where l.owner_id = u;
    return false;
  end if;
  update public.live_locations l
     set latitude = round(lat::numeric, 6)::double precision,
         longitude = round(lng::numeric, 6)::double precision,
         accuracy_m = case when accuracy is null or accuracy < 0 then null
                           else least(accuracy, 100000)::real end,
         updated_at = now()
   where l.owner_id = u
     and (l.updated_at is null
          or l.updated_at <= now() - make_interval(secs => private.setting('live_min_update_seconds')::int));
  return true;
end $$;

create or replace function public.stop_live_location()
returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.live_locations l where l.owner_id = u;
end $$;

create or replace function public.my_live_location()
returns table(started_at timestamptz, expires_at timestamptz, updated_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query select l.started_at, l.expires_at, l.updated_at
    from public.live_locations l where l.owner_id = u and l.expires_at > now();
end $$;

-- Accepted friends (not blocked) with an active, recently updated position.
create or replace function public.friends_live_locations()
returns table(owner_id uuid, display_name text, avatar_path text,
              latitude double precision, longitude double precision, accuracy_m real,
              updated_at timestamptz, expires_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  return query
  select o.id, o.display_name, o.avatar_path, l.latitude, l.longitude, l.accuracy_m, l.updated_at, l.expires_at
    from public.live_locations l
    join public.profiles o on o.id = l.owner_id
   where l.owner_id <> u
     and l.expires_at > now()
     and l.latitude is not null
     and l.updated_at > now() - make_interval(mins => private.setting('live_stale_minutes')::int)
     and private.connection_status(u, l.owner_id) = 'accepted'
     and not private.are_blocked(u, l.owner_id)
   order by l.updated_at desc
   limit 100;
end $$;

revoke all on function
  public.start_live_location(integer),
  public.update_live_location(double precision, double precision, double precision),
  public.stop_live_location(), public.my_live_location(), public.friends_live_locations()
from public, anon;
grant execute on function
  public.start_live_location(integer),
  public.update_live_location(double precision, double precision, double precision),
  public.stop_live_location(), public.my_live_location(), public.friends_live_locations()
to authenticated;

------------------------------------------------------------------------------
-- 2. Merchant application inbox (administrators)
------------------------------------------------------------------------------
create table if not exists private.admins(
  user_id uuid primary key references auth.users(id) on delete cascade,
  added_at timestamptz not null default now()
);

create or replace function private.is_admin(u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select u is not null and exists (select 1 from private.admins a where a.user_id = u)
$$;

create or replace function public.am_i_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select private.is_admin(auth.uid())
$$;

create or replace function private.require_admin() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.is_admin(u) then
    raise exception 'Administrators only / Khusus admin';
  end if;
  return u;
end $$;

-- Newest first; status_filter null = all. Includes contact details.
create or replace function public.admin_merchant_applications(status_filter text default null)
returns table(id uuid, business_name text, categories text[], contact_name text, phone text,
              email text, city text, area text, address text, social text, description text,
              applicant_type text, document_type text, document_path text,
              status text, admin_note text, created_at timestamptz, updated_at timestamptz)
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
         a.status, a.admin_note, a.created_at, a.updated_at
    from public.merchant_applications a
   where status_filter is null or a.status = status_filter
   order by a.created_at desc
   limit 500;
end $$;

create or replace function public.admin_new_merchant_applications_count()
returns integer
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_admin(auth.uid()) then return 0; end if;
  return (select count(*)::int from public.merchant_applications a where a.status = 'new');
end $$;

create or replace function public.admin_update_merchant_application(application uuid, new_status text,
                                                                   note text default null)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.require_admin();
  if note is not null and char_length(note) > 1000 then
    raise exception 'Note too long / Catatan terlalu panjang';
  end if;
  perform private.admin_set_application_status(application, new_status, nullif(btrim(note), ''));
end $$;

revoke all on function
  public.am_i_admin(), public.admin_merchant_applications(text),
  public.admin_new_merchant_applications_count(),
  public.admin_update_merchant_application(uuid, text, text)
from public, anon;
grant execute on function
  public.am_i_admin(), public.admin_merchant_applications(text),
  public.admin_new_merchant_applications_count(),
  public.admin_update_merchant_application(uuid, text, text)
to authenticated;

-- Administrators may open applicants' identity documents (signed URL).
drop policy if exists merchant_docs_admin_read on storage.objects;
create policy merchant_docs_admin_read on storage.objects for select to authenticated
  using (bucket_id = 'merchant-docs' and public.am_i_admin());

revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;
-- The storage policy uses public.am_i_admin() (security definer), so the
-- private schema stays closed to clients.

commit;
