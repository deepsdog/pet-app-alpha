-- 003_hardening.sql — Alpha 0.3.0-dev security and privacy hardening.
-- Fixes audit findings D1-D8, D13-D15 (see docs/AUDIT_FIXES.md).
-- Run once AFTER 001 and 002. Written to be safely re-runnable.
-- Does not rename any table, function or project identifier.
begin;

------------------------------------------------------------------------------
-- 0. Private schema: never exposed through the API (no USAGE for API roles).
------------------------------------------------------------------------------
create schema if not exists private;
revoke all on schema private from public;
do $$ begin
  execute 'revoke all on schema private from anon, authenticated';
end $$;

-- Tunable limits. Business decisions (k, retention) can be changed here
-- by an administrator without a code release.
create table if not exists private.settings(
  key text primary key,
  value numeric not null,
  note text
);
insert into private.settings(key, value, note) values
  ('k_min_owners_per_cell', 3,   'Minimum other owners in a cell before it is shown (k-anonymity). Use 1 only in a private dev project.'),
  ('max_pets_per_owner',    10,  'Prevents one account flooding discovery results.'),
  ('discovery_hours',       24,  'How long a shared area stays visible.'),
  ('max_publish_per_day',   10,  'Area shares per account per 24 h (limits moving the search centre to scrape).'),
  ('max_search_per_hour',   120, 'nearby_pets calls per account per hour.'),
  ('max_block_per_day',     50,  'block_user calls per account per 24 h.'),
  ('max_report_per_day',    20,  'report_user calls per account per 24 h.'),
  ('max_owners_returned',   50,  'Nearest owners returned per search.')
on conflict (key) do nothing;

create or replace function private.setting(p_key text) returns numeric
language sql stable set search_path = '' as $$
  select s.value from private.settings s where s.key = p_key
$$;

-- Rejects missing and anonymous (Supabase anonymous sign-in) users.
create or replace function private.require_user() returns uuid
language plpgsql stable set search_path = '' as $$
declare u uuid := auth.uid();
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then
    raise exception 'Authentication required / Perlu masuk akun';
  end if;
  return u;
end $$;

------------------------------------------------------------------------------
-- 1. Rate limiting (D4)
------------------------------------------------------------------------------
create table if not exists private.rate_events(
  user_id uuid not null,
  action text not null,
  at timestamptz not null default now()
);
create index if not exists rate_events_lookup on private.rate_events(user_id, action, at);

create or replace function private.consume(p_action text, p_max numeric, p_window interval) returns void
language plpgsql set search_path = '' as $$
declare u uuid := auth.uid(); n int;
begin
  perform pg_advisory_xact_lock(hashtextextended(u::text || ':' || p_action, 0));
  select count(*) into n from private.rate_events r
   where r.user_id = u and r.action = p_action and r.at > now() - p_window;
  if n >= p_max then
    raise exception 'Rate limit reached, try again later / Batas permintaan tercapai, coba lagi nanti';
  end if;
  insert into private.rate_events(user_id, action) values (u, p_action);
end $$;

------------------------------------------------------------------------------
-- 2. Input validation (D8) and pet cap (D3)
------------------------------------------------------------------------------
alter table public.pets alter column created_at set not null;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'pets_name_clean') then
    alter table public.pets add constraint pets_name_clean
      check (char_length(btrim(name)) between 1 and 50 and name !~ '[[:cntrl:]]');
  end if;
  if not exists (select 1 from pg_constraint where conname = 'pets_breed_clean') then
    alter table public.pets add constraint pets_breed_clean
      check (breed is null or (char_length(breed) <= 50 and breed !~ '[[:cntrl:]]'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'pets_species_known') then
    alter table public.pets add constraint pets_species_known
      check (species in ('Dog','Cat','Bird','Rabbit','Fish','Reptile','Other'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'profiles_display_name_clean') then
    alter table public.profiles add constraint profiles_display_name_clean
      check (char_length(btrim(display_name)) between 1 and 50 and display_name !~ '[[:cntrl:]]');
  end if;
end $$;

create or replace function private.enforce_pet_limit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(new.owner_id::text, 1));
  if (select count(*) from public.pets p where p.owner_id = new.owner_id)
     >= private.setting('max_pets_per_owner') then
    raise exception 'Pet limit reached / Batas jumlah peliharaan tercapai';
  end if;
  return new;
end $$;
drop trigger if exists pets_limit on public.pets;
create trigger pets_limit before insert on public.pets
  for each row execute function private.enforce_pet_limit();

------------------------------------------------------------------------------
-- 3. Defence in depth: anonymous-sign-in sessions get no table access
------------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['profiles','pets','blocks','location_preferences','posts','reports'] loop
    execute format('drop policy if exists no_anonymous_users on public.%I', t);
    execute format(
      'create policy no_anonymous_users on public.%I as restrictive for all to authenticated
         using (not coalesce((auth.jwt() ->> ''is_anonymous'')::boolean, false))
         with check (not coalesce((auth.jwt() ->> ''is_anonymous'')::boolean, false))', t);
  end loop;
end $$;

------------------------------------------------------------------------------
-- 4. Blocking and reporting only through RPCs (D15, D4)
------------------------------------------------------------------------------
revoke insert, update on public.blocks from authenticated;   -- SELECT and DELETE (unblock) remain, own rows only
revoke insert on public.reports from authenticated;

create or replace function public.block_user(target uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  perform private.consume('block', private.setting('max_block_per_day'), interval '1 day');
  -- Unknown targets are a silent no-op: no account-existence oracle.
  insert into public.blocks(blocker, blocked)
    select u, target where exists (select 1 from public.profiles p where p.id = target)
    on conflict do nothing;
end $$;

create or replace function public.report_user(target uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 2000 then
    raise exception 'Reason required (max 2000 characters) / Alasan wajib (maks. 2000 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  insert into public.reports(reporter, target, reason)
    select u, target, btrim(reason) where exists (select 1 from public.profiles p where p.id = target);
end $$;

------------------------------------------------------------------------------
-- 5. Discovery: retention (D5), status (D7), reciprocity + k-anonymity +
--    distance ordering (D1, D2, D3)
------------------------------------------------------------------------------
-- Visibility changes only through publish/hide RPCs (keeps consent state consistent).
revoke insert, update, delete on public.location_preferences from authenticated;
create index if not exists discovery_cells_expiry on public.discovery_cells(expires_at);

create or replace function private.point(lat double precision, lng double precision) returns extensions.geography
language sql immutable set search_path = '' as $$
  select extensions.st_setsrid(extensions.st_makepoint(lng, lat), 4326)::extensions.geography
$$;

-- Centre of the grid cell of the given size (degrees) containing lat/lng.
create or replace function private.snap(v double precision, size double precision, maxv double precision) returns double precision
language sql immutable set search_path = '' as $$
  select least(maxv - size / 2, floor(v / size) * size + size / 2)
$$;

create or replace function private.purge_expired() returns void
language sql security definer set search_path = '' as $$
  delete from public.discovery_cells where expires_at <= now();
  update public.location_preferences v set visibility = 'invisible'
   where v.visibility = 'approximate'
     and not exists (select 1 from public.discovery_cells d where d.owner_id = v.owner_id);
  delete from private.rate_events where at < now() - interval '2 days';
$$;

create or replace function public.publish_discovery(lat double precision, lng double precision) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.profiles where id = u) then raise exception 'Save profile first / Simpan profil terlebih dahulu'; end if;
  if lat is null or lng is null or not (lat between -90 and 90 and lng between -180 and 180) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  perform private.consume('publish', private.setting('max_publish_per_day'), interval '1 day');
  perform private.purge_expired();
  insert into public.location_preferences(owner_id, visibility) values (u, 'approximate')
    on conflict (owner_id) do update set visibility = 'approximate';
  insert into public.discovery_cells(owner_id, cell_center, expires_at)
    values (u,
            private.point(private.snap(lat, 0.01, 90), private.snap(lng, 0.01, 180)),
            now() + make_interval(hours => private.setting('discovery_hours')::int))
    on conflict (owner_id) do update set cell_center = excluded.cell_center, expires_at = excluded.expires_at;
end $$;

create or replace function public.hide_discovery() returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Authentication required / Perlu masuk akun'; end if;
  delete from public.discovery_cells where owner_id = u;
  update public.location_preferences set visibility = 'invisible' where owner_id = u;
end $$;

create or replace function public.my_discovery_status() returns table(visible boolean, expires_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select coalesce(d.expires_at > now() and v.visibility = 'approximate', false),
         case when d.expires_at > now() then d.expires_at end
    from (select auth.uid() as u) me
    left join public.location_preferences v on v.owner_id = me.u
    left join public.discovery_cells d on d.owner_id = me.u
   where me.u is not null
$$;

-- Old signature accepted any search centre (D1). Replaced: the centre is now
-- the caller's own shared cell, chosen by the server.
drop function if exists public.nearby_pets(double precision, double precision, double precision);

create or replace function public.nearby_pets(radius_km double precision, species_filter text default null)
returns table(pet_id uuid, owner_id uuid, pet_name text, owner_name text, species text, breed text,
              latitude double precision, longitude double precision, distance_km double precision)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  u uuid := private.require_user();
  me extensions.geography;
  k int := private.setting('k_min_owners_per_cell')::int;
  max_owners int := private.setting('max_owners_returned')::int;
begin
  if radius_km is null or not (radius_km between 1 and 50) then raise exception 'Invalid search / Pencarian tidak valid'; end if;
  if species_filter is not null and species_filter not in ('Dog','Cat','Bird','Rabbit','Fish','Reptile','Other') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  select d.cell_center into me
    from public.discovery_cells d join public.location_preferences v on v.owner_id = d.owner_id
   where d.owner_id = u and d.expires_at > now() and v.visibility = 'approximate';
  if me is null then
    raise exception 'Share your approximate area first / Bagikan area perkiraan Anda terlebih dahulu';
  end if;
  perform private.consume('search', private.setting('max_search_per_hour'), interval '1 hour');

  return query
  with active as (
    select d.owner_id,
           extensions.st_y(d.cell_center::extensions.geometry) as flat,
           extensions.st_x(d.cell_center::extensions.geometry) as flng
      from public.discovery_cells d join public.location_preferences v on v.owner_id = d.owner_id
     where d.expires_at > now() and v.visibility = 'approximate' and d.owner_id <> u
  ), fine as (
    select a.*, private.snap(a.flat, 0.05, 90) as clat, private.snap(a.flng, 0.05, 180) as clng,
           count(*) over (partition by round(a.flat::numeric, 4), round(a.flng::numeric, 4)) as fine_n
      from active a
  ), graded as (
    select f.*, count(*) filter (where f.fine_n < k)
                  over (partition by round(f.clat::numeric, 4), round(f.clng::numeric, 4)) as coarse_n
      from fine f
  ), shown as (
    -- Cell with >= k owners: ~1 km centre. Otherwise the ~5.5 km parent cell if it
    -- holds >= k such owners. Otherwise hidden.
    select g.owner_id,
           case when g.fine_n >= k then g.flat else g.clat end as lat,
           case when g.fine_n >= k then g.flng else g.clng end as lng
      from graded g
     where g.fine_n >= k or g.coarse_n >= k
  ), nearest as (
    select s.owner_id, s.lat, s.lng,
           extensions.st_distance(me, private.point(s.lat, s.lng)) / 1000 as dist
      from shown s
     where extensions.st_dwithin(me, private.point(s.lat, s.lng), radius_km * 1000)
       and not exists (select 1 from public.blocks b
                        where (b.blocker = u and b.blocked = s.owner_id)
                           or (b.blocked = u and b.blocker = s.owner_id))
       and (species_filter is null
            or exists (select 1 from public.pets p where p.owner_id = s.owner_id and p.species = species_filter))
     order by dist, s.owner_id
     limit max_owners
  )
  select p.id, n.owner_id, p.name, o.display_name, p.species, p.breed, n.lat, n.lng,
         round(n.dist::numeric, 1)::double precision
    from nearest n
    join public.profiles o on o.id = n.owner_id
    join public.pets p on p.owner_id = n.owner_id
   where species_filter is null or p.species = species_filter
   order by n.dist, n.owner_id, p.created_at, p.id;
end $$;

------------------------------------------------------------------------------
-- 6. Account deletion (D6). Deletes the auth user; profile, pets, blocks,
--    shared area and preferences cascade. Verify on the hosted project; if
--    the postgres role cannot delete auth.users there, move to an Edge Function.
------------------------------------------------------------------------------
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Authentication required / Perlu masuk akun'; end if;
  delete from private.rate_events where user_id = u;
  delete from auth.users where id = u;
end $$;

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.publish_discovery(double precision, double precision),
  public.hide_discovery(),
  public.nearby_pets(double precision, text),
  public.my_discovery_status(),
  public.block_user(uuid),
  public.report_user(uuid, text),
  public.delete_my_account()
from public, anon;
grant execute on function
  public.publish_discovery(double precision, double precision),
  public.hide_discovery(),
  public.nearby_pets(double precision, text),
  public.my_discovery_status(),
  public.block_user(uuid),
  public.report_user(uuid, text),
  public.delete_my_account()
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

-- Scheduled cleanup every 15 minutes when pg_cron is enabled (Dashboard >
-- Database > Extensions). Without it, cleanup still runs on every publish.
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    execute $q$select cron.schedule('purge_expired_discovery', '*/15 * * * *', 'select private.purge_expired()')$q$;
  end if;
end $$;

commit;
