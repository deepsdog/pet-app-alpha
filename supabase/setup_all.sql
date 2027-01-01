-- Kumpaw: complete database setup for a NEW, EMPTY Supabase project.
-- Paste everything into Supabase Dashboard > SQL Editor and press Run once. Generated from supabase/migrations/001-021.

-- ===== supabase/migrations/001_foundation.sql =====
-- Proposed development schema. Not connected to the demo client.
begin;
create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
create table public.profiles (id uuid primary key references auth.users(id) on delete cascade, display_name text not null check(char_length(display_name) between 1 and 100), locale text not null default 'id' check(locale in ('id','en')), created_at timestamptz not null default now());
create table public.pets (id uuid primary key default gen_random_uuid(), owner_id uuid not null references public.profiles(id) on delete cascade, name text not null, species text not null, breed text, age_years int check(age_years between 0 and 200), created_at timestamptz default now());
create index pets_owner on public.pets(owner_id);
create table public.blocks (blocker uuid references public.profiles(id) on delete cascade, blocked uuid references public.profiles(id) on delete cascade, primary key(blocker,blocked), check(blocker<>blocked));
create table public.connections (sender uuid references public.profiles(id) on delete cascade, receiver uuid references public.profiles(id) on delete cascade, status text not null default 'pending' check(status in ('pending','accepted','declined')), primary key(sender,receiver), check(sender<>receiver));
create unique index unique_connection_pair on public.connections(least(sender,receiver),greatest(sender,receiver));
create table public.location_preferences (owner_id uuid primary key references public.profiles(id) on delete cascade, visibility text not null default 'invisible' check(visibility in ('approximate','friends','invisible')));
-- Coarse cell only; never insert exact home coordinates. Trusted server writes this table.
create table public.discovery_cells (owner_id uuid primary key references public.profiles(id) on delete cascade, cell_center extensions.geography(Point,4326) not null, expires_at timestamptz not null);
create index discovery_cell_geo on public.discovery_cells using gist(cell_center);
-- Reserved for trusted service; no client policies. Live location is deliberately disabled.
create table public.live_sessions (id uuid primary key default gen_random_uuid(), owner_id uuid not null references public.profiles(id) on delete cascade, starts_at timestamptz not null default now(), expires_at timestamptz not null, revoked_at timestamptz, check(expires_at>starts_at and expires_at<=starts_at+interval '60 minutes'));
create table public.messages (id uuid primary key default gen_random_uuid(), sender uuid not null references public.profiles(id) on delete cascade, receiver uuid not null references public.profiles(id) on delete cascade, body text not null check(char_length(body) between 1 and 4000), created_at timestamptz not null default now(),check(sender<>receiver));
create table public.reports (id uuid primary key default gen_random_uuid(), reporter uuid not null references public.profiles(id) on delete cascade, target uuid not null references public.profiles(id) on delete cascade, reason text not null check(char_length(reason) between 1 and 2000), created_at timestamptz default now(),check(reporter<>target));
create table public.posts (id uuid primary key default gen_random_uuid(), author uuid not null references public.profiles(id) on delete cascade, body text not null check(char_length(body) between 1 and 4000), created_at timestamptz default now());
-- Fail closed: no cross-account reads/writes until server API, authorization and abuse tests are implemented.
alter table public.profiles enable row level security;
alter table public.pets enable row level security;
alter table public.blocks enable row level security;
alter table public.connections enable row level security;
alter table public.location_preferences enable row level security;
alter table public.discovery_cells enable row level security;
alter table public.live_sessions enable row level security;
alter table public.messages enable row level security;
alter table public.reports enable row level security;
alter table public.posts enable row level security;
revoke all on public.profiles,public.pets,public.blocks,public.connections,public.location_preferences,public.discovery_cells,public.live_sessions,public.messages,public.reports,public.posts from anon,authenticated;
grant select,insert,update on public.profiles to authenticated;
grant select,insert,update,delete on public.pets,public.blocks,public.location_preferences,public.posts to authenticated;
grant insert on public.reports to authenticated;
create policy own_profile on public.profiles for all to authenticated using(id=auth.uid()) with check(id=auth.uid());
create policy own_pets on public.pets for all to authenticated using(owner_id=auth.uid()) with check(owner_id=auth.uid());
create policy own_blocks on public.blocks for all to authenticated using(blocker=auth.uid()) with check(blocker=auth.uid());
create policy own_preferences on public.location_preferences for all to authenticated using(owner_id=auth.uid()) with check(owner_id=auth.uid());
create policy own_posts on public.posts for all to authenticated using(author=auth.uid()) with check(author=auth.uid());
create policy own_report on public.reports for insert to authenticated with check(reporter=auth.uid());
commit;

-- ===== supabase/migrations/002_connected.sql =====
begin;
-- Clients cannot directly access discovery cells. Stable ~1km grid; no raw coordinate storage.
create function public.publish_discovery(lat double precision,lng double precision) returns void
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
 if u is null or not exists(select 1 from public.profiles where id=u) then raise exception 'Save profile first'; end if;
 if lat is null or lng is null or not(lat between -90 and 90 and lng between -180 and 180) then raise exception 'Invalid coordinates'; end if;
 insert into public.location_preferences(owner_id,visibility) values(u,'approximate') on conflict(owner_id) do update set visibility='approximate';
 insert into public.discovery_cells(owner_id,cell_center,expires_at) values(u,extensions.st_setsrid(extensions.st_makepoint(least(179.995,floor(lng/0.01)*0.01+0.005),least(89.995,floor(lat/0.01)*0.01+0.005)),4326)::extensions.geography,now()+interval '24 hours') on conflict(owner_id) do update set cell_center=excluded.cell_center,expires_at=excluded.expires_at;
end $$;
create function public.hide_discovery() returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 delete from public.discovery_cells where owner_id=auth.uid();
 update public.location_preferences set visibility='invisible' where owner_id=auth.uid();
end $$;
create function public.nearby_pets(lat double precision,lng double precision,radius_km double precision)
returns table(pet_id uuid,owner_id uuid,pet_name text,owner_name text,species text,breed text,latitude double precision,longitude double precision)
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if lat is null or lng is null or radius_km is null or not(lat between -90 and 90 and lng between -180 and 180 and radius_km between 1 and 50) then raise exception 'Invalid search'; end if;
 return query select p.id,p.owner_id,p.name,o.display_name,p.species,p.breed,extensions.st_y(d.cell_center::extensions.geometry),extensions.st_x(d.cell_center::extensions.geometry)
 from public.discovery_cells d join public.location_preferences v on v.owner_id=d.owner_id join public.profiles o on o.id=d.owner_id join public.pets p on p.owner_id=d.owner_id
 where d.owner_id<>auth.uid() and d.expires_at>now() and v.visibility='approximate'
 and not exists(select 1 from public.blocks b where (b.blocker=auth.uid() and b.blocked=d.owner_id) or (b.blocked=auth.uid() and b.blocker=d.owner_id))
 and extensions.st_dwithin(d.cell_center,extensions.st_setsrid(extensions.st_makepoint(lng,lat),4326)::extensions.geography,radius_km*1000)
 order by p.id limit 100;
end $$;
revoke all on function public.publish_discovery(double precision,double precision), public.hide_discovery(), public.nearby_pets(double precision,double precision,double precision) from public,anon;
grant execute on function public.publish_discovery(double precision,double precision), public.hide_discovery(), public.nearby_pets(double precision,double precision,double precision) to authenticated;
grant update on public.blocks to authenticated;
commit;

-- ===== supabase/migrations/003_hardening.sql =====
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

-- ===== supabase/migrations/004_social.sql =====
-- 004_social.sql — Version 0.4.0-dev: owner profile, pet showcase with photos,
-- friend requests and 1:1 chat between accepted friends.
-- Run once AFTER 001, 002 and 003. Written to be safely re-runnable.
-- Privacy rules: a profile, its pets and photos are visible only to the owner,
-- accepted/pending friends, or signed-in users who currently share an area
-- within 50 km of the owner's shared area; never to blocked users. Chat only
-- between accepted friends. No location data in any of these objects.
begin;

insert into private.settings(key, value, note) values
  ('max_connection_requests_per_day', 30, 'Friend requests per account per 24 h.'),
  ('max_messages_per_hour', 300, 'Chat messages per account per hour.'),
  ('profile_view_radius_km', 50, 'Max distance between shared areas for viewing a non-friend profile.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Profile and pet showcase fields
------------------------------------------------------------------------------
alter table public.profiles add column if not exists bio text;
alter table public.profiles add column if not exists avatar_path text;
alter table public.pets add column if not exists bio text;
alter table public.pets add column if not exists photo_path text;
alter table public.messages add column if not exists read_at timestamptz;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'profiles_bio_len') then
    alter table public.profiles add constraint profiles_bio_len check (bio is null or char_length(bio) <= 300);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'pets_bio_len') then
    alter table public.pets add constraint pets_bio_len check (bio is null or char_length(bio) <= 500);
  end if;
  -- Media paths must live in the owner's own folder: <owner_id>/...
  if not exists (select 1 from pg_constraint where conname = 'profiles_avatar_own_folder') then
    alter table public.profiles add constraint profiles_avatar_own_folder
      check (avatar_path is null or avatar_path like id::text || '/%');
  end if;
  if not exists (select 1 from pg_constraint where conname = 'pets_photo_own_folder') then
    alter table public.pets add constraint pets_photo_own_folder
      check (photo_path is null or photo_path like owner_id::text || '/%');
  end if;
end $$;
create index if not exists messages_pair on public.messages(least(sender, receiver), greatest(sender, receiver), created_at desc);

------------------------------------------------------------------------------
-- 2. Relationship helpers
------------------------------------------------------------------------------
create or replace function private.are_blocked(a uuid, b uuid) returns boolean
language sql stable set search_path = '' as $$
  select exists (select 1 from public.blocks x
                  where (x.blocker = a and x.blocked = b) or (x.blocker = b and x.blocked = a))
$$;

create or replace function private.connection_status(a uuid, b uuid) returns text
language sql stable set search_path = '' as $$
  select c.status from public.connections c
   where (c.sender = a and c.receiver = b) or (c.sender = b and c.receiver = a)
$$;

create or replace function private.can_view(viewer uuid, target uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare st text;
begin
  if viewer is null or target is null then return false; end if;
  if viewer = target then return true; end if;
  if private.are_blocked(viewer, target) then return false; end if;
  st := private.connection_status(viewer, target);
  if st in ('accepted', 'pending') then return true; end if;
  return exists (
    select 1
      from public.discovery_cells mine
      join public.location_preferences mv on mv.owner_id = mine.owner_id
      join public.discovery_cells theirs on theirs.owner_id = target
      join public.location_preferences tv on tv.owner_id = theirs.owner_id
     where mine.owner_id = viewer
       and mine.expires_at > now() and mv.visibility = 'approximate'
       and theirs.expires_at > now() and tv.visibility = 'approximate'
       and extensions.st_dwithin(mine.cell_center, theirs.cell_center,
                                 private.setting('profile_view_radius_km') * 1000));
end $$;

-- Boolean wrapper used by storage policies (they run as the signed-in user).
create or replace function public.can_view_owner(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and private.can_view(auth.uid(), target)
$$;

------------------------------------------------------------------------------
-- 3. Owner profile + pet showcase (read)
------------------------------------------------------------------------------
create or replace function public.owner_profile(target uuid)
returns table(owner_id uuid, display_name text, bio text, avatar_path text,
              connection text, pets jsonb)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  if not private.can_view(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query
  select o.id, o.display_name, o.bio, o.avatar_path,
         case when o.id = u then 'self'
              else coalesce((select case when c.status = 'pending' and c.sender = u then 'pending_sent'
                                         when c.status = 'pending' then 'pending_received'
                                         else c.status end
                               from public.connections c
                              where (c.sender = u and c.receiver = o.id) or (c.sender = o.id and c.receiver = u)), 'none')
         end,
         coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'species', p.species,
                                                       'breed', p.breed, 'age_years', p.age_years,
                                                       'bio', p.bio, 'photo_path', p.photo_path)
                                    order by p.created_at)
                     from public.pets p where p.owner_id = o.id), '[]'::jsonb)
    from public.profiles o where o.id = target;
end $$;

------------------------------------------------------------------------------
-- 4. Friend requests
------------------------------------------------------------------------------
create or replace function public.request_connection(target uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); st text;
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if not private.can_view(u, target) then raise exception 'Profile not available / Profil tidak tersedia'; end if;
  perform private.consume('connect', private.setting('max_connection_requests_per_day'), interval '1 day');
  -- A pending request from the other side becomes an accepted friendship.
  update public.connections set status = 'accepted'
   where sender = target and receiver = u and status = 'pending';
  if found then return 'accepted'; end if;
  st := private.connection_status(u, target);
  if st is not null then
    if st = 'declined' then return 'pending'; end if;  -- do not reveal a decline
    return st;
  end if;
  insert into public.connections(sender, receiver, status) values (u, target, 'pending')
    on conflict do nothing;
  return 'pending';
end $$;

create or replace function public.respond_connection(requester uuid, accept boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.connections
     set status = case when accept then 'accepted' else 'declined' end
   where sender = requester and receiver = u and status = 'pending';
  if not found then raise exception 'No pending request / Tidak ada permintaan'; end if;
end $$;

create or replace function public.remove_connection(other uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.connections
   where (sender = u and receiver = other) or (sender = other and receiver = u);
end $$;

create or replace function public.my_connections()
returns table(other_id uuid, display_name text, avatar_path text, status text, unread bigint)
language sql stable security definer set search_path = '' as $$
  select o.id, o.display_name, o.avatar_path,
         case when c.status = 'pending' and c.sender = me.u then 'pending_sent'
              when c.status = 'pending' then 'pending_received'
              else c.status end,
         (select count(*) from public.messages m
           where m.sender = o.id and m.receiver = me.u and m.read_at is null)
    from (select auth.uid() as u) me
    join public.connections c on me.u in (c.sender, c.receiver)
    join public.profiles o on o.id = case when c.sender = me.u then c.receiver else c.sender end
   where me.u is not null
     and c.status in ('pending', 'accepted')
     and not private.are_blocked(me.u, o.id)
   order by 4, 2
$$;

-- Blocking also ends any friendship or pending request (replaces 003 version).
create or replace function public.block_user(target uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  perform private.consume('block', private.setting('max_block_per_day'), interval '1 day');
  insert into public.blocks(blocker, blocked)
    select u, target where exists (select 1 from public.profiles p where p.id = target)
    on conflict do nothing;
  delete from public.connections
   where (sender = u and receiver = target) or (sender = target and receiver = u);
end $$;

------------------------------------------------------------------------------
-- 5. Chat (accepted friends only). History stays readable by both parties
--    after a block (evidence for reports); sending stops immediately.
------------------------------------------------------------------------------
revoke all on public.messages from authenticated;
grant select on public.messages to authenticated;   -- writes only via RPCs
drop policy if exists own_messages on public.messages;
create policy own_messages on public.messages for select to authenticated
  using (sender = auth.uid() or receiver = auth.uid());
drop policy if exists no_anonymous_users on public.messages;
create policy no_anonymous_users on public.messages as restrictive for all to authenticated
  using (not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));

create or replace function public.send_message(receiver uuid, body text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid;
begin
  if receiver is null or receiver = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if body is null or char_length(btrim(body)) not between 1 and 4000 then
    raise exception 'Message must be 1-4000 characters / Pesan 1-4000 karakter';
  end if;
  if private.are_blocked(u, receiver) or coalesce(private.connection_status(u, receiver), '') <> 'accepted' then
    raise exception 'Chat available only between friends / Chat hanya antar teman';
  end if;
  perform private.consume('message', private.setting('max_messages_per_hour'), interval '1 hour');
  insert into public.messages(sender, receiver, body) values (u, receiver, btrim(body))
    returning id into new_id;
  return new_id;
end $$;

create or replace function public.mark_read(other uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.messages set read_at = now()
   where sender = other and receiver = u and read_at is null;
end $$;

-- Live updates through Supabase Realtime (RLS applies to subscribers).
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages') then
    execute 'alter publication supabase_realtime add table public.messages';
  end if;
end $$;

------------------------------------------------------------------------------
-- 6. Photo storage: private bucket, owner-only writes in <owner_id>/...,
--    reads only for users allowed to view that owner. JPEG/PNG/WebP, 5 MB.
--    The app strips EXIF (including GPS) before upload.
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('pet-media', 'pet-media', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists pet_media_read on storage.objects;
drop policy if exists pet_media_insert on storage.objects;
drop policy if exists pet_media_update on storage.objects;
drop policy if exists pet_media_delete on storage.objects;
create policy pet_media_read on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_view_owner(((storage.foldername(name))[1])::uuid));
create policy pet_media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'pet-media' and (storage.foldername(name))[1] = auth.uid()::text
              and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));
create policy pet_media_update on storage.objects for update to authenticated
  using (bucket_id = 'pet-media' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'pet-media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy pet_media_delete on storage.objects for delete to authenticated
  using (bucket_id = 'pet-media' and (storage.foldername(name))[1] = auth.uid()::text);

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_view_owner(uuid), public.owner_profile(uuid), public.request_connection(uuid),
  public.respond_connection(uuid, boolean), public.remove_connection(uuid), public.my_connections(),
  public.block_user(uuid), public.send_message(uuid, text), public.mark_read(uuid)
from public, anon;
grant execute on function
  public.can_view_owner(uuid), public.owner_profile(uuid), public.request_connection(uuid),
  public.respond_connection(uuid, boolean), public.remove_connection(uuid), public.my_connections(),
  public.block_user(uuid), public.send_message(uuid, text), public.mark_read(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
end $$;

commit;

-- ===== supabase/migrations/005_pet_details.sql =====
-- 005_pet_details.sql — detailed pet profile (pedigree/stamboom, identity, health basics).
-- Run once AFTER 004. Re-runnable. All new fields are optional.
-- Privacy: microchip and registration numbers are hidden from other users
-- unless the owner explicitly turns on *_public for that pet.
begin;

alter table public.pets add column if not exists registered_name text;      -- nama stamboom
alter table public.pets add column if not exists registry text;             -- e.g. PERKIN, FCI, ICA, CFA
alter table public.pets add column if not exists registration_number text;
alter table public.pets add column if not exists registration_public boolean not null default false;
alter table public.pets add column if not exists sex text;
alter table public.pets add column if not exists birth_date date;
alter table public.pets add column if not exists color_markings text;
alter table public.pets add column if not exists microchip_number text;
alter table public.pets add column if not exists microchip_public boolean not null default false;
alter table public.pets add column if not exists sire_name text;            -- father
alter table public.pets add column if not exists dam_name text;             -- mother
alter table public.pets add column if not exists neutered boolean;
alter table public.pets add column if not exists weight_kg numeric(5,2);
alter table public.pets add column if not exists temperament text;
alter table public.pets add column if not exists titles text;               -- titles/achievements

do $$
declare c record;
begin
  for c in select * from (values
    ('pets_registered_name_len', 'registered_name is null or (char_length(registered_name) between 1 and 100 and registered_name !~ ''[[:cntrl:]]'')'),
    ('pets_registry_len',        'registry is null or (char_length(registry) between 1 and 50 and registry !~ ''[[:cntrl:]]'')'),
    ('pets_registration_len',    'registration_number is null or (char_length(registration_number) between 1 and 50 and registration_number !~ ''[[:cntrl:]]'')'),
    ('pets_sex_known',           'sex is null or sex in (''male'',''female'',''unknown'')'),
    ('pets_birth_date_range',    'birth_date is null or birth_date between date ''1950-01-01'' and current_date'),
    ('pets_color_len',           'color_markings is null or char_length(color_markings) <= 100'),
    ('pets_microchip_format',    'microchip_number is null or microchip_number ~ ''^[0-9A-Za-z]{9,23}$'''),
    ('pets_parents_len',         '(sire_name is null or char_length(sire_name) <= 100) and (dam_name is null or char_length(dam_name) <= 100)'),
    ('pets_weight_range',        'weight_kg is null or (weight_kg > 0 and weight_kg <= 200)'),
    ('pets_temperament_len',     'temperament is null or char_length(temperament) <= 200'),
    ('pets_titles_len',          'titles is null or char_length(titles) <= 300')
  ) as t(name, expr) loop
    if not exists (select 1 from pg_constraint where conname = c.name) then
      execute format('alter table public.pets add constraint %I check (%s)', c.name, c.expr);
    end if;
  end loop;
end $$;

-- Showcase now includes details; private identifiers only when made public.
create or replace function public.owner_profile(target uuid)
returns table(owner_id uuid, display_name text, bio text, avatar_path text,
              connection text, pets jsonb)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  if not private.can_view(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query
  select o.id, o.display_name, o.bio, o.avatar_path,
         case when o.id = u then 'self'
              else coalesce((select case when c.status = 'pending' and c.sender = u then 'pending_sent'
                                         when c.status = 'pending' then 'pending_received'
                                         else c.status end
                               from public.connections c
                              where (c.sender = u and c.receiver = o.id) or (c.sender = o.id and c.receiver = u)), 'none')
         end,
         coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                     'id', p.id, 'name', p.name, 'species', p.species, 'breed', p.breed,
                     'age_years', p.age_years, 'bio', p.bio, 'photo_path', p.photo_path,
                     'registered_name', p.registered_name, 'registry', p.registry,
                     'registration_number', case when p.registration_public or o.id = u then p.registration_number end,
                     'sex', p.sex, 'birth_date', p.birth_date, 'color_markings', p.color_markings,
                     'microchip_number', case when p.microchip_public or o.id = u then p.microchip_number end,
                     'sire_name', p.sire_name, 'dam_name', p.dam_name, 'neutered', p.neutered,
                     'weight_kg', p.weight_kg, 'temperament', p.temperament, 'titles', p.titles))
                   order by p.created_at)
                     from public.pets p where p.owner_id = o.id), '[]'::jsonb)
    from public.profiles o where o.id = target;
end $$;

revoke all on function public.owner_profile(uuid) from public, anon;
grant execute on function public.owner_profile(uuid) to authenticated;

commit;

-- ===== supabase/migrations/006_merchants_monetisation.sql =====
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

-- ===== supabase/migrations/007_contacts_communities.sql =====
-- 007_contacts_communities.sql — Version 0.5.0-dev: find friends from contacts,
-- and communities (create, join, group chat, moderation).
-- Run once AFTER 001-006. Written to be safely re-runnable.
--
-- Contact matching (UU PDP data minimisation):
--   * Opt-in twice: a user is findable only if they switch on
--     profiles.contact_discoverable; a searcher sends contacts only after
--     consenting in the app.
--   * The app sends SHA-256 hashes of normalised emails / phone numbers, never
--     names or raw numbers. The server compares them in memory and stores
--     nothing from the address book. Only verified emails/phones match.
--   * The only thing kept is "A matched B" for 24 h, so A can send B a friend
--     request. Blocked pairs never match. Lookups are rate limited.
begin;

insert into private.settings(key, value, note) values
  ('max_contact_lookups_per_day', 10, 'Contact matching calls per account per 24 h.'),
  ('max_contact_hashes_per_lookup', 2000, 'Max hashed contacts per call.'),
  ('max_communities_created_per_day', 3, 'New communities per account per 24 h.'),
  ('max_communities_owned', 10, 'Communities one account may own.'),
  ('max_community_joins_per_day', 30, 'Community joins per account per 24 h.'),
  ('max_community_posts_per_hour', 120, 'Community messages per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Find friends from contacts
------------------------------------------------------------------------------
alter table public.profiles add column if not exists contact_discoverable boolean not null default false;

create table if not exists private.contact_matches(
  user_id uuid not null references auth.users(id) on delete cascade,
  target uuid not null references auth.users(id) on delete cascade,
  expires_at timestamptz not null,
  primary key (user_id, target)
);

create or replace function private.contact_hash(v text) returns text
language sql immutable set search_path = '' as $$
  select encode(sha256(convert_to(v, 'UTF8')), 'hex')
$$;

create or replace function public.set_contact_discoverable(enabled boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if enabled is null then raise exception 'Invalid value'; end if;
  update public.profiles set contact_discoverable = enabled where id = u;
end $$;

create or replace function public.match_contacts(hashes text[])
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); n int := coalesce(cardinality(hashes), 0);
begin
  if n = 0 then return; end if;
  if n > private.setting('max_contact_hashes_per_lookup') then
    raise exception 'Too many contacts in one request / Terlalu banyak kontak sekaligus';
  end if;
  if exists (select 1 from unnest(hashes) h where h is null or h !~ '^[0-9a-f]{64}$') then
    raise exception 'Invalid contact data / Data kontak tidak valid';
  end if;
  perform private.consume('contact_lookup', private.setting('max_contact_lookups_per_day'), interval '1 day');
  delete from private.contact_matches m where m.user_id = u and m.expires_at < now();

  insert into private.contact_matches(user_id, target, expires_at)
  select u, a.id, now() + interval '24 hours'
    from auth.users a
    join public.profiles p on p.id = a.id
   where a.id <> u
     and p.contact_discoverable
     and not private.are_blocked(u, a.id)
     and ((a.email_confirmed_at is not null and a.email is not null
           and private.contact_hash(lower(btrim(a.email))) = any(hashes))
       or (a.phone_confirmed_at is not null and coalesce(a.phone, '') <> ''
           and private.contact_hash(regexp_replace(a.phone, '[^0-9]', '', 'g')) = any(hashes)))
  on conflict (user_id, target) do update set expires_at = excluded.expires_at;

  return query
    select p.id, p.display_name, p.avatar_path,
           coalesce(case when c.status = 'pending' and c.sender = u then 'pending_sent'
                         when c.status = 'pending' then 'pending_received'
                         when c.status = 'declined' then 'pending_sent'
                         else c.status end, 'none')
      from private.contact_matches m
      join public.profiles p on p.id = m.target
      left join public.connections c
        on (c.sender = u and c.receiver = p.id) or (c.sender = p.id and c.receiver = u)
     where m.user_id = u and m.expires_at > now()
       and p.contact_discoverable
       and not private.are_blocked(u, p.id)
     order by p.display_name;
end $$;

-- Friend requests: allowed for profiles the user may view (003/004 rules) OR
-- a fresh contact match. Replaces the 004 version; behaviour otherwise equal.
create or replace function public.request_connection(target uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); st text;
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if not (private.can_view(u, target)
          or exists (select 1 from private.contact_matches m
                      where m.user_id = u and m.target = target and m.expires_at > now()))
     or private.are_blocked(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  perform private.consume('connect', private.setting('max_connection_requests_per_day'), interval '1 day');
  update public.connections set status = 'accepted'
   where sender = target and receiver = u and status = 'pending';
  if found then return 'accepted'; end if;
  st := private.connection_status(u, target);
  if st is not null then
    if st = 'declined' then return 'pending'; end if;  -- do not reveal a decline
    return st;
  end if;
  insert into public.connections(sender, receiver, status) values (u, target, 'pending')
    on conflict do nothing;
  return 'pending';
end $$;

------------------------------------------------------------------------------
-- 2. Communities
------------------------------------------------------------------------------
create table if not exists public.communities(
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 3 and 60),
  description text check (description is null or char_length(description) <= 500),
  owner uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now()
);
create unique index if not exists communities_name_unique on public.communities(lower(btrim(name)));

create table if not exists public.community_members(
  community_id uuid not null references public.communities(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'member')),
  joined_at timestamptz not null default now(),
  primary key (community_id, user_id)
);
create index if not exists community_members_user on public.community_members(user_id);

create table if not exists public.community_posts(
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.communities(id) on delete cascade,
  author uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists community_posts_by_time on public.community_posts(community_id, created_at desc);

create or replace function private.is_member(c uuid, u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.community_members m where m.community_id = c and m.user_id = u)
$$;

-- Policy helpers callable by clients (only ever about the caller).
create or replace function public.is_my_community(c uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.is_member(c, auth.uid())
$$;
create or replace function public.is_blocked_with(other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.are_blocked(auth.uid(), other)
$$;

alter table public.communities enable row level security;
alter table public.community_members enable row level security;
alter table public.community_posts enable row level security;
revoke all on public.communities, public.community_members, public.community_posts from anon, authenticated;
grant select on public.communities, public.community_members, public.community_posts to authenticated;

drop policy if exists communities_read on public.communities;
create policy communities_read on public.communities for select to authenticated using (true);
drop policy if exists members_read on public.community_members;
create policy members_read on public.community_members for select to authenticated
  using (public.is_my_community(community_id) and not public.is_blocked_with(user_id));
drop policy if exists posts_read on public.community_posts;
create policy posts_read on public.community_posts for select to authenticated
  using (public.is_my_community(community_id) and not public.is_blocked_with(author));

do $$
declare t text;
begin
  foreach t in array array['communities','community_members','community_posts'] loop
    execute format('drop policy if exists no_anonymous_users on public.%I', t);
    execute format('create policy no_anonymous_users on public.%I as restrictive for all to authenticated
                      using (not coalesce((auth.jwt() ->> ''is_anonymous'')::boolean, false))', t);
  end loop;
end $$;

create or replace function public.create_community(name text, description text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid;
begin
  if name is null or char_length(btrim(name)) not between 3 and 60 then
    raise exception 'Name must be 3-60 characters / Nama 3-60 karakter';
  end if;
  if description is not null and char_length(description) > 500 then
    raise exception 'Description max 500 characters / Deskripsi maks. 500 karakter';
  end if;
  if (select count(*) from public.communities c where c.owner = u) >= private.setting('max_communities_owned') then
    raise exception 'Community limit reached / Batas komunitas tercapai';
  end if;
  if exists (select 1 from public.communities c where lower(btrim(c.name)) = lower(btrim(name))) then
    raise exception 'Name already used / Nama sudah dipakai';
  end if;
  perform private.consume('community_create', private.setting('max_communities_created_per_day'), interval '1 day');
  insert into public.communities(name, description, owner)
    values (btrim(name), nullif(btrim(coalesce(description, '')), ''), u) returning id into new_id;
  insert into public.community_members(community_id, user_id, role) values (new_id, u, 'owner');
  return new_id;
end $$;

create or replace function public.list_communities(search text)
returns table(id uuid, name text, description text, member_count bigint, is_member boolean, is_owner boolean)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, c.description,
         (select count(*) from public.community_members m where m.community_id = c.id),
         private.is_member(c.id, auth.uid()),
         c.owner = auth.uid()
    from public.communities c
   where auth.uid() is not null
     and (search is null or btrim(search) = '' or c.name ilike '%' || btrim(search) || '%')
     and not private.are_blocked(auth.uid(), c.owner)
   order by private.is_member(c.id, auth.uid()) desc, 4 desc, c.name
   limit 100
$$;

create or replace function public.join_community(community uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); own uuid;
begin
  select c.owner into own from public.communities c where c.id = community;
  if own is null then raise exception 'Community not found / Komunitas tidak ditemukan'; end if;
  if private.are_blocked(u, own) then raise exception 'Community not available / Komunitas tidak tersedia'; end if;
  if private.is_member(community, u) then return; end if;
  perform private.consume('community_join', private.setting('max_community_joins_per_day'), interval '1 day');
  insert into public.community_members(community_id, user_id) values (community, u) on conflict do nothing;
end $$;

create or replace function public.leave_community(community uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Owner cannot leave; delete the community instead / Pemilik tidak bisa keluar; hapus komunitas';
  end if;
  delete from public.community_members where community_id = community and user_id = u;
end $$;

create or replace function public.delete_community(community uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.communities where id = community and owner = u;
  if not found then raise exception 'Only the owner can delete / Hanya pemilik yang dapat menghapus'; end if;
end $$;

create or replace function public.remove_community_member(community uuid, member uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Only the owner can remove members / Hanya pemilik yang dapat mengeluarkan anggota';
  end if;
  if member = u then raise exception 'Invalid target / Target tidak valid'; end if;
  delete from public.community_members where community_id = community and user_id = member;
end $$;

create or replace function public.send_community_message(community uuid, body text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid;
begin
  if not private.is_member(community, u) then
    raise exception 'Join the community first / Gabung komunitas dulu';
  end if;
  if body is null or char_length(btrim(body)) not between 1 and 2000 then
    raise exception 'Message must be 1-2000 characters / Pesan 1-2000 karakter';
  end if;
  perform private.consume('community_post', private.setting('max_community_posts_per_hour'), interval '1 hour');
  insert into public.community_posts(community_id, author, body) values (community, u, btrim(body))
    returning id into new_id;
  return new_id;
end $$;

create or replace function public.delete_community_message(post uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.community_posts p
   where p.id = post
     and (p.author = u or exists (select 1 from public.communities c where c.id = p.community_id and c.owner = u));
  if not found then raise exception 'Not allowed / Tidak diizinkan'; end if;
end $$;

-- Messages of a community, newest last, with author names (members only).
create or replace function public.community_messages(community uuid, max_rows int)
returns table(id uuid, author uuid, author_name text, body text, created_at timestamptz, mine boolean)
language sql stable security definer set search_path = '' as $$
  select * from (
    select p.id, p.author, a.display_name, p.body, p.created_at, p.author = auth.uid()
      from public.community_posts p
      join public.profiles a on a.id = p.author
     where p.community_id = community
       and private.is_member(community, auth.uid())
       and not private.are_blocked(auth.uid(), p.author)
     order by p.created_at desc
     limit least(greatest(coalesce(max_rows, 100), 1), 200)
  ) x order by x.created_at
$$;

create or replace function public.report_community_message(post uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); a uuid; c uuid;
begin
  select p.author, p.community_id into a, c from public.community_posts p where p.id = post;
  if a is null or not private.is_member(c, u) then raise exception 'Message not found / Pesan tidak ditemukan'; end if;
  if a = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1800 then
    raise exception 'Reason required (max 1800 characters) / Alasan wajib (maks. 1800 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  insert into public.reports(reporter, target, reason)
    values (u, a, '[community ' || c::text || ' post ' || post::text || '] ' || btrim(reason));
end $$;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'community_posts') then
    execute 'alter publication supabase_realtime add table public.community_posts';
  end if;
end $$;

------------------------------------------------------------------------------
-- 3. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.set_contact_discoverable(boolean), public.match_contacts(text[]),
  public.request_connection(uuid),
  public.create_community(text, text), public.list_communities(text),
  public.join_community(uuid), public.leave_community(uuid), public.delete_community(uuid),
  public.remove_community_member(uuid, uuid), public.send_community_message(uuid, text),
  public.delete_community_message(uuid), public.community_messages(uuid, int),
  public.report_community_message(uuid, text),
  public.is_my_community(uuid), public.is_blocked_with(uuid)
from public, anon;
grant execute on function
  public.set_contact_discoverable(boolean), public.match_contacts(text[]),
  public.request_connection(uuid),
  public.create_community(text, text), public.list_communities(text),
  public.join_community(uuid), public.leave_community(uuid), public.delete_community(uuid),
  public.remove_community_member(uuid, uuid), public.send_community_message(uuid, text),
  public.delete_community_message(uuid), public.community_messages(uuid, int),
  public.report_community_message(uuid, text),
  public.is_my_community(uuid), public.is_blocked_with(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;

-- ===== supabase/migrations/008_qa_fixes.sql =====
-- 008_qa_fixes.sql — Version 0.5.1-dev: fixes from the QA report of 2026-12-10.
-- Run once AFTER 001-007. Written to be safely re-runnable.
--
--   H1  Removed community members are banned: they cannot rejoin or read the
--       chat again until the owner lifts the ban. New member list RPC.
--   M2  Deleted community messages: a small "deletions" feed that members can
--       subscribe to (Supabase Realtime does not deliver filtered DELETEs).
--   M4  Searching one friend by email/phone has its own daily limit and no
--       longer uses up the contact-sync limit.
--   L1  Display names and community names cannot pose as Kumpaw staff.
--   L2  Community names are unique ignoring case and repeated spaces.
--   L5  When an owner deletes their account, their communities pass to the
--       longest-standing member instead of being deleted with all messages.
begin;

insert into private.settings(key, value, note) values
  ('max_contact_searches_per_day', 30, 'Single friend searches (email/phone) per account per 24 h.'),
  ('max_community_removals_per_day', 100, 'Members an owner may remove per 24 h.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- L1. Reserved names (staff impersonation)
------------------------------------------------------------------------------
create or replace function private.is_reserved_name(v text) returns boolean
language sql immutable set search_path = '' as $$
  -- Digits 0/1 read as o/i. A word equal to a staff word, or the name with
  -- all non-letters removed ("A.d.m.i.n", "K u m p a w") containing the
  -- brand or equal to a staff word. "Badminton" stays allowed.
  with n as (select translate(lower(coalesce(v, '')), '01', 'oi') s)
  select exists (
           select 1 from n, regexp_split_to_table(n.s, '[^a-z]+') w
            where w in ('admin', 'administrator', 'moderator', 'mod', 'official', 'resmi', 'staff', 'kumpaw'))
      or (select regexp_replace(n.s, '[^a-z]', '', 'g') from n) like '%kumpaw%'
      or (select regexp_replace(n.s, '[^a-z]', '', 'g') from n)
           in ('admin', 'administrator', 'moderator', 'official', 'staff', 'adminresmi', 'customerservice')
$$;

-- Trigger (not a CHECK) so clients need no access to the private schema and
-- existing names are only checked when they change.
create or replace function private.check_display_name() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (tg_op = 'INSERT' or new.display_name is distinct from old.display_name)
     and private.is_reserved_name(new.display_name) then
    raise exception 'Name not allowed / Nama tidak diizinkan' using errcode = '23514';
  end if;
  return new;
end $$;
drop trigger if exists profiles_display_name_reserved on public.profiles;
create trigger profiles_display_name_reserved before insert or update of display_name on public.profiles
  for each row execute function private.check_display_name();

------------------------------------------------------------------------------
-- L2. Community names: collapse repeated spaces, unique on the normal form
------------------------------------------------------------------------------
create or replace function private.normal_name(v text) returns text
language sql immutable set search_path = '' as $$
  select lower(regexp_replace(btrim(coalesce(v, '')), '\s+', ' ', 'g'))
$$;

update public.communities set name = regexp_replace(btrim(name), '\s+', ' ', 'g')
 where name <> regexp_replace(btrim(name), '\s+', ' ', 'g');
create unique index if not exists communities_name_normal_unique
  on public.communities(private.normal_name(name));
drop index if exists public.communities_name_unique;

create or replace function public.create_community(name text, description text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid; clean text;
begin
  clean := regexp_replace(btrim(coalesce(name, '')), '\s+', ' ', 'g');
  if char_length(clean) not between 3 and 60 then
    raise exception 'Name must be 3-60 characters / Nama 3-60 karakter';
  end if;
  if private.is_reserved_name(clean) then
    raise exception 'Name not allowed / Nama tidak diizinkan';
  end if;
  if description is not null and char_length(description) > 500 then
    raise exception 'Description max 500 characters / Deskripsi maks. 500 karakter';
  end if;
  if (select count(*) from public.communities c where c.owner = u) >= private.setting('max_communities_owned') then
    raise exception 'Community limit reached / Batas komunitas tercapai';
  end if;
  if exists (select 1 from public.communities c where private.normal_name(c.name) = private.normal_name(clean)) then
    raise exception 'Name already used / Nama sudah dipakai';
  end if;
  perform private.consume('community_create', private.setting('max_communities_created_per_day'), interval '1 day');
  insert into public.communities(name, description, owner)
    values (clean, nullif(btrim(coalesce(description, '')), ''), u) returning id into new_id;
  insert into public.community_members(community_id, user_id, role) values (new_id, u, 'owner');
  return new_id;
end $$;

------------------------------------------------------------------------------
-- H1. Bans
------------------------------------------------------------------------------
create table if not exists public.community_bans(
  community_id uuid not null references public.communities(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  banned_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (community_id, user_id)
);
alter table public.community_bans enable row level security;
revoke all on public.community_bans from anon, authenticated;

create or replace function private.is_banned(c uuid, u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.community_bans b where b.community_id = c and b.user_id = u)
$$;

create or replace function public.join_community(community uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); own uuid;
begin
  select c.owner into own from public.communities c where c.id = community;
  if own is null then raise exception 'Community not found / Komunitas tidak ditemukan'; end if;
  if private.are_blocked(u, own) or private.is_banned(community, u) then
    raise exception 'Community not available / Komunitas tidak tersedia';
  end if;
  if private.is_member(community, u) then return; end if;
  perform private.consume('community_join', private.setting('max_community_joins_per_day'), interval '1 day');
  insert into public.community_members(community_id, user_id) values (community, u) on conflict do nothing;
end $$;

-- Removing a member bans them by default (ban => false only removes).
drop function if exists public.remove_community_member(uuid, uuid);
create or replace function public.remove_community_member(community uuid, member uuid, ban boolean default true)
returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Only the owner can remove members / Hanya pemilik yang dapat mengeluarkan anggota';
  end if;
  if member is null or member = u then raise exception 'Invalid target / Target tidak valid'; end if;
  perform private.consume('community_remove', private.setting('max_community_removals_per_day'), interval '1 day');
  delete from public.community_members where community_id = community and user_id = member;
  if coalesce(ban, true) then
    insert into public.community_bans(community_id, user_id, banned_by) values (community, member, u)
      on conflict do nothing;
  end if;
end $$;

create or replace function public.unban_community_member(community uuid, member uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Only the owner can do this / Hanya pemilik yang dapat melakukan ini';
  end if;
  delete from public.community_bans where community_id = community and user_id = member;
end $$;

-- Members of a community (members only; blocked users hidden), owner first.
create or replace function public.community_member_list(community uuid)
returns table(user_id uuid, display_name text, avatar_path text, role text, joined_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select m.user_id, p.display_name, p.avatar_path, m.role, m.joined_at
    from public.community_members m
    join public.profiles p on p.id = m.user_id
   where m.community_id = community
     and private.is_member(community, auth.uid())
     and not private.are_blocked(auth.uid(), m.user_id)
   order by (m.role = 'owner') desc, m.joined_at
   limit 500
$$;

-- Banned list for the owner.
create or replace function public.community_ban_list(community uuid)
returns table(user_id uuid, display_name text, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select b.user_id, p.display_name, b.created_at
    from public.community_bans b
    join public.profiles p on p.id = b.user_id
   where b.community_id = community
     and exists (select 1 from public.communities c where c.id = community and c.owner = auth.uid())
   order by b.created_at desc
$$;

------------------------------------------------------------------------------
-- M2. Deletion feed for realtime
------------------------------------------------------------------------------
create table if not exists public.community_post_deletions(
  post_id uuid primary key,
  community_id uuid not null references public.communities(id) on delete cascade,
  deleted_at timestamptz not null default now()
);
create index if not exists community_post_deletions_by_time
  on public.community_post_deletions(community_id, deleted_at);
alter table public.community_post_deletions enable row level security;
revoke all on public.community_post_deletions from anon, authenticated;
grant select on public.community_post_deletions to authenticated;
drop policy if exists deletions_read on public.community_post_deletions;
create policy deletions_read on public.community_post_deletions for select to authenticated
  using (public.is_my_community(community_id));
drop policy if exists no_anonymous_users on public.community_post_deletions;
create policy no_anonymous_users on public.community_post_deletions as restrictive for all to authenticated
  using (not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));

create or replace function public.delete_community_message(post uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); c uuid;
begin
  delete from public.community_posts p
   where p.id = post
     and (p.author = u or exists (select 1 from public.communities x where x.id = p.community_id and x.owner = u))
  returning p.community_id into c;
  if c is null then raise exception 'Not allowed / Tidak diizinkan'; end if;
  insert into public.community_post_deletions(post_id, community_id) values (post, c) on conflict do nothing;
  delete from public.community_post_deletions d where d.deleted_at < now() - interval '7 days';
end $$;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public'
                        and tablename = 'community_post_deletions') then
    execute 'alter publication supabase_realtime add table public.community_post_deletions';
  end if;
end $$;

------------------------------------------------------------------------------
-- M4. Single friend search with its own limit
------------------------------------------------------------------------------
create or replace function private.match_contact_hashes(u uuid, hashes text[])
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare n int := coalesce(cardinality(hashes), 0);
begin
  if n = 0 then return; end if;
  if n > private.setting('max_contact_hashes_per_lookup') then
    raise exception 'Too many contacts in one request / Terlalu banyak kontak sekaligus';
  end if;
  if exists (select 1 from unnest(hashes) h where h is null or h !~ '^[0-9a-f]{64}$') then
    raise exception 'Invalid contact data / Data kontak tidak valid';
  end if;
  delete from private.contact_matches m where m.user_id = u and m.expires_at < now();

  insert into private.contact_matches(user_id, target, expires_at)
  select u, a.id, now() + interval '24 hours'
    from auth.users a
    join public.profiles p on p.id = a.id
   where a.id <> u
     and p.contact_discoverable
     and not private.are_blocked(u, a.id)
     and ((a.email_confirmed_at is not null and a.email is not null
           and private.contact_hash(lower(btrim(a.email))) = any(hashes))
       or (a.phone_confirmed_at is not null and coalesce(a.phone, '') <> ''
           and private.contact_hash(regexp_replace(a.phone, '[^0-9]', '', 'g')) = any(hashes)))
  on conflict (user_id, target) do update set expires_at = excluded.expires_at;

  return query
    select p.id, p.display_name, p.avatar_path,
           coalesce(case when c.status = 'pending' and c.sender = u then 'pending_sent'
                         when c.status = 'pending' then 'pending_received'
                         when c.status = 'declined' then 'pending_sent'
                         else c.status end, 'none')
      from private.contact_matches m
      join public.profiles p on p.id = m.target
      left join public.connections c
        on (c.sender = u and c.receiver = p.id) or (c.sender = p.id and c.receiver = u)
     where m.user_id = u and m.expires_at > now()
       and p.contact_discoverable
       and not private.are_blocked(u, p.id)
     order by p.display_name;
end $$;

create or replace function public.match_contacts(hashes text[])
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if coalesce(cardinality(hashes), 0) = 0 then return; end if;
  perform private.consume('contact_lookup', private.setting('max_contact_lookups_per_day'), interval '1 day');
  return query select * from private.match_contact_hashes(u, hashes);
end $$;

-- One email or phone (at most 2 hashes); returns only the matching person.
create or replace function public.find_contact(hashes text[])
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if coalesce(cardinality(hashes), 0) = 0 then return; end if;
  if cardinality(hashes) > 2 then raise exception 'Invalid contact data / Data kontak tidak valid'; end if;
  perform private.consume('contact_search', private.setting('max_contact_searches_per_day'), interval '1 day');
  return query
    select r.* from private.match_contact_hashes(u, hashes) r
     where exists (
       select 1 from auth.users a
        where a.id = r.user_id
          and ((a.email_confirmed_at is not null and private.contact_hash(lower(btrim(a.email))) = any(hashes))
            or (a.phone_confirmed_at is not null and coalesce(a.phone, '') <> ''
                and private.contact_hash(regexp_replace(a.phone, '[^0-9]', '', 'g')) = any(hashes))));
end $$;

------------------------------------------------------------------------------
-- L5. Pass communities to the longest-standing member when an owner leaves
------------------------------------------------------------------------------
create or replace function private.handover_communities() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record; heir uuid;
begin
  for r in select c.id from public.communities c where c.owner = old.id loop
    select m.user_id into heir from public.community_members m
     where m.community_id = r.id and m.user_id <> old.id
     order by m.joined_at limit 1;
    if heir is not null then
      update public.communities set owner = heir where id = r.id;
      update public.community_members set role = 'owner' where community_id = r.id and user_id = heir;
    end if;
  end loop;
  return old;
end $$;

drop trigger if exists profiles_handover_communities on public.profiles;
create trigger profiles_handover_communities before delete on public.profiles
  for each row execute function private.handover_communities();

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function
  public.remove_community_member(uuid, uuid, boolean), public.unban_community_member(uuid, uuid),
  public.community_member_list(uuid), public.community_ban_list(uuid),
  public.find_contact(text[]), public.match_contacts(text[]),
  public.join_community(uuid), public.create_community(text, text), public.delete_community_message(uuid)
from public, anon;
grant execute on function
  public.remove_community_member(uuid, uuid, boolean), public.unban_community_member(uuid, uuid),
  public.community_member_list(uuid), public.community_ban_list(uuid),
  public.find_contact(text[]), public.match_contacts(text[]),
  public.join_community(uuid), public.create_community(text, text), public.delete_community_message(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;

-- ===== supabase/migrations/009_merchant_applications.sql =====
-- 009_merchant_applications.sql — Version 0.5.2-dev: merchant pre-registration.
-- Run once AFTER 001-008. Written to be safely re-runnable.
--
-- The merchant directory is "coming soon". Until it opens, businesses
-- (vets, groomers, pet shops, pet hotels, ...) can leave their details with
-- a short form so the Kumpaw team can contact them before launch.
--
--   * Submitted only through public.submit_merchant_application (validated,
--     rate-limited, consent recorded). Direct INSERT/UPDATE/DELETE denied.
--   * Only administrators read all applications: Supabase Dashboard > Table
--     Editor > merchant_applications (the dashboard bypasses RLS). Status is
--     changed with private.admin_set_application_status(id, status, note).
--   * Applicants see only their OWN applications (status, no admin notes)
--     and can withdraw them (UU PDP right to withdraw consent and erase).
--   * Retention: rows are deleted 12 months after the last update, and with
--     the applicant's account (on delete cascade).
begin;

insert into private.settings(key, value, note) values
  ('max_merchant_applications_per_day', 3, 'Merchant pre-registration forms per account per 24 h.'),
  ('max_open_merchant_applications', 5, 'Open (new/contacted) merchant applications per account.')
on conflict (key) do nothing;

create table if not exists public.merchant_applications(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  business_name text not null
    check (char_length(btrim(business_name)) between 2 and 100 and business_name !~ '[[:cntrl:]]'),
  categories text[] not null
    check (cardinality(categories) between 1 and 9
           and categories <@ array['vet','grooming','pet_shop','hotel','sitter','trainer','cafe','transport','other']),
  contact_name text not null
    check (char_length(btrim(contact_name)) between 2 and 100 and contact_name !~ '[[:cntrl:]]'),
  phone text not null check (phone ~ '^\+?[0-9 ()-]{8,20}$'),
  email text check (email is null or (char_length(email) <= 254 and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$')),
  city text not null check (char_length(btrim(city)) between 2 and 80 and city !~ '[[:cntrl:]]'),
  area text not null check (char_length(btrim(area)) between 2 and 100 and area !~ '[[:cntrl:]]'),
  address text check (address is null or (char_length(address) <= 300 and address !~ '[[:cntrl:]]')),
  social text check (social is null or (char_length(social) <= 200 and social !~ '[[:cntrl:]]')),
  description text check (description is null or char_length(description) <= 1000),
  consent_version text not null,
  consented_at timestamptz not null default now(),
  status text not null default 'new' check (status in ('new','contacted','approved','rejected')),
  admin_note text check (admin_note is null or char_length(admin_note) <= 1000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists merchant_applications_user on public.merchant_applications(user_id);
create index if not exists merchant_applications_status on public.merchant_applications(status, created_at);

alter table public.merchant_applications enable row level security;
revoke all on public.merchant_applications from public, anon, authenticated;
-- Applicants may read a few columns of their own rows (never admin_note).
grant select (id, business_name, categories, city, area, status, created_at)
  on public.merchant_applications to authenticated;
drop policy if exists merchant_applications_own_read on public.merchant_applications;
create policy merchant_applications_own_read on public.merchant_applications
  for select to authenticated using (user_id = auth.uid());

create or replace function private.purge_merchant_applications() returns void
language sql security definer set search_path = '' as $$
  delete from public.merchant_applications where updated_at < now() - interval '12 months';
$$;

create or replace function public.submit_merchant_application(
  business_name text, categories text[], contact_name text, phone text, city text, area text,
  email text default null, address text default null, social text default null,
  description text default null, consent_version text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid; cats text[];
begin
  if consent_version is null or btrim(consent_version) = '' or char_length(consent_version) > 40 then
    raise exception 'Consent required / Persetujuan wajib diberikan';
  end if;
  select coalesce(array_agg(distinct c order by c), '{}') into cats from unnest(categories) c;
  if cardinality(cats) = 0 then
    raise exception 'Choose at least one category / Pilih minimal satu kategori';
  end if;
  if (select count(*) from public.merchant_applications a
       where a.user_id = u and a.status in ('new','contacted'))
     >= private.setting('max_open_merchant_applications') then
    raise exception 'Too many open applications / Terlalu banyak pendaftaran yang sedang diproses';
  end if;
  perform private.consume('merchant_application', private.setting('max_merchant_applications_per_day'), interval '1 day');
  perform private.purge_merchant_applications();
  insert into public.merchant_applications(user_id, business_name, categories, contact_name, phone, email,
                                           city, area, address, social, description, consent_version)
  values (u, btrim(business_name), cats, btrim(contact_name), btrim(phone), nullif(lower(btrim(email)), ''),
          btrim(city), btrim(area), nullif(btrim(address), ''), nullif(btrim(social), ''),
          nullif(btrim(description), ''), btrim(consent_version))
  returning id into new_id;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', true, btrim(consent_version));
  return new_id;
end $$;

-- Withdraw consent: deletes the applicant's own application entirely.
create or replace function public.withdraw_merchant_application(application uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text;
begin
  delete from public.merchant_applications a where a.id = application and a.user_id = u
    returning a.consent_version into v;
  if v is null then raise exception 'Application not found / Pendaftaran tidak ditemukan'; end if;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', false, v);
end $$;

-- Administrator only (SQL Editor): update the status of an application.
create or replace function private.admin_set_application_status(application uuid, new_status text, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if new_status not in ('new','contacted','approved','rejected') then raise exception 'Invalid status'; end if;
  update public.merchant_applications
     set status = new_status, admin_note = coalesce(note, admin_note), updated_at = now()
   where id = application;
  if not found then raise exception 'Application not found'; end if;
end $$;

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text),
  public.withdraw_merchant_application(uuid)
from public, anon;
grant execute on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text),
  public.withdraw_merchant_application(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

-- Daily cleanup when pg_cron is enabled; also runs on every new submission.
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    execute $q$select cron.schedule('purge_merchant_applications', '17 3 * * *', 'select private.purge_merchant_applications()')$q$;
  end if;
end $$;

commit;

-- ===== supabase/migrations/010_merchant_documents.sql =====
-- 010_merchant_documents.sql — Version 0.5.3-dev: identity document on the
-- merchant pre-registration form. Run once AFTER 001-009. Re-runnable.
--
-- Individuals upload their KTP; companies upload their akta pendirian.
--   * Private bucket "merchant-docs" (JPEG/PNG/PDF, max 5 MB), path
--     <user_id>/<file>. Applicants may upload, view and delete ONLY files in
--     their own folder. Nobody else can read them except administrators
--     (Supabase Dashboard > Storage > merchant-docs bypasses RLS).
--   * submit_merchant_application now REQUIRES applicant_type and a document
--     already uploaded to the applicant's own folder. The old 11-argument
--     version is removed, so an outdated app cannot skip the document.
--   * Withdraw returns the document path so the app deletes the file through
--     the Storage API (Supabase does not allow deleting storage files from
--     SQL). Account deletion removes the whole folder from the app.
--   * Retention: after 12 months the application row is purged; the file
--     then shows up in private.merchant_docs_orphans for the administrator
--     to delete in the dashboard (see docs/ADMIN_MERCHANT_APPLICATIONS.md).
begin;

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('merchant-docs', 'merchant-docs', false, 5242880, array['image/jpeg', 'image/png', 'application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists merchant_docs_own_read on storage.objects;
drop policy if exists merchant_docs_own_insert on storage.objects;
drop policy if exists merchant_docs_own_delete on storage.objects;
create policy merchant_docs_own_read on storage.objects for select to authenticated
  using (bucket_id = 'merchant-docs' and (storage.foldername(name))[1] = auth.uid()::text);
create policy merchant_docs_own_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'merchant-docs' and (storage.foldername(name))[1] = auth.uid()::text
              and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));
create policy merchant_docs_own_delete on storage.objects for delete to authenticated
  using (bucket_id = 'merchant-docs' and (storage.foldername(name))[1] = auth.uid()::text);
-- No UPDATE policy: a document cannot be swapped after submission.

alter table public.merchant_applications
  add column if not exists applicant_type text check (applicant_type in ('individual','company')),
  add column if not exists document_type text check (document_type in ('ktp','akta')),
  add column if not exists document_path text check (document_path is null or char_length(document_path) <= 300);
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'merchant_applications_doc_matches_type') then
    alter table public.merchant_applications add constraint merchant_applications_doc_matches_type
      check (document_type is null or (applicant_type = 'individual' and document_type = 'ktp')
                                   or (applicant_type = 'company' and document_type = 'akta'));
  end if;
end $$;
create unique index if not exists merchant_applications_document on public.merchant_applications(document_path)
  where document_path is not null;
grant select (applicant_type, document_type) on public.merchant_applications to authenticated;

drop function if exists public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text);
create or replace function public.submit_merchant_application(
  business_name text, categories text[], contact_name text, phone text, city text, area text,
  applicant_type text, document_path text,
  email text default null, address text default null, social text default null,
  description text default null, consent_version text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid; cats text[]; doc text := btrim(document_path);
begin
  if consent_version is null or btrim(consent_version) = '' or char_length(consent_version) > 40 then
    raise exception 'Consent required / Persetujuan wajib diberikan';
  end if;
  if applicant_type is null or applicant_type not in ('individual','company') then
    raise exception 'Choose individual or company / Pilih perorangan atau badan usaha';
  end if;
  if doc is null or doc = '' or split_part(doc, '/', 1) <> u::text
     or not exists (select 1 from storage.objects o where o.bucket_id = 'merchant-docs' and o.name = doc) then
    raise exception 'Identity document required / Dokumen identitas (KTP atau akta) wajib diunggah';
  end if;
  if exists (select 1 from public.merchant_applications a where a.document_path = doc) then
    raise exception 'Document already used / Dokumen sudah dipakai, unggah ulang';
  end if;
  select coalesce(array_agg(distinct c order by c), '{}') into cats from unnest(categories) c;
  if cardinality(cats) = 0 then
    raise exception 'Choose at least one category / Pilih minimal satu kategori';
  end if;
  if (select count(*) from public.merchant_applications a
       where a.user_id = u and a.status in ('new','contacted'))
     >= private.setting('max_open_merchant_applications') then
    raise exception 'Too many open applications / Terlalu banyak pendaftaran yang sedang diproses';
  end if;
  perform private.consume('merchant_application', private.setting('max_merchant_applications_per_day'), interval '1 day');
  perform private.purge_merchant_applications();
  insert into public.merchant_applications(user_id, business_name, categories, contact_name, phone, email,
                                           city, area, address, social, description, consent_version,
                                           applicant_type, document_type, document_path)
  values (u, btrim(business_name), cats, btrim(contact_name), btrim(phone), nullif(lower(btrim(email)), ''),
          btrim(city), btrim(area), nullif(btrim(address), ''), nullif(btrim(social), ''),
          nullif(btrim(description), ''), btrim(consent_version),
          applicant_type, case applicant_type when 'individual' then 'ktp' else 'akta' end, doc)
  returning id into new_id;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', true, btrim(consent_version));
  return new_id;
end $$;

-- Withdraw: deletes the application and returns the document path, which
-- the app then removes from storage.
drop function if exists public.withdraw_merchant_application(uuid);
create or replace function public.withdraw_merchant_application(application uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text; doc text;
begin
  delete from public.merchant_applications a where a.id = application and a.user_id = u
    returning a.consent_version, a.document_path into v, doc;
  if v is null then raise exception 'Application not found / Pendaftaran tidak ditemukan'; end if;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', false, v);
  return doc;
end $$;

-- Administrator: documents no longer attached to an application (withdrawn
-- without file removal, purged after 12 months, or uploaded but never
-- submitted for 24 h). Delete them in Dashboard > Storage > merchant-docs.
create or replace view private.merchant_docs_orphans as
  select o.name as path, o.created_at
    from storage.objects o
   where o.bucket_id = 'merchant-docs'
     and o.created_at < now() - interval '24 hours'
     and not exists (select 1 from public.merchant_applications a where a.document_path = o.name);

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text),
  public.withdraw_merchant_application(uuid)
from public, anon;
grant execute on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text),
  public.withdraw_merchant_application(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;

-- ===== supabase/migrations/011_map_radius.sql =====
-- 011 (0.5.5): map visibility rules set by the product owner on 2026-12-10.
--  * Strangers are detectable only within ~100 m of each other and are shown
--    as one group around the viewer's own position (no per-person points).
--  * Friends (accepted connections) are shown at any distance, at a ~50 m
--    approximate position, while both share their area.
--  * Verified merchants are shown at any distance and can be searched by
--    category or name (e.g. "dokter hewan" shows vets only).
-- The ~1 km cells and k-anonymity of 003 still feed merchant promos; stranger
-- discovery no longer uses them.

insert into private.settings(key, value, note) values
  ('stranger_radius_m',        100, 'Strangers are detectable only within this distance (metres) of each other.'),
  ('max_map_merchants',        200, 'Merchants returned per map search.'),
  ('max_friends_on_map',       200, 'Friends returned per map refresh.')
on conflict (key) do nothing;
update private.settings set note = 'Unused since 011 (stranger discovery is limited to stranger_radius_m).'
 where key in ('k_min_owners_per_cell', 'profile_view_radius_km');

------------------------------------------------------------------------------
-- 1. Fine (~50 m) position, private. Never returned to anyone except as the
--    caller's own group centre or a friend's approximate position.
--    Cascades with the shared area, so hide/expiry/account deletion remove it.
------------------------------------------------------------------------------
create table if not exists private.discovery_positions(
  owner_id uuid primary key references public.discovery_cells(owner_id) on delete cascade,
  pos extensions.geography(Point, 4326) not null
);
create index if not exists discovery_positions_geo on private.discovery_positions using gist(pos);
revoke all on private.discovery_positions from public, anon, authenticated;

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
  -- ~55 m grid (0.0005°): the app already sends this grid; the server snaps again.
  insert into private.discovery_positions(owner_id, pos)
    values (u, private.point(private.snap(lat, 0.0005, 90), private.snap(lng, 0.0005, 180)))
    on conflict (owner_id) do update set pos = excluded.pos;
end $$;

-- Caller's own active fine position, or null.
create or replace function private.my_position(u uuid) returns extensions.geography
language sql stable security definer set search_path = '' as $$
  select p.pos
    from private.discovery_positions p
    join public.discovery_cells d on d.owner_id = p.owner_id
    join public.location_preferences v on v.owner_id = p.owner_id
   where p.owner_id = u and d.expires_at > now() and v.visibility = 'approximate'
$$;

------------------------------------------------------------------------------
-- 2. Strangers within ~100 m, as one group around the caller.
--    latitude/longitude are the caller's OWN approximate position, so the
--    result never reveals where another person is beyond "within ~100 m".
------------------------------------------------------------------------------
create or replace function public.nearby_group(species_filter text default null)
returns table(pet_id uuid, owner_id uuid, pet_name text, owner_name text, species text, breed text,
              latitude double precision, longitude double precision, distance_km double precision)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  u uuid := private.require_user();
  me extensions.geography;
  max_owners int := private.setting('max_owners_returned')::int;
  r double precision := private.setting('stranger_radius_m');
begin
  if species_filter is not null and species_filter not in ('Dog','Cat','Bird','Rabbit','Fish','Reptile','Other') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  me := private.my_position(u);
  if me is null then
    raise exception 'Share your approximate area first / Bagikan area perkiraan Anda terlebih dahulu';
  end if;
  perform private.consume('search', private.setting('max_search_per_hour'), interval '1 hour');

  return query
  with near as (
    select p.owner_id
      from private.discovery_positions p
      join public.discovery_cells d on d.owner_id = p.owner_id
      join public.location_preferences v on v.owner_id = p.owner_id
     where p.owner_id <> u
       and d.expires_at > now() and v.visibility = 'approximate'
       and extensions.st_dwithin(me, p.pos, r)
       and not private.are_blocked(u, p.owner_id)
       and private.connection_status(u, p.owner_id) is distinct from 'accepted'  -- friends shown separately
       and (species_filter is null
            or exists (select 1 from public.pets x where x.owner_id = p.owner_id and x.species = species_filter))
     order by p.owner_id
     limit max_owners
  )
  select x.id, n.owner_id, x.name, o.display_name, x.species, x.breed,
         extensions.st_y(me::extensions.geometry), extensions.st_x(me::extensions.geometry),
         round((r / 1000)::numeric, 1)::double precision
    from near n
    join public.profiles o on o.id = n.owner_id
    join public.pets x on x.owner_id = n.owner_id
   where species_filter is null or x.species = species_filter
   order by o.display_name, n.owner_id, x.created_at, x.id;
end $$;
revoke all on function public.nearby_group(text) from public, anon;
grant execute on function public.nearby_group(text) to authenticated;

-- Older app versions call nearby_pets(radius_km, species). Same signature and
-- validation, but now limited to the ~100 m group (radius is ignored).
create or replace function public.nearby_pets(radius_km double precision, species_filter text default null)
returns table(pet_id uuid, owner_id uuid, pet_name text, owner_name text, species text, breed text,
              latitude double precision, longitude double precision, distance_km double precision)
language plpgsql security definer set search_path = '' as $$
begin
  if radius_km is null or not (radius_km between 1 and 50) then raise exception 'Invalid search / Pencarian tidak valid'; end if;
  return query select * from public.nearby_group(species_filter);
end $$;

------------------------------------------------------------------------------
-- 3. Friends at any distance (both must be sharing; ~50 m approximate).
------------------------------------------------------------------------------
create or replace function public.friends_on_map()
returns table(owner_id uuid, display_name text, avatar_path text,
              latitude double precision, longitude double precision, expires_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  if private.my_position(u) is null then
    raise exception 'Share your approximate area first / Bagikan area perkiraan Anda terlebih dahulu';
  end if;
  perform private.consume('search', private.setting('max_search_per_hour'), interval '1 hour');
  return query
  select o.id, o.display_name, o.avatar_path,
         extensions.st_y(p.pos::extensions.geometry), extensions.st_x(p.pos::extensions.geometry), d.expires_at
    from private.discovery_positions p
    join public.discovery_cells d on d.owner_id = p.owner_id
    join public.location_preferences v on v.owner_id = p.owner_id
    join public.profiles o on o.id = p.owner_id
   where p.owner_id <> u
     and d.expires_at > now() and v.visibility = 'approximate'
     and private.connection_status(u, p.owner_id) = 'accepted'
     and not private.are_blocked(u, p.owner_id)
   order by o.display_name, o.id
   limit private.setting('max_friends_on_map')::int;
end $$;
revoke all on function public.friends_on_map() from public, anon;
grant execute on function public.friends_on_map() to authenticated;

------------------------------------------------------------------------------
-- 4. Merchants on the map: any distance, verified only, by category or name.
------------------------------------------------------------------------------
create or replace function public.map_merchants(category_filter text default null, search text default null)
returns table(id uuid, name text, category text, description text, phone text, website text,
              address_text text, city text, latitude double precision, longitude double precision,
              distance_km double precision, is_featured boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  u uuid := private.require_user();
  me extensions.geography := private.my_position(u);
  q text := nullif(btrim(coalesce(search, '')), '');
begin
  if category_filter is not null and category_filter not in ('vet','grooming','pet_shop','cafe','hotel','trainer','other') then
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
         coalesce(m.featured_until > now(), false)
    from public.merchants m
   where m.verification_status = 'verified'
     and (category_filter is null or m.category = category_filter)
     and (q is null or m.name ilike '%' || q || '%' or m.city ilike '%' || q || '%')
     and not private.are_blocked(u, m.owner_id)
   order by coalesce(m.featured_until > now(), false) desc,
            case when me is null then 0 else extensions.st_distance(m.location, me) end,
            m.name, m.id
   limit private.setting('max_map_merchants')::int;
end $$;
revoke all on function public.map_merchants(text, text) from public, anon;
grant execute on function public.map_merchants(text, text) to authenticated;

------------------------------------------------------------------------------
-- 5. Viewing a stranger's profile/photos follows the same ~100 m rule.
------------------------------------------------------------------------------
create or replace function private.can_view(viewer uuid, target uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare st text; a extensions.geography; b extensions.geography;
begin
  if viewer is null or target is null then return false; end if;
  if viewer = target then return true; end if;
  if private.are_blocked(viewer, target) then return false; end if;
  st := private.connection_status(viewer, target);
  if st in ('accepted', 'pending') then return true; end if;
  a := private.my_position(viewer);
  b := private.my_position(target);
  return a is not null and b is not null
     and extensions.st_dwithin(a, b, private.setting('stranger_radius_m'));
end $$;

revoke all on function private.my_position(uuid) from public, anon, authenticated;

-- ===== supabase/migrations/012_demo_merchants_community_edit.sql =====
-- 012 (0.5.8): edit community name/description; 15 demo merchants (5 vets,
-- 5 pet shops, 5 grooming salons) so the map can be tried before real
-- merchants are verified. Demo rows have is_demo = true and no owner.
-- Remove them later with:  delete from public.merchants where is_demo;

------------------------------------------------------------------------------
-- 1. Edit a community (owner only)
------------------------------------------------------------------------------
insert into private.settings(key, value, note) values
  ('max_community_edits_per_day', 20, 'Community name/description edits per account per 24 h.')
on conflict (key) do nothing;

create or replace function public.update_community(community uuid, name text, description text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); clean text;
begin
  if not exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Only the owner can edit / Hanya pemilik yang dapat mengubah';
  end if;
  clean := regexp_replace(btrim(coalesce(name, '')), '\s+', ' ', 'g');
  if char_length(clean) not between 3 and 60 then
    raise exception 'Name must be 3-60 characters / Nama 3-60 karakter';
  end if;
  if private.is_reserved_name(clean) then
    raise exception 'Name not allowed / Nama tidak diizinkan';
  end if;
  if description is not null and char_length(description) > 500 then
    raise exception 'Description max 500 characters / Deskripsi maks. 500 karakter';
  end if;
  if exists (select 1 from public.communities c
              where c.id <> community and private.normal_name(c.name) = private.normal_name(clean)) then
    raise exception 'Name already used / Nama sudah dipakai';
  end if;
  perform private.consume('community_edit', private.setting('max_community_edits_per_day'), interval '1 day');
  update public.communities c
     set name = clean, description = nullif(btrim(coalesce(description, '')), '')
   where c.id = community;
end $$;
revoke all on function public.update_community(uuid, text, text) from public, anon;
grant execute on function public.update_community(uuid, text, text) to authenticated;

------------------------------------------------------------------------------
-- 2. Demo merchants
------------------------------------------------------------------------------
alter table public.merchants add column if not exists is_demo boolean not null default false;
alter table public.merchants alter column owner_id drop not null;
alter table public.merchants drop constraint if exists merchants_owner_or_demo;
alter table public.merchants add constraint merchants_owner_or_demo check (owner_id is not null or is_demo);

-- map_merchants now also returns is_demo (return type changes: drop first).
drop function if exists public.map_merchants(text, text);
create function public.map_merchants(category_filter text default null, search text default null)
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
  if category_filter is not null and category_filter not in ('vet','grooming','pet_shop','cafe','hotel','trainer','other') then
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
     and (category_filter is null or m.category = category_filter)
     and (q is null or m.name ilike '%' || q || '%' or m.city ilike '%' || q || '%'
          or m.address_text ilike '%' || q || '%')
     and (m.owner_id is null or not private.are_blocked(u, m.owner_id))
   order by coalesce(m.featured_until > now(), false) desc,
            case when me is null then 0 else extensions.st_distance(m.location, me) end,
            m.name, m.id
   limit private.setting('max_map_merchants')::int;
end $$;
revoke all on function public.map_merchants(text, text) from public, anon;
grant execute on function public.map_merchants(text, text) to authenticated;

-- Fictional businesses (names, addresses and numbers are examples only).
-- Fixed ids make this script safe to re-run.
insert into public.merchants(id, owner_id, is_demo, name, category, description, phone, address_text, city, location, verification_status)
values
  ('d0000000-0000-4000-8000-000000000101', null, true, 'Klinik Hewan Sahabat Satwa', 'vet',
   'Praktik dokter hewan umum, vaksinasi, sterilisasi. Buka setiap hari 08.00-21.00.', '+62 21 0000 0101',
   'Jl. Kemang Raya (contoh)', 'Jakarta Selatan', private.point(-6.2615, 106.8133), 'verified'),
  ('d0000000-0000-4000-8000-000000000102', null, true, 'Rumah Sakit Hewan Cakra Medika', 'vet',
   'IGD 24 jam, rawat inap, rontgen dan laboratorium.', '+62 21 0000 0102',
   'Jl. Tebet Raya (contoh)', 'Jakarta Selatan', private.point(-6.2265, 106.8530), 'verified'),
  ('d0000000-0000-4000-8000-000000000103', null, true, 'Praktik drh. Anisa Putri', 'vet',
   'Konsultasi kucing dan anjing, vaksin, cek kesehatan rutin. Dengan janji temu.', '+62 21 0000 0103',
   'Jl. Metro Pondok Indah (contoh)', 'Jakarta Selatan', private.point(-6.2655, 106.7836), 'verified'),
  ('d0000000-0000-4000-8000-000000000104', null, true, 'Klinik Satwa Cilandak', 'vet',
   'Dokter hewan untuk anjing, kucing, kelinci dan hewan eksotik.', '+62 21 0000 0104',
   'Jl. TB Simatupang (contoh)', 'Jakarta Selatan', private.point(-6.2900, 106.7990), 'verified'),
  ('d0000000-0000-4000-8000-000000000105', null, true, 'Vet Care Menteng', 'vet',
   'Klinik hewan dengan dokter gigi hewan dan grooming medis.', '+62 21 0000 0105',
   'Jl. Cikini Raya (contoh)', 'Jakarta Pusat', private.point(-6.1960, 106.8320), 'verified'),

  ('d0000000-0000-4000-8000-000000000201', null, true, 'Pawmart Kebayoran', 'pet_shop',
   'Makanan, pasir kucing, mainan dan aksesori. Antar gratis radius 5 km.', '+62 21 0000 0201',
   'Jl. Wolter Monginsidi (contoh)', 'Jakarta Selatan', private.point(-6.2440, 106.7990), 'verified'),
  ('d0000000-0000-4000-8000-000000000202', null, true, 'Toko Hewan Pasar Minggu', 'pet_shop',
   'Pakan anjing, kucing, burung dan ikan. Harga grosir tersedia.', '+62 21 0000 0202',
   'Jl. Raya Pasar Minggu (contoh)', 'Jakarta Selatan', private.point(-6.2850, 106.8440), 'verified'),
  ('d0000000-0000-4000-8000-000000000203', null, true, 'Meow & Woof Cipete', 'pet_shop',
   'Pet shop dan aksesori premium, kandang, tas jinjing hewan.', '+62 21 0000 0203',
   'Jl. Cipete Raya (contoh)', 'Jakarta Selatan', private.point(-6.2700, 106.8000), 'verified'),
  ('d0000000-0000-4000-8000-000000000204', null, true, 'Petstop Kuningan', 'pet_shop',
   'Makanan diet khusus dan suplemen hewan, konsultasi nutrisi.', '+62 21 0000 0204',
   'Jl. HR Rasuna Said (contoh)', 'Jakarta Selatan', private.point(-6.2290, 106.8290), 'verified'),
  ('d0000000-0000-4000-8000-000000000205', null, true, 'Gading Pet Supply', 'pet_shop',
   'Perlengkapan akuarium, reptil dan hewan kecil.', '+62 21 0000 0205',
   'Jl. Boulevard Kelapa Gading (contoh)', 'Jakarta Utara', private.point(-6.1580, 106.9050), 'verified'),

  ('d0000000-0000-4000-8000-000000000301', null, true, 'Salon Bulu Senopati', 'grooming',
   'Mandi, potong bulu, potong kuku, bersih telinga. Anjing dan kucing.', '+62 21 0000 0301',
   'Jl. Senopati (contoh)', 'Jakarta Selatan', private.point(-6.2340, 106.8080), 'verified'),
  ('d0000000-0000-4000-8000-000000000302', null, true, 'Groomy Fatmawati', 'grooming',
   'Grooming lengkap dan spa jamur/kutu. Bisa antar jemput.', '+62 21 0000 0302',
   'Jl. RS Fatmawati (contoh)', 'Jakarta Selatan', private.point(-6.2950, 106.7940), 'verified'),
  ('d0000000-0000-4000-8000-000000000303', null, true, 'Pet Spa Pejaten', 'grooming',
   'Mandi dan styling ras kecil, khusus kucing persia.', '+62 21 0000 0303',
   'Jl. Pejaten Raya (contoh)', 'Jakarta Selatan', private.point(-6.2780, 106.8300), 'verified'),
  ('d0000000-0000-4000-8000-000000000304', null, true, 'Bubble Paws Gandaria', 'grooming',
   'Grooming panggilan ke rumah dan di salon.', '+62 21 0000 0304',
   'Jl. Gandaria Tengah (contoh)', 'Jakarta Selatan', private.point(-6.2440, 106.7840), 'verified'),
  ('d0000000-0000-4000-8000-000000000305', null, true, 'Sunter Pet Grooming', 'grooming',
   'Mandi kutu, potong bulu musim panas, perawatan gigi.', '+62 21 0000 0305',
   'Jl. Danau Sunter (contoh)', 'Jakarta Utara', private.point(-6.1450, 106.8650), 'verified')
on conflict (id) do nothing;

-- ===== supabase/migrations/013_map_privacy.sql =====
-- 013 (0.5.10): map privacy hardening from the QA review of 2026-12-10.
-- Finding (High): publish_discovery accepted any client coordinates and
-- nearby_group listed named strangers within ~100 m even when only ONE person
-- was there, so a fake location could confirm where a specific user is
-- (probe 950 m away: nobody; probe 55 m away: "Rina, Mochi").
--  * k-anonymity: the stranger group is shown only when at least
--    stranger_min_group other people (default 3) are within the radius.
--    Stranger profiles/photos follow the same rule (private.can_view).
--  * Anti-teleport: a new share more than max_jump_km (default 5 km) away
--    from the previous one is refused until jump_window_minutes (default 60)
--    have passed. The trail survives hide/expiry, so hiding does not reset it.
-- Safe to re-run.

insert into private.settings(key, value, note) values
  ('stranger_min_group',   3,  'Stranger group shown only if at least this many other people are within stranger_radius_m.'),
  ('max_jump_km',          5,  'A new share farther than this from the previous one needs jump_window_minutes to pass.'),
  ('jump_window_minutes', 60,  'See max_jump_km.')
on conflict (key) do nothing;

-- Last shared position per user. Not cascaded with the shared area, so
-- hide_discovery + publish cannot be used to jump; removed with the account.
create table if not exists private.publish_trail(
  owner_id uuid primary key references public.profiles(id) on delete cascade,
  pos extensions.geography(Point, 4326) not null,
  at timestamptz not null default now()
);
revoke all on private.publish_trail from public, anon, authenticated;

create or replace function public.publish_discovery(lat double precision, lng double precision) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  fine extensions.geography;
  prev private.publish_trail%rowtype;
begin
  if not exists (select 1 from public.profiles where id = u) then raise exception 'Save profile first / Simpan profil terlebih dahulu'; end if;
  if lat is null or lng is null or not (lat between -90 and 90 and lng between -180 and 180) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  fine := private.point(private.snap(lat, 0.0005, 90), private.snap(lng, 0.0005, 180));
  select * into prev from private.publish_trail where owner_id = u;
  if found
     and prev.at > now() - make_interval(mins => private.setting('jump_window_minutes')::int)
     and extensions.st_distance(prev.pos, fine) > private.setting('max_jump_km') * 1000 then
    raise exception 'Location moved too far too fast / Lokasi berpindah terlalu jauh dalam waktu singkat. Coba lagi nanti.';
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
  insert into private.discovery_positions(owner_id, pos) values (u, fine)
    on conflict (owner_id) do update set pos = excluded.pos;
  insert into private.publish_trail(owner_id, pos, at) values (u, fine, now())
    on conflict (owner_id) do update set pos = excluded.pos, at = excluded.at;
end $$;

-- Number of OTHER active sharers within the stranger radius of a position
-- (blocks and friendships ignored on purpose: k counts real people nearby).
create or replace function private.strangers_around(u uuid, me extensions.geography) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int
    from private.discovery_positions p
    join public.discovery_cells d on d.owner_id = p.owner_id
    join public.location_preferences v on v.owner_id = p.owner_id
   where p.owner_id <> u
     and d.expires_at > now() and v.visibility = 'approximate'
     and extensions.st_dwithin(me, p.pos, private.setting('stranger_radius_m'))
$$;
revoke all on function private.strangers_around(uuid, extensions.geography) from public, anon, authenticated;

create or replace function public.nearby_group(species_filter text default null)
returns table(pet_id uuid, owner_id uuid, pet_name text, owner_name text, species text, breed text,
              latitude double precision, longitude double precision, distance_km double precision)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  u uuid := private.require_user();
  me extensions.geography;
  max_owners int := private.setting('max_owners_returned')::int;
  r double precision := private.setting('stranger_radius_m');
begin
  if species_filter is not null and species_filter not in ('Dog','Cat','Bird','Rabbit','Fish','Reptile','Other') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  me := private.my_position(u);
  if me is null then
    raise exception 'Share your approximate area first / Bagikan area perkiraan Anda terlebih dahulu';
  end if;
  perform private.consume('search', private.setting('max_search_per_hour'), interval '1 hour');
  -- k-anonymity: too few people nearby → show nobody (one person could be pinpointed).
  if private.strangers_around(u, me) < private.setting('stranger_min_group') then
    return;
  end if;

  return query
  with near as (
    select p.owner_id
      from private.discovery_positions p
      join public.discovery_cells d on d.owner_id = p.owner_id
      join public.location_preferences v on v.owner_id = p.owner_id
     where p.owner_id <> u
       and d.expires_at > now() and v.visibility = 'approximate'
       and extensions.st_dwithin(me, p.pos, r)
       and not private.are_blocked(u, p.owner_id)
       and private.connection_status(u, p.owner_id) is distinct from 'accepted'  -- friends shown separately
       and (species_filter is null
            or exists (select 1 from public.pets x where x.owner_id = p.owner_id and x.species = species_filter))
     order by p.owner_id
     limit max_owners
  )
  select x.id, n.owner_id, x.name, o.display_name, x.species, x.breed,
         extensions.st_y(me::extensions.geometry), extensions.st_x(me::extensions.geometry),
         round((r / 1000)::numeric, 1)::double precision
    from near n
    join public.profiles o on o.id = n.owner_id
    join public.pets x on x.owner_id = n.owner_id
   where species_filter is null or x.species = species_filter
   order by o.display_name, n.owner_id, x.created_at, x.id;
end $$;
revoke all on function public.nearby_group(text) from public, anon;
grant execute on function public.nearby_group(text) to authenticated;

create or replace function private.can_view(viewer uuid, target uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare st text; a extensions.geography; b extensions.geography;
begin
  if viewer is null or target is null then return false; end if;
  if viewer = target then return true; end if;
  if private.are_blocked(viewer, target) then return false; end if;
  st := private.connection_status(viewer, target);
  if st in ('accepted', 'pending') then return true; end if;
  a := private.my_position(viewer);
  b := private.my_position(target);
  return a is not null and b is not null
     and extensions.st_dwithin(a, b, private.setting('stranger_radius_m'))
     and private.strangers_around(viewer, a) >= private.setting('stranger_min_group');
end $$;
revoke all on function private.can_view(uuid, uuid) from public, anon, authenticated;

------------------------------------------------------------------------------
-- Merchant documents left without an application (uploaded but never
-- submitted, failed delete on withdraw, application purged after 12 months):
-- the app removes the caller's own leftovers through the Storage API when
-- the merchant screen opens. private.merchant_docs_orphans stays for the
-- administrator (users who never open the app again).
------------------------------------------------------------------------------
create or replace function public.my_orphan_merchant_documents() returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name
    from storage.objects o
   where o.bucket_id = 'merchant-docs'
     and (storage.foldername(o.name))[1] = auth.uid()::text
     and o.created_at < now() - interval '24 hours'
     and not exists (select 1 from public.merchant_applications a where a.document_path = o.name)
   order by o.created_at
   limit 50
$$;
revoke all on function public.my_orphan_merchant_documents() from public, anon;
grant execute on function public.my_orphan_merchant_documents() to authenticated;

-- ===== supabase/migrations/014_pet_posts.sql =====
-- 014_pet_posts.sql — Version 0.6.1-dev: pet photo and video posts on every
-- owner's profile ("like Instagram, pets only"), likes, comments, reports.
-- Run once AFTER 001-013. Written to be safely re-runnable.
--
-- Rules
-- * Every post must be tagged with one of the author's own pets (pets only).
-- * Visibility per post, chosen by the owner (default 'friends'):
--   'friends' = who can see the owner's profile (private.can_view): friends
--   (accepted/pending) and strangers under the 100 m map rule;
--   'public'  = every signed-in Kumpaw user (tab "Jelajah"), not the open web.
--   Never blocked users. Hidden posts are seen by their owner only.
-- * Media live in the private bucket pet-posts under <owner_id>/p/... (photo
--   or video) and <owner_id>/t/... (video cover). The server checks that the
--   file was really uploaded, its type and its size (from storage metadata),
--   per-account quota and a project-wide budget that keeps the Supabase Free
--   plan (1 GB storage) from filling up.
-- * Reports with category; after N different reporters (default 3) a post is
--   hidden automatically until an administrator reviews it.
-- * All access goes through the RPCs below; the tables have RLS on and no
--   client policies.
begin;

insert into private.settings(key, value, note) values
  ('post_photo_max_bytes',      3145728,   'Max size of one photo post (bytes). The app sends ~1280 px JPEG (< 1 MB).'),
  ('post_video_max_bytes',      20971520,  'Max size of one video post (bytes). Supabase Free allows 50 MB per file.'),
  ('post_video_max_seconds',    30,        'Max video length (seconds), checked by the app from the MP4 header.'),
  ('post_thumb_max_bytes',      524288,    'Max size of a video cover image (bytes).'),
  ('max_posts_per_day',         20,        'Posts per account per 24 h.'),
  ('max_video_posts_per_day',   5,         'Video posts per account per 24 h.'),
  ('max_post_storage_mb_user',  150,       'Total media per account (MB) for posts.'),
  ('max_post_storage_mb_total', 700,       'Total media of all posts (MB). Free plan = 1 GB for everything; raise after upgrading to Pro.'),
  ('max_comments_per_hour',     60,        'Post comments per account per hour.'),
  ('max_likes_per_hour',        300,       'Likes/unlikes per account per hour.'),
  ('post_hide_report_count',    3,         'Different reporters before a post is hidden pending review.'),
  ('post_hide_report_count_public', 2,     'Same, for public posts (seen by strangers).'),
  ('max_explore_per_hour',      240,       'Jelajah (public posts) page loads per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables
------------------------------------------------------------------------------
create table if not exists public.pet_posts(
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  pet_id uuid not null references public.pets(id) on delete cascade,
  kind text not null check (kind in ('photo', 'video')),
  media_path text not null unique,
  thumb_path text unique,
  size_bytes bigint not null default 0 check (size_bytes >= 0),
  duration_s numeric check (duration_s is null or duration_s >= 0),
  visibility text not null default 'friends' check (visibility in ('friends', 'public')),
  caption text check (caption is null or (char_length(caption) <= 500 and caption !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]')),
  hidden_at timestamptz,
  hidden_reason text,
  created_at timestamptz not null default now(),
  check (media_path like owner_id::text || '/p/%'),
  check (thumb_path is null or thumb_path like owner_id::text || '/t/%'),
  check (kind = 'video' or thumb_path is null)
);
create index if not exists pet_posts_owner on public.pet_posts(owner_id, created_at desc);
create index if not exists pet_posts_pet on public.pet_posts(pet_id, created_at desc);
create index if not exists pet_posts_public on public.pet_posts(created_at desc)
  where visibility = 'public' and hidden_at is null;

create table if not exists public.pet_post_likes(
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);
create index if not exists pet_post_likes_user on public.pet_post_likes(user_id);

create table if not exists public.pet_post_comments(
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 300 and body !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]'),
  created_at timestamptz not null default now()
);
create index if not exists pet_post_comments_post on public.pet_post_comments(post_id, created_at);

create table if not exists public.pet_post_reports(
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  reporter uuid not null references public.profiles(id) on delete cascade,
  category text not null check (category in ('not_pet', 'animal_cruelty', 'nudity', 'violence', 'spam', 'other')),
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now(),
  primary key (post_id, reporter)
);

alter table public.pet_posts enable row level security;
alter table public.pet_post_likes enable row level security;
alter table public.pet_post_comments enable row level security;
alter table public.pet_post_reports enable row level security;
revoke all on public.pet_posts, public.pet_post_likes, public.pet_post_comments, public.pet_post_reports
  from anon, authenticated;

------------------------------------------------------------------------------
-- 2. Helpers
------------------------------------------------------------------------------
-- May viewer see a post row p? Owner always (even hidden); others: not
-- hidden, not blocked, and public or allowed by the profile rule.
create or replace function private.post_visible(viewer uuid, owner uuid, vis text, hidden timestamptz)
returns boolean
language sql stable security definer set search_path = '' as $$
  select viewer is not null and (
    viewer = owner
    or (hidden is null
        and ((vis = 'public' and not private.are_blocked(viewer, owner))
             or private.can_view(viewer, owner))))
$$;

create or replace function private.can_see_post(viewer uuid, post uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.pet_posts p
     where p.id = post
       and private.post_visible(viewer, p.owner_id, p.visibility, p.hidden_at))
$$;

-- Storage objects of the bucket, with size and type from upload metadata.
create or replace function private.post_object(p_name text)
returns table(size_bytes bigint, mime text)
language sql stable security definer set search_path = '' as $$
  select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
         lower(coalesce(o.metadata ->> 'mimetype', ''))
    from storage.objects o
   where o.bucket_id = 'pet-posts' and o.name = p_name
$$;

------------------------------------------------------------------------------
-- 3. Bucket and storage policies
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('pet-posts', 'pet-posts', false, 20971520,
        array['image/jpeg', 'video/mp4', 'video/quicktime'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Read: own files, or files that belong to a post the reader may see.
create or replace function public.can_read_post_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and auth.uid() is not null
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (select 1 from public.pet_posts p
                      where (p.media_path = p_name or p.thumb_path = p_name)
                        and private.post_visible(auth.uid(), p.owner_id, p.visibility, p.hidden_at)))
$$;

drop policy if exists pet_posts_read on storage.objects;
drop policy if exists pet_posts_insert on storage.objects;
drop policy if exists pet_posts_delete on storage.objects;
create policy pet_posts_read on storage.objects for select to authenticated
  using (bucket_id = 'pet-posts' and public.can_read_post_media(name));
create policy pet_posts_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'pet-posts' and (storage.foldername(name))[1] = auth.uid()::text
              and (storage.foldername(name))[2] in ('p', 't')
              and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));
create policy pet_posts_delete on storage.objects for delete to authenticated
  using (bucket_id = 'pet-posts' and (storage.foldername(name))[1] = auth.uid()::text);

------------------------------------------------------------------------------
-- 4. Create and delete posts
------------------------------------------------------------------------------
drop function if exists public.create_pet_post(uuid, text, text, text, text, numeric);
create or replace function public.create_pet_post(
  pet uuid, kind text, media_path text, thumb_path text default null,
  caption text default null, duration_s numeric default null, visibility text default 'friends')
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  m_size bigint; m_mime text; t_size bigint; t_mime text;
  used bigint; total bigint; new_id uuid; cap text := nullif(btrim(caption), '');
begin
  if kind not in ('photo', 'video') then raise exception 'Invalid post type / Jenis unggahan tidak valid'; end if;
  if coalesce(visibility, 'friends') not in ('friends', 'public') then
    raise exception 'Invalid visibility / Pilihan tampilan tidak valid';
  end if;
  if not exists (select 1 from public.pets x where x.id = pet and x.owner_id = u) then
    raise exception 'Choose one of your pets / Pilih salah satu hewan peliharaan Anda';
  end if;
  if media_path is null or media_path not like u::text || '/p/%' then
    raise exception 'Invalid file / Berkas tidak valid';
  end if;
  if exists (select 1 from public.pet_posts p where p.media_path = create_pet_post.media_path) then
    raise exception 'File already posted / Berkas sudah diunggah';
  end if;
  if cap is not null and char_length(cap) > 500 then
    raise exception 'Caption max 500 characters / Keterangan maksimal 500 karakter';
  end if;

  select o.size_bytes, o.mime into m_size, m_mime from private.post_object(media_path) o;
  if m_size is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
  if kind = 'photo' then
    if m_mime <> 'image/jpeg' then raise exception 'Photo must be JPEG / Foto harus JPEG'; end if;
    if m_size > private.setting('post_photo_max_bytes') then raise exception 'Photo too large / Foto terlalu besar'; end if;
    if thumb_path is not null then raise exception 'Invalid file / Berkas tidak valid'; end if;
  else
    if m_mime not in ('video/mp4', 'video/quicktime') then
      raise exception 'Video must be MP4/MOV / Video harus MP4/MOV';
    end if;
    if m_size > private.setting('post_video_max_bytes') then
      raise exception 'Video too large (max 20 MB) / Video terlalu besar (maks. 20 MB)';
    end if;
    if duration_s is not null and duration_s > private.setting('post_video_max_seconds') + 1 then
      raise exception 'Video too long (max 30 seconds) / Video terlalu panjang (maks. 30 detik)';
    end if;
    if thumb_path is not null then
      if thumb_path not like u::text || '/t/%' then raise exception 'Invalid file / Berkas tidak valid'; end if;
      select o.size_bytes, o.mime into t_size, t_mime from private.post_object(thumb_path) o;
      if t_size is null or t_mime <> 'image/jpeg' or t_size > private.setting('post_thumb_max_bytes') then
        raise exception 'Invalid video cover / Sampul video tidak valid';
      end if;
    end if;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('pet_posts_budget', 0));
  select coalesce(sum(p.size_bytes), 0) into used from public.pet_posts p where p.owner_id = u;
  if used + m_size + coalesce(t_size, 0) > private.setting('max_post_storage_mb_user') * 1048576 then
    raise exception 'Your storage for posts is full; delete old posts first / Ruang unggahan Anda penuh; hapus unggahan lama dulu';
  end if;
  select coalesce(sum(p.size_bytes), 0) into total from public.pet_posts p;
  if total + m_size + coalesce(t_size, 0) > private.setting('max_post_storage_mb_total') * 1048576 then
    raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
  end if;

  perform private.consume('pet_post', private.setting('max_posts_per_day'), interval '1 day');
  if kind = 'video' then
    perform private.consume('pet_post_video', private.setting('max_video_posts_per_day'), interval '1 day');
  end if;

  insert into public.pet_posts(owner_id, pet_id, kind, media_path, thumb_path, size_bytes, duration_s, caption, visibility)
  values (u, pet, kind, media_path, thumb_path, m_size + coalesce(t_size, 0),
          case when kind = 'video' then duration_s end, cap, coalesce(visibility, 'friends'))
  returning id into new_id;
  return new_id;
end $$;

-- Owner edits the caption and/or visibility (null visibility = unchanged).
drop function if exists public.update_pet_post(uuid, text);
create or replace function public.update_pet_post(post uuid, caption text, visibility text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); cap text := nullif(btrim(caption), '');
begin
  if cap is not null and char_length(cap) > 500 then
    raise exception 'Caption max 500 characters / Keterangan maksimal 500 karakter';
  end if;
  if visibility is not null and visibility not in ('friends', 'public') then
    raise exception 'Invalid visibility / Pilihan tampilan tidak valid';
  end if;
  update public.pet_posts p set caption = cap, visibility = coalesce(update_pet_post.visibility, p.visibility)
   where p.id = post and p.owner_id = u;
  if not found then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
end $$;

-- Owner deletes a post; returns the file paths the app then removes from
-- storage (leftovers are cleaned by my_orphan_post_media).
create or replace function public.delete_pet_post(post uuid) returns setof text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); m text; t text;
begin
  delete from public.pet_posts p where p.id = post and p.owner_id = u
  returning p.media_path, p.thumb_path into m, t;
  if m is null then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  return next m;
  if t is not null then return next t; end if;
end $$;

-- Own files in pet-posts that belong to no post (upload cancelled, failed
-- delete). Older than 1 hour so an upload in progress is not touched.
create or replace function public.my_orphan_post_media() returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name
    from storage.objects o
   where o.bucket_id = 'pet-posts'
     and (storage.foldername(o.name))[1] = auth.uid()::text
     and o.created_at < now() - interval '1 hour'
     and not exists (select 1 from public.pet_posts p where p.media_path = o.name or p.thumb_path = o.name)
   order by o.created_at
   limit 50
$$;

-- For the administrator (users who never come back).
create or replace view private.pet_posts_orphans as
  select o.name, o.created_at
    from storage.objects o
   where o.bucket_id = 'pet-posts'
     and o.created_at < now() - interval '1 day'
     and not exists (select 1 from public.pet_posts p where p.media_path = o.name or p.thumb_path = o.name);

------------------------------------------------------------------------------
-- 5. Reading
------------------------------------------------------------------------------
drop function if exists public.profile_posts(uuid, timestamptz, int);
drop function if exists public.pet_feed(timestamptz, int);
drop function if exists public.explore_posts(timestamptz, int);

-- Rows of the given posts as the viewer sees them (shared by all lists).
create or replace function private.post_rows(viewer uuid, ids uuid[])
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, p.owner_id, o.display_name, o.avatar_path, p.pet_id, x.name, x.species, p.kind,
         p.media_path, p.thumb_path, p.duration_s, p.caption, p.visibility, p.created_at,
         (select count(*) from public.pet_post_likes l where l.post_id = p.id),
         (select count(*) from public.pet_post_comments c where c.post_id = p.id
             and not private.are_blocked(viewer, c.author_id)),
         exists (select 1 from public.pet_post_likes l where l.post_id = p.id and l.user_id = viewer),
         p.hidden_at is not null
    from public.pet_posts p
    join public.profiles o on o.id = p.owner_id
    join public.pets x on x.id = p.pet_id
   where p.id = any(ids)
   order by p.created_at desc, p.id
$$;

-- A profile's grid, newest first, paged with "before". Viewers who may not
-- see the profile (strangers) still get the owner's public posts.
create or replace function public.profile_posts(target uuid, before timestamptz default null, lim int default 30)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if private.are_blocked(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p
     where p.owner_id = target
       and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)
       and (before is null or p.created_at < before)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 60)));
end $$;

-- Numbers for the profile header (only what the viewer may see).
create or replace function public.profile_post_stats(target uuid)
returns table(posts bigint, likes bigint, friends bigint)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if private.are_blocked(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query select
    (select count(*) from public.pet_posts p
      where p.owner_id = target and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)),
    (select count(*) from public.pet_post_likes l join public.pet_posts p on p.id = l.post_id
      where p.owner_id = target and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)),
    (select count(*) from public.connections c
      where c.status = 'accepted' and (c.sender = target or c.receiver = target));
end $$;

-- Friends' posts (public or friends-only) and my own, newest first.
create or replace function public.pet_feed(before timestamptz default null, lim int default 20)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p
     where (p.owner_id = u
            or (p.hidden_at is null
                and exists (select 1 from public.connections c
                             where c.status = 'accepted'
                               and ((c.sender = u and c.receiver = p.owner_id)
                                 or (c.receiver = u and c.sender = p.owner_id)))
                and not private.are_blocked(u, p.owner_id)))
       and (before is null or p.created_at < before)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 20), 1), 50)));
end $$;

-- "Jelajah": public posts of all users, newest first.
create or replace function public.explore_posts(before timestamptz default null, lim int default 20)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p
     where p.visibility = 'public' and p.hidden_at is null
       and not private.are_blocked(u, p.owner_id)
       and (before is null or p.created_at < before)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 20), 1), 50)));
end $$;

------------------------------------------------------------------------------
-- 6. Likes, comments, reports
------------------------------------------------------------------------------
create or replace function public.toggle_post_like(post uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  perform private.consume('post_like', private.setting('max_likes_per_hour'), interval '1 hour');
  delete from public.pet_post_likes l where l.post_id = post and l.user_id = u;
  if found then return false; end if;
  insert into public.pet_post_likes(post_id, user_id) values (post, u);
  return true;
end $$;

create or replace function public.post_comments(post uuid)
returns table(id uuid, author_id uuid, author_name text, author_avatar text, body text,
              created_at timestamptz, can_delete boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid;
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  return query
  select c.id, c.author_id, o.display_name, o.avatar_path, c.body, c.created_at,
         (c.author_id = u or owner = u)
    from public.pet_post_comments c
    join public.profiles o on o.id = c.author_id
   where c.post_id = post and not private.are_blocked(u, c.author_id)
   order by c.created_at, c.id
   limit 200;
end $$;

create or replace function public.add_post_comment(post uuid, body text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; new_id uuid; b text := btrim(body);
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  if private.are_blocked(u, owner) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  if b is null or char_length(b) not between 1 and 300 then
    raise exception 'Comment 1-300 characters / Komentar 1-300 karakter';
  end if;
  perform private.consume('post_comment', private.setting('max_comments_per_hour'), interval '1 hour');
  insert into public.pet_post_comments(post_id, author_id, body) values (post, u, b) returning id into new_id;
  return new_id;
end $$;

-- The author or the post owner may delete a comment.
create or replace function public.delete_post_comment(comment uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.pet_post_comments c
   using public.pet_posts p
   where c.id = comment and p.id = c.post_id and (c.author_id = u or p.owner_id = u);
  if not found then raise exception 'Comment not found / Komentar tidak ditemukan'; end if;
end $$;

-- Report with a category. "not_pet" enforces the pets-only rule. After
-- post_hide_report_count different reporters (2 for public posts) the post is hidden until an
-- administrator reviews it (see docs/ADMIN_PET_POSTS.md).
create or replace function public.report_pet_post(post uuid, category text, note text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; n int;
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  if owner = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if category not in ('not_pet', 'animal_cruelty', 'nudity', 'violence', 'spam', 'other') then
    raise exception 'Choose a reason / Pilih alasan';
  end if;
  if note is not null and char_length(note) > 500 then raise exception 'Note max 500 characters / Catatan maks. 500 karakter'; end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  insert into public.pet_post_reports(post_id, reporter, category, note)
  values (post, u, category, nullif(btrim(note), ''))
  on conflict (post_id, reporter) do update set category = excluded.category, note = excluded.note, created_at = now();
  insert into public.reports(reporter, target, reason)
  values (u, owner, '[pet post ' || post::text || '] ' || category || coalesce(': ' || nullif(btrim(note), ''), ''));
  select count(*) into n from public.pet_post_reports r where r.post_id = post;
  if n >= private.setting(case when (select p.visibility from public.pet_posts p where p.id = post) = 'public'
                               then 'post_hide_report_count_public' else 'post_hide_report_count' end)
     or category in ('nudity', 'animal_cruelty') and n >= 2 then
    update public.pet_posts p set hidden_at = coalesce(p.hidden_at, now()), hidden_reason = 'reports'
     where p.id = post;
  end if;
end $$;

-- Admin review queue (Dashboard > SQL Editor):
--   select * from private.pet_posts_review;
--   restore: update public.pet_posts set hidden_at = null, hidden_reason = null where id = '...';
--   remove:  delete from public.pet_posts where id = '...';  (file is cleaned later as orphan)
create or replace view private.pet_posts_review as
  select p.id, p.owner_id, o.display_name, p.kind, p.visibility, p.media_path, p.caption, p.hidden_at, p.hidden_reason,
         count(r.*) as reports, string_agg(distinct r.category, ', ') as categories, max(r.created_at) as last_report
    from public.pet_posts p
    join public.profiles o on o.id = p.owner_id
    left join public.pet_post_reports r on r.post_id = p.id
   group by p.id, o.display_name
  having count(r.*) > 0 or p.hidden_at is not null
   order by max(r.created_at) desc nulls last;

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_read_post_media(text),
  public.create_pet_post(uuid, text, text, text, text, numeric, text),
  public.update_pet_post(uuid, text, text),
  public.delete_pet_post(uuid),
  public.my_orphan_post_media(),
  public.profile_posts(uuid, timestamptz, int),
  public.profile_post_stats(uuid),
  public.pet_feed(timestamptz, int),
  public.explore_posts(timestamptz, int),
  public.toggle_post_like(uuid),
  public.post_comments(uuid),
  public.add_post_comment(uuid, text),
  public.delete_post_comment(uuid),
  public.report_pet_post(uuid, text, text)
from public, anon;
grant execute on function
  public.can_read_post_media(text),
  public.create_pet_post(uuid, text, text, text, text, numeric, text),
  public.update_pet_post(uuid, text, text),
  public.delete_pet_post(uuid),
  public.my_orphan_post_media(),
  public.profile_posts(uuid, timestamptz, int),
  public.profile_post_stats(uuid),
  public.pet_feed(timestamptz, int),
  public.explore_posts(timestamptz, int),
  public.toggle_post_like(uuid),
  public.post_comments(uuid),
  public.add_post_comment(uuid, text),
  public.delete_post_comment(uuid),
  public.report_pet_post(uuid, text, text)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;

-- ===== supabase/migrations/015_post_upload_limits.sql =====
-- 015 (0.6.2): pet-post upload limits and fairer reports, from the QA review
-- of 2026-12-12. Run once AFTER 001-014. Safe to re-run.
--
-- High: the storage policy let any user upload files into their own
-- pet-posts folder without creating a post. Quotas were checked only in
-- create_pet_post, so 60 x 20 MB direct uploads (1.2 GB) passed and could
-- fill the Supabase Free plan (1 GB) for everyone.
--  * Uploads are now checked in the storage INSERT policy itself
--    (private.can_upload_post_media): at most post_pending_max files not yet
--    attached to a post, post_uploads_per_hour uploads per hour, and the
--    account and project budgets count EVERY file in the bucket (attached or
--    not), so the bucket can no longer grow past max_post_storage_mb_total.
--  * create_pet_post also counts unattached files in the budgets.
--  * Leftovers are deleted daily by the Edge Function cleanup-post-media
--    (service role, Storage API); public.admin_orphan_post_media lists them.
--
-- Medium: two brand-new accounts could hide any public post by reporting it.
--  * Only "trusted" reporters count towards automatic hiding: account at
--    least report_trust_min_days old (default 7) with at least one pet.
--  * spam / other / not_pet need report_hide_count_low (3) trusted reporters
--    on any post; nudity / animal_cruelty need 2 trusted reporters.
--  * Every report still reaches the admin queue (private.pet_posts_review),
--    which now shows how many reporters are trusted.

insert into private.settings(key, value, note) values
  ('post_pending_max',        6,  'Files in pet-posts per account not (yet) attached to a post.'),
  ('post_uploads_per_hour',  30,  'Files uploaded to pet-posts per account per hour.'),
  ('report_trust_min_days',   7,  'Account age (days) before its post reports count towards automatic hiding.'),
  ('report_trust_require_pet', 1, '1 = a reporter needs at least one pet to count towards automatic hiding.'),
  ('report_hide_count_low',   3,  'Trusted reporters needed to auto-hide a post for spam / other / not a pet.'),
  ('report_hide_count_high',  2,  'Trusted reporters needed to auto-hide a post for nudity / animal cruelty.')
on conflict (key) do nothing;
update private.settings set note = 'Unused since 015 (see report_hide_count_low / _high).'
 where key in ('post_hide_report_count', 'post_hide_report_count_public');

------------------------------------------------------------------------------
-- 1. Size of files in the bucket (attached or not).
------------------------------------------------------------------------------
create or replace function private.post_bucket_bytes(p_owner uuid default null) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(coalesce((o.metadata ->> 'size')::bigint,
                                         (o.metadata ->> 'contentLength')::bigint, 0), 0)), 0)::bigint
    from storage.objects o
   where o.bucket_id = 'pet-posts'
     and (p_owner is null or (storage.foldername(o.name))[1] = p_owner::text)
$$;

-- Storage INSERT check. Runs as the uploading user's policy, so it is a
-- security definer function that only answers true/false.
create or replace function private.can_upload_post_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare
  u uuid := auth.uid();
  pending int; recent int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text
     or (storage.foldername(p_name))[2] not in ('p', 't') then
    return false;
  end if;
  select count(*) into pending
    from storage.objects o
   where o.bucket_id = 'pet-posts' and (storage.foldername(o.name))[1] = u::text
     and not exists (select 1 from public.pet_posts p where p.media_path = o.name or p.thumb_path = o.name);
  if pending >= private.setting('post_pending_max') then return false; end if;
  select count(*) into recent
    from storage.objects o
   where o.bucket_id = 'pet-posts' and (storage.foldername(o.name))[1] = u::text
     and o.created_at > now() - interval '1 hour';
  if recent >= private.setting('post_uploads_per_hour') then return false; end if;
  if private.post_bucket_bytes(u) >= private.setting('max_post_storage_mb_user') * 1048576 then return false; end if;
  if private.post_bucket_bytes(null) >= private.setting('max_post_storage_mb_total') * 1048576 then return false; end if;
  return true;
end $$;

-- Wrapper callable from the policy (policies run as the signed-in user).
create or replace function public.can_upload_post_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.can_upload_post_media(p_name)
$$;
revoke all on function public.can_upload_post_media(text) from public, anon;
grant execute on function public.can_upload_post_media(text) to authenticated;

drop policy if exists pet_posts_insert on storage.objects;
create policy pet_posts_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'pet-posts' and public.can_upload_post_media(name));

------------------------------------------------------------------------------
-- 2. create_pet_post: budgets count every file in the bucket. The file being
--    attached is already in the bucket, so it is counted once.
------------------------------------------------------------------------------
create or replace function public.create_pet_post(
  pet uuid, kind text, media_path text, thumb_path text default null,
  caption text default null, duration_s numeric default null, visibility text default 'friends')
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  m_size bigint; m_mime text; t_size bigint; t_mime text;
  new_id uuid; cap text := nullif(btrim(caption), '');
begin
  if kind not in ('photo', 'video') then raise exception 'Invalid post type / Jenis unggahan tidak valid'; end if;
  if coalesce(visibility, 'friends') not in ('friends', 'public') then
    raise exception 'Invalid visibility / Pilihan tampilan tidak valid';
  end if;
  if not exists (select 1 from public.pets x where x.id = pet and x.owner_id = u) then
    raise exception 'Choose one of your pets / Pilih salah satu hewan peliharaan Anda';
  end if;
  if media_path is null or media_path not like u::text || '/p/%' then
    raise exception 'Invalid file / Berkas tidak valid';
  end if;
  if exists (select 1 from public.pet_posts p where p.media_path = create_pet_post.media_path) then
    raise exception 'File already posted / Berkas sudah diunggah';
  end if;
  if cap is not null and char_length(cap) > 500 then
    raise exception 'Caption max 500 characters / Keterangan maksimal 500 karakter';
  end if;

  select o.size_bytes, o.mime into m_size, m_mime from private.post_object(media_path) o;
  if m_size is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
  if kind = 'photo' then
    if m_mime <> 'image/jpeg' then raise exception 'Photo must be JPEG / Foto harus JPEG'; end if;
    if m_size > private.setting('post_photo_max_bytes') then raise exception 'Photo too large / Foto terlalu besar'; end if;
    if thumb_path is not null then raise exception 'Invalid file / Berkas tidak valid'; end if;
  else
    if m_mime not in ('video/mp4', 'video/quicktime') then
      raise exception 'Video must be MP4/MOV / Video harus MP4/MOV';
    end if;
    if m_size > private.setting('post_video_max_bytes') then
      raise exception 'Video too large (max 20 MB) / Video terlalu besar (maks. 20 MB)';
    end if;
    if duration_s is not null and duration_s > private.setting('post_video_max_seconds') + 1 then
      raise exception 'Video too long (max 30 seconds) / Video terlalu panjang (maks. 30 detik)';
    end if;
    if thumb_path is not null then
      if thumb_path not like u::text || '/t/%' then raise exception 'Invalid file / Berkas tidak valid'; end if;
      select o.size_bytes, o.mime into t_size, t_mime from private.post_object(thumb_path) o;
      if t_size is null or t_mime <> 'image/jpeg' or t_size > private.setting('post_thumb_max_bytes') then
        raise exception 'Invalid video cover / Sampul video tidak valid';
      end if;
    end if;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('pet_posts_budget', 0));
  if private.post_bucket_bytes(u) > private.setting('max_post_storage_mb_user') * 1048576 then
    raise exception 'Your storage for posts is full; delete old posts first / Ruang unggahan Anda penuh; hapus unggahan lama dulu';
  end if;
  if private.post_bucket_bytes(null) > private.setting('max_post_storage_mb_total') * 1048576 then
    raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
  end if;
  perform private.consume('pet_post', private.setting('max_posts_per_day'), interval '1 day');
  if kind = 'video' then
    perform private.consume('pet_post_video', private.setting('max_video_posts_per_day'), interval '1 day');
  end if;
  insert into public.pet_posts(owner_id, pet_id, kind, media_path, thumb_path, size_bytes, duration_s, caption, visibility)
  values (u, pet, kind, media_path, thumb_path, m_size + coalesce(t_size, 0),
          case when kind = 'video' then duration_s end, cap, coalesce(visibility, 'friends'))
  returning id into new_id;
  return new_id;
end $$;

------------------------------------------------------------------------------
-- 3. Leftover files for the daily Edge Function (service role only).
------------------------------------------------------------------------------
create or replace function public.admin_orphan_post_media(lim int default 500) returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name
    from storage.objects o
   where o.bucket_id = 'pet-posts'
     and o.created_at < now() - interval '1 day'
     and not exists (select 1 from public.pet_posts p where p.media_path = o.name or p.thumb_path = o.name)
   order by o.created_at
   limit least(greatest(coalesce(lim, 500), 1), 1000)
$$;
revoke all on function public.admin_orphan_post_media(int) from public, anon, authenticated;
grant execute on function public.admin_orphan_post_media(int) to service_role;

------------------------------------------------------------------------------
-- 4. Reports: only trusted reporters hide posts automatically.
------------------------------------------------------------------------------
create or replace function private.trusted_reporter(u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles o
     where o.id = u
       and o.created_at <= now() - make_interval(days => private.setting('report_trust_min_days')::int)
       and (private.setting('report_trust_require_pet') = 0
            or exists (select 1 from public.pets x where x.owner_id = u)))
$$;

create or replace function public.report_pet_post(post uuid, category text, note text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; n_low int; n_high int;
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  if owner = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if category not in ('not_pet', 'animal_cruelty', 'nudity', 'violence', 'spam', 'other') then
    raise exception 'Choose a reason / Pilih alasan';
  end if;
  if note is not null and char_length(note) > 500 then raise exception 'Note max 500 characters / Catatan maks. 500 karakter'; end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  insert into public.pet_post_reports(post_id, reporter, category, note)
  values (post, u, category, nullif(btrim(note), ''))
  on conflict (post_id, reporter) do update set category = excluded.category, note = excluded.note, created_at = now();
  insert into public.reports(reporter, target, reason)
  values (u, owner, '[pet post ' || post::text || '] ' || category || coalesce(': ' || nullif(btrim(note), ''), ''));

  select count(*) filter (where true),
         count(*) filter (where r.category in ('nudity', 'animal_cruelty'))
    into n_low, n_high
    from public.pet_post_reports r
   where r.post_id = post and private.trusted_reporter(r.reporter);
  if n_low >= private.setting('report_hide_count_low')
     or n_high >= private.setting('report_hide_count_high') then
    update public.pet_posts p set hidden_at = coalesce(p.hidden_at, now()), hidden_reason = 'reports'
     where p.id = post;
  end if;
end $$;

drop view if exists private.pet_posts_review;
create view private.pet_posts_review as
  select p.id, p.owner_id, o.display_name, p.kind, p.visibility, p.media_path, p.caption, p.hidden_at, p.hidden_reason,
         count(r.*) as reports,
         count(r.*) filter (where private.trusted_reporter(r.reporter)) as trusted_reports,
         string_agg(distinct r.category, ', ') as categories, max(r.created_at) as last_report
    from public.pet_posts p
    join public.profiles o on o.id = p.owner_id
    left join public.pet_post_reports r on r.post_id = p.id
   group by p.id, o.display_name
  having count(r.*) > 0 or p.hidden_at is not null
   order by max(r.created_at) desc nulls last;

------------------------------------------------------------------------------
-- 5. Profile header: friend count only for viewers who may see the profile.
------------------------------------------------------------------------------
create or replace function public.profile_post_stats(target uuid)
returns table(posts bigint, likes bigint, friends bigint)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if private.are_blocked(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query select
    (select count(*) from public.pet_posts p
      where p.owner_id = target and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)),
    (select count(*) from public.pet_post_likes l join public.pet_posts p on p.id = l.post_id
      where p.owner_id = target and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)),
    case when private.can_view(u, target)
         then (select count(*) from public.connections c
                where c.status = 'accepted' and (c.sender = target or c.receiver = target))
    end;
end $$;

revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

-- ===== supabase/migrations/016_lost_pets.sql =====
-- 016_lost_pets.sql — Version 0.6.3-dev: lost-pet announcements
-- ("Pengumuman pet hilang"). Run once AFTER 001-015. Safe to re-run.
--
-- Rules
-- * An owner announces one of their OWN pets as lost: photo (optional),
--   last-seen area, time, description and (optional, opt-in) a WhatsApp/phone
--   number. At most lost_max_active (3) active announcements per account,
--   lost_max_per_day (5) new ones per 24 h.
-- * Location privacy (in line with 013_map_privacy): the last-seen point is
--   stored only as the centre of a ~220 m grid cell (0.002°) and shown as an
--   area, never a point. The owner's own shared map position is never used
--   or revealed. Distances are rounded up to 0.5 km steps.
-- * Who sees an active announcement: every signed-in user whose search point
--   (device location sent once, snapped server-side to ~1.1 km and NOT
--   stored, or their shared map area) is within lost_radius_km (10 km), plus
--   the owner's friends at any distance. Never blocked users.
-- * "Saya melihatnya" (sightings) go to the owner only; a sighting location
--   is snapped to ~110 m. The reporter may add a contact number.
-- * Reports: after lost_hide_report_count (3) different TRUSTED reporters
--   (015 rule: account >= report_trust_min_days old with a pet) the
--   announcement is hidden until an administrator reviews it.
-- * Direct uploads to the bucket are limited like 015 does for pet-posts:
--   at most lost_pending_max files without an announcement and
--   lost_uploads_per_hour uploads per account.
-- * Found/closed announcements disappear for everyone else immediately and
--   are deleted with their sightings after lost_keep_days (30); active ones
--   expire after lost_active_days (30) unless the owner extends them.
-- * All access goes through the RPCs below; the tables have RLS on and no
--   client policies.
begin;

insert into private.settings(key, value, note) values
  ('lost_radius_km',          10,      'Active lost-pet announcements are shown to users within this distance (km).'),
  ('lost_max_active',         3,       'Active lost-pet announcements per account.'),
  ('lost_max_per_day',        5,       'New lost-pet announcements per account per 24 h.'),
  ('lost_active_days',        30,      'An announcement expires after this many days unless extended.'),
  ('lost_keep_days',          30,      'Found/closed/expired announcements are deleted after this many days.'),
  ('lost_photo_max_bytes',    3145728, 'Max size of the announcement photo (bytes).'),
  ('max_lost_search_per_hour', 120,    'lost_pets_near calls per account per hour.'),
  ('max_sightings_per_hour',  20,      'Sightings ("Saya melihatnya") per account per hour.'),
  ('lost_hide_report_count',  3,       'Different trusted reporters before an announcement is hidden pending review.'),
  ('lost_pending_max',        3,       'Photos in lost-pets not (yet) attached to an announcement, per account.'),
  ('lost_uploads_per_hour',   6,       'Photo uploads to lost-pets per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables
------------------------------------------------------------------------------
create table if not exists public.lost_pet_alerts(
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  pet_id uuid not null references public.pets(id) on delete cascade,
  photo_path text unique check (photo_path is null or photo_path like owner_id::text || '/l/%'),
  area extensions.geography(Point, 4326) not null,
  area_text text not null check (char_length(btrim(area_text)) between 3 and 120
                                 and area_text !~ '[\x00-\x1F]'),
  last_seen_at timestamptz not null,
  description text check (description is null or (char_length(description) <= 500
                          and description !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]')),
  contact_phone text check (contact_phone is null or contact_phone ~ '^\+?[0-9]{8,15}$'),
  status text not null default 'active' check (status in ('active', 'found', 'closed')),
  resolved_at timestamptz,
  expires_at timestamptz not null default now() + interval '30 days',
  hidden_at timestamptz,
  hidden_reason text,
  created_at timestamptz not null default now()
);
create index if not exists lost_pet_alerts_owner on public.lost_pet_alerts(owner_id, created_at desc);
create index if not exists lost_pet_alerts_area on public.lost_pet_alerts using gist(area)
  where status = 'active' and hidden_at is null;

create table if not exists public.lost_pet_sightings(
  id uuid primary key default gen_random_uuid(),
  alert_id uuid not null references public.lost_pet_alerts(id) on delete cascade,
  reporter uuid not null references public.profiles(id) on delete cascade,
  note text not null check (char_length(btrim(note)) between 1 and 300
                            and note !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]'),
  area extensions.geography(Point, 4326),
  contact_phone text check (contact_phone is null or contact_phone ~ '^\+?[0-9]{8,15}$'),
  seen_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index if not exists lost_pet_sightings_alert on public.lost_pet_sightings(alert_id, created_at desc);

create table if not exists public.lost_pet_reports(
  alert_id uuid not null references public.lost_pet_alerts(id) on delete cascade,
  reporter uuid not null references public.profiles(id) on delete cascade,
  category text not null check (category in ('fake', 'not_pet', 'spam', 'other')),
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now(),
  primary key (alert_id, reporter)
);

alter table public.lost_pet_alerts enable row level security;
alter table public.lost_pet_sightings enable row level security;
alter table public.lost_pet_reports enable row level security;
revoke all on public.lost_pet_alerts, public.lost_pet_sightings, public.lost_pet_reports
  from anon, authenticated;

------------------------------------------------------------------------------
-- 2. Helpers
------------------------------------------------------------------------------
-- Phone/WhatsApp number as digits with optional leading +; '' → null.
-- Indonesian 08xx numbers are kept as typed (the app builds the wa.me link).
create or replace function private.clean_phone(p text) returns text
language plpgsql immutable set search_path = '' as $$
declare d text;
begin
  if p is null or btrim(p) = '' then return null; end if;
  d := regexp_replace(btrim(p), '[\s\-().]', '', 'g');
  if d !~ '^\+?[0-9]{8,15}$' then
    raise exception 'Invalid phone number / Nomor telepon tidak valid';
  end if;
  return d;
end $$;

-- Active and visible to others (not hidden, not expired).
create or replace function private.lost_live(a public.lost_pet_alerts) returns boolean
language sql stable set search_path = '' as $$
  select a.status = 'active' and a.hidden_at is null and a.expires_at > now()
$$;

-- May viewer open announcement a? Owner always; others: live and not blocked.
-- (The id is only handed out by lost_pets_near, which applies the distance rule.)
create or replace function private.can_see_lost(viewer uuid, alert uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select viewer is not null and exists (
    select 1 from public.lost_pet_alerts a
     where a.id = alert
       and (a.owner_id = viewer
            or (private.lost_live(a) and not private.are_blocked(viewer, a.owner_id))))
$$;

-- Deletes resolved/expired announcements past the keep period.
create or replace function private.purge_lost() returns void
language sql security definer set search_path = '' as $$
  delete from public.lost_pet_alerts a
   where (a.status <> 'active' and a.resolved_at < now() - make_interval(days => private.setting('lost_keep_days')::int))
      or (a.status = 'active' and a.expires_at < now() - make_interval(days => private.setting('lost_keep_days')::int));
$$;

------------------------------------------------------------------------------
-- 3. Bucket and storage policies (photo under <owner_id>/l/...)
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('lost-pets', 'lost-pets', false, 3145728, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.can_read_lost_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and auth.uid() is not null
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (select 1 from public.lost_pet_alerts a
                      where a.photo_path = p_name and private.can_see_lost(auth.uid(), a.id)))
$$;

-- Storage INSERT check (same idea as 015 for pet-posts): own folder <uid>/l/,
-- few unattached files, limited uploads per hour.
create or replace function private.can_upload_lost_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); pending int; recent int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text
     or (storage.foldername(p_name))[2] is distinct from 'l' then
    return false;
  end if;
  select count(*) into pending
    from storage.objects o
   where o.bucket_id = 'lost-pets' and (storage.foldername(o.name))[1] = u::text
     and not exists (select 1 from public.lost_pet_alerts a where a.photo_path = o.name);
  if pending >= private.setting('lost_pending_max') then return false; end if;
  select count(*) into recent
    from storage.objects o
   where o.bucket_id = 'lost-pets' and (storage.foldername(o.name))[1] = u::text
     and o.created_at > now() - interval '1 hour';
  return recent < private.setting('lost_uploads_per_hour');
end $$;

create or replace function public.can_upload_lost_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.can_upload_lost_media(p_name)
$$;

drop policy if exists lost_pets_read on storage.objects;
drop policy if exists lost_pets_insert on storage.objects;
drop policy if exists lost_pets_delete on storage.objects;
create policy lost_pets_read on storage.objects for select to authenticated
  using (bucket_id = 'lost-pets' and public.can_read_lost_media(name));
create policy lost_pets_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'lost-pets' and public.can_upload_lost_media(name));
create policy lost_pets_delete on storage.objects for delete to authenticated
  using (bucket_id = 'lost-pets' and (storage.foldername(name))[1] = auth.uid()::text);

------------------------------------------------------------------------------
-- 4. Owner actions
------------------------------------------------------------------------------
create or replace function public.create_lost_pet_alert(
  pet uuid, lat double precision, lng double precision, area_text text,
  last_seen_at timestamptz, description text default null,
  contact_phone text default null, photo_path text default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  t text := btrim(area_text); d text := nullif(btrim(description), '');
  ph text := private.clean_phone(contact_phone);
  sz bigint; mime text; new_id uuid;
begin
  if not exists (select 1 from public.pets x where x.id = pet and x.owner_id = u) then
    raise exception 'Choose one of your pets / Pilih salah satu hewan peliharaan Anda';
  end if;
  if lat is null or lng is null or not (lat between -90 and 90 and lng between -180 and 180) then
    raise exception 'Choose where the pet was last seen / Pilih lokasi terakhir terlihat';
  end if;
  if t is null or char_length(t) not between 3 and 120 then
    raise exception 'Describe the area (3-120 characters) / Tulis nama area (3-120 karakter)';
  end if;
  if last_seen_at is null or last_seen_at > now() + interval '1 hour' or last_seen_at < now() - interval '30 days' then
    raise exception 'Last-seen time must be within the last 30 days / Waktu terakhir terlihat harus dalam 30 hari terakhir';
  end if;
  if d is not null and char_length(d) > 500 then
    raise exception 'Description max 500 characters / Keterangan maksimal 500 karakter';
  end if;
  if exists (select 1 from public.lost_pet_alerts a where a.pet_id = pet and a.status = 'active' and a.expires_at > now()) then
    raise exception 'This pet already has an active announcement / Hewan ini sudah punya pengumuman aktif';
  end if;
  if (select count(*) from public.lost_pet_alerts a
       where a.owner_id = u and a.status = 'active' and a.expires_at > now()) >= private.setting('lost_max_active') then
    raise exception 'Too many active announcements / Terlalu banyak pengumuman aktif';
  end if;
  if photo_path is not null then
    if photo_path not like u::text || '/l/%' then raise exception 'Invalid file / Berkas tidak valid'; end if;
    select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
           lower(coalesce(o.metadata ->> 'mimetype', ''))
      into sz, mime
      from storage.objects o where o.bucket_id = 'lost-pets' and o.name = photo_path;
    if sz is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
    if mime <> 'image/jpeg' or sz > private.setting('lost_photo_max_bytes') then
      raise exception 'Photo must be JPEG up to 3 MB / Foto harus JPEG maks. 3 MB';
    end if;
    if exists (select 1 from public.lost_pet_alerts a where a.photo_path = create_lost_pet_alert.photo_path) then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
  end if;
  perform private.consume('lost_alert', private.setting('lost_max_per_day'), interval '1 day');
  perform private.purge_lost();
  insert into public.lost_pet_alerts(owner_id, pet_id, photo_path, area, area_text, last_seen_at,
                                     description, contact_phone, expires_at)
  values (u, pet, photo_path,
          private.point(private.snap(lat, 0.002, 90), private.snap(lng, 0.002, 180)),
          t, least(last_seen_at, now()), d, ph,
          now() + make_interval(days => private.setting('lost_active_days')::int))
  returning id into new_id;
  return new_id;
end $$;

-- Owner edits the texts and contact (area and time stay as announced).
create or replace function public.update_lost_pet_alert(alert uuid, area_text text, description text,
                                                        contact_phone text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); t text := btrim(area_text); d text := nullif(btrim(description), '');
        ph text := private.clean_phone(contact_phone);
begin
  if t is null or char_length(t) not between 3 and 120 then
    raise exception 'Describe the area (3-120 characters) / Tulis nama area (3-120 karakter)';
  end if;
  if d is not null and char_length(d) > 500 then
    raise exception 'Description max 500 characters / Keterangan maksimal 500 karakter';
  end if;
  update public.lost_pet_alerts a set area_text = t, description = d, contact_phone = ph
   where a.id = alert and a.owner_id = u;
  if not found then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
end $$;

-- 'found' = pet is home; 'closed' = withdrawn. Hidden from others at once.
create or replace function public.resolve_lost_pet_alert(alert uuid, outcome text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if outcome not in ('found', 'closed') then raise exception 'Invalid choice / Pilihan tidak valid'; end if;
  update public.lost_pet_alerts a set status = outcome, resolved_at = now()
   where a.id = alert and a.owner_id = u and a.status = 'active';
  if not found then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
end $$;

-- Another lost_active_days from now (also revives an expired announcement).
create or replace function public.extend_lost_pet_alert(alert uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.lost_pet_alerts a
     set expires_at = now() + make_interval(days => private.setting('lost_active_days')::int)
   where a.id = alert and a.owner_id = u and a.status = 'active';
  if not found then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
end $$;

-- Deletes the announcement and its sightings; returns the photo path for
-- the app to remove from storage (leftovers: my_orphan_lost_media).
create or replace function public.delete_lost_pet_alert(alert uuid) returns setof text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); p text; n int;
begin
  delete from public.lost_pet_alerts a where a.id = alert and a.owner_id = u returning a.photo_path into p;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
  if p is not null then return next p; end if;
end $$;

create or replace function public.my_orphan_lost_media() returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name
    from storage.objects o
   where o.bucket_id = 'lost-pets'
     and (storage.foldername(o.name))[1] = auth.uid()::text
     and o.created_at < now() - interval '1 hour'
     and not exists (select 1 from public.lost_pet_alerts a where a.photo_path = o.name)
   order by o.created_at
   limit 50
$$;

create or replace view private.lost_pets_orphans as
  select o.name, o.created_at
    from storage.objects o
   where o.bucket_id = 'lost-pets'
     and o.created_at < now() - interval '1 day'
     and not exists (select 1 from public.lost_pet_alerts a where a.photo_path = o.name);

------------------------------------------------------------------------------
-- 5. Reading
------------------------------------------------------------------------------
drop function if exists public.lost_pets_near(double precision, double precision);
drop function if exists public.lost_pet_alert(uuid);

-- Rows as the viewer sees them. distance_km is from the (snapped) search
-- point, rounded UP to 0.5 km; null when there is no search point.
create or replace function private.lost_rows(viewer uuid, ids uuid[], origin extensions.geography)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language sql stable security definer set search_path = '' as $$
  select a.id, a.owner_id, o.display_name, a.pet_id, x.name, x.species, x.breed, a.photo_path,
         extensions.st_y(a.area::extensions.geometry), extensions.st_x(a.area::extensions.geometry),
         a.area_text, a.last_seen_at, a.description, a.contact_phone, a.status, a.expires_at, a.created_at,
         case when origin is null then null
              else greatest(0.5, ceil(extensions.st_distance(origin, a.area) / 500.0) * 0.5) end,
         a.owner_id = viewer,
         coalesce(private.connection_status(viewer, a.owner_id) = 'accepted', false),
         case when a.owner_id = viewer
              then (select count(*) from public.lost_pet_sightings s where s.alert_id = a.id) else 0 end,
         a.hidden_at is not null
    from public.lost_pet_alerts a
    join public.profiles o on o.id = a.owner_id
    join public.pets x on x.id = a.pet_id
   where a.id = any(ids)
   order by (a.owner_id = viewer) desc, (a.status = 'active') desc, a.last_seen_at desc, a.id
$$;

-- Own announcements (last lost_keep_days), friends' live ones at any
-- distance and live ones within lost_radius_km of the search point. The
-- point is the device location (lat/lng, snapped to ~1.1 km, not stored) or,
-- when null, the caller's shared map area; without either only own and
-- friends' announcements are returned.
create or replace function public.lost_pets_near(lat double precision default null, lng double precision default null)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  origin extensions.geography;
  r double precision := private.setting('lost_radius_km') * 1000;
begin
  if (lat is null) <> (lng is null) or (lat is not null and not (lat between -90 and 90 and lng between -180 and 180)) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  perform private.consume('lost_search', private.setting('max_lost_search_per_hour'), interval '1 hour');
  perform private.purge_lost();
  origin := case when lat is not null
                 then private.point(private.snap(lat, 0.01, 90), private.snap(lng, 0.01, 180))
                 else private.my_position(u) end;
  return query
  select * from private.lost_rows(u, array(
    select a.id from public.lost_pet_alerts a
     where a.owner_id = u
        or (private.lost_live(a)
            and not private.are_blocked(u, a.owner_id)
            and (private.connection_status(u, a.owner_id) = 'accepted'
                 or (origin is not null and extensions.st_dwithin(origin, a.area, r))))
     order by (a.owner_id = u) desc, a.last_seen_at desc
     limit 60), origin);
end $$;

create or replace function public.lost_pet_alert(alert uuid)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_lost(u, alert) then
    raise exception 'Announcement not found / Pengumuman tidak ditemukan';
  end if;
  return query select * from private.lost_rows(u, array[alert], private.my_position(u));
end $$;

------------------------------------------------------------------------------
-- 6. Sightings and reports
------------------------------------------------------------------------------
create or replace function public.add_lost_pet_sighting(
  alert uuid, note text, lat double precision default null, lng double precision default null,
  contact_phone text default null, seen_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); n text := btrim(note); ph text := private.clean_phone(contact_phone);
        owner uuid; new_id uuid;
begin
  if not private.can_see_lost(u, alert) then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
  select a.owner_id into owner from public.lost_pet_alerts a where a.id = alert;
  if owner = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if not exists (select 1 from public.lost_pet_alerts a where a.id = alert and private.lost_live(a)) then
    raise exception 'Announcement is closed / Pengumuman sudah ditutup';
  end if;
  if n is null or char_length(n) not between 1 and 300 then
    raise exception 'Note 1-300 characters / Catatan 1-300 karakter';
  end if;
  if (lat is null) <> (lng is null) or (lat is not null and not (lat between -90 and 90 and lng between -180 and 180)) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  if seen_at is not null and (seen_at > now() + interval '1 hour' or seen_at < now() - interval '30 days') then
    raise exception 'Invalid time / Waktu tidak valid';
  end if;
  perform private.consume('lost_sighting', private.setting('max_sightings_per_hour'), interval '1 hour');
  insert into public.lost_pet_sightings(alert_id, reporter, note, area, contact_phone, seen_at)
  values (alert, u, n,
          case when lat is not null then private.point(private.snap(lat, 0.001, 90), private.snap(lng, 0.001, 180)) end,
          ph, least(coalesce(seen_at, now()), now()))
  returning id into new_id;
  return new_id;
end $$;

-- Owner only: every sighting of their announcement, newest first.
create or replace function public.lost_pet_sightings(alert uuid)
returns table(id uuid, reporter_id uuid, reporter_name text, note text, lat double precision,
              lng double precision, contact_phone text, seen_at timestamptz, created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.lost_pet_alerts a where a.id = alert and a.owner_id = u) then
    raise exception 'Announcement not found / Pengumuman tidak ditemukan';
  end if;
  return query
  select s.id, s.reporter, o.display_name, s.note,
         extensions.st_y(s.area::extensions.geometry), extensions.st_x(s.area::extensions.geometry),
         s.contact_phone, s.seen_at, s.created_at
    from public.lost_pet_sightings s
    join public.profiles o on o.id = s.reporter
   where s.alert_id = alert and not private.are_blocked(u, s.reporter)
   order by s.created_at desc
   limit 200;
end $$;

create or replace function public.report_lost_pet_alert(alert uuid, category text, note text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; n int;
begin
  if not private.can_see_lost(u, alert) then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
  select a.owner_id into owner from public.lost_pet_alerts a where a.id = alert;
  if owner = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if category not in ('fake', 'not_pet', 'spam', 'other') then raise exception 'Choose a reason / Pilih alasan'; end if;
  if note is not null and char_length(note) > 500 then raise exception 'Note max 500 characters / Catatan maks. 500 karakter'; end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  insert into public.lost_pet_reports(alert_id, reporter, category, note)
  values (alert, u, category, nullif(btrim(note), ''))
  on conflict (alert_id, reporter) do update set category = excluded.category, note = excluded.note, created_at = now();
  insert into public.reports(reporter, target, reason)
  values (u, owner, '[lost pet ' || alert::text || '] ' || category || coalesce(': ' || nullif(btrim(note), ''), ''));
  select count(*) into n from public.lost_pet_reports r
   where r.alert_id = alert and private.trusted_reporter(r.reporter);
  if n >= private.setting('lost_hide_report_count') then
    update public.lost_pet_alerts a set hidden_at = coalesce(a.hidden_at, now()), hidden_reason = 'reports'
     where a.id = alert;
  end if;
end $$;

-- Admin review queue (Dashboard > SQL Editor):
--   select * from private.lost_pets_review;
--   restore: update public.lost_pet_alerts set hidden_at = null, hidden_reason = null where id = '...';
--   remove:  delete from public.lost_pet_alerts where id = '...';
create or replace view private.lost_pets_review as
  select a.id, a.owner_id, o.display_name, a.area_text, a.status, a.photo_path, a.description,
         a.hidden_at, count(r.*) as reports,
         count(r.*) filter (where private.trusted_reporter(r.reporter)) as trusted_reports, string_agg(distinct r.category, ', ') as categories,
         max(r.created_at) as last_report
    from public.lost_pet_alerts a
    join public.profiles o on o.id = a.owner_id
    left join public.lost_pet_reports r on r.alert_id = a.id
   group by a.id, o.display_name
  having count(r.*) > 0 or a.hidden_at is not null
   order by max(r.created_at) desc nulls last;

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_read_lost_media(text),
  public.can_upload_lost_media(text),
  public.create_lost_pet_alert(uuid, double precision, double precision, text, timestamptz, text, text, text),
  public.update_lost_pet_alert(uuid, text, text, text),
  public.resolve_lost_pet_alert(uuid, text),
  public.extend_lost_pet_alert(uuid),
  public.delete_lost_pet_alert(uuid),
  public.my_orphan_lost_media(),
  public.lost_pets_near(double precision, double precision),
  public.lost_pet_alert(uuid),
  public.add_lost_pet_sighting(uuid, text, double precision, double precision, text, timestamptz),
  public.lost_pet_sightings(uuid),
  public.report_lost_pet_alert(uuid, text, text)
from public, anon;
grant execute on function
  public.can_read_lost_media(text),
  public.can_upload_lost_media(text),
  public.create_lost_pet_alert(uuid, double precision, double precision, text, timestamptz, text, text, text),
  public.update_lost_pet_alert(uuid, text, text, text),
  public.resolve_lost_pet_alert(uuid, text),
  public.extend_lost_pet_alert(uuid),
  public.delete_lost_pet_alert(uuid),
  public.my_orphan_lost_media(),
  public.lost_pets_near(double precision, double precision),
  public.lost_pet_alert(uuid),
  public.add_lost_pet_sighting(uuid, text, double precision, double precision, text, timestamptz),
  public.lost_pet_sightings(uuid),
  public.report_lost_pet_alert(uuid, text, text)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

-- Kata kasar (017): when 017 already ran before this file, install its
-- triggers here too (017 installs them itself when 016 ran first).
do $kk$ begin
  if to_regprocedure('private.tolak_kata_kasar()') is not null then
    execute 'drop trigger if exists tolak_kata_kasar on public.lost_pet_alerts';
    execute $t$create trigger tolak_kata_kasar before insert or update on public.lost_pet_alerts for each row execute function private.tolak_kata_kasar('area_text:teks', 'description:teks')$t$;
    execute 'drop trigger if exists tolak_kata_kasar on public.lost_pet_sightings';
    execute $t$create trigger tolak_kata_kasar before insert or update on public.lost_pet_sightings for each row execute function private.tolak_kata_kasar('note:teks')$t$;
  end if;
end $kk$;

commit;

-- ===== supabase/migrations/017_kata_kasar.sql =====
-- 0.6.4-dev (migration 017_kata_kasar.sql): tolak kata kasar / offensive words.
-- Nama (profil, hewan, komunitas, usaha, promo) dan teks publik (bio, postingan,
-- caption, komentar, deskripsi) yang mengandung kata kasar ditolak di server,
-- termasuk variasi leetspeak (anj1ng, a5u, k0nt0l), huruf berulang (bangsaaat)
-- dan tanda baca/spasi di antara huruf (k.o.n.t.o.l, k o n t o l).
-- Pola dibuat oleh tool/kata_kasar/generate.py dari tool/kata_kasar/daftar.json
-- (versi 2026-12-12.1); untuk menambah kata: edit daftar.json, jalankan generator,
-- lalu buat migration baru yang mengganti fungsi ini.
-- Kata hewan (anjing, babi, monyet, kirik) TIDAK diblok di Kumpaw karena wajar di
-- app hewan; hanya frasa hinaan seperti "dasar anjing" yang diblok.
-- Pesan langsung (DM), alasan laporan, dan catatan booking sengaja tidak difilter
-- (percakapan pribadi; laporan perlu mengutip kata kasar).
-- Data lama tidak diubah. Baris lama hanya diperiksa ketika kolomnya diubah.
begin;

create or replace function public.mengandung_kata_kasar(t text, mode text default 'teks')
returns boolean language sql immutable parallel safe set search_path = '' as $kk$
  -- mode 'nama' dan 'teks' memakai pola yang sama di Kumpaw (lihat catatan di atas).
  select coalesce(lower(t) ~ '(k+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[l1|]+|(^|[^a-z])k[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[l1|]([^a-z]|$)|n+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[t7]+|(^|[^a-z])n[^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[t7]([^a-z]|$)|n+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?d+|(^|[^a-z])n[^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}d([^a-z]|$)|n+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?w+[^a-z0-9 ]?[e3]+|(^|[^a-z])n[^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}w[^a-z0-9]{1,3}[e3]([^a-z]|$)|[e3]+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[t7]+|(^|[^a-z])[e3][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[t7]([^a-z]|$)|[e3]+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?d+|(^|[^a-z])[e3][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}d([^a-z]|$)|m+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?m+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?k+|(^|[^a-z])m[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}k([^a-z]|$)|j+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?m+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?[t7]+|(^|[^a-z])j[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}[t7]([^a-z]|$)|j+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?m+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?d+|(^|[^a-z])j[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}d([^a-z]|$)|p+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?p+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?k+|(^|[^a-z])p[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}p[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}k([^a-z]|$)|p+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?m+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?k+|(^|[^a-z])p[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}k[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}k([^a-z]|$)|p+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?m+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[i1!|]+|(^|[^a-z])p[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}k[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[i1!|]([^a-z]|$)|c+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?m+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[i1!|]+|(^|[^a-z])c[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}k[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[i1!|]([^a-z]|$)|k+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?m+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?k+|(^|[^a-z])k[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}k([^a-z]|$)|[b8]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[t7]+|(^|[^a-z])[b8][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[t7]([^a-z]|$)|[b8]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?j+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+|(^|[^a-z])[b8][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}j[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n([^a-z]|$)|k+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?p+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?r+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[t7]+|(^|[^a-z])k[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}p[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}r[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[t7]([^a-z]|$)|k+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?m+[^a-z0-9 ]?p+[^a-z0-9 ]?r+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[t7]+|(^|[^a-z])k[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}m[^a-z0-9]{1,3}p[^a-z0-9]{1,3}r[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[t7]([^a-z]|$)|j+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?c+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?k+|(^|[^a-z])j[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}c[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}k([^a-z]|$)|j+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?c+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+|(^|[^a-z])j[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}c[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}k([^a-z]|$)|d+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?c+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?k+|(^|[^a-z])d[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}c[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}k([^a-z]|$)|d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?c+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?k+|(^|[^a-z])d[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}c[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}k([^a-z]|$)|d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?c+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+|(^|[^a-z])d[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}c[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}k([^a-z]|$)|[g9]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?k+|(^|[^a-z])[g9][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}k([^a-z]|$)|[g9]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[g9]+|(^|[^a-z])[g9][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[g9]([^a-z]|$)|[t7]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[l1|]+|(^|[^a-z])[t7][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[l1|]([^a-z]|$)|[l1|]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[e3]+|(^|[^a-z])[l1|][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[e3]([^a-z]|$)|p+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?c+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?r+|(^|[^a-z])p[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}c[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}r([^a-z]|$)|[s5$]+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?n+[^a-z0-9 ]?d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[l1|]+|(^|[^a-z])[s5$][^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}n[^a-z0-9]{1,3}d[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[l1|]([^a-z]|$)|[b8]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?n+[^a-z0-9 ]?c+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+|(^|[^a-z])[b8][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}n[^a-z0-9]{1,3}c[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[g9]([^a-z]|$)|[t7]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?k+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[t7]+|(^|[^a-z])[t7][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}k[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[t7]([^a-z]|$)|[b8]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?k+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?p+|(^|[^a-z])[b8][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}k[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}p([^a-z]|$)|j+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?y+|(^|[^a-z])j[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}y([^a-z]|$)|c+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?m+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?k+|(^|[^a-z])c[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}k([^a-z]|$)|[t7]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[o0]+|(^|[^a-z])[t7][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}[o0]([^a-z]|$)|f+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?c+[^a-z0-9 ]?k+|(^|[^a-z])f[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}c[^a-z0-9]{1,3}k([^a-z]|$)|[b8]+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?c+[^a-z0-9 ]?h+|(^|[^a-z])[b8][^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}c[^a-z0-9]{1,3}h([^a-z]|$)|[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?h+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[e3]+|(^|[^a-z])[a4@][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}h[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[e3]([^a-z]|$)|[b8]+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?h+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[t7]+|(^|[^a-z])[b8][^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}h[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[t7]([^a-z]|$)|[b8]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?r+[^a-z0-9 ]?d+|(^|[^a-z])[b8][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}r[^a-z0-9]{1,3}d([^a-z]|$)|n+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?r+|(^|[^a-z])n[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}r([^a-z]|$)|n+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[a4@]+|(^|[^a-z])n[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[a4@]([^a-z]|$)|f+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[t7]+|(^|[^a-z])f[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[t7]([^a-z]|$)|w+[^a-z0-9 ]?h+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?r+[^a-z0-9 ]?[e3]+|(^|[^a-z])w[^a-z0-9]{1,3}h[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}r[^a-z0-9]{1,3}[e3]([^a-z]|$)|[s5$]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?[t7]+|(^|[^a-z])[s5$][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}[t7]([^a-z]|$)|p+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?r+[^a-z0-9 ]?n+|(^|[^a-z])p[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}r[^a-z0-9]{1,3}n([^a-z]|$)|[s5$]+[^a-z0-9 ]?h+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?h+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?d+|(^|[^a-z])[s5$][^a-z0-9]{1,3}h[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}h[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}d([^a-z]|$)|d+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?c+[^a-z0-9 ]?k+[^a-z0-9 ]?h+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?d+|(^|[^a-z])d[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}c[^a-z0-9]{1,3}k[^a-z0-9]{1,3}h[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}d([^a-z]|$)|d+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?m+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+|(^|[^a-z])d[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[s5$]([^a-z]|$)|j+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?c+[^a-z0-9 ]?k+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+|(^|[^a-z])j[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}c[^a-z0-9]{1,3}k[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[s5$]([^a-z]|$)|d+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?c+[^a-z0-9 ]?h+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[g9]+|(^|[^a-z])d[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}c[^a-z0-9]{1,3}h[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[g9]([^a-z]|$)|w+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?k+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?r+|(^|[^a-z])w[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}k[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}r([^a-z]|$)|[b8]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?c+[^a-z0-9 ]?k+[^a-z0-9 ]?[s5$]+|(^|[^a-z])[b8][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}c[^a-z0-9]{1,3}k[^a-z0-9]{1,3}[s5$]([^a-z]|$)|(^|[^a-z])k+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[l1|]+([^a-z]|$)|(^|[^a-z])k[^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[l1|]([^a-z]|$)|(^|[^a-z])k+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[l1|]+([^a-z]|$)|(^|[^a-z])k[^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[l1|]([^a-z]|$)|(^|[^a-z])m+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])[a4@]+[^a-z0-9 ]?j+[^a-z0-9 ]?[g9]+([^a-z]|$)|(^|[^a-z])[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?j+[^a-z0-9 ]?[g9]+([^a-z]|$)|(^|[^a-z])[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}j[^a-z0-9]{1,3}[g9]([^a-z]|$)|(^|[^a-z])[b8]+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])[b8][^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])[b8]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])[b8][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])[g9]+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])[g9][^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}k([^a-z]|$)|(^|[^a-z])[g9]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])[g9][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}k([^a-z]|$)|(^|[^a-z])[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[uv]+([^a-z]|$)|(^|[^a-z])[t7]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[i1!|]+([^a-z]|$)|(^|[^a-z])[t7]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])[t7][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}k([^a-z]|$)|(^|[^a-z])c+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])p+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+[^a-z0-9 ]?[i1!|]+([^a-z]|$)|(^|[^a-z])p[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}k[^a-z0-9]{1,3}[i1!|]([^a-z]|$)|(^|[^a-z])c+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+[^a-z0-9 ]?[i1!|]+([^a-z]|$)|(^|[^a-z])c[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}k[^a-z0-9]{1,3}[i1!|]([^a-z]|$)|(^|[^a-z])p+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?r+([^a-z]|$)|(^|[^a-z])p[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}r([^a-z]|$)|(^|[^a-z])p+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?r+([^a-z]|$)|(^|[^a-z])p[^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}r([^a-z]|$)|(^|[^a-z])[t7]+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])[t7][^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])[i1!|]+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[l1|]+([^a-z]|$)|(^|[^a-z])[i1!|][^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[l1|]([^a-z]|$)|(^|[^a-z])[t7]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?m+[^a-z0-9 ]?p+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])[t7][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}m[^a-z0-9]{1,3}p[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}k([^a-z]|$)|(^|[^a-z])[b8]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[o0]+([^a-z]|$)|(^|[^a-z])[b8][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[o0]([^a-z]|$)|(^|[^a-z])[i1!|]+[^a-z0-9 ]?d+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])[i1!|][^a-z0-9]{1,3}d[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])d+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[uv]+([^a-z]|$)|(^|[^a-z])d[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[uv]([^a-z]|$)|(^|[^a-z])k+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?n+[^a-z0-9 ]?y+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])k[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}n[^a-z0-9]{1,3}y[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}k([^a-z]|$)|(^|[^a-z])[b8]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])[b8][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}d[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])j+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?m+[^a-z0-9 ]?p+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])j[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}m[^a-z0-9]{1,3}p[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])d+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?m+[^a-z0-9 ]?p+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])d[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}m[^a-z0-9]{1,3}p[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?m+[^a-z0-9 ]?p+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])d[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}m[^a-z0-9]{1,3}p[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])[g9]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?h+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[l1|]+([^a-z]|$)|(^|[^a-z])[g9][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}h[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[l1|]([^a-z]|$)|(^|[^a-z])n+[^a-z0-9 ]?d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?m+[^a-z0-9 ]?[uv]+([^a-z]|$)|(^|[^a-z])n[^a-z0-9]{1,3}d[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}m[^a-z0-9]{1,3}[uv]([^a-z]|$)|(^|[^a-z])k+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?h+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?d+([^a-z]|$)|(^|[^a-z])k[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}h[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}d([^a-z]|$)|(^|[^a-z])[b8]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?[g9]+([^a-z]|$)|(^|[^a-z])[b8][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}[g9]([^a-z]|$)|(^|[^a-z])[s5$]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?m+[^a-z0-9 ]?p+[^a-z0-9 ]?r+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])[s5$][^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}m[^a-z0-9]{1,3}p[^a-z0-9]{1,3}r[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])p+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])p[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}k([^a-z]|$)|(^|[^a-z])k+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?m+[^a-z0-9 ]?p+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+([^a-z]|$)|(^|[^a-z])k[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}m[^a-z0-9]{1,3}p[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[g9]([^a-z]|$)|(^|[^a-z])c+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[i1!|]+([^a-z]|$)|(^|[^a-z])c[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[b8][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[i1!|]([^a-z]|$)|(^|[^a-z])[t7]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[o0]+([^a-z]|$)|(^|[^a-z])[t7][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}[o0]([^a-z]|$)|(^|[^a-z])[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?y+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+([^a-z]|$)|(^|[^a-z])[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}y[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[g9]([^a-z]|$)|(^|[^a-z])p+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?r+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])p[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}r[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}k([^a-z]|$)|(^|[^a-z])p+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?c+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?n+([^a-z]|$)|(^|[^a-z])p[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}c[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}n([^a-z]|$)|(^|[^a-z])[g9]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?r+[^a-z0-9 ]?m+[^a-z0-9 ]?[o0]+([^a-z]|$)|(^|[^a-z])[g9][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}r[^a-z0-9]{1,3}m[^a-z0-9]{1,3}[o0]([^a-z]|$)|(^|[^a-z])[s5$]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[e3]+([^a-z]|$)|(^|[^a-z])[s5$][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[e3]([^a-z]|$)|(^|[^a-z])[s5$]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?n+([^a-z]|$)|(^|[^a-z])[s5$][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}n([^a-z]|$)|(^|[^a-z])c+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?[i1!|]+([^a-z]|$)|(^|[^a-z])c[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}[l1|][^a-z0-9]{1,3}[i1!|]([^a-z]|$)|(^|[^a-z])[b8]+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?[g9]+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[l1|]+([^a-z]|$)|(^|[^a-z])[b8][^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}[g9][^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[l1|]([^a-z]|$)|(^|[^a-z])f+[^a-z0-9 ]?c+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])f+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])[s5$]+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?f+[^a-z0-9 ]?[uv]+([^a-z]|$)|(^|[^a-z])[s5$][^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}f[^a-z0-9]{1,3}[uv]([^a-z]|$)|(^|[^a-z])k+[^a-z0-9 ]?y+[^a-z0-9 ]?[s5$]+([^a-z]|$)|(^|[^a-z])[s5$]+[^a-z0-9 ]?h+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])[s5$][^a-z0-9]{1,3}h[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])d+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?c+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])d[^a-z0-9]{1,3}[i1!|][^a-z0-9]{1,3}c[^a-z0-9]{1,3}k([^a-z]|$)|(^|[^a-z])c+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?c+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])c[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}c[^a-z0-9]{1,3}k([^a-z]|$)|(^|[^a-z])c+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?n+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])c[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}n[^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])p+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?y+([^a-z]|$)|(^|[^a-z])p[^a-z0-9]{1,3}[uv][^a-z0-9]{1,3}[s5$][^a-z0-9]{1,3}y([^a-z]|$)|(^|[^a-z])[t7]+[^a-z0-9 ]?w+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])[t7][^a-z0-9]{1,3}w[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}[t7]([^a-z]|$)|(^|[^a-z])r+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?p+[^a-z0-9 ]?[e3]+([^a-z]|$)|(^|[^a-z])r[^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}p[^a-z0-9]{1,3}[e3]([^a-z]|$)|(^|[^a-z])r+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?r+[^a-z0-9 ]?d+([^a-z]|$)|(^|[^a-z])r[^a-z0-9]{1,3}[e3][^a-z0-9]{1,3}[t7][^a-z0-9]{1,3}[a4@][^a-z0-9]{1,3}r[^a-z0-9]{1,3}d([^a-z]|$)|(^|[^a-z])m+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?r+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?n+([^a-z]|$)|(^|[^a-z])m[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}r[^a-z0-9]{1,3}[o0][^a-z0-9]{1,3}n([^a-z]|$)|(^|[^a-z])d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?r+[^a-z0-9]+[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?j+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?n+[^a-z0-9 ]?[g9]+([^a-z]|$)|(^|[^a-z])d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?r+[^a-z0-9]+[b8]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[b8]+[^a-z0-9 ]?[i1!|]+([^a-z]|$)|(^|[^a-z])d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?r+[^a-z0-9]+m+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?n+[^a-z0-9 ]?y+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[t7]+([^a-z]|$)|(^|[^a-z])d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?r+[^a-z0-9]+[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[uv]+([^a-z]|$)|(^|[^a-z])d+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?r+[^a-z0-9]+k+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?n+[^a-z0-9 ]?y+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?k+([^a-z]|$)|(^|[^a-z])[a4@]+[^a-z0-9 ]?n+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?k+[^a-z0-9]+h+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?r+[^a-z0-9 ]?[a4@]+[^a-z0-9 ]?m+([^a-z]|$)|(^|[^a-z])k+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[l1|]+[^a-z0-9]+y+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?[uv]+[^a-z0-9 ]?r+[^a-z0-9 ]?[s5$]+[^a-z0-9 ]?[e3]+[^a-z0-9 ]?[l1|]+[^a-z0-9 ]?f+([^a-z]|$)|(^|[^a-z])[s5$]+[^a-z0-9 ]?[o0]+[^a-z0-9 ]?n+[^a-z0-9]+[o0]+[^a-z0-9 ]?f+[^a-z0-9]+[a4@]+[^a-z0-9]+[b8]+[^a-z0-9 ]?[i1!|]+[^a-z0-9 ]?[t7]+[^a-z0-9 ]?c+[^a-z0-9 ]?h+([^a-z]|$))', false)
$kk$;
comment on function public.mengandung_kata_kasar(text, text) is
  'true bila teks mengandung kata kasar (daftar versi 2026-12-12.1). Dipakai trigger tolak_kata_kasar.';
grant execute on function public.mengandung_kata_kasar(text, text) to anon, authenticated, service_role;

-- Argumen trigger: 'kolom:mode'. Hanya kolom yang berubah yang diperiksa (UPDATE),
-- sehingga baris lama dengan nama bermasalah tetap bisa diubah kolom lainnya.
create or replace function private.tolak_kata_kasar() returns trigger
language plpgsql set search_path = '' as $kk$
declare
  r jsonb := to_jsonb(new);
  o jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) end;
  i int; col text; m text;
begin
  for i in 0 .. tg_nargs - 1 loop
    col := split_part(tg_argv[i], ':', 1);
    m := split_part(tg_argv[i], ':', 2);
    if (o is null or (r ->> col) is distinct from (o ->> col))
       and public.mengandung_kata_kasar(r ->> col, m) then
      if m = 'nama' then
        raise exception 'Nama mengandung kata kasar atau tidak pantas. Silakan ganti. / The name contains offensive words.'
          using errcode = 'P0001', hint = 'kata_kasar:' || tg_table_name || '.' || col;
      else
        raise exception 'Teks mengandung kata kasar atau tidak pantas. Silakan ubah. / The text contains offensive words.'
          using errcode = 'P0001', hint = 'kata_kasar:' || tg_table_name || '.' || col;
      end if;
    end if;
  end loop;
  return new;
end $kk$;
revoke all on function private.tolak_kata_kasar() from public;

drop trigger if exists tolak_kata_kasar on public.profiles;
create trigger tolak_kata_kasar before insert or update on public.profiles
  for each row execute function private.tolak_kata_kasar('display_name:nama', 'bio:teks');
drop trigger if exists tolak_kata_kasar on public.pets;
create trigger tolak_kata_kasar before insert or update on public.pets
  for each row execute function private.tolak_kata_kasar('name:nama', 'breed:nama', 'registered_name:nama', 'sire_name:nama', 'dam_name:nama', 'bio:teks', 'color_markings:teks', 'temperament:teks', 'titles:teks');
drop trigger if exists tolak_kata_kasar on public.communities;
create trigger tolak_kata_kasar before insert or update on public.communities
  for each row execute function private.tolak_kata_kasar('name:nama', 'description:teks');
drop trigger if exists tolak_kata_kasar on public.merchants;
create trigger tolak_kata_kasar before insert or update on public.merchants
  for each row execute function private.tolak_kata_kasar('name:nama', 'description:teks');
drop trigger if exists tolak_kata_kasar on public.merchant_applications;
create trigger tolak_kata_kasar before insert or update on public.merchant_applications
  for each row execute function private.tolak_kata_kasar('business_name:nama', 'description:teks');
drop trigger if exists tolak_kata_kasar on public.merchant_promos;
create trigger tolak_kata_kasar before insert or update on public.merchant_promos
  for each row execute function private.tolak_kata_kasar('title:nama', 'body:teks');
drop trigger if exists tolak_kata_kasar on public.sponsored_campaigns;
create trigger tolak_kata_kasar before insert or update on public.sponsored_campaigns
  for each row execute function private.tolak_kata_kasar('title:nama', 'description:teks');
drop trigger if exists tolak_kata_kasar on public.posts;
create trigger tolak_kata_kasar before insert or update on public.posts
  for each row execute function private.tolak_kata_kasar('body:teks');
drop trigger if exists tolak_kata_kasar on public.community_posts;
create trigger tolak_kata_kasar before insert or update on public.community_posts
  for each row execute function private.tolak_kata_kasar('body:teks');
drop trigger if exists tolak_kata_kasar on public.pet_posts;
create trigger tolak_kata_kasar before insert or update on public.pet_posts
  for each row execute function private.tolak_kata_kasar('caption:teks');
drop trigger if exists tolak_kata_kasar on public.pet_post_comments;
create trigger tolak_kata_kasar before insert or update on public.pet_post_comments
  for each row execute function private.tolak_kata_kasar('body:teks');

-- Pet hilang (016): dipasang bila tabelnya sudah ada.
do $kk$ begin
  if to_regclass('public.lost_pet_alerts') is not null then
    execute 'drop trigger if exists tolak_kata_kasar on public.lost_pet_alerts';
    execute $t$create trigger tolak_kata_kasar before insert or update on public.lost_pet_alerts for each row execute function private.tolak_kata_kasar('area_text:teks', 'description:teks')$t$;
  end if;
  if to_regclass('public.lost_pet_sightings') is not null then
    execute 'drop trigger if exists tolak_kata_kasar on public.lost_pet_sightings';
    execute $t$create trigger tolak_kata_kasar before insert or update on public.lost_pet_sightings for each row execute function private.tolak_kata_kasar('note:teks')$t$;
  end if;
end $kk$;

commit;

-- ===== supabase/migrations/018_flash.sql =====
-- 018_flash.sql — Version 0.6.5-dev: "Flash" (quick camera photos for friends)
-- and an Instagram-style profile (filter the grid by pet or by videos).
-- Run once AFTER 001-015 and 017 (016 = lost pets may come before or after).
-- Written to be safely re-runnable.
--
-- Flash (Pak D 2026-12-13: "lebih seperti instant, tapi namanya flash"):
-- * A photo taken with the camera right now (the app opens the camera, not the
--   gallery), optional short caption (100), no editing.
-- * Sent to all accepted friends (never blocked users, never strangers).
-- * Disappears for a friend after they have opened it (a 10-minute grace so
--   the picture can finish loading), and for everyone after flash_ttl_hours
--   (24 h). Friends can react with one emoji and reply by chat.
-- * The owner keeps a private archive for flash_archive_days (7) with who saw
--   it and the reactions; then row and file are deleted. The owner can delete
--   (unsend) a Flash at any time.
-- * A friend's Flash can be muted ("Bisukan Flash").
-- * Storage: private bucket "flash", JPEG only, max 1 MB per photo. Checked in
--   the storage INSERT policy itself (unattached files, uploads per hour,
--   per-account and project budgets), like pet-posts since 015.
-- * Leftovers and expired archives are deleted by the app (own files) and by
--   the daily Edge Function cleanup-post-media (all users).
begin;

insert into private.settings(key, value, note) values
  ('flash_max_bytes',          1048576, 'Max size of one Flash photo (bytes). The app sends ~1080 px JPEG (~200-400 KB).'),
  ('flash_ttl_hours',          24,      'Hours a Flash stays visible to friends (if they have not opened it).'),
  ('flash_view_grace_minutes', 10,      'Minutes a friend can still load a Flash after opening it.'),
  ('flash_archive_days',       7,       'Days the owner keeps a Flash in their private archive before it is deleted.'),
  ('max_flash_per_day',        30,      'Flash photos per account per 24 h.'),
  ('flash_pending_max',        3,       'Files in the flash bucket per account not (yet) attached to a Flash.'),
  ('flash_uploads_per_hour',   20,      'Files uploaded to the flash bucket per account per hour.'),
  ('max_flash_storage_mb_user', 30,     'Total Flash photos per account (MB), archive included.'),
  ('max_flash_storage_mb_total', 100,   'Total of all Flash photos (MB). Free plan = 1 GB for everything.'),
  ('max_flash_reactions_per_hour', 200, 'Flash reactions per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables
------------------------------------------------------------------------------
create table if not exists public.flashes(
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  media_path text not null unique,
  size_bytes bigint not null default 0 check (size_bytes >= 0),
  caption text check (caption is null or (char_length(caption) <= 100 and caption !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  check (media_path like owner_id::text || '/f/%'),
  check (expires_at > created_at)
);
create index if not exists flashes_owner on public.flashes(owner_id, created_at desc);
create index if not exists flashes_expires on public.flashes(expires_at);

-- One row per friend who opened a Flash; reaction is optional.
create table if not exists public.flash_views(
  flash_id uuid not null references public.flashes(id) on delete cascade,
  viewer uuid not null references public.profiles(id) on delete cascade,
  viewed_at timestamptz not null default now(),
  reaction text check (reaction is null or reaction in ('love', 'haha', 'wow', 'sad', 'paw')),
  primary key (flash_id, viewer)
);
create index if not exists flash_views_viewer on public.flash_views(viewer);

-- user_id does not want to see muted's Flash.
create table if not exists public.flash_mutes(
  user_id uuid not null references public.profiles(id) on delete cascade,
  muted uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, muted),
  check (user_id <> muted)
);

alter table public.flashes enable row level security;
alter table public.flash_views enable row level security;
alter table public.flash_mutes enable row level security;
revoke all on public.flashes, public.flash_views, public.flash_mutes from anon, authenticated;

drop trigger if exists tolak_kata_kasar on public.flashes;
create trigger tolak_kata_kasar before insert or update on public.flashes
  for each row execute function private.tolak_kata_kasar('caption:teks');

------------------------------------------------------------------------------
-- 2. Helpers
------------------------------------------------------------------------------
create or replace function private.are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.connections c
                  where c.status = 'accepted'
                    and ((c.sender = a and c.receiver = b) or (c.sender = b and c.receiver = a)))
$$;

-- May viewer still see flash f (not counting the "already opened" rule)?
create or replace function private.flash_open_for(viewer uuid, owner uuid, expires timestamptz) returns boolean
language sql stable security definer set search_path = '' as $$
  select viewer is not null and viewer <> owner
     and expires > now()
     and private.are_friends(viewer, owner)
     and not private.are_blocked(viewer, owner)
$$;

create or replace function private.flash_bucket_bytes(p_owner uuid default null) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(coalesce((o.metadata ->> 'size')::bigint,
                                         (o.metadata ->> 'contentLength')::bigint, 0), 0)), 0)::bigint
    from storage.objects o
   where o.bucket_id = 'flash'
     and (p_owner is null or (storage.foldername(o.name))[1] = p_owner::text)
$$;

------------------------------------------------------------------------------
-- 3. Bucket and storage policies
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('flash', 'flash', false, 1048576, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Read: own files; a friend's Flash until it expires, and only until shortly
-- after the friend opened it.
create or replace function public.can_read_flash_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and auth.uid() is not null
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (
            select 1 from public.flashes f
             where f.media_path = p_name
               and private.flash_open_for(auth.uid(), f.owner_id, f.expires_at)
               and not exists (
                 select 1 from public.flash_views v
                  where v.flash_id = f.id and v.viewer = auth.uid()
                    and v.viewed_at < now() - make_interval(mins => private.setting('flash_view_grace_minutes')::int))))
$$;

create or replace function private.can_upload_flash_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); pending int; recent int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text
     or (storage.foldername(p_name))[2] is distinct from 'f' then
    return false;
  end if;
  select count(*) into pending
    from storage.objects o
   where o.bucket_id = 'flash' and (storage.foldername(o.name))[1] = u::text
     and not exists (select 1 from public.flashes f where f.media_path = o.name);
  if pending >= private.setting('flash_pending_max') then return false; end if;
  select count(*) into recent
    from storage.objects o
   where o.bucket_id = 'flash' and (storage.foldername(o.name))[1] = u::text
     and o.created_at > now() - interval '1 hour';
  if recent >= private.setting('flash_uploads_per_hour') then return false; end if;
  if private.flash_bucket_bytes(u) >= private.setting('max_flash_storage_mb_user') * 1048576 then return false; end if;
  if private.flash_bucket_bytes(null) >= private.setting('max_flash_storage_mb_total') * 1048576 then return false; end if;
  return true;
end $$;

create or replace function public.can_upload_flash_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.can_upload_flash_media(p_name)
$$;

drop policy if exists flash_read on storage.objects;
drop policy if exists flash_insert on storage.objects;
drop policy if exists flash_delete on storage.objects;
create policy flash_read on storage.objects for select to authenticated
  using (bucket_id = 'flash' and public.can_read_flash_media(name));
create policy flash_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'flash' and public.can_upload_flash_media(name));
create policy flash_delete on storage.objects for delete to authenticated
  using (bucket_id = 'flash' and (storage.foldername(name))[1] = auth.uid()::text);

------------------------------------------------------------------------------
-- 4. Send, delete, clean up
------------------------------------------------------------------------------
create or replace function public.create_flash(media_path text, caption text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  m_size bigint; m_mime text; new_id uuid; cap text := nullif(btrim(caption), '');
begin
  if media_path is null or media_path not like u::text || '/f/%' then
    raise exception 'Invalid file / Berkas tidak valid';
  end if;
  if exists (select 1 from public.flashes f where f.media_path = create_flash.media_path) then
    raise exception 'File already sent / Berkas sudah dikirim';
  end if;
  if cap is not null and char_length(cap) > 100 then
    raise exception 'Caption max 100 characters / Keterangan maksimal 100 karakter';
  end if;
  select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
         lower(coalesce(o.metadata ->> 'mimetype', ''))
    into m_size, m_mime
    from storage.objects o where o.bucket_id = 'flash' and o.name = create_flash.media_path;
  if m_size is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
  if m_mime <> 'image/jpeg' then raise exception 'Photo must be JPEG / Foto harus JPEG'; end if;
  if m_size > private.setting('flash_max_bytes') then raise exception 'Photo too large / Foto terlalu besar'; end if;

  perform pg_advisory_xact_lock(hashtextextended('flash_budget', 0));
  if private.flash_bucket_bytes(u) > private.setting('max_flash_storage_mb_user') * 1048576 then
    raise exception 'Your Flash storage is full; delete old Flash first / Ruang Flash Anda penuh; hapus Flash lama dulu';
  end if;
  if private.flash_bucket_bytes(null) > private.setting('max_flash_storage_mb_total') * 1048576 then
    raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
  end if;
  perform private.consume('flash', private.setting('max_flash_per_day'), interval '1 day');
  insert into public.flashes(owner_id, media_path, size_bytes, caption, expires_at)
  values (u, media_path, greatest(m_size, 0), cap,
          now() + make_interval(hours => private.setting('flash_ttl_hours')::int))
  returning id into new_id;
  return new_id;
end $$;

-- Owner deletes (unsends) a Flash; returns the file path for the app to remove.
create or replace function public.delete_flash(flash uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); m text;
begin
  delete from public.flashes f where f.id = flash and f.owner_id = u returning f.media_path into m;
  if m is null then raise exception 'Flash not found / Flash tidak ditemukan'; end if;
  return m;
end $$;

-- Own files to remove: Flash past the archive period (rows deleted here) and
-- files that belong to no Flash and are older than 1 hour.
create or replace function public.my_flash_cleanup() returns setof text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  with gone as (
    delete from public.flashes f
     where f.owner_id = u
       and f.created_at < now() - make_interval(days => private.setting('flash_archive_days')::int)
    returning f.media_path)
  select g.media_path from gone g
  union
  (select o.name from storage.objects o
    where o.bucket_id = 'flash'
      and (storage.foldername(o.name))[1] = u::text
      and o.created_at < now() - interval '1 hour'
      and not exists (select 1 from public.flashes f where f.media_path = o.name)
    order by o.created_at
    limit 50);
end $$;

-- Same for all users, for the daily Edge Function (service role only).
create or replace function public.admin_flash_cleanup(lim int default 500) returns setof text
language plpgsql security definer set search_path = '' as $$
begin
  return query
  with gone as (
    delete from public.flashes f
     where f.id in (select x.id from public.flashes x
                     where x.created_at < now() - make_interval(days => private.setting('flash_archive_days')::int)
                     order by x.created_at
                     limit least(greatest(coalesce(lim, 500), 1), 1000))
    returning f.media_path)
  select g.media_path from gone g
  union
  (select o.name from storage.objects o
    where o.bucket_id = 'flash'
      and o.created_at < now() - interval '1 day'
      and not exists (select 1 from public.flashes f where f.media_path = o.name)
    order by o.created_at
    limit least(greatest(coalesce(lim, 500), 1), 1000));
end $$;

------------------------------------------------------------------------------
-- 5. Reading
------------------------------------------------------------------------------
-- Friends with at least one Flash I have not opened yet (the circles above
-- the feed), newest first. Muted friends are left out.
create or replace function public.flash_tray()
returns table(owner_id uuid, owner_name text, owner_avatar text, unseen bigint, latest_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select f.owner_id, o.display_name, o.avatar_path, count(*), max(f.created_at)
    from public.flashes f
    join public.profiles o on o.id = f.owner_id
   where private.flash_open_for(u, f.owner_id, f.expires_at)
     and not exists (select 1 from public.flash_views v where v.flash_id = f.id and v.viewer = u)
     and not exists (select 1 from public.flash_mutes m where m.user_id = u and m.muted = f.owner_id)
   group by f.owner_id, o.display_name, o.avatar_path
   order by max(f.created_at) desc
   limit 100;
end $$;

-- One friend's unopened Flash, oldest first (media path comes from open_flash).
create or replace function public.friend_flashes(owner uuid)
returns table(id uuid, caption text, created_at timestamptz, expires_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select f.id, f.caption, f.created_at, f.expires_at
    from public.flashes f
   where f.owner_id = owner
     and private.flash_open_for(u, f.owner_id, f.expires_at)
     and not exists (select 1 from public.flash_views v where v.flash_id = f.id and v.viewer = u)
   order by f.created_at, f.id
   limit 50;
end $$;

-- Marks a Flash as opened and returns its file path. After this, the friend
-- can load the picture for flash_view_grace_minutes, then it is gone for them.
create or replace function public.open_flash(flash uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); f record; seen timestamptz;
begin
  select x.id, x.owner_id, x.media_path, x.expires_at into f from public.flashes x where x.id = flash;
  if f.id is null or not private.flash_open_for(u, f.owner_id, f.expires_at) then
    raise exception 'Flash not available / Flash tidak tersedia';
  end if;
  select v.viewed_at into seen from public.flash_views v where v.flash_id = flash and v.viewer = u;
  if seen is not null and seen < now() - make_interval(mins => private.setting('flash_view_grace_minutes')::int) then
    raise exception 'Flash already seen / Flash sudah dilihat';
  end if;
  insert into public.flash_views(flash_id, viewer) values (flash, u) on conflict do nothing;
  return f.media_path;
end $$;

-- A friend who opened a Flash reacts (null removes the reaction).
create or replace function public.react_flash(flash uuid, reaction text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if reaction is not null and reaction not in ('love', 'haha', 'wow', 'sad', 'paw') then
    raise exception 'Invalid reaction / Reaksi tidak valid';
  end if;
  if not exists (select 1 from public.flashes f where f.id = flash
                  and f.owner_id <> u and private.are_friends(u, f.owner_id)
                  and not private.are_blocked(u, f.owner_id)) then
    raise exception 'Flash not available / Flash tidak tersedia';
  end if;
  perform private.consume('flash_reaction', private.setting('max_flash_reactions_per_hour'), interval '1 hour');
  update public.flash_views v set reaction = react_flash.reaction where v.flash_id = flash and v.viewer = u;
  if not found then raise exception 'Open the Flash first / Buka Flash dulu'; end if;
end $$;

-- My own Flash (archive), newest first, with view and reaction counts.
create or replace function public.my_flashes()
returns table(id uuid, media_path text, caption text, created_at timestamptz, expires_at timestamptz,
              views bigint, reactions bigint)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select f.id, f.media_path, f.caption, f.created_at, f.expires_at,
         (select count(*) from public.flash_views v where v.flash_id = f.id),
         (select count(*) from public.flash_views v where v.flash_id = f.id and v.reaction is not null)
    from public.flashes f
   where f.owner_id = u
     and f.created_at >= now() - make_interval(days => private.setting('flash_archive_days')::int)
   order by f.created_at desc, f.id
   limit 200;
end $$;

-- Who opened my Flash, and their reaction (owner only).
create or replace function public.flash_viewers(flash uuid)
returns table(viewer uuid, display_name text, avatar_path text, viewed_at timestamptz, reaction text)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.flashes f where f.id = flash and f.owner_id = u) then
    raise exception 'Flash not found / Flash tidak ditemukan';
  end if;
  return query
  select v.viewer, o.display_name, o.avatar_path, v.viewed_at, v.reaction
    from public.flash_views v
    join public.profiles o on o.id = v.viewer
   where v.flash_id = flash and not private.are_blocked(u, v.viewer)
   order by v.viewed_at desc;
end $$;

-- For the profile header ring: unopened Flash of target and whether I muted them.
create or replace function public.flash_status(target uuid)
returns table(unseen bigint, muted boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query select
    (select count(*) from public.flashes f
      where f.owner_id = target
        and private.flash_open_for(u, f.owner_id, f.expires_at)
        and not exists (select 1 from public.flash_views v where v.flash_id = f.id and v.viewer = u)),
    exists (select 1 from public.flash_mutes m where m.user_id = u and m.muted = target);
end $$;

create or replace function public.set_flash_mute(target uuid, mute boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if mute then
    insert into public.flash_mutes(user_id, muted) values (u, target) on conflict do nothing;
  else
    delete from public.flash_mutes m where m.user_id = u and m.muted = target;
  end if;
end $$;

------------------------------------------------------------------------------
-- 6. Profile grid: optional filter by pet ("sorotan" circles) and by videos.
------------------------------------------------------------------------------
drop function if exists public.profile_posts(uuid, timestamptz, int);
create or replace function public.profile_posts(target uuid, before timestamptz default null, lim int default 30,
                                                only_pet uuid default null, only_kind text default null)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if private.are_blocked(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p
     where p.owner_id = target
       and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)
       and (before is null or p.created_at < before)
       and (only_pet is null or p.pet_id = only_pet)
       and (only_kind is null or p.kind = only_kind)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 60)));
end $$;

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_read_flash_media(text),
  public.can_upload_flash_media(text),
  public.create_flash(text, text),
  public.delete_flash(uuid),
  public.my_flash_cleanup(),
  public.admin_flash_cleanup(int),
  public.flash_tray(),
  public.friend_flashes(uuid),
  public.open_flash(uuid),
  public.react_flash(uuid, text),
  public.my_flashes(),
  public.flash_viewers(uuid),
  public.flash_status(uuid),
  public.set_flash_mute(uuid, boolean),
  public.profile_posts(uuid, timestamptz, int, uuid, text)
from public, anon;
grant execute on function
  public.can_read_flash_media(text),
  public.can_upload_flash_media(text),
  public.create_flash(text, text),
  public.delete_flash(uuid),
  public.my_flash_cleanup(),
  public.flash_tray(),
  public.friend_flashes(uuid),
  public.open_flash(uuid),
  public.react_flash(uuid, text),
  public.my_flashes(),
  public.flash_viewers(uuid),
  public.flash_status(uuid),
  public.set_flash_mute(uuid, boolean),
  public.profile_posts(uuid, timestamptz, int, uuid, text)
to authenticated;
revoke all on function public.admin_flash_cleanup(int) from authenticated;
grant execute on function public.admin_flash_cleanup(int) to service_role;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;

-- ===== supabase/migrations/019_post_reactions.sql =====
-- 019_post_reactions.sql — Version 0.7.0-dev: reactions on pet posts beyond
-- "suka" (Pak D, 2026-12-14): Suka, Gemas, Lucu, Kagum, Sedih, Tos kaki.
-- Run once AFTER 001-018. Written to be safely re-runnable.
--
-- * One reaction per user per post, stored in the existing pet_post_likes
--   row (column "reaction", default 'love'). like_count in all lists keeps
--   counting every reaction, so older app versions keep working, and
--   toggle_post_like still adds a 'love' or removes any reaction.
-- * react_post(post, reaction) sets, changes or (null) removes my reaction.
-- * post_reaction_summary(ids) returns counts per reaction and my own
--   reaction for a page of posts the caller may see.
-- * post_reactors(post): who reacted with what, for the post OWNER only.
begin;

alter table public.pet_post_likes add column if not exists reaction text not null default 'love';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'pet_post_likes_reaction_known') then
    alter table public.pet_post_likes add constraint pet_post_likes_reaction_known
      check (reaction in ('love', 'cute', 'haha', 'wow', 'sad', 'paw'));
  end if;
end $$;

create or replace function public.react_post(post uuid, reaction text) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  if reaction is not null and reaction not in ('love', 'cute', 'haha', 'wow', 'sad', 'paw') then
    raise exception 'Invalid reaction / Reaksi tidak valid';
  end if;
  perform private.consume('post_like', private.setting('max_likes_per_hour'), interval '1 hour');
  if reaction is null then
    delete from public.pet_post_likes l where l.post_id = post and l.user_id = u;
    return null;
  end if;
  insert into public.pet_post_likes(post_id, user_id, reaction) values (post, u, reaction)
  on conflict (post_id, user_id) do update set reaction = excluded.reaction, created_at = now();
  return reaction;
end $$;

-- Counts per reaction for posts the caller may see (others are skipped).
create or replace function public.post_reaction_summary(ids uuid[])
returns table(post_id uuid, reaction text, n bigint, mine boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if coalesce(array_length(ids, 1), 0) > 60 then
    raise exception 'Too many posts / Terlalu banyak unggahan';
  end if;
  return query
  select l.post_id, l.reaction, count(*), bool_or(l.user_id = u)
    from public.pet_post_likes l
   where l.post_id = any(ids)
     and private.can_see_post(u, l.post_id)
   group by l.post_id, l.reaction
   order by l.post_id, count(*) desc, l.reaction;
end $$;

-- Who reacted (owner of the post only), newest first; blocked users hidden.
create or replace function public.post_reactors(post uuid)
returns table(user_id uuid, display_name text, avatar_path text, reaction text, created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.pet_posts p where p.id = post and p.owner_id = u) then
    raise exception 'Post not found / Unggahan tidak ditemukan';
  end if;
  return query
  select l.user_id, o.display_name, o.avatar_path, l.reaction, l.created_at
    from public.pet_post_likes l
    join public.profiles o on o.id = l.user_id
   where l.post_id = post and not private.are_blocked(u, l.user_id)
   order by l.created_at desc
   limit 500;
end $$;

revoke all on function
  public.react_post(uuid, text), public.post_reaction_summary(uuid[]), public.post_reactors(uuid)
from public, anon;
grant execute on function
  public.react_post(uuid, text), public.post_reaction_summary(uuid[]), public.post_reactors(uuid)
to authenticated;

commit;

-- ===== supabase/migrations/020_live_location_merchant_inbox.sql =====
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

-- ===== supabase/migrations/021_merchant_notify_email.sql =====
-- 021: instant email to the Kumpaw team for every new merchant application
-- (Pak D 2026-12-21: "email instant kalau ada merchant yang daftar").
--
-- Sent straight from the database with pg_net to the Resend API. Nothing is
-- sent until two Vault secrets exist (Dashboard > Integrations > Vault):
--   resend_api_key          Resend API key (re_...), "Sending access"
--   kumpaw_notify_email     address that receives the email (on the free
--                           Resend plan without a domain: the Resend account
--                           email). merchant_notify_email also works.
-- The email holds the business, contact, phone (WhatsApp link), city and
-- categories; documents stay in the private bucket (open them in the app's
-- "Pendaftar merchant" inbox). A failed send never blocks the application.
begin;

create or replace function private.html_escape(t text) returns text
language sql immutable set search_path = '' as $$
  select replace(replace(replace(replace(coalesce(t, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;')
$$;

create or replace function private.notify_merchant_application() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  api_key text;
  recipient text;
  wa text;
  html text;
begin
  if to_regclass('vault.decrypted_secrets') is null
     or to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then
    return new;
  end if;
  execute $q$select max(decrypted_secret) filter (where name = 'resend_api_key'),
                    max(decrypted_secret) filter (where name in ('kumpaw_notify_email', 'merchant_notify_email'))
             from vault.decrypted_secrets
             where name in ('resend_api_key', 'kumpaw_notify_email', 'merchant_notify_email')$q$
    into api_key, recipient;
  if coalesce(api_key, '') = '' or coalesce(recipient, '') = '' then
    return new;
  end if;
  wa := regexp_replace(new.phone, '[^0-9]', '', 'g');
  if wa like '0%' then wa := '62' || substr(wa, 2); end if;
  html := '<h2>Pendaftar merchant baru</h2><table cellpadding="4">'
    || '<tr><td><b>Usaha</b></td><td>' || private.html_escape(new.business_name) || '</td></tr>'
    || '<tr><td><b>Kategori</b></td><td>' || private.html_escape(array_to_string(new.categories, ', ')) || '</td></tr>'
    || '<tr><td><b>Kontak</b></td><td>' || private.html_escape(new.contact_name) || '</td></tr>'
    || '<tr><td><b>Telepon</b></td><td>' || private.html_escape(new.phone)
    || ' (<a href="https://wa.me/' || wa || '">WhatsApp</a>)</td></tr>'
    || '<tr><td><b>Email</b></td><td>' || private.html_escape(new.email) || '</td></tr>'
    || '<tr><td><b>Wilayah</b></td><td>' || private.html_escape(new.area || ', ' || new.city) || '</td></tr>'
    || '<tr><td><b>Alamat</b></td><td>' || private.html_escape(new.address) || '</td></tr>'
    || '<tr><td><b>Media sosial</b></td><td>' || private.html_escape(new.social) || '</td></tr>'
    || '<tr><td><b>Deskripsi</b></td><td>' || private.html_escape(new.description) || '</td></tr>'
    || '</table><p>Dokumen dan perubahan status: aplikasi Kumpaw &gt; Layanan &gt; Pendaftar merchant.</p>';
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 10000)'
    using 'https://api.resend.com/emails',
          jsonb_build_object(
            'from', 'Kumpaw <onboarding@resend.dev>',
            'to', jsonb_build_array(recipient),
            'subject', 'Pendaftar merchant baru: ' || left(new.business_name, 80),
            'html', html),
          jsonb_build_object(
            'Authorization', 'Bearer ' || api_key,
            'Content-Type', 'application/json');
  return new;
exception when others then
  -- Never block an application because the email could not be queued.
  return new;
end $$;

revoke all on function private.notify_merchant_application() from public;
revoke all on function private.html_escape(text) from public;

drop trigger if exists merchant_application_notify on public.merchant_applications;
create trigger merchant_application_notify
  after insert on public.merchant_applications
  for each row execute function private.notify_merchant_application();

commit;

-- ===== supabase/migrations/022_profile_on_signup.sql =====
-- 022: every account gets a profile row at sign-up.
-- Before this, the row was only created when the user pressed "Simpan profil".
-- Without it, adding a pet or sending a Flash failed (foreign key to
-- profiles) and saving a bio changed nothing (2026-12-22, new Google account).
begin;

create or replace function private.create_profile_for(p_id uuid, p_meta jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare n text;
begin
  -- First word only: the full name from Google/Facebook/Apple is never shown
  -- to others unless the user types it in the profile.
  n := left(split_part(btrim(regexp_replace(
         coalesce(p_meta ->> 'full_name', p_meta ->> 'name', ''),
         '[[:cntrl:][:space:]]+', ' ', 'g')), ' ', 1), 50);
  if n = '' then n := 'Pemilik anabul'; end if;
  begin
    insert into public.profiles(id, display_name) values (p_id, n)
      on conflict (id) do nothing;
  exception when others then
    -- Reserved or offensive provider name: use the neutral name instead.
    insert into public.profiles(id, display_name) values (p_id, 'Pemilik anabul')
      on conflict (id) do nothing;
  end;
end $$;

create or replace function private.profile_on_signup() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.create_profile_for(new.id, to_jsonb(new) -> 'raw_user_meta_data');
  return new;
exception when others then
  -- Never block a sign-up; the app can still create the profile later.
  raise warning 'profile_on_signup failed: %', sqlerrm;
  return new;
end $$;

revoke all on function private.create_profile_for(uuid, jsonb), private.profile_on_signup()
  from public, anon, authenticated;

drop trigger if exists profile_on_signup on auth.users;
create trigger profile_on_signup after insert on auth.users
  for each row execute function private.profile_on_signup();

-- Accounts that already exist without a profile.
select private.create_profile_for(u.id, to_jsonb(u) -> 'raw_user_meta_data')
  from auth.users u
 where not exists (select 1 from public.profiles p where p.id = u.id);

commit;

-- ===== supabase/migrations/024_real_merchants.sql =====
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

-- ===== supabase/migrations/026_phone_verification.sql =====
-- 026: verify the user's own phone number (one-time code by WhatsApp), so
-- friends can find them by number. Matching itself exists since 007/008 and
-- only accepts auth.users.phone with phone_confirmed_at.
--
-- Supabase Auth creates and checks the code (updateUser + verifyOtp
-- 'phone_change'). Its "Send SMS" hook calls the Edge Function send-otp, which
-- asks phone_code_permit() before every (paid) message.
--
-- OFF until activated: phone_verification_enabled = 0 refuses every code and
-- the app hides the feature. See docs/PHONE_VERIFICATION.md.
begin;

insert into private.settings(key, value, note) values
  ('phone_verification_enabled', 0, '0 = off, 1 = on for everyone, 2 = test: accounts in private.admins only.'),
  ('max_phone_codes_per_day', 5, 'Codes one account may request per 24 h.'),
  ('max_phone_codes_per_number_per_day', 5, 'Codes sent to one number per 24 h, all accounts.'),
  ('max_phone_codes_total_per_day', 200, 'Cost ceiling: codes per 24 h for the whole app.')
on conflict (key) do nothing;

-- Only a hash of the number is kept; rows older than 48 h are deleted on the
-- next request. user_id becomes null
-- when the account is deleted, so deleting it does not reset the limits.
create table if not exists private.phone_code_sends(
  id bigint generated always as identity primary key,
  user_id uuid references auth.users(id) on delete set null,
  phone_hash text not null,
  at timestamptz not null default now()
);
create index if not exists phone_code_sends_at on private.phone_code_sends(at);

create or replace function private.phone_verification_on(u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select case coalesce(private.setting('phone_verification_enabled'), 0)
           when 1 then true
           when 2 then exists (select 1 from private.admins a where a.user_id = u)
           else false end
$$;

-- Returns 'ok' (and counts the message) or the reason for refusing it.
create or replace function public.phone_code_permit(p_user uuid, p_phone text) returns text
language plpgsql security definer set search_path = '' as $$
declare h text; since timestamptz := now() - interval '24 hours';
begin
  if not private.phone_verification_on(p_user) then
    return 'Phone verification is not available yet / Verifikasi nomor HP belum tersedia';
  end if;
  -- Indonesian mobile numbers only: foreign numbers cost far more and are the
  -- usual target of SMS pumping fraud.
  if p_phone is null or p_phone !~ '^628[0-9]{7,11}$' then
    return 'Only Indonesian mobile numbers can be used / Hanya nomor HP Indonesia yang dapat dipakai';
  end if;
  -- An existing account with a verified email or a Google/Facebook/Apple login.
  if not exists (
    select 1 from auth.users a
     where a.id = p_user and not coalesce(a.is_anonymous, false)
       and (a.email_confirmed_at is not null
            or exists (select 1 from auth.identities i
                        where i.user_id = a.id and i.provider not in ('phone', 'email')))) then
    return 'Account not eligible / Akun belum memenuhi syarat';
  end if;
  h := private.contact_hash(p_phone);
  -- One at a time, so parallel requests cannot pass the limits together.
  perform pg_advisory_xact_lock(hashtextextended('phone_code_permit', 0));
  delete from private.phone_code_sends s where s.at < now() - interval '48 hours';
  if (select count(*) from private.phone_code_sends s where s.user_id = p_user and s.at > since)
       >= private.setting('max_phone_codes_per_day')
     or (select count(*) from private.phone_code_sends s where s.phone_hash = h and s.at > since)
       >= private.setting('max_phone_codes_per_number_per_day')
     or (select count(*) from private.phone_code_sends s where s.at > since)
       >= private.setting('max_phone_codes_total_per_day') then
    return 'Code limit reached, try again tomorrow / Batas kode tercapai, coba lagi besok';
  end if;
  insert into private.phone_code_sends(user_id, phone_hash) values (p_user, h);
  return 'ok';
end $$;

-- The caller's own number, masked ("+62812••••890").
create or replace function public.my_phone_status()
returns table(available boolean, masked text)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
    select private.phone_verification_on(u),
           case when a.phone_confirmed_at is not null and coalesce(a.phone, '') <> ''
                then '+' || left(a.phone, 5) || '••••' || right(a.phone, 3) end
      from auth.users a where a.id = u;
end $$;

-- Withdraw the number (UU PDP). Also cancels a code that is still pending.
create or replace function public.remove_my_phone() returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update auth.users set phone = null, phone_confirmed_at = null,
         phone_change = '', phone_change_token = '', phone_change_sent_at = null
   where id = u;
  delete from auth.identities where user_id = u and provider = 'phone';
end $$;

revoke all on private.phone_code_sends from public, anon, authenticated;
revoke all on function private.phone_verification_on(uuid) from public, anon, authenticated;
revoke all on function public.phone_code_permit(uuid, text), public.my_phone_status(), public.remove_my_phone()
  from public, anon, authenticated;
grant execute on function public.phone_code_permit(uuid, text) to service_role;
grant execute on function public.my_phone_status(), public.remove_my_phone() to authenticated;

commit;

-- ===== supabase/migrations/027_social_feed.sql =====
-- 027_social_feed.sql — social features for pet posts (Pak D, 2026-12-24):
-- save posts, reply to and like comments, hashtags, Activity list.
-- Run once AFTER 001-024 (023, 025 and 026 are separate and not needed).
-- Written to be safely re-runnable. Older app versions keep working.
--
-- * Saved posts are private: only the person who saved can list them, and
--   nobody (also not the post owner) can see who saved a post.
-- * Hashtags come from the caption (trigger). posts_by_tag never returns a
--   friends-only post of somebody who is not an accepted friend, so a tag
--   cannot reveal who is within the 100 m map rule.
-- * The Activity list is computed from existing rows (reactions, comments,
--   replies, comment likes); only "last opened" is stored per user.
begin;

insert into private.settings(key, value, note) values
  ('max_post_saves_per_hour',    300, 'Save/unsave actions per account per hour.'),
  ('max_comment_likes_per_hour', 300, 'Comment likes/unlikes per account per hour.'),
  ('max_post_tags',              10,  'Hashtags indexed per post (the rest stays plain text).')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables
------------------------------------------------------------------------------
create table if not exists public.pet_post_saves(
  user_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, post_id)
);
create index if not exists pet_post_saves_post on public.pet_post_saves(post_id);

-- One level of replies: parent_id is always a top-level comment.
alter table public.pet_post_comments
  add column if not exists parent_id uuid references public.pet_post_comments(id) on delete cascade;
create index if not exists pet_post_comments_parent on public.pet_post_comments(parent_id) where parent_id is not null;
create index if not exists pet_post_comments_author on public.pet_post_comments(author_id);

create table if not exists public.pet_post_comment_likes(
  comment_id uuid not null references public.pet_post_comments(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id)
);
create index if not exists pet_post_comment_likes_user on public.pet_post_comment_likes(user_id);

create table if not exists public.pet_post_tags(
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  tag text not null check (char_length(tag) between 2 and 30),
  primary key (post_id, tag)
);
create index if not exists pet_post_tags_tag on public.pet_post_tags(tag text_pattern_ops);

create table if not exists public.activity_seen(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  seen_at timestamptz not null default now()
);

alter table public.pet_post_saves enable row level security;
alter table public.pet_post_comment_likes enable row level security;
alter table public.pet_post_tags enable row level security;
alter table public.activity_seen enable row level security;
revoke all on public.pet_post_saves, public.pet_post_comment_likes, public.pet_post_tags, public.activity_seen
  from anon, authenticated;

------------------------------------------------------------------------------
-- 2. Hashtags
------------------------------------------------------------------------------
-- "#KucingLucu" -> kucinglucu. Same rule as hashtagPattern in the app.
create or replace function private.caption_tags(caption text) returns setof text
language sql stable set search_path = '' as $$
  select t.tag from (
    select lower(m[1]) as tag, min(n) as first
      from regexp_matches(coalesce(caption, ''), '#([[:alnum:]_]{2,30})', 'g') with ordinality as r(m, n)
     group by lower(m[1])) t
   where char_length(t.tag) between 2 and 30
   order by t.first
   limit (select value::int from private.settings where key = 'max_post_tags')
$$;

create or replace function private.sync_post_tags() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    delete from public.pet_post_tags t where t.post_id = new.id;
  end if;
  insert into public.pet_post_tags(post_id, tag)
  select new.id, t from private.caption_tags(new.caption) t
  on conflict do nothing;
  return null;
end $$;

drop trigger if exists pet_posts_tags on public.pet_posts;
create trigger pet_posts_tags after insert or update of caption on public.pet_posts
  for each row execute function private.sync_post_tags();

-- Posts that already exist.
insert into public.pet_post_tags(post_id, tag)
select p.id, t from public.pet_posts p cross join lateral private.caption_tags(p.caption) t
 where p.caption like '%#%'
on conflict do nothing;

-- Accepted friends only (not the 100 m map rule of can_view).
create or replace function private.are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.connections c
                  where c.status = 'accepted'
                    and ((c.sender = a and c.receiver = b) or (c.sender = b and c.receiver = a)))
$$;

-- Public posts of everyone, plus my own and my friends' posts, with a tag.
create or replace function public.posts_by_tag(tag text, before timestamptz default null, lim int default 30)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); t text := lower(ltrim(btrim(coalesce(tag, '')), '#'));
begin
  perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_post_tags x join public.pet_posts p on p.id = x.post_id
     where x.tag = t
       and (p.owner_id = u
            or (p.hidden_at is null and not private.are_blocked(u, p.owner_id)
                and (p.visibility = 'public' or private.are_friends(u, p.owner_id))))
       and (before is null or p.created_at < before)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 50)));
end $$;

-- Popular tags of public posts (last 60 days), or tags starting with a prefix.
create or replace function public.search_post_tags(prefix text default null, lim int default 12)
returns table(tag text, posts bigint)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); q text := lower(ltrim(btrim(coalesce(prefix, '')), '#'));
begin
  perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  return query
  select x.tag, count(*)
    from public.pet_post_tags x join public.pet_posts p on p.id = x.post_id
   where p.visibility = 'public' and p.hidden_at is null
     and not private.are_blocked(u, p.owner_id)
     and (case when q = '' then p.created_at > now() - interval '60 days' else starts_with(x.tag, q) end)
   group by x.tag
   order by count(*) desc, x.tag
   limit least(greatest(coalesce(lim, 12), 1), 30);
end $$;

------------------------------------------------------------------------------
-- 3. Saved posts
------------------------------------------------------------------------------
create or replace function public.toggle_post_save(post uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  perform private.consume('post_save', private.setting('max_post_saves_per_hour'), interval '1 hour');
  delete from public.pet_post_saves s where s.post_id = post and s.user_id = u;
  if found then return false; end if;
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  insert into public.pet_post_saves(post_id, user_id) values (post, u);
  return true;
end $$;

-- My saved posts that I may still see, newest post first.
create or replace function public.saved_posts(before timestamptz default null, lim int default 30)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_post_saves s join public.pet_posts p on p.id = s.post_id
     where s.user_id = u
       and (before is null or p.created_at < before)
       and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 50)));
end $$;

------------------------------------------------------------------------------
-- 4. Comments: replies and likes
------------------------------------------------------------------------------
-- A comment the viewer may see: post visible, author (and the author of the
-- comment it replies to) not blocked.
create or replace function private.can_see_comment(viewer uuid, comment uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.pet_post_comments c
      left join public.pet_post_comments r on r.id = c.parent_id
     where c.id = comment
       and private.can_see_post(viewer, c.post_id)
       and not private.are_blocked(viewer, c.author_id)
       and (r.id is null or not private.are_blocked(viewer, r.author_id)))
$$;

drop function if exists public.post_comments(uuid);
create function public.post_comments(post uuid)
returns table(id uuid, author_id uuid, author_name text, author_avatar text, body text,
              created_at timestamptz, can_delete boolean, parent_id uuid, like_count bigint, liked_by_me boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid;
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  return query
  select c.id, c.author_id, o.display_name, o.avatar_path, c.body, c.created_at,
         (c.author_id = u or owner = u), c.parent_id,
         (select count(*) from public.pet_post_comment_likes l where l.comment_id = c.id),
         exists (select 1 from public.pet_post_comment_likes l where l.comment_id = c.id and l.user_id = u)
    from public.pet_post_comments c
    join public.profiles o on o.id = c.author_id
    left join public.pet_post_comments r on r.id = c.parent_id
   where c.post_id = post and not private.are_blocked(u, c.author_id)
     and (r.id is null or not private.are_blocked(u, r.author_id))
   order by c.created_at, c.id
   limit 200;
end $$;

drop function if exists public.add_post_comment(uuid, text);
create or replace function public.add_post_comment(post uuid, body text, parent uuid default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; new_id uuid; b text := btrim(body); root uuid;
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  if private.are_blocked(u, owner) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  if b is null or char_length(b) not between 1 and 300 then
    raise exception 'Comment 1-300 characters / Komentar 1-300 karakter';
  end if;
  if parent is not null then
    -- A reply to a reply joins the same conversation.
    select coalesce(c.parent_id, c.id) into root from public.pet_post_comments c
     where c.id = parent and c.post_id = post and private.can_see_comment(u, c.id);
    if root is null then raise exception 'Comment not found / Komentar tidak ditemukan'; end if;
  end if;
  perform private.consume('post_comment', private.setting('max_comments_per_hour'), interval '1 hour');
  insert into public.pet_post_comments(post_id, author_id, body, parent_id) values (post, u, b, root) returning id into new_id;
  return new_id;
end $$;

create or replace function public.toggle_comment_like(comment uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_comment(u, comment) then
    raise exception 'Comment not found / Komentar tidak ditemukan';
  end if;
  perform private.consume('comment_like', private.setting('max_comment_likes_per_hour'), interval '1 hour');
  delete from public.pet_post_comment_likes l where l.comment_id = comment and l.user_id = u;
  if found then return false; end if;
  insert into public.pet_post_comment_likes(comment_id, user_id) values (comment, u);
  return true;
end $$;

------------------------------------------------------------------------------
-- 5. Extras for a page of posts, and one post by id
------------------------------------------------------------------------------
-- Saved by me + the newest comment (shown under the caption in the feed).
create or replace function public.post_extras(ids uuid[])
returns table(post_id uuid, saved boolean, comment_author text, comment_body text)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if coalesce(array_length(ids, 1), 0) > 60 then
    raise exception 'Too many posts / Terlalu banyak unggahan';
  end if;
  return query
  select p.id,
         exists (select 1 from public.pet_post_saves s where s.post_id = p.id and s.user_id = u),
         k.display_name, k.body
    from public.pet_posts p
    left join lateral (
      select o.display_name, c.body from public.pet_post_comments c
        join public.profiles o on o.id = c.author_id
       where c.post_id = p.id and c.parent_id is null and not private.are_blocked(u, c.author_id)
       order by c.created_at desc, c.id limit 1) k on true
   where p.id = any(ids) and private.can_see_post(u, p.id);
end $$;

create or replace function public.pet_post(post uuid)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  return query select * from private.post_rows(u, array[post]);
end $$;

------------------------------------------------------------------------------
-- 6. Activity
------------------------------------------------------------------------------
-- kind: reaction (on my post), comment (on my post), reply (to my comment),
-- comment_like (my comment). Only posts I may still see; blocked users hidden.
create or replace function private.activity_rows(u uuid)
returns table(kind text, actor uuid, post_id uuid, reaction text, body text, at timestamptz)
language sql stable security definer set search_path = '' as $$
  select 'reaction', l.user_id, l.post_id, l.reaction, null::text, l.created_at
    from public.pet_posts p join public.pet_post_likes l on l.post_id = p.id
   where p.owner_id = u and l.user_id <> u and not private.are_blocked(u, l.user_id)
  union all
  select 'comment', c.author_id, c.post_id, null, c.body, c.created_at
    from public.pet_posts p join public.pet_post_comments c on c.post_id = p.id
    left join public.pet_post_comments r on r.id = c.parent_id
   where p.owner_id = u and c.author_id <> u and not private.are_blocked(u, c.author_id)
     and (r.id is null or (r.author_id <> u and not private.are_blocked(u, r.author_id)))
  union all
  select 'reply', c.author_id, c.post_id, null, c.body, c.created_at
    from public.pet_post_comments r join public.pet_post_comments c on c.parent_id = r.id
   where r.author_id = u and c.author_id <> u and not private.are_blocked(u, c.author_id)
     and private.can_see_post(u, c.post_id)
  union all
  select 'comment_like', l.user_id, c.post_id, null, c.body, l.created_at
    from public.pet_post_comments c join public.pet_post_comment_likes l on l.comment_id = c.id
   where c.author_id = u and l.user_id <> u and not private.are_blocked(u, l.user_id)
     and private.can_see_post(u, c.post_id)
$$;

-- Never opened yet: only the last 7 days count as new.
create or replace function private.activity_seen_at(u uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select coalesce((select s.seen_at from public.activity_seen s where s.user_id = u), now() - interval '7 days')
$$;

create or replace function public.my_activity(before timestamptz default null, lim int default 40)
returns table(kind text, actor_id uuid, actor_name text, actor_avatar text, post_id uuid, post_kind text,
              media_path text, thumb_path text, reaction text, body text, created_at timestamptz, is_new boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); seen timestamptz := private.activity_seen_at(u);
begin
  return query
  select a.kind, a.actor, o.display_name, o.avatar_path, p.id, p.kind, p.media_path, p.thumb_path,
         a.reaction, a.body, a.at, a.at > seen
    from private.activity_rows(u) a
    join public.profiles o on o.id = a.actor
    join public.pet_posts p on p.id = a.post_id
   where before is null or a.at < before
   order by a.at desc, a.actor, a.kind
   limit least(greatest(coalesce(lim, 40), 1), 100);
end $$;

create or replace function public.activity_unseen() returns int
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); seen timestamptz := private.activity_seen_at(u);
begin
  return (select count(*)::int from (select 1 from private.activity_rows(u) a where a.at > seen limit 100) x);
end $$;

create or replace function public.mark_activity_seen() returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  insert into public.activity_seen(user_id, seen_at) values (u, now())
  on conflict (user_id) do update set seen_at = excluded.seen_at;
end $$;

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  private.caption_tags(text), private.sync_post_tags(), private.are_friends(uuid, uuid),
  private.can_see_comment(uuid, uuid), private.activity_rows(uuid), private.activity_seen_at(uuid)
from public, anon, authenticated;
revoke all on function
  public.posts_by_tag(text, timestamptz, int), public.search_post_tags(text, int),
  public.toggle_post_save(uuid), public.saved_posts(timestamptz, int),
  public.post_comments(uuid), public.add_post_comment(uuid, text, uuid), public.toggle_comment_like(uuid),
  public.post_extras(uuid[]), public.pet_post(uuid),
  public.my_activity(timestamptz, int), public.activity_unseen(), public.mark_activity_seen()
from public, anon;
grant execute on function
  public.posts_by_tag(text, timestamptz, int), public.search_post_tags(text, int),
  public.toggle_post_save(uuid), public.saved_posts(timestamptz, int),
  public.post_comments(uuid), public.add_post_comment(uuid, text, uuid), public.toggle_comment_like(uuid),
  public.post_extras(uuid[]), public.pet_post(uuid),
  public.my_activity(timestamptz, int), public.activity_unseen(), public.mark_activity_seen()
to authenticated;

commit;

-- ===== supabase/migrations/028_photo_animal_check.sql =====
-- 028_photo_animal_check.sql — photo posts must show an animal (Pak D,
-- 2026-12-26: "foto yang diupload harus ada binatangnya, tidak boleh manusia
-- saja atau lokasi saja"). Run once AFTER 001-027. Safe to re-run. Older app
-- versions keep working.
--
-- * The Edge Function check-post-photo looks at the uploaded photo with a small
--   model that runs inside the function (no paid service, photos never leave
--   Supabase) and stores a verdict here. A person together with an animal is
--   fine; a photo of only people, a place, food or a toy is refused.
-- * create_pet_post refuses a photo with a negative verdict. Without a verdict
--   (older app, or the function was unreachable) the post is created but stays
--   hidden for others (hidden_reason 'photo_check') until the function has
--   checked it; a job calls the function every minute while such posts exist.
--   No animal found: the post stays hidden (hidden_reason 'no_animal').
-- * The verdict belongs to one stored file (storage.objects.id), so replacing
--   the file under the same name needs a new check.
-- * Only photo posts of the tab Anabul. Videos are not checked; they still
--   have the report reason "Bukan hewan peliharaan".
-- * Settings: post_photo_check (1 on, 0 off) and post_photo_min_score.
begin;

insert into private.settings(key, value, note) values
  ('post_photo_check',     1,    '1 = photo posts must show an animal (Edge Function check-post-photo); 0 = off.'),
  ('post_photo_min_score', 0.6, 'Lowest animal score (0-1) that passes. Lower = fewer pet photos refused, more photos without a pet accepted.')
on conflict (key) do nothing;

create table if not exists private.post_photo_checks(
  object_id uuid primary key,          -- storage.objects.id of the checked file
  score numeric not null check (score between 0 and 1),
  has_animal boolean not null,
  checked_at timestamptz not null default now()
);
create index if not exists post_photo_checks_at on private.post_photo_checks(checked_at);
alter table private.post_photo_checks enable row level security;

alter table public.pet_posts add column if not exists photo_check_tries int not null default 0;

create or replace function private.post_object_id(p_name text) returns uuid
language sql stable security definer set search_path = '' as $$
  select o.id from storage.objects o where o.bucket_id = 'pet-posts' and o.name = p_name
$$;

-- true / false, or null when this exact file has not been checked yet.
create or replace function private.post_photo_verdict(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select c.has_animal from private.post_photo_checks c where c.object_id = private.post_object_id(p_name)
$$;

------------------------------------------------------------------------------
-- 1. For the Edge Function (service role only)
------------------------------------------------------------------------------
-- The file to check and, if it was checked before, its verdict.
create or replace function public.admin_post_photo(p_name text)
returns table(object_id uuid, has_animal boolean)
language sql stable security definer set search_path = '' as $$
  select o.id, private.post_photo_verdict(p_name)
    from storage.objects o
   where o.bucket_id = 'pet-posts' and o.name = p_name
$$;

-- Stores the score and answers whether the photo passes. Posts waiting for
-- this file become visible, or stay hidden when there is no animal.
create or replace function public.admin_record_post_photo(p_name text, p_object uuid, p_score numeric)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare ok boolean := p_score >= private.setting('post_photo_min_score');
begin
  insert into private.post_photo_checks(object_id, score, has_animal) values (p_object, p_score, ok)
  on conflict (object_id) do update set score = excluded.score, has_animal = excluded.has_animal, checked_at = now();
  -- Verdicts are needed only between the upload and the post.
  delete from private.post_photo_checks c where c.checked_at < now() - interval '30 days';
  if private.post_object_id(p_name) = p_object then
    if ok then
      update public.pet_posts p set hidden_at = null, hidden_reason = null
       where p.media_path = p_name and p.hidden_reason = 'photo_check';
    else
      update public.pet_posts p set hidden_reason = 'no_animal'
       where p.media_path = p_name and p.hidden_reason = 'photo_check';
    end if;
  end if;
  return ok;
end $$;

-- Posts waiting for a check. After 5 tries a post is left to the administrator
-- (it is in private.pet_posts_review).
create or replace function public.admin_pending_post_photos(lim int default 3) returns setof text
language sql volatile security definer set search_path = '' as $$
  update public.pet_posts p set photo_check_tries = p.photo_check_tries + 1
   where p.id in (select x.id from public.pet_posts x
                   where x.hidden_reason = 'photo_check' and x.photo_check_tries < 5
                   order by x.photo_check_tries, x.created_at
                   limit least(greatest(coalesce(lim, 3), 1), 10)
                   for update skip locked)
  returning p.media_path
$$;

-- For the every-minute job: is there anything to do?
create or replace function private.post_photos_waiting() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.pet_posts p
                  where p.hidden_reason = 'photo_check' and p.photo_check_tries < 5)
$$;
create index if not exists pet_posts_photo_check on public.pet_posts(created_at)
  where hidden_reason = 'photo_check';

------------------------------------------------------------------------------
-- 2. Upload rule (from 015) and create_pet_post (from 015) with the check
------------------------------------------------------------------------------
create or replace function private.can_upload_post_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare
  u uuid := auth.uid();
  pending int; recent int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text
     or (storage.foldername(p_name))[2] not in ('p', 't') then
    return false;
  end if;
  -- 028: a file that belongs to a post can no longer be deleted and replaced
  -- by another one under the same name (that would skip the photo check).
  if exists (select 1 from public.pet_posts p where p.media_path = p_name or p.thumb_path = p_name) then
    return false;
  end if;
  select count(*) into pending
    from storage.objects o
   where o.bucket_id = 'pet-posts' and (storage.foldername(o.name))[1] = u::text
     and not exists (select 1 from public.pet_posts p where p.media_path = o.name or p.thumb_path = o.name);
  if pending >= private.setting('post_pending_max') then return false; end if;
  select count(*) into recent
    from storage.objects o
   where o.bucket_id = 'pet-posts' and (storage.foldername(o.name))[1] = u::text
     and o.created_at > now() - interval '1 hour';
  if recent >= private.setting('post_uploads_per_hour') then return false; end if;
  if private.post_bucket_bytes(u) >= private.setting('max_post_storage_mb_user') * 1048576 then return false; end if;
  if private.post_bucket_bytes(null) >= private.setting('max_post_storage_mb_total') * 1048576 then return false; end if;
  return true;
end $$;

create or replace function public.create_pet_post(
  pet uuid, kind text, media_path text, thumb_path text default null,
  caption text default null, duration_s numeric default null, visibility text default 'friends')
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  m_size bigint; m_mime text; t_size bigint; t_mime text;
  new_id uuid; cap text := nullif(btrim(caption), '');
  verdict boolean; wait_check boolean := false;
begin
  if kind not in ('photo', 'video') then raise exception 'Invalid post type / Jenis unggahan tidak valid'; end if;
  if coalesce(visibility, 'friends') not in ('friends', 'public') then
    raise exception 'Invalid visibility / Pilihan tampilan tidak valid';
  end if;
  if not exists (select 1 from public.pets x where x.id = pet and x.owner_id = u) then
    raise exception 'Choose one of your pets / Pilih salah satu hewan peliharaan Anda';
  end if;
  if media_path is null or media_path not like u::text || '/p/%' then
    raise exception 'Invalid file / Berkas tidak valid';
  end if;
  if exists (select 1 from public.pet_posts p where p.media_path = create_pet_post.media_path) then
    raise exception 'File already posted / Berkas sudah diunggah';
  end if;
  if cap is not null and char_length(cap) > 500 then
    raise exception 'Caption max 500 characters / Keterangan maksimal 500 karakter';
  end if;

  select o.size_bytes, o.mime into m_size, m_mime from private.post_object(media_path) o;
  if m_size is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
  if kind = 'photo' then
    if m_mime <> 'image/jpeg' then raise exception 'Photo must be JPEG / Foto harus JPEG'; end if;
    if m_size > private.setting('post_photo_max_bytes') then raise exception 'Photo too large / Foto terlalu besar'; end if;
    if thumb_path is not null then raise exception 'Invalid file / Berkas tidak valid'; end if;
    if private.setting('post_photo_check') = 1 then
      verdict := private.post_photo_verdict(media_path);
      if verdict is false then
        raise exception 'No animal found in this photo. Choose a photo that clearly shows your pet / Tidak ada hewan yang terlihat di foto ini. Pilih foto yang memperlihatkan hewan Anda dengan jelas';
      end if;
      wait_check := verdict is null;
    end if;
  else
    if m_mime not in ('video/mp4', 'video/quicktime') then
      raise exception 'Video must be MP4/MOV / Video harus MP4/MOV';
    end if;
    if m_size > private.setting('post_video_max_bytes') then
      raise exception 'Video too large (max 20 MB) / Video terlalu besar (maks. 20 MB)';
    end if;
    if duration_s is not null and duration_s > private.setting('post_video_max_seconds') + 1 then
      raise exception 'Video too long (max 30 seconds) / Video terlalu panjang (maks. 30 detik)';
    end if;
    if thumb_path is not null then
      if thumb_path not like u::text || '/t/%' then raise exception 'Invalid file / Berkas tidak valid'; end if;
      select o.size_bytes, o.mime into t_size, t_mime from private.post_object(thumb_path) o;
      if t_size is null or t_mime <> 'image/jpeg' or t_size > private.setting('post_thumb_max_bytes') then
        raise exception 'Invalid video cover / Sampul video tidak valid';
      end if;
    end if;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('pet_posts_budget', 0));
  if private.post_bucket_bytes(u) > private.setting('max_post_storage_mb_user') * 1048576 then
    raise exception 'Your storage for posts is full; delete old posts first / Ruang unggahan Anda penuh; hapus unggahan lama dulu';
  end if;
  if private.post_bucket_bytes(null) > private.setting('max_post_storage_mb_total') * 1048576 then
    raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
  end if;
  perform private.consume('pet_post', private.setting('max_posts_per_day'), interval '1 day');
  if kind = 'video' then
    perform private.consume('pet_post_video', private.setting('max_video_posts_per_day'), interval '1 day');
  end if;
  insert into public.pet_posts(owner_id, pet_id, kind, media_path, thumb_path, size_bytes, duration_s, caption, visibility,
                               hidden_at, hidden_reason)
  values (u, pet, kind, media_path, thumb_path, m_size + coalesce(t_size, 0),
          case when kind = 'video' then duration_s end, cap, coalesce(visibility, 'friends'),
          case when wait_check then now() end, case when wait_check then 'photo_check' end)
  returning id into new_id;
  return new_id;
end $$;

------------------------------------------------------------------------------
-- 3. Privileges
------------------------------------------------------------------------------
revoke all on private.post_photo_checks from public, anon, authenticated;
revoke all on function
  private.post_object_id(text), private.post_photo_verdict(text), private.post_photos_waiting(),
  private.can_upload_post_media(text)
from public, anon, authenticated;
revoke all on function
  public.admin_post_photo(text), public.admin_record_post_photo(text, uuid, numeric),
  public.admin_pending_post_photos(int)
from public, anon, authenticated;
grant execute on function
  public.admin_post_photo(text), public.admin_record_post_photo(text, uuid, numeric),
  public.admin_pending_post_photos(int)
to service_role;

commit;

-- ===== supabase/migrations/029_feed_preferences.sql =====
-- 029_feed_preferences.sql — feed by favourite animals (Pak D, 2026-12-26):
-- each user marks animals as liked, normal or disliked; the friends' feed and
-- Jelajah are ordered by that choice.
-- Run once AFTER 001-027 (023, 025, 026 and 028 are separate and not needed).
-- Written to be safely re-runnable. Older app versions keep working: they call
-- pet_feed / explore_posts, which are not changed.
--
-- Order = time of the post + a head start in hours:
--   * liked animal      feed_like_hours (Jelajah) / feed_friend_like_hours (friends)
--   * learned interest  up to a third of that: my own pets' species and the
--                       species I reacted to or saved in the last 60 days
--   * popularity        Jelajah only, up to feed_popular_hours
-- So newer posts still win in the end and a liked animal never blocks the rest.
-- Disliked animals are left out (my own posts always stay in the friends' feed;
-- profiles, hashtags and saved posts are not filtered).
begin;

insert into private.settings(key, value, note) values
  ('feed_like_hours',          72, 'Jelajah: head start (hours) of posts with an animal the viewer likes.'),
  ('feed_friend_like_hours',   24, 'Friends feed: head start (hours) of posts with an animal the viewer likes.'),
  ('feed_popular_hours',       24, 'Jelajah: maximum head start (hours) from reactions and comments.'),
  ('feed_candidates',        1000, 'Newest posts that are ranked per page request.'),
  ('max_feed_prefs_per_hour',  60, 'Changes of the favourite animals per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. More kinds of animals (app: backendSpecies in discovery_logic.dart)
------------------------------------------------------------------------------
create or replace function private.known_species() returns text[]
language sql immutable set search_path = '' as $$
  select array['Dog','Cat','Rabbit','Hamster','Hedgehog','SugarGlider','Bird','Turtle','Reptile','Fish','Other']
$$;

alter table public.pets drop constraint if exists pets_species_known;
alter table public.pets add constraint pets_species_known
  check (species in ('Dog','Cat','Rabbit','Hamster','Hedgehog','SugarGlider','Bird','Turtle','Reptile','Fish','Other'));

-- Same as 013, with the new kinds accepted as a filter.
create or replace function public.nearby_group(species_filter text default null)
returns table(pet_id uuid, owner_id uuid, pet_name text, owner_name text, species text, breed text,
              latitude double precision, longitude double precision, distance_km double precision)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  u uuid := private.require_user();
  me extensions.geography;
  max_owners int := private.setting('max_owners_returned')::int;
  r double precision := private.setting('stranger_radius_m');
begin
  if species_filter is not null and species_filter <> all (private.known_species()) then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  me := private.my_position(u);
  if me is null then
    raise exception 'Share your approximate area first / Bagikan area perkiraan Anda terlebih dahulu';
  end if;
  perform private.consume('search', private.setting('max_search_per_hour'), interval '1 hour');
  -- k-anonymity: too few people nearby → show nobody (one person could be pinpointed).
  if private.strangers_around(u, me) < private.setting('stranger_min_group') then
    return;
  end if;

  return query
  with near as (
    select p.owner_id
      from private.discovery_positions p
      join public.discovery_cells d on d.owner_id = p.owner_id
      join public.location_preferences v on v.owner_id = p.owner_id
     where p.owner_id <> u
       and d.expires_at > now() and v.visibility = 'approximate'
       and extensions.st_dwithin(me, p.pos, r)
       and not private.are_blocked(u, p.owner_id)
       and private.connection_status(u, p.owner_id) is distinct from 'accepted'  -- friends shown separately
       and (species_filter is null
            or exists (select 1 from public.pets x where x.owner_id = p.owner_id and x.species = species_filter))
     order by p.owner_id
     limit max_owners
  )
  select x.id, n.owner_id, x.name, o.display_name, x.species, x.breed,
         extensions.st_y(me::extensions.geometry), extensions.st_x(me::extensions.geometry),
         round((r / 1000)::numeric, 1)::double precision
    from near n
    join public.profiles o on o.id = n.owner_id
    join public.pets x on x.owner_id = n.owner_id
   where species_filter is null or x.species = species_filter
   order by o.display_name, n.owner_id, x.created_at, x.id;
end $$;

------------------------------------------------------------------------------
-- 2. Preferences: 1 = liked, 0 = normal, -1 = disliked. No rows = the user
--    has not chosen yet (the app then shows an invitation).
------------------------------------------------------------------------------
create table if not exists public.feed_preferences(
  user_id uuid not null references public.profiles(id) on delete cascade,
  species text not null,
  preference smallint not null check (preference in (-1, 0, 1)),
  updated_at timestamptz not null default now(),
  primary key (user_id, species)
);
alter table public.feed_preferences enable row level security;
revoke all on public.feed_preferences from anon, authenticated;

create or replace function public.my_feed_preferences()
returns table(species text, preference smallint)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select f.species, f.preference from public.feed_preferences f
   where f.user_id = u and f.species = any(private.known_species());
end $$;

-- Replaces my whole choice; animals in neither list are "normal".
create or replace function public.set_feed_preferences(likes text[], dislikes text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  l text[] := coalesce(likes, '{}'); d text[] := coalesce(dislikes, '{}');
  known text[] := private.known_species();
begin
  if array_position(l, null) is not null or array_position(d, null) is not null
     or not (l <@ known) or not (d <@ known) or l && d then
    raise exception 'Invalid choice / Pilihan tidak valid';
  end if;
  if known <@ d then
    raise exception 'Keep at least one animal / Sisakan minimal satu hewan';
  end if;
  perform private.consume('feed_prefs', private.setting('max_feed_prefs_per_hour'), interval '1 hour');
  delete from public.feed_preferences f where f.user_id = u;
  insert into public.feed_preferences(user_id, species, preference)
  select u, s, case when s = any(l) then 1 when s = any(d) then -1 else 0 end from unnest(known) s;
end $$;

------------------------------------------------------------------------------
-- 3. Ranking
------------------------------------------------------------------------------
-- Per animal: hidden, and a weight 0 .. 1.33 (1 = liked, up to 1/3 learned).
create or replace function private.species_interest(u uuid)
returns table(species text, hidden boolean, weight numeric)
language sql stable security definer set search_path = '' as $$
  with touched as (
    select x.species, count(*)::numeric as n
      from (select l.post_id from public.pet_post_likes l
             where l.user_id = u and l.created_at > now() - interval '60 days'
            union
            select s.post_id from public.pet_post_saves s
             where s.user_id = u and s.created_at > now() - interval '60 days') t
      join public.pet_posts p on p.id = t.post_id and p.owner_id <> u
      join public.pets x on x.id = p.pet_id
     group by x.species),
  total as (select coalesce(sum(n), 0) as n from touched)
  select k.species,
         coalesce(f.preference, 0) < 0,
         (case when f.preference = 1 then 1 else 0 end)
         + (case when exists (select 1 from public.pets o where o.owner_id = u and o.species = k.species)
                 then 1.0 / 6 else 0 end)
         -- A few reactions say little: full weight from 10 on.
         + coalesce(t.n / greatest(a.n, 10), 0) / 6
    from unnest(private.known_species()) as k(species)
    cross join total a
    left join public.feed_preferences f on f.user_id = u and f.species = k.species
    left join touched t on t.species = k.species
$$;

-- One page of the friends' feed ('friends') or Jelajah ('explore'). The app
-- sends the posts it already shows in "seen", so a page never repeats a post
-- when reactions or new posts change the order meanwhile.
create or replace function public.ranked_feed(scope text, seen uuid[] default '{}', lim int default 20)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  s uuid[] := coalesce(seen, '{}');
  explore boolean := scope = 'explore';
  like_h numeric; pop_h numeric := private.setting('feed_popular_hours');
  ids uuid[];
begin
  if scope is null or scope not in ('friends', 'explore') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  if cardinality(s) > 2000 then return; end if;
  if explore then
    perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  end if;
  like_h := private.setting(case when explore then 'feed_like_hours' else 'feed_friend_like_hours' end);

  with interest as materialized (select * from private.species_interest(u)),
  friends as materialized (
    select case when c.sender = u then c.receiver else c.sender end as fid
      from public.connections c
     where not explore and c.status = 'accepted' and u in (c.sender, c.receiver)),
  candidates as (
    select p.id as pid, p.created_at as at, p.owner_id = u as mine, i.weight
      from public.pet_posts p
      join public.pets x on x.id = p.pet_id
      join interest i on i.species = x.species
     where (case when explore then p.visibility = 'public' and p.hidden_at is null
                 else p.owner_id = u or (p.hidden_at is null and p.owner_id in (select fid from friends)) end)
       and (not i.hidden or (not explore and p.owner_id = u))
       and not private.are_blocked(u, p.owner_id)
       and p.id <> all (s)
     order by p.created_at desc, p.id
     limit private.setting('feed_candidates')::int),
  scored as (
    select c.pid, c.at,
           extract(epoch from c.at) / 3600
           + case when c.mine then 0 else c.weight * like_h end
           + case when explore then least(pop_h, 6 * ln(1
               + (select count(*) from public.pet_post_likes l where l.post_id = c.pid)
               + (select count(*) from public.pet_post_comments k where k.post_id = c.pid))) else 0 end as score
      from candidates c),
  page as (
    select r.pid, r.score, r.at from scored r
     order by r.score desc, r.at desc, r.pid
     limit least(greatest(coalesce(lim, 20), 1), 50))
  select array_agg(g.pid order by g.score desc, g.at desc, g.pid) into ids from page g;

  return query
  select r.* from private.post_rows(u, coalesce(ids, '{}')) r
   order by array_position(ids, r.id);
end $$;

------------------------------------------------------------------------------
-- 4. Privileges
------------------------------------------------------------------------------
revoke all on function private.known_species(), private.species_interest(uuid) from public, anon, authenticated;
revoke all on function public.my_feed_preferences(), public.set_feed_preferences(text[], text[]),
  public.ranked_feed(text, uuid[], int) from public, anon;
grant execute on function public.my_feed_preferences(), public.set_feed_preferences(text[], text[]),
  public.ranked_feed(text, uuid[], int) to authenticated;

commit;

-- ===== supabase/migrations/030_merchant_maps_link.sql =====
-- 030: Google Maps link on the merchant application form.
--   * merchant_applications.maps_url: optional link pasted by the applicant,
--     so the administrator can open the place in Google Maps while reviewing.
--   * Only Google Maps addresses are accepted, checked by the table itself:
--     an administrator taps this link, so it must not lead anywhere else.
--   * The link is not published. The map still uses the point the owner marks
--     (set_merchant_listing, migration 024).
--   * Older app versions keep working: the new parameter is optional.
-- Safe to run twice.
begin;

create or replace function private.is_google_maps_url(url text) returns boolean
language sql immutable set search_path = '' as $$
  select url is not null and char_length(url) <= 1000
     and url !~ '[[:space:][:cntrl:]<>"\\]'
     and url ~ '^https://((www\.)?google\.(com|co\.id)/maps([/?].*)?|maps\.google\.(com|co\.id)/(maps[/?].*|\?.*)|maps\.app\.goo\.gl/.+|goo\.gl/maps/.+)$'
$$;

alter table public.merchant_applications add column if not exists maps_url text;
alter table public.merchant_applications drop constraint if exists merchant_applications_maps_url_check;
alter table public.merchant_applications add constraint merchant_applications_maps_url_check
  check (maps_url is null or private.is_google_maps_url(maps_url));
-- The applicant may read their own link (row access stays limited by RLS).
grant select (maps_url) on public.merchant_applications to authenticated;

------------------------------------------------------------------------------
-- Submit: same as migration 010, plus maps_url
------------------------------------------------------------------------------
drop function if exists public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text);
create or replace function public.submit_merchant_application(
  business_name text, categories text[], contact_name text, phone text, city text, area text,
  applicant_type text, document_path text,
  email text default null, address text default null, social text default null,
  description text default null, consent_version text default null,
  maps_url text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid; cats text[]; doc text := btrim(document_path);
  maps text := nullif(btrim(maps_url), '');
begin
  if consent_version is null or btrim(consent_version) = '' or char_length(consent_version) > 40 then
    raise exception 'Consent required / Persetujuan wajib diberikan';
  end if;
  if applicant_type is null or applicant_type not in ('individual','company') then
    raise exception 'Choose individual or company / Pilih perorangan atau badan usaha';
  end if;
  if doc is null or doc = '' or split_part(doc, '/', 1) <> u::text
     or not exists (select 1 from storage.objects o where o.bucket_id = 'merchant-docs' and o.name = doc) then
    raise exception 'Identity document required / Dokumen identitas (KTP atau akta) wajib diunggah';
  end if;
  if exists (select 1 from public.merchant_applications a where a.document_path = doc) then
    raise exception 'Document already used / Dokumen sudah dipakai, unggah ulang';
  end if;
  select coalesce(array_agg(distinct c order by c), '{}') into cats from unnest(categories) c;
  if cardinality(cats) = 0 then
    raise exception 'Choose at least one category / Pilih minimal satu kategori';
  end if;
  if maps is not null and not private.is_google_maps_url(maps) then
    raise exception 'Use a Google Maps link / Gunakan link dari Google Maps';
  end if;
  if (select count(*) from public.merchant_applications a
       where a.user_id = u and a.status in ('new','contacted'))
     >= private.setting('max_open_merchant_applications') then
    raise exception 'Too many open applications / Terlalu banyak pendaftaran yang sedang diproses';
  end if;
  perform private.consume('merchant_application', private.setting('max_merchant_applications_per_day'), interval '1 day');
  perform private.purge_merchant_applications();
  insert into public.merchant_applications(user_id, business_name, categories, contact_name, phone, email,
                                           city, area, address, social, description, consent_version,
                                           applicant_type, document_type, document_path, maps_url)
  values (u, btrim(business_name), cats, btrim(contact_name), btrim(phone), nullif(lower(btrim(email)), ''),
          btrim(city), btrim(area), nullif(btrim(address), ''), nullif(btrim(social), ''),
          nullif(btrim(description), ''), btrim(consent_version),
          applicant_type, case applicant_type when 'individual' then 'ktp' else 'akta' end, doc, maps)
  returning id into new_id;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', true, btrim(consent_version));
  return new_id;
end $$;

------------------------------------------------------------------------------
-- Administrator list: same as migration 024, plus maps_url
------------------------------------------------------------------------------
drop function if exists public.admin_merchant_applications(text);
create function public.admin_merchant_applications(status_filter text default null)
returns table(id uuid, business_name text, categories text[], contact_name text, phone text,
              email text, city text, area text, address text, social text, description text,
              applicant_type text, document_type text, document_path text,
              status text, admin_note text, created_at timestamptz, updated_at timestamptz,
              listing_latitude double precision, listing_longitude double precision, is_listed boolean, maps_url text)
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
                  where m.application_id = a.id and m.verification_status = 'verified'),
         a.maps_url
    from public.merchant_applications a
   where status_filter is null or a.status = status_filter
   order by a.created_at desc
   limit 500;
end $$;

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function private.is_google_maps_url(text) from public, anon, authenticated;
-- The table check also runs for changes made with the service role.
grant execute on function private.is_google_maps_url(text) to service_role;
revoke all on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text, text),
  public.admin_merchant_applications(text)
from public, anon;
grant execute on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text, text),
  public.admin_merchant_applications(text)
to authenticated;

commit;

-- ===== supabase/migrations/032_feed_engagement.sql =====
-- 032_feed_engagement.sql — a feed that stays interesting (Pak D, 2026-12-26:
-- "buatkan algoritma juga agar orang bisa tertarik terus melihat feed").
-- Run once AFTER 029 (030 and 031 are separate and not needed). Re-runnable.
-- Same function signatures as 029: app versions that use 029 get the new
-- order without an update; they just do not report what was viewed.
--
-- Added to the order of 029 (likes and dislikes keep the largest weight):
--   * seen before      feed_seen_hours back, so every visit starts with new posts
--   * people           posts of owners I react to or comment on: up to a third
--                      of a liked animal
--   * viewing time     long views teach the interest per animal (with 029's cap)
--   * variety          every further post of the same owner on a page moves
--                      feed_owner_gap_hours back
-- Viewing data is private, kept 60 days, and can be switched off by the user
-- (switching off deletes it and stops all learning; the choice of animals stays).
begin;

insert into private.settings(key, value, note) values
  ('feed_seen_hours',          96, 'How far (hours) a post the viewer already saw moves back.'),
  ('feed_owner_gap_hours',      8, 'How far (hours) each further post of the same owner moves back on a page.'),
  ('feed_view_days',           60, 'Days that viewing data is kept.'),
  ('max_view_reports_per_hour', 400, 'Reports of viewed posts (batches) per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. What I viewed, and the switch
------------------------------------------------------------------------------
create table if not exists public.pet_post_views(
  user_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  seconds int not null check (seconds between 1 and 600),
  viewed_at timestamptz not null default now(),
  primary key (user_id, post_id)
);
create index if not exists pet_post_views_post on public.pet_post_views(post_id);
create index if not exists pet_post_views_at on public.pet_post_views(viewed_at);

-- A row only exists once the user used the switch; default = on.
create table if not exists public.feed_learning(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  enabled boolean not null
);
alter table public.pet_post_views enable row level security;
alter table public.feed_learning enable row level security;
revoke all on public.pet_post_views, public.feed_learning from anon, authenticated;

create or replace function private.feed_learns(u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select l.enabled from public.feed_learning l where l.user_id = u), true)
$$;

create or replace function public.my_feed_learning() returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  return private.feed_learns(private.require_user());
end $$;

create or replace function public.set_feed_learning(enabled boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if enabled is null then raise exception 'Invalid choice / Pilihan tidak valid'; end if;
  perform private.consume('feed_prefs', private.setting('max_feed_prefs_per_hour'), interval '1 hour');
  insert into public.feed_learning(user_id, enabled) values (u, set_feed_learning.enabled)
  on conflict (user_id) do update set enabled = excluded.enabled;
  if not enabled then delete from public.pet_post_views v where v.user_id = u; end if;
end $$;

-- A batch of posts I looked at, with seconds. Own, unknown and no longer
-- visible posts are ignored.
create or replace function public.record_post_views(ids uuid[], seconds int[]) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  if ids is null or seconds is null or cardinality(ids) <> cardinality(seconds) or cardinality(ids) > 50 then
    raise exception 'Too many posts / Terlalu banyak unggahan';
  end if;
  if not private.feed_learns(u) then return; end if;
  perform private.consume('post_views', private.setting('max_view_reports_per_hour'), interval '1 hour');
  delete from public.pet_post_views v
   where v.viewed_at < now() - private.setting('feed_view_days') * interval '1 day';
  insert into public.pet_post_views(user_id, post_id, seconds)
  select u, p.id, least(sum(least(greatest(coalesce(t.s, 1), 1), 120)), 600)::int
    from unnest(record_post_views.ids, record_post_views.seconds) as t(id, s)
    join public.pet_posts p on p.id = t.id
   where p.owner_id <> u and private.can_see_post(u, p.id)
   group by p.id
  on conflict (user_id, post_id) do update
     set seconds = least(public.pet_post_views.seconds + excluded.seconds, 600), viewed_at = now();
end $$;

------------------------------------------------------------------------------
-- 2. Ranking
------------------------------------------------------------------------------
-- As in 029, plus long views (8 s or more, a third of a reaction). Without
-- learning only the chosen likes and dislikes count.
create or replace function private.species_interest(u uuid)
returns table(species text, hidden boolean, weight numeric)
language sql stable security definer set search_path = '' as $$
  with learn as (select private.feed_learns(u) as ok),
  touched as (
    select x.species, sum(t.w) as n
      from (select r.post_id, max(r.w) as w from (
              select l.post_id, 1.0 as w from public.pet_post_likes l
               where l.user_id = u and l.created_at > now() - interval '60 days'
              union all
              select s.post_id, 1.0 from public.pet_post_saves s
               where s.user_id = u and s.created_at > now() - interval '60 days'
              union all
              select v.post_id, 1.0 / 3 from public.pet_post_views v
               where v.user_id = u and v.seconds >= 8 and v.viewed_at > now() - interval '60 days') r
             group by r.post_id) t
      join public.pet_posts p on p.id = t.post_id and p.owner_id <> u
      join public.pets x on x.id = p.pet_id
     where (select ok from learn)
     group by x.species),
  total as (select coalesce(sum(n), 0) as n from touched)
  select k.species,
         coalesce(f.preference, 0) < 0,
         (case when f.preference = 1 then 1 else 0 end)
         + (case when (select ok from learn)
                  and exists (select 1 from public.pets o where o.owner_id = u and o.species = k.species)
                 then 1.0 / 6 else 0 end)
         + coalesce(t.n / greatest(a.n, 10), 0) / 6
    from unnest(private.known_species()) as k(species)
    cross join total a
    left join public.feed_preferences f on f.user_id = u and f.species = k.species
    left join touched t on t.species = k.species
$$;

-- Owners I reacted to or commented on in the last 60 days: 0 .. 1/3.
create or replace function private.owner_interest(u uuid)
returns table(owner_id uuid, weight numeric)
language sql stable security definer set search_path = '' as $$
  select p.owner_id, least(count(*), 10) / 30.0
    from (select l.post_id from public.pet_post_likes l
           where l.user_id = u and l.created_at > now() - interval '60 days'
          union all
          select c.post_id from public.pet_post_comments c
           where c.author_id = u and c.created_at > now() - interval '60 days') t
    join public.pet_posts p on p.id = t.post_id
   where p.owner_id <> u and private.feed_learns(u)
   group by p.owner_id
$$;

create or replace function public.ranked_feed(scope text, seen uuid[] default '{}', lim int default 20)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  s uuid[] := coalesce(seen, '{}');
  explore boolean := scope = 'explore';
  like_h numeric; pop_h numeric := private.setting('feed_popular_hours');
  seen_h numeric := private.setting('feed_seen_hours');
  gap_h numeric := private.setting('feed_owner_gap_hours');
  ids uuid[];
begin
  if scope is null or scope not in ('friends', 'explore') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  if cardinality(s) > 2000 then return; end if;
  if explore then
    perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  end if;
  like_h := private.setting(case when explore then 'feed_like_hours' else 'feed_friend_like_hours' end);

  with interest as materialized (select * from private.species_interest(u)),
  people as materialized (select * from private.owner_interest(u)),
  friends as materialized (
    select case when c.sender = u then c.receiver else c.sender end as fid
      from public.connections c
     where not explore and c.status = 'accepted' and u in (c.sender, c.receiver)),
  candidates as (
    select p.id as pid, p.created_at as at, p.owner_id as oid, p.owner_id = u as mine, i.weight
      from public.pet_posts p
      join public.pets x on x.id = p.pet_id
      join interest i on i.species = x.species
     where (case when explore then p.visibility = 'public' and p.hidden_at is null
                 else p.owner_id = u or (p.hidden_at is null and p.owner_id in (select fid from friends)) end)
       and (not i.hidden or (not explore and p.owner_id = u))
       and not private.are_blocked(u, p.owner_id)
       and p.id <> all (s)
     order by p.created_at desc, p.id
     limit private.setting('feed_candidates')::int),
  scored as (
    select c.pid, c.at, c.oid,
           extract(epoch from c.at) / 3600
           + case when c.mine then 0 else (c.weight + coalesce(o.weight, 0)) * like_h end
           - case when v.post_id is null then 0 else seen_h end
           + case when explore then least(pop_h, 6 * ln(1
               + (select count(*) from public.pet_post_likes l where l.post_id = c.pid)
               + (select count(*) from public.pet_post_comments k where k.post_id = c.pid))) else 0 end as score
      from candidates c
      left join people o on o.owner_id = c.oid
      left join public.pet_post_views v on v.user_id = u and v.post_id = c.pid
           and v.viewed_at > now() - private.setting('feed_view_days') * interval '1 day'),
  varied as (
    select d.pid, d.at,
           d.score - gap_h * (row_number() over (partition by d.oid order by d.score desc, d.at desc, d.pid) - 1) as score
      from scored d),
  page as (
    select r.pid, r.score, r.at from varied r
     order by r.score desc, r.at desc, r.pid
     limit least(greatest(coalesce(lim, 20), 1), 50))
  select array_agg(g.pid order by g.score desc, g.at desc, g.pid) into ids from page g;

  return query
  select r.* from private.post_rows(u, coalesce(ids, '{}')) r
   order by array_position(ids, r.id);
end $$;

------------------------------------------------------------------------------
-- 3. Privileges
------------------------------------------------------------------------------
revoke all on function private.feed_learns(uuid), private.species_interest(uuid), private.owner_interest(uuid)
  from public, anon, authenticated;
revoke all on function public.my_feed_learning(), public.set_feed_learning(boolean),
  public.record_post_views(uuid[], int[]), public.ranked_feed(text, uuid[], int) from public, anon;
grant execute on function public.my_feed_learning(), public.set_feed_learning(boolean),
  public.record_post_views(uuid[], int[]), public.ranked_feed(text, uuid[], int) to authenticated;

commit;

-- ===== supabase/migrations/033_search.sql =====
-- 033_search.sql — one search page (Pak D, 2026-12-26: "siapkan fitur search
-- juga"): people, pets and posts. Communities, merchants and hashtags use the
-- functions that already exist (list_communities, map_merchants,
-- search_post_tags).
-- Run once AFTER 001-028 (023, 025, 026 and 029-032 are separate and not needed).
-- Written to be safely re-runnable. Older app versions keep working.
--
-- Who and what can be found:
--   * Posts: public ones, mine and my accepted friends'. Never hidden posts,
--     never blocked users, and never through the 100 m map rule or a pending
--     request (a search result must not reveal who is nearby).
--   * Pets: mine, my friends', and pets shown in a post I can find. Breed is
--     matched only for my own and my friends' pets.
--   * People: my friends, and people who switched on "findable by name"
--     (default OFF, recorded in private.consent_log).
--   * A friend request to somebody found by name does NOT open their profile
--     while it is pending (other requests do, see private.can_view).
begin;

insert into private.settings(key, value, note) values
  ('max_app_search_per_hour', 600, 'Search page requests per account per hour (three per search).')
on conflict (key) do nothing;
-- The search page also asks map_merchants, while the user types.
update private.settings set value = 400 where key = 'max_merchant_search_per_hour' and value = 120;

------------------------------------------------------------------------------
-- 1. Opt-in: findable by name
------------------------------------------------------------------------------
alter table public.profiles add column if not exists name_searchable boolean not null default false;

create or replace function public.set_name_searchable(enabled boolean, consent_version text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text := btrim(coalesce(consent_version, ''));
begin
  if enabled is null or char_length(v) not between 1 and 40 then
    raise exception 'Invalid choice / Pilihan tidak valid';
  end if;
  update public.profiles p set name_searchable = enabled where p.id = u and p.name_searchable <> enabled;
  if found then
    insert into private.consent_log(user_id, purpose, granted, consent_version)
      values (u, 'name_search', enabled, v);
  end if;
end $$;

-- The profile photo of a findable person (and only that file) is readable.
create or replace function public.can_read_search_avatar(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.profiles p
     where p.avatar_path = p_name and p.name_searchable
       and p_name like p.id::text || '/%'
       and not private.are_blocked(auth.uid(), p.id))
$$;
drop policy if exists pet_media_search_avatar on storage.objects;
create policy pet_media_search_avatar on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_read_search_avatar(name));

------------------------------------------------------------------------------
-- 2. Friend requests to people found by name
------------------------------------------------------------------------------
alter table public.connections add column if not exists via_search boolean not null default false;

-- As in 013; a request sent from the search page opens nothing for its sender
-- until it is accepted.
create or replace function private.can_view(viewer uuid, target uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare st text; a extensions.geography; b extensions.geography;
begin
  if viewer is null or target is null then return false; end if;
  if viewer = target then return true; end if;
  if private.are_blocked(viewer, target) then return false; end if;
  st := private.connection_status(viewer, target);
  if st = 'accepted' then return true; end if;
  if st = 'pending' and not exists (select 1 from public.connections c
                                     where c.sender = viewer and c.receiver = target and c.via_search) then
    return true;
  end if;
  a := private.my_position(viewer);
  b := private.my_position(target);
  return a is not null and b is not null
     and extensions.st_dwithin(a, b, private.setting('stranger_radius_m'))
     and private.strangers_around(viewer, a) >= private.setting('stranger_min_group');
end $$;

-- As in 007, and also allowed for people who are findable by name.
create or replace function public.request_connection(target uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); st text; known boolean;
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  known := private.can_view(u, target)
           or exists (select 1 from private.contact_matches m
                       where m.user_id = u and m.target = target and m.expires_at > now());
  if private.are_blocked(u, target)
     or not (known or exists (select 1 from public.profiles p where p.id = target and p.name_searchable)) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  perform private.consume('connect', private.setting('max_connection_requests_per_day'), interval '1 day');
  update public.connections set status = 'accepted'
   where sender = target and receiver = u and status = 'pending';
  if found then return 'accepted'; end if;
  st := private.connection_status(u, target);
  if st is not null then
    if st = 'declined' then return 'pending'; end if;  -- do not reveal a decline
    return st;
  end if;
  insert into public.connections(sender, receiver, status, via_search) values (u, target, 'pending', not known)
    on conflict do nothing;
  return 'pending';
end $$;

------------------------------------------------------------------------------
-- 3. Matching
------------------------------------------------------------------------------
-- "  Kucing  Lucu " -> {kucing,lucu}: every word must match (any order).
create or replace function private.search_words(q text) returns text[]
language plpgsql immutable set search_path = '' as $$
declare c text := lower(btrim(coalesce(q, '')));
begin
  if char_length(c) not between 2 and 60 or c ~ '[[:cntrl:]]' then
    raise exception 'Type 2-60 characters / Ketik 2-60 karakter';
  end if;
  return array(select distinct w from regexp_split_to_table(c, '\s+') w where w not in ('', '#') limit 8);
end $$;

create or replace function private.like_word(w text) returns text
language sql immutable set search_path = '' as $$
  select '%' || replace(replace(replace(w, '\', '\\'), '%', '\%'), '_', '\_') || '%'
$$;

-- Species meant by a word, in both app languages. Beginnings count from three
-- letters on ("kuc"). 
create or replace function private.species_for_word(w text) returns text[]
language sql immutable set search_path = '' as $$
  select coalesce(array_agg(distinct k.species), '{}')
    from (values ('Dog','anjing'), ('Dog','dog'), ('Dog','dogs'), ('Cat','kucing'), ('Cat','cat'), ('Cat','cats'),
                 ('Rabbit','kelinci'), ('Rabbit','rabbit'), ('Rabbit','rabbits'), ('Hamster','hamster'),
                 ('Hedgehog','landak'), ('Hedgehog','hedgehog'), ('SugarGlider','sugar'), ('SugarGlider','glider'),
                 ('SugarGlider','sugarglider'), ('Bird','burung'), ('Bird','bird'), ('Bird','birds'),
                 ('Turtle','kura-kura'), ('Turtle','kurakura'), ('Turtle','turtle'),
                 ('Reptile','reptil'), ('Reptile','reptile'), ('Fish','ikan'), ('Fish','fish')) k(species, word)
   where k.word = ltrim(w, '#') or (char_length(ltrim(w, '#')) >= 3 and starts_with(k.word, ltrim(w, '#')))
$$;

-- Every word occurs in the text or names the species.
create or replace function private.words_match(words text[], body text, species text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(cardinality(words), 0) > 0
     and not exists (select 1 from unnest(words) w
                      where not (coalesce(body, '') ilike private.like_word(w)
                                 or coalesce(species = any(private.species_for_word(w)), false)))
$$;

-- May this post be found? (Same rule as posts_by_tag.)
create or replace function private.post_findable(viewer uuid, owner uuid, vis text, hidden timestamptz)
returns boolean
language sql stable security definer set search_path = '' as $$
  select viewer = owner
      or (hidden is null and (vis = 'public' or private.are_friends(viewer, owner))
          and not private.are_blocked(viewer, owner))
$$;

------------------------------------------------------------------------------
-- 4. Search
------------------------------------------------------------------------------
create or replace function public.search_people(q text, lim int default 20)
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); words text[] := private.search_words(q);
begin
  perform private.consume('app_search', private.setting('max_app_search_per_hour'), interval '1 hour');
  return query
  select p.id, p.display_name, p.avatar_path,
         case when c.status = 'accepted' then 'accepted'
              when c.status = 'pending' and c.receiver = u then 'pending_received'
              when c.status is not null then 'pending_sent'  -- also declined: not revealed
              else 'none' end
    from public.profiles p
    left join lateral (select x.status, x.receiver from public.connections x
                        where (x.sender = u and x.receiver = p.id) or (x.sender = p.id and x.receiver = u)
                        order by x.status = 'accepted' desc limit 1) c on true
   where p.id <> u
     and (p.name_searchable or c.status = 'accepted')
     and private.words_match(words, p.display_name, null)
     and not private.are_blocked(u, p.id)
   order by c.status is not distinct from 'accepted' desc,
            starts_with(lower(p.display_name), words[1]) desc, p.display_name, p.id
   limit least(greatest(coalesce(lim, 20), 1), 50);
end $$;

create or replace function public.search_pets(q text, lim int default 20)
returns table(pet_id uuid, pet_name text, species text, owner_id uuid, owner_name text,
              photo_path text, cover_path text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); words text[] := private.search_words(q);
begin
  perform private.consume('app_search', private.setting('max_app_search_per_hour'), interval '1 hour');
  return query
  select x.id, x.name, x.species, x.owner_id, o.display_name,
         case when r.close then x.photo_path end,
         case when l.kind = 'video' then l.thumb_path else l.media_path end
    from public.pets x
    join public.profiles o on o.id = x.owner_id
    cross join lateral (select x.owner_id = u or private.are_friends(u, x.owner_id) as close) r
    left join lateral (
      select p.kind, p.media_path, p.thumb_path, p.created_at from public.pet_posts p
       where p.pet_id = x.id and private.post_findable(u, p.owner_id, p.visibility, p.hidden_at)
       order by p.created_at desc, p.id limit 1) l on true
   where (r.close or l.kind is not null)
     and private.words_match(words, case when r.close then concat_ws(' ', x.name, x.breed) else x.name end, x.species)
     and not private.are_blocked(u, x.owner_id)
   order by starts_with(lower(x.name), words[1]) desc, r.close desc, l.created_at desc nulls last, x.name, x.id
   limit least(greatest(coalesce(lim, 20), 1), 50);
end $$;

-- Newest first, paged with "before". Words are looked up in the caption, the
-- pet's name and the kind of animal.
create or replace function public.search_posts(q text, before timestamptz default null, lim int default 30)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); words text[] := private.search_words(q);
begin
  perform private.consume('app_search', private.setting('max_app_search_per_hour'), interval '1 hour');
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p join public.pets x on x.id = p.pet_id
     where (before is null or p.created_at < before)
       and private.words_match(words, concat_ws(' ', x.name, p.caption), x.species)
       and private.post_findable(u, p.owner_id, p.visibility, p.hidden_at)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 50)));
end $$;

------------------------------------------------------------------------------
-- 5. Privileges
------------------------------------------------------------------------------
revoke all on function
  private.can_view(uuid, uuid), private.search_words(text), private.like_word(text),
  private.species_for_word(text), private.words_match(text[], text, text),
  private.post_findable(uuid, uuid, text, timestamptz)
from public, anon, authenticated;
revoke all on function
  public.set_name_searchable(boolean, text), public.can_read_search_avatar(text), public.request_connection(uuid),
  public.search_people(text, int), public.search_pets(text, int), public.search_posts(text, timestamptz, int)
from public, anon;
grant execute on function
  public.set_name_searchable(boolean, text), public.can_read_search_avatar(text), public.request_connection(uuid),
  public.search_people(text, int), public.search_pets(text, int), public.search_posts(text, timestamptz, int)
to authenticated;

commit;

-- ===== supabase/migrations/034_merchant_subscription.sql =====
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

-- ===== supabase/migrations/035_signup_consent.sql =====
-- 035_signup_consent.sql — every new account agrees to the Terms & Conditions
-- and the Privacy Policy (Pak D 2026-12-27: "setiap user baru harus centang
-- dulu persetujuan privacy").
-- Run once AFTER 001-034. Written to be safely re-runnable. Older app versions
-- keep working (they do not ask).
--
--   * Email sign-up: the box is on the sign-up screen. The version ticked is
--     sent as sign-up metadata and logged when the account is created.
--   * Google, Facebook, Apple: the account is created without a form, so the
--     app asks on the first sign-in, before anything else opens.
--   * Accounts that existed before this migration are not asked.
-- Evidence (who, version, when) is kept in private.consent_log.
begin;

-- "New" starts when this migration first runs; a re-run keeps the first time.
insert into private.settings(key, value, note) values
  ('signup_consent_from', extract(epoch from now()),
   'Accounts created from this time (epoch seconds) must agree to the terms and privacy policy.')
on conflict (key) do nothing;

create index if not exists consent_log_user_purpose on private.consent_log(user_id, purpose);

create or replace function private.has_policy_consent(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.consent_log c
                  where c.user_id = p_user and c.purpose = 'terms_privacy' and c.granted)
$$;

-- True when the app must show the consent screen to the signed-in user.
create or replace function public.policy_consent_needed() returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return not private.has_policy_consent(u) and exists (
    select 1 from auth.users a
     where a.id = u
       and extract(epoch from a.created_at) >=
           (select s.value from private.settings s where s.key = 'signup_consent_from'));
end $$;

create or replace function public.accept_policies(consent_version text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text := btrim(coalesce(consent_version, ''));
begin
  if char_length(v) not between 1 and 40 then
    raise exception 'Invalid choice / Pilihan tidak valid';
  end if;
  -- One row per version: a double tap or a retry adds nothing.
  perform pg_advisory_xact_lock(hashtextextended('policy_consent:' || u::text, 0));
  if not exists (select 1 from private.consent_log c
                  where c.user_id = u and c.purpose = 'terms_privacy'
                    and c.granted and c.consent_version = v) then
    insert into private.consent_log(user_id, purpose, granted, consent_version)
      values (u, 'terms_privacy', true, v);
  end if;
end $$;

create or replace function private.log_signup_consent() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v text := btrim(coalesce(to_jsonb(new) -> 'raw_user_meta_data' ->> 'policy_consent', ''));
begin
  if char_length(v) between 1 and 40 then
    insert into private.consent_log(user_id, purpose, granted, consent_version)
      values (new.id, 'terms_privacy', true, v);
  end if;
  return new;
exception when others then
  -- Never block a sign-up; the app then asks on the first sign-in.
  raise warning 'log_signup_consent failed: %', sqlerrm;
  return new;
end $$;

drop trigger if exists log_signup_consent on auth.users;
create trigger log_signup_consent after insert on auth.users
  for each row execute function private.log_signup_consent();

revoke all on function private.has_policy_consent(uuid), private.log_signup_consent()
  from public, anon, authenticated;
revoke all on function public.policy_consent_needed(), public.accept_policies(text) from public, anon;
grant execute on function public.policy_consent_needed(), public.accept_policies(text) to authenticated;

commit;

-- ===== supabase/migrations/036_community_photo.sql =====
-- 036_community_photo.sql — profile picture for a community (Pak D,
-- 2026-12-27: "untuk communities, ada pilihan untuk upload gambar profile
-- communities tersebut").
-- Run once AFTER 001-034 (035 is separate and not needed). Written to be
-- safely re-runnable. Older app versions keep working.
--
-- Rules
--   * Only the owner of a community sets, replaces or removes its picture.
--   * The file is in the existing private bucket pet-media, in the owner's own
--     folder: <owner_id>/community/<file>.jpg (004 policies for writing).
--   * Everybody who can find the community (signed in, not blocked with the
--     owner) sees the picture, also before joining.
--   * Logos are fine: the animal check (028) is only for posts in tab Anabul.
--   * Reports: after community_photo_hide_report_count different trusted
--     reporters (015 rule) the picture is hidden until the owner sets another
--     one or an administrator shows it again:
--       update public.communities set photo_hidden_at = null where id = '...';
--   * When a community passes to another owner (008 L5), the picture goes: the
--     file belongs to the account that leaves.
begin;

insert into private.settings(key, value, note) values
  ('community_photo_hide_report_count', 3, 'Different trusted reporters before a community picture is hidden.'),
  ('community_photo_max_bytes', 3145728, 'Max size of a community picture (bytes).')
on conflict (key) do nothing;

alter table public.communities add column if not exists photo_path text;
alter table public.communities add column if not exists photo_hidden_at timestamptz;
alter table public.communities drop constraint if exists communities_photo_of_owner;
alter table public.communities add constraint communities_photo_of_owner
  check (photo_path is null or photo_path like owner::text || '/community/%');
create unique index if not exists communities_photo_path on public.communities(photo_path);

create or replace function private.clear_photo_of_old_owner() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.owner is distinct from old.owner then
    new.photo_path := null;
    new.photo_hidden_at := null;
  end if;
  return new;
end $$;
drop trigger if exists communities_clear_photo on public.communities;
create trigger communities_clear_photo before update of owner on public.communities
  for each row execute function private.clear_photo_of_old_owner();

------------------------------------------------------------------------------
-- 1. Reading the file
------------------------------------------------------------------------------
create or replace function public.can_read_community_photo(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
     and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and exists (select 1 from public.communities c
                  where c.photo_path = p_name
                    and c.photo_hidden_at is null
                    and not private.are_blocked(auth.uid(), c.owner))
$$;

drop policy if exists community_photo_read on storage.objects;
create policy community_photo_read on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_read_community_photo(name));

------------------------------------------------------------------------------
-- 2. Set, replace or remove (null). Returns the previous path, so the app can
--    delete that file.
------------------------------------------------------------------------------
create or replace function public.set_community_photo(community uuid, path text) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); previous text; sz bigint; mime text;
begin
  select c.photo_path into previous from public.communities c
   where c.id = community and c.owner = u for update;
  if not found then
    raise exception 'Only the owner can edit / Hanya pemilik yang dapat mengubah';
  end if;
  if path is not distinct from previous then return null; end if;
  if path is not null then
    if path not like u::text || '/community/%' then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
    select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
           lower(coalesce(o.metadata ->> 'mimetype', ''))
      into sz, mime
      from storage.objects o where o.bucket_id = 'pet-media' and o.name = path;
    if sz is null then
      raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi';
    end if;
    if mime <> 'image/jpeg' or sz > private.setting('community_photo_max_bytes') then
      raise exception 'Photo must be JPEG up to 3 MB / Foto harus JPEG maks. 3 MB';
    end if;
    if exists (select 1 from public.communities c where c.photo_path = path) then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
  end if;
  perform private.consume('community_edit', private.setting('max_community_edits_per_day'), interval '1 day');
  update public.communities c set photo_path = path, photo_hidden_at = null where c.id = community;
  return previous;
end $$;

------------------------------------------------------------------------------
-- 3. Report
------------------------------------------------------------------------------
create or replace function public.report_community_photo(community uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); own uuid; photo text; mark text; n int;
begin
  select c.owner, c.photo_path into own, photo from public.communities c
   where c.id = community and c.photo_path is not null and c.photo_hidden_at is null;
  if own is null or private.are_blocked(u, own) then
    raise exception 'Picture not found / Gambar tidak ditemukan';
  end if;
  if own = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1700 then
    raise exception 'Reason required (max 1700 characters) / Alasan wajib (maks. 1700 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  mark := '[community ' || community::text || ' photo ' || photo || '] ';
  insert into public.reports(reporter, target, reason) values (u, own, mark || btrim(reason));
  select count(distinct r.reporter) into n from public.reports r
   where r.target = own and starts_with(r.reason, mark) and private.trusted_reporter(r.reporter);
  if n >= private.setting('community_photo_hide_report_count') then
    update public.communities c set photo_hidden_at = now() where c.id = community;
  end if;
end $$;

------------------------------------------------------------------------------
-- 4. The list also returns the picture (return type changes: drop first)
------------------------------------------------------------------------------
drop function if exists public.list_communities(text);
create function public.list_communities(search text)
returns table(id uuid, name text, description text, member_count bigint, is_member boolean, is_owner boolean,
              photo_path text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, c.description,
         (select count(*) from public.community_members m where m.community_id = c.id),
         private.is_member(c.id, auth.uid()),
         c.owner = auth.uid(),
         case when c.photo_hidden_at is null then c.photo_path end
    from public.communities c
   where auth.uid() is not null
     and (search is null or btrim(search) = '' or c.name ilike '%' || btrim(search) || '%')
     and not private.are_blocked(auth.uid(), c.owner)
   order by private.is_member(c.id, auth.uid()) desc, 4 desc, c.name
   limit 100
$$;

------------------------------------------------------------------------------
-- 5. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_read_community_photo(text), public.set_community_photo(uuid, text),
  public.report_community_photo(uuid, text), public.list_communities(text)
from public, anon;
grant execute on function
  public.can_read_community_photo(text), public.set_community_photo(uuid, text),
  public.report_community_photo(uuid, text), public.list_communities(text)
to authenticated;
revoke all on function private.clear_photo_of_old_owner() from public, anon, authenticated;

commit;

-- ===== supabase/migrations/037_member_discounts.sql =====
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

-- ===== supabase/migrations/038_photo_check_switch.sql =====
-- 038_photo_check_switch.sql — the switch of the animal check works everywhere
-- (Pak D 2026-12-28: a clear photo of a dressed-up poodle was refused, "kalau
-- gak hilangkan dulu restriction tersebut"). Run once AFTER 028. Re-runnable.
--
-- * post_photo_check = 0 now also makes the Edge Function answer "passes". The
--   app removes a photo as soon as the function refuses it, so until now the
--   lowest score had to be set to 0 as well.
-- * The lowest score goes with the new model of the same release
--   (docs/ANIMAL_CHECK.md). This does not turn the check on or off.
begin;

update private.settings set value = 0.6
 where key = 'post_photo_min_score' and value = 0;

create or replace function public.admin_record_post_photo(p_name text, p_object uuid, p_score numeric)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare ok boolean := private.setting('post_photo_check') = 0
                   or p_score >= private.setting('post_photo_min_score');
begin
  insert into private.post_photo_checks(object_id, score, has_animal) values (p_object, p_score, ok)
  on conflict (object_id) do update set score = excluded.score, has_animal = excluded.has_animal, checked_at = now();
  -- Verdicts are needed only between the upload and the post.
  delete from private.post_photo_checks c where c.checked_at < now() - interval '30 days';
  if private.post_object_id(p_name) = p_object then
    if ok then
      update public.pet_posts p set hidden_at = null, hidden_reason = null
       where p.media_path = p_name and p.hidden_reason = 'photo_check';
    else
      update public.pet_posts p set hidden_reason = 'no_animal'
       where p.media_path = p_name and p.hidden_reason = 'photo_check';
    end if;
  end if;
  return ok;
end $$;

commit;

-- ===== supabase/migrations/039_community_creation_rule.sql =====
-- 039_community_creation_rule.sql — who may create a community (Pak D,
-- 2026-12-28: "keep komunitas existing, buka kesempatan untuk 10 user lagi
-- membuat komunitas baru, setelah itu hanya orang dengan minimal 50 friends
-- yang bisa membuat komunitas"; "tidak ada minimal friend kalau premium").
-- Run once AFTER 001-037. Written to be safely re-runnable. Older app versions
-- keep working: they show the server's message when somebody may not create.
--
-- Rules
--   * Existing communities stay as they are, also when their owner has fewer
--     friends. Joining, editing and passing on a community do not change.
--   * Premium members, and users with at least community_min_friends accepted
--     friends, may always create one (within the limits of 007).
--   * Everybody else uses one of the community_open_slots places: one community
--     per account. A place stays used when the community or the account is
--     deleted.
--   * Both numbers can be changed without an app update; the app shows the
--     current values:
--       update private.settings set value = 100 where key = 'community_min_friends';
--       update private.settings set value = 20  where key = 'community_open_slots';
--     community_open_slots is the total since this migration, not what is left.
begin;

insert into private.settings(key, value, note) values
  ('community_open_slots', 10, 'Accounts that may create a community without the friends minimum (total, not remaining).'),
  ('community_min_friends', 50, 'Accepted friends needed to create a community once the open places are used.')
on conflict (key) do nothing;

create table if not exists private.community_open_slot_uses(
  id bigint generated always as identity primary key,
  -- Empty after the account is deleted, so the place stays used.
  user_id uuid unique references auth.users(id) on delete set null,
  used_at timestamptz not null default now()
);
revoke all on private.community_open_slot_uses from public, anon, authenticated;

create or replace function private.friend_count(u uuid) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.connections c
   where c.status = 'accepted' and u in (c.sender, c.receiver)
$$;

------------------------------------------------------------------------------
-- 1. What the app shows at "Buat komunitas" (only about the caller)
------------------------------------------------------------------------------
create or replace function public.community_creation_status() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  premium boolean := public.is_premium();
  friends int := private.friend_count(u);
  min_friends int := private.setting('community_min_friends');
  slots int := private.setting('community_open_slots');
  slots_left int;
  slot_used boolean;
begin
  select greatest(slots - count(*), 0), coalesce(bool_or(s.user_id = u), false)
    into slots_left, slot_used
    from private.community_open_slot_uses s;
  return jsonb_build_object(
    'allowed', premium or friends >= min_friends or (slots_left > 0 and not slot_used),
    'premium', premium,
    'friends', friends,
    'min_friends', min_friends,
    'slots_left', slots_left,
    'slot_used', slot_used);
end $$;

------------------------------------------------------------------------------
-- 2. create_community as in 008, plus the rule
------------------------------------------------------------------------------
create or replace function public.create_community(name text, description text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  u uuid := private.require_user(); new_id uuid; clean text;
  min_friends int := private.setting('community_min_friends');
begin
  clean := regexp_replace(btrim(coalesce(name, '')), '\s+', ' ', 'g');
  if char_length(clean) not between 3 and 60 then
    raise exception 'Name must be 3-60 characters / Nama 3-60 karakter';
  end if;
  if private.is_reserved_name(clean) then
    raise exception 'Name not allowed / Nama tidak diizinkan';
  end if;
  if description is not null and char_length(description) > 500 then
    raise exception 'Description max 500 characters / Deskripsi maks. 500 karakter';
  end if;
  if (select count(*) from public.communities c where c.owner = u) >= private.setting('max_communities_owned') then
    raise exception 'Community limit reached / Batas komunitas tercapai';
  end if;
  if exists (select 1 from public.communities c where private.normal_name(c.name) = private.normal_name(clean)) then
    raise exception 'Name already used / Nama sudah dipakai';
  end if;
  perform private.consume('community_create', private.setting('max_communities_created_per_day'), interval '1 day');
  if not public.is_premium() and private.friend_count(u) < min_friends then
    -- One at a time, so that two people cannot both take the last place.
    perform pg_advisory_xact_lock(hashtextextended('community_open_slots', 0));
    if exists (select 1 from private.community_open_slot_uses s where s.user_id = u)
       or (select count(*) from private.community_open_slot_uses) >= private.setting('community_open_slots') then
      -- No mention of Premium: the iOS app may not name it while it is not on sale.
      raise exception 'You need at least % friends to create a community / Perlu minimal % teman untuk membuat komunitas',
        min_friends, min_friends;
    end if;
    insert into private.community_open_slot_uses(user_id) values (u);
  end if;
  insert into public.communities(name, description, owner)
    values (clean, nullif(btrim(coalesce(description, '')), ''), u) returning id into new_id;
  insert into public.community_members(community_id, user_id, role) values (new_id, u, 'owner');
  return new_id;
end $$;

------------------------------------------------------------------------------
-- 3. Privileges
------------------------------------------------------------------------------
revoke all on function public.community_creation_status(), public.create_community(text, text) from public, anon;
grant execute on function public.community_creation_status(), public.create_community(text, text) to authenticated;
revoke all on function private.friend_count(uuid) from public, anon, authenticated;

commit;

-- ===== supabase/migrations/040_community_media_events.sql =====
-- 040_community_media_events.sql — photos, videos, announcements, a calendar,
-- meet-up invitations with answers, polls, pinned messages, an album, admins
-- and rules in communities (Pak D, 2026-12-28: "di chat communities, tambahkan
-- fitur untuk upload foto, video, announcement", "calendar, ajakan ngumpul
-- dll" and "jalankan semua, sampai nomor 5").
-- Run once AFTER 001-039. Written to be safely re-runnable. Older app versions
-- keep working: they show a short text in place of the new messages.
--
-- Rules
--   * Every member can send photos and videos, invite to a meet-up and start a
--     poll. The owner can make members admin. Owner and admins ("managers")
--     post announcements, pin messages, write the rules, delete messages,
--     cancel meet-ups, close polls and remove members. Admins cannot act
--     against the owner or another admin, and only the owner appoints admins.
--   * Polls show numbers only, never who voted for what.
--   * Files are in the private bucket community-media under <author>/c/...
--     (photo or video) and <author>/t/... (video cover). Only members read
--     them. The server checks type, size and the storage budgets.
--   * The animal check (028) does not apply: chat also needs maps and posters.
--   * After community_content_hide_report_count different trusted reporters
--     (015 rule) a photo, video, poll or meet-up is hidden. Show it again:
--       update public.community_posts set hidden_at = null where id = '...';
--       update public.community_events set hidden_at = null where id = '...';
--   * A new or moved meet-up also appears in the chat, as a message.
begin;

insert into private.settings(key, value, note) values
  ('community_content_hide_report_count', 3,  'Different trusted reporters before a photo, video, poll or meet-up in a community is hidden.'),
  ('max_community_photos_per_day',       40,  'Photos sent to communities per account per 24 h.'),
  ('max_community_videos_per_day',        5,  'Videos sent to communities per account per 24 h.'),
  ('max_community_announcements_per_day', 10, 'Announcements per account per 24 h.'),
  ('max_community_events_per_day',        5,  'New meet-ups per account per 24 h.'),
  ('max_community_event_edits_per_day',   20, 'Meet-up edits per account per 24 h.'),
  ('max_event_answers_per_hour',          60, 'Meet-up answers per account per hour.'),
  ('max_community_polls_per_day',        10, 'New polls per account per 24 h.'),
  ('max_poll_votes_per_hour',            60, 'Poll votes per account per hour.'),
  ('max_community_pins',                  3, 'Pinned messages per community; pinning one more unpins the oldest.'),
  ('max_community_admins',               10, 'Admins per community.'),
  ('max_community_storage_mb_user',       50, 'Photos and videos in communities per account (MB).'),
  ('max_community_storage_mb_total',      150,'Photos and videos in all communities (MB). Free plan = 1 GB for everything; raise after upgrading.'),
  ('community_media_pending_max',         6,  'Files in community-media per account not attached to a message.'),
  ('community_uploads_per_hour',          40, 'Files uploaded to community-media per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Admins and rules
------------------------------------------------------------------------------
alter table public.community_members drop constraint if exists community_members_role_check;
alter table public.community_members add constraint community_members_role_check
  check (role in ('owner', 'admin', 'member'));
alter table public.communities add column if not exists rules text;
alter table public.communities drop constraint if exists communities_rules_length;
alter table public.communities add constraint communities_rules_length
  check (rules is null or char_length(rules) between 1 and 2000);
drop trigger if exists tolak_kata_kasar on public.communities;
create trigger tolak_kata_kasar before insert or update on public.communities
  for each row execute function private.tolak_kata_kasar('name:nama', 'description:teks', 'rules:teks');

create or replace function private.community_role(c uuid, u uuid) returns text
language sql stable security definer set search_path = '' as $$
  select m.role from public.community_members m where m.community_id = c and m.user_id = u
$$;
create or replace function private.is_manager(c uuid, u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(private.community_role(c, u) in ('owner', 'admin'), false)
$$;
-- The owner acts on everybody else, an admin only on ordinary members (or on
-- somebody who already left).
create or replace function private.can_manage(c uuid, u uuid, other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select u is distinct from other
     and case private.community_role(c, u)
           when 'owner' then true
           when 'admin' then coalesce(private.community_role(c, other), 'member') = 'member'
           else false end
$$;

create or replace function public.set_community_admin(community uuid, member uuid, admin boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if private.community_role(community, u) is distinct from 'owner' then
    raise exception 'Only the owner can do this / Hanya pemilik yang dapat melakukan ini';
  end if;
  if member is null or member = u or not private.is_member(community, member) then
    raise exception 'Invalid target / Target tidak valid';
  end if;
  perform 1 from public.communities c where c.id = community for update;
  if coalesce(admin, false)
     and (select count(*) from public.community_members m
           where m.community_id = community and m.role = 'admin' and m.user_id <> member)
         >= private.setting('max_community_admins') then
    raise exception 'Admin limit reached / Batas jumlah admin tercapai';
  end if;
  update public.community_members m set role = case when coalesce(admin, false) then 'admin' else 'member' end
   where m.community_id = community and m.user_id = member;
end $$;

create or replace function public.set_community_rules(community uuid, rules text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); txt text := nullif(btrim(coalesce(rules, '')), '');
begin
  if not private.is_manager(community, u) then
    raise exception 'Only the owner or an admin can do this / Hanya pemilik atau admin yang dapat melakukan ini';
  end if;
  if char_length(txt) > 2000 then raise exception 'Rules max 2000 characters / Aturan maks. 2000 karakter'; end if;
  perform private.consume('community_edit', private.setting('max_community_edits_per_day'), interval '1 day');
  update public.communities c set rules = txt where c.id = community;
end $$;

-- Replaces 008: admins too.
create or replace function public.remove_community_member(community uuid, member uuid, ban boolean default true)
returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.is_manager(community, u) then
    raise exception 'Only the owner or an admin can remove members / Hanya pemilik atau admin yang dapat mengeluarkan anggota';
  end if;
  if member is null or not private.can_manage(community, u, member) then
    raise exception 'Invalid target / Target tidak valid';
  end if;
  perform private.consume('community_remove', private.setting('max_community_removals_per_day'), interval '1 day');
  delete from public.community_members where community_id = community and user_id = member;
  if coalesce(ban, true) then
    insert into public.community_bans(community_id, user_id, banned_by) values (community, member, u)
      on conflict do nothing;
  end if;
end $$;

create or replace function public.community_member_list(community uuid)
returns table(user_id uuid, display_name text, avatar_path text, role text, joined_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select m.user_id, p.display_name, p.avatar_path, m.role, m.joined_at
    from public.community_members m
    join public.profiles p on p.id = m.user_id
   where m.community_id = community
     and private.is_member(community, auth.uid())
     and not private.are_blocked(auth.uid(), m.user_id)
   order by case m.role when 'owner' then 0 when 'admin' then 1 else 2 end, m.joined_at
   limit 500
$$;

-- Replaces 008: an admin inherits the community before other members.
create or replace function private.handover_communities() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record; heir uuid;
begin
  for r in select c.id from public.communities c where c.owner = old.id loop
    select m.user_id into heir from public.community_members m
     where m.community_id = r.id and m.user_id <> old.id
     order by (m.role = 'admin') desc, m.joined_at limit 1;
    if heir is not null then
      update public.communities set owner = heir where id = r.id;
      update public.community_members set role = 'owner' where community_id = r.id and user_id = heir;
    end if;
  end loop;
  return old;
end $$;

-- 036 plus my role and the rules (return type changes: drop first).
drop function if exists public.list_communities(text);
create function public.list_communities(search text)
returns table(id uuid, name text, description text, member_count bigint, is_member boolean, is_owner boolean,
              photo_path text, is_admin boolean, rules text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, c.description,
         (select count(*) from public.community_members m where m.community_id = c.id),
         private.is_member(c.id, auth.uid()),
         c.owner = auth.uid(),
         case when c.photo_hidden_at is null then c.photo_path end,
         coalesce(private.community_role(c.id, auth.uid()) = 'admin', false),
         c.rules
    from public.communities c
   where auth.uid() is not null
     and (search is null or btrim(search) = '' or c.name ilike '%' || btrim(search) || '%')
     and not private.are_blocked(auth.uid(), c.owner)
   order by private.is_member(c.id, auth.uid()) desc, 4 desc, c.name
   limit 100
$$;

------------------------------------------------------------------------------
-- 2. Meet-ups and polls
------------------------------------------------------------------------------
create table if not exists public.community_events(
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.communities(id) on delete cascade,
  creator uuid not null references public.profiles(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 3 and 80),
  description text check (description is null or char_length(description) <= 1000),
  place text not null check (char_length(btrim(place)) between 3 and 200),
  starts_at timestamptz not null,
  ends_at timestamptz check (ends_at is null or ends_at > starts_at),
  cancelled_at timestamptz,
  moved_at timestamptz,
  hidden_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists community_events_by_time on public.community_events(community_id, starts_at);
create index if not exists community_events_creator on public.community_events(creator);

create table if not exists public.community_event_answers(
  event_id uuid not null references public.community_events(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  answer text not null check (answer in ('going', 'maybe', 'no')),
  answered_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
create index if not exists community_event_answers_user on public.community_event_answers(user_id);

create table if not exists public.community_polls(
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.communities(id) on delete cascade,
  creator uuid not null references public.profiles(id) on delete cascade,
  question text not null check (char_length(btrim(question)) between 3 and 200),
  multiple boolean not null default false,
  closes_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists community_polls_community on public.community_polls(community_id);
create index if not exists community_polls_creator on public.community_polls(creator);
create table if not exists public.community_poll_options(
  id uuid primary key default gen_random_uuid(),
  poll_id uuid not null references public.community_polls(id) on delete cascade,
  position int not null,
  label text not null check (char_length(btrim(label)) between 1 and 80),
  unique (poll_id, position),
  unique (poll_id, id)
);
create table if not exists public.community_poll_votes(
  poll_id uuid not null references public.community_polls(id) on delete cascade,
  option_id uuid not null,
  user_id uuid not null references public.profiles(id) on delete cascade,
  primary key (option_id, user_id),
  foreign key (poll_id, option_id) references public.community_poll_options(poll_id, id) on delete cascade
);
create index if not exists community_poll_votes_poll on public.community_poll_votes(poll_id, user_id);
create index if not exists community_poll_votes_user on public.community_poll_votes(user_id);

-- Only through the functions below.
do $$ declare t text;
begin
  foreach t in array array['community_events', 'community_event_answers', 'community_polls',
                           'community_poll_options', 'community_poll_votes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

drop trigger if exists tolak_kata_kasar on public.community_polls;
create trigger tolak_kata_kasar before insert or update on public.community_polls
  for each row execute function private.tolak_kata_kasar('question:teks');
drop trigger if exists tolak_kata_kasar on public.community_poll_options;
create trigger tolak_kata_kasar before insert or update on public.community_poll_options
  for each row execute function private.tolak_kata_kasar('label:teks');

drop trigger if exists tolak_kata_kasar on public.community_events;
create trigger tolak_kata_kasar before insert or update on public.community_events
  for each row execute function private.tolak_kata_kasar('title:nama', 'description:teks', 'place:teks');

------------------------------------------------------------------------------
-- 3. Messages: photo, video, announcement, meet-up, poll, pin
------------------------------------------------------------------------------
alter table public.community_posts
  add column if not exists announcement boolean not null default false,
  add column if not exists media_kind text,
  add column if not exists media_path text,
  add column if not exists thumb_path text,
  add column if not exists duration_s numeric,
  add column if not exists hidden_at timestamptz,
  add column if not exists pinned_at timestamptz,
  add column if not exists event_id uuid references public.community_events(id) on delete cascade,
  add column if not exists poll_id uuid references public.community_polls(id) on delete cascade;
alter table public.community_posts drop constraint if exists community_posts_body_check;
alter table public.community_posts add constraint community_posts_body_check
  check (char_length(body) <= 2000 and (char_length(body) >= 1 or media_path is not null));
alter table public.community_posts drop constraint if exists community_posts_media_check;
alter table public.community_posts add constraint community_posts_media_check check (
  (media_kind is null and media_path is null and thumb_path is null)
  or (media_kind in ('photo', 'video') and media_path is not null
      and media_path like author::text || '/c/%'
      and (thumb_path is null or (media_kind = 'video' and thumb_path like author::text || '/t/%'))));
create unique index if not exists community_posts_media_path on public.community_posts(media_path);
create unique index if not exists community_posts_thumb_path on public.community_posts(thumb_path);
create index if not exists community_posts_event on public.community_posts(event_id) where event_id is not null;
create index if not exists community_posts_poll on public.community_posts(poll_id) where poll_id is not null;
create index if not exists community_posts_pinned on public.community_posts(community_id) where pinned_at is not null;
create index if not exists community_posts_album
  on public.community_posts(community_id, created_at desc) where media_kind is not null;
create index if not exists community_posts_announcements
  on public.community_posts(community_id, created_at desc) where announcement;

-- Used by Realtime: hidden messages are not delivered to others.
drop policy if exists posts_read on public.community_posts;
create policy posts_read on public.community_posts for select to authenticated
  using (public.is_my_community(community_id) and not public.is_blocked_with(author)
         and (hidden_at is null or author = auth.uid()));

------------------------------------------------------------------------------
-- 4. Files
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('community-media', 'community-media', false, 20971520,
        array['image/jpeg', 'video/mp4', 'video/quicktime'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create or replace function private.community_media_bytes(p_owner uuid default null) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(coalesce((o.metadata ->> 'size')::bigint,
                                         (o.metadata ->> 'contentLength')::bigint, 0), 0)), 0)::bigint
    from storage.objects o
   where o.bucket_id = 'community-media'
     and (p_owner is null or (storage.foldername(o.name))[1] = p_owner::text)
$$;

create or replace function private.community_media_attached(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.community_posts p where p.media_path = p_name)
      or exists (select 1 from public.community_posts p where p.thumb_path = p_name)
$$;

create or replace function public.can_upload_community_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); pending int; recent int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text
     or coalesce((storage.foldername(p_name))[2], '') not in ('c', 't') then
    return false;
  end if;
  if not exists (select 1 from public.community_members m where m.user_id = u) then return false; end if;
  select count(*) filter (where not private.community_media_attached(o.name)),
         count(*) filter (where o.created_at > now() - interval '1 hour')
    into pending, recent
    from storage.objects o
   where o.bucket_id = 'community-media' and (storage.foldername(o.name))[1] = u::text;
  return pending < private.setting('community_media_pending_max')
     and recent < private.setting('community_uploads_per_hour')
     and private.community_media_bytes(u) < private.setting('max_community_storage_mb_user') * 1048576
     and private.community_media_bytes(null) < private.setting('max_community_storage_mb_total') * 1048576;
end $$;

create or replace function public.can_read_community_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
     and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (select 1 from public.community_posts p
                      where (p.media_path = p_name or p.thumb_path = p_name)
                        and p.hidden_at is null
                        and private.is_member(p.community_id, auth.uid())
                        and not private.are_blocked(auth.uid(), p.author)))
$$;

drop policy if exists community_media_read on storage.objects;
create policy community_media_read on storage.objects for select to authenticated
  using (bucket_id = 'community-media' and public.can_read_community_media(name));
drop policy if exists community_media_insert on storage.objects;
create policy community_media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'community-media' and public.can_upload_community_media(name));
drop policy if exists community_media_delete on storage.objects;
create policy community_media_delete on storage.objects for delete to authenticated
  using (bucket_id = 'community-media' and (storage.foldername(name))[1] = auth.uid()::text);

-- Files of no message, for the daily Edge Function cleanup-post-media.
create or replace function public.admin_orphan_community_media(lim int default 500) returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name from storage.objects o
   where o.bucket_id = 'community-media'
     and o.created_at < now() - interval '1 day'
     and not private.community_media_attached(o.name)
   order by o.created_at
   limit least(greatest(coalesce(lim, 500), 1), 1000)
$$;

------------------------------------------------------------------------------
-- 5. Send, read and report messages
------------------------------------------------------------------------------
create or replace function public.send_community_post(
  community uuid, body text, announcement boolean default false, media_kind text default null,
  media_path text default null, thumb_path text default null, duration_s numeric default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  u uuid := private.require_user(); new_id uuid; txt text := btrim(coalesce(body, ''));
  sz bigint; mime text; t_sz bigint; t_mime text;
begin
  if not private.is_member(community, u) then
    raise exception 'Join the community first / Gabung komunitas dulu';
  end if;
  if char_length(txt) > 2000 or (txt = '' and media_path is null) then
    raise exception 'Message must be 1-2000 characters / Pesan 1-2000 karakter';
  end if;
  if coalesce(announcement, false) then
    if not private.is_manager(community, u) then
      raise exception 'Only the owner or an admin can post announcements / Hanya pemilik atau admin yang dapat membuat pengumuman';
    end if;
    if txt = '' then raise exception 'Write the announcement / Tulis isi pengumuman'; end if;
  end if;

  if media_path is null then
    if media_kind is not null or thumb_path is not null then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
  else
    if media_kind is null or media_kind not in ('photo', 'video')
       or media_path not like u::text || '/c/%'
       or private.community_media_attached(media_path) then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
    select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
           lower(coalesce(o.metadata ->> 'mimetype', ''))
      into sz, mime from storage.objects o where o.bucket_id = 'community-media' and o.name = media_path;
    if sz is null then
      raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi';
    end if;
    if media_kind = 'photo' then
      if thumb_path is not null then raise exception 'Invalid file / Berkas tidak valid'; end if;
      if mime <> 'image/jpeg' or sz > private.setting('post_photo_max_bytes') then
        raise exception 'Photo must be JPEG up to 3 MB / Foto harus JPEG maks. 3 MB';
      end if;
    else
      if mime not in ('video/mp4', 'video/quicktime') then
        raise exception 'Video must be MP4/MOV / Video harus MP4/MOV';
      end if;
      if sz > private.setting('post_video_max_bytes') then
        raise exception 'Video too large (max 20 MB) / Video terlalu besar (maks. 20 MB)';
      end if;
      if duration_s is not null and duration_s > private.setting('post_video_max_seconds') + 1 then
        raise exception 'Video too long (max 30 seconds) / Video terlalu panjang (maks. 30 detik)';
      end if;
      if thumb_path is not null then
        select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
               lower(coalesce(o.metadata ->> 'mimetype', ''))
          into t_sz, t_mime from storage.objects o
         where o.bucket_id = 'community-media' and o.name = thumb_path;
        if t_sz is null or t_mime <> 'image/jpeg' or t_sz > private.setting('post_thumb_max_bytes')
           or thumb_path not like u::text || '/t/%' or private.community_media_attached(thumb_path) then
          raise exception 'Invalid video cover / Sampul video tidak valid';
        end if;
      end if;
    end if;
    perform pg_advisory_xact_lock(hashtextextended('community_media_budget', 0));
    if private.community_media_bytes(u) > private.setting('max_community_storage_mb_user') * 1048576 then
      raise exception 'Your storage for communities is full; delete old photos or videos first / Ruang komunitas Anda penuh; hapus foto atau video lama dulu';
    end if;
    if private.community_media_bytes(null) > private.setting('max_community_storage_mb_total') * 1048576 then
      raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
    end if;
    if media_kind = 'photo' then
      perform private.consume('community_photo', private.setting('max_community_photos_per_day'), interval '1 day');
    else
      perform private.consume('community_video', private.setting('max_community_videos_per_day'), interval '1 day');
    end if;
  end if;

  perform private.consume('community_post', private.setting('max_community_posts_per_hour'), interval '1 hour');
  if coalesce(announcement, false) then
    perform private.consume('community_announcement', private.setting('max_community_announcements_per_day'), interval '1 day');
  end if;
  insert into public.community_posts(community_id, author, body, announcement, media_kind, media_path, thumb_path, duration_s)
    values (community, u, txt, coalesce(announcement, false), media_kind, media_path, thumb_path,
            case when media_kind = 'video' then duration_s end)
    returning id into new_id;
  return new_id;
end $$;

-- Newest last. only_kind: null = all, 'announcement', 'pinned' or 'media'
-- (album). Hidden messages only for their author.
create or replace function public.community_feed(
  community uuid, max_rows int default 200, only_kind text default null, before timestamptz default null)
returns table(id uuid, author uuid, author_name text, body text, created_at timestamptz, mine boolean,
              announcement boolean, media_kind text, media_path text, thumb_path text, duration_s numeric,
              event_id uuid, poll_id uuid, pinned boolean, hidden boolean, can_delete boolean)
language sql stable security definer set search_path = '' as $$
  select * from (
    select p.id, p.author, a.display_name, p.body, p.created_at, p.author = auth.uid(),
           p.announcement, p.media_kind, p.media_path, p.thumb_path, p.duration_s,
           p.event_id, p.poll_id, p.pinned_at is not null, p.hidden_at is not null,
           p.author = auth.uid() or private.can_manage(community, auth.uid(), p.author)
      from public.community_posts p
      join public.profiles a on a.id = p.author
     where p.community_id = community
       and private.is_member(community, auth.uid())
       and not private.are_blocked(auth.uid(), p.author)
       and (p.hidden_at is null or p.author = auth.uid())
       and case only_kind when 'announcement' then p.announcement
                          when 'pinned' then p.pinned_at is not null
                          when 'media' then p.media_kind is not null
                          else only_kind is null end
       and (before is null or p.created_at < before)
     order by p.created_at desc
     limit least(greatest(coalesce(max_rows, 200), 1), 200)
  ) x order by x.created_at
$$;

-- For app versions before 040: the new kinds as a short text.
create or replace function public.community_messages(community uuid, max_rows int)
returns table(id uuid, author uuid, author_name text, body text, created_at timestamptz, mine boolean)
language sql stable security definer set search_path = '' as $$
  select f.id, f.author, f.author_name,
         case when f.event_id is not null then '📅 '
              when f.poll_id is not null then '📊 '
              when f.media_kind = 'photo' then '📷 '
              when f.media_kind = 'video' then '🎬 '
              when f.announcement then '📢 ' else '' end
         || case when f.body <> '' then f.body
                 else '(perbarui aplikasi untuk melihat / update the app to view)' end,
         f.created_at, f.mine
    from public.community_feed(community, max_rows) f
$$;

-- Replaces 008: admins too; a poll goes with its message. A meet-up stays in
-- the calendar when only its message is deleted.
create or replace function public.delete_community_message(post uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); c uuid; poll uuid;
begin
  delete from public.community_posts p
   where p.id = post and private.is_member(p.community_id, u)
     and (p.author = u or private.can_manage(p.community_id, u, p.author))
  returning p.community_id, p.poll_id into c, poll;
  if c is null then
    -- The author may also delete after leaving.
    delete from public.community_posts p where p.id = post and p.author = u
    returning p.community_id, p.poll_id into c, poll;
  end if;
  if c is null then raise exception 'Not allowed / Tidak diizinkan'; end if;
  delete from public.community_polls x where x.id = poll;
  insert into public.community_post_deletions(post_id, community_id) values (post, c) on conflict do nothing;
  delete from public.community_post_deletions d where d.deleted_at < now() - interval '7 days';
end $$;

-- Owner and admins. Pinning one too many unpins the oldest.
create or replace function public.pin_community_message(post uuid, pinned boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); c uuid;
begin
  select p.community_id into c from public.community_posts p where p.id = post and p.hidden_at is null;
  if c is null or not private.is_member(c, u) then
    raise exception 'Message not found / Pesan tidak ditemukan';
  end if;
  if not private.is_manager(c, u) then
    raise exception 'Only the owner or an admin can do this / Hanya pemilik atau admin yang dapat melakukan ini';
  end if;
  perform private.consume('community_pin', private.setting('max_community_posts_per_hour'), interval '1 hour');
  perform 1 from public.communities x where x.id = c for update;
  update public.community_posts p
     set pinned_at = case when coalesce(pinned, false) then clock_timestamp() end where p.id = post;
  update public.community_posts p set pinned_at = null
   where p.id in (select x.id from public.community_posts x
                   where x.community_id = c and x.pinned_at is not null
                   order by x.pinned_at desc offset private.setting('max_community_pins')::int);
end $$;

create or replace function public.report_community_message(post uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); a uuid; c uuid; hideable boolean; mark text; n int;
begin
  select p.author, p.community_id, p.media_path is not null or p.poll_id is not null into a, c, hideable
    from public.community_posts p where p.id = post and p.hidden_at is null;
  if a is null or not private.is_member(c, u) then raise exception 'Message not found / Pesan tidak ditemukan'; end if;
  if a = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1800 then
    raise exception 'Reason required (max 1800 characters) / Alasan wajib (maks. 1800 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  mark := '[community ' || c::text || ' post ' || post::text || '] ';
  insert into public.reports(reporter, target, reason) values (u, a, mark || btrim(reason));
  if not hideable then return; end if;
  select count(distinct r.reporter) into n from public.reports r
   where r.target = a and starts_with(r.reason, mark) and private.trusted_reporter(r.reporter);
  if n >= private.setting('community_content_hide_report_count') then
    update public.community_posts p set hidden_at = now(), pinned_at = null where p.id = post;
  end if;
end $$;

------------------------------------------------------------------------------
-- 6. Calendar and meet-ups
------------------------------------------------------------------------------
create or replace function private.event_ended(starts timestamptz, ends timestamptz) returns boolean
language sql stable set search_path = '' as $$
  select coalesce(ends, starts + interval '3 hours') < now()
$$;

-- Meet-up the caller may see, or an error.
create or replace function private.visible_event(event uuid, u uuid) returns public.community_events
language plpgsql stable security definer set search_path = '' as $$
declare e public.community_events;
begin
  select * into e from public.community_events x where x.id = event;
  if e.id is null or not private.is_member(e.community_id, u) or private.are_blocked(u, e.creator)
     or (e.hidden_at is not null and e.creator <> u) then
    raise exception 'Meet-up not found / Acara tidak ditemukan';
  end if;
  return e;
end $$;

create or replace function private.check_event(title text, description text, place text, ends_at timestamptz, starts_at timestamptz)
returns void language plpgsql stable set search_path = '' as $$
begin
  if title is null or char_length(btrim(title)) not between 3 and 80 then
    raise exception 'Title 3-80 characters / Judul 3-80 karakter';
  end if;
  if place is null or char_length(btrim(place)) not between 3 and 200 then
    raise exception 'Place 3-200 characters / Tempat 3-200 karakter';
  end if;
  if char_length(coalesce(description, '')) > 1000 then
    raise exception 'Notes max 1000 characters / Catatan maks. 1000 karakter';
  end if;
  if starts_at is null or starts_at > now() + interval '1 year' then
    raise exception 'Choose a date within one year / Pilih tanggal dalam satu tahun ke depan';
  end if;
  if ends_at is not null and (ends_at <= starts_at or ends_at > starts_at + interval '7 days') then
    raise exception 'The end must be after the start, at most 7 days / Waktu selesai harus setelah mulai, maks. 7 hari';
  end if;
end $$;

create or replace function public.create_community_event(
  community uuid, title text, place text, starts_at timestamptz,
  ends_at timestamptz default null, description text default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid;
begin
  if not private.is_member(community, u) then
    raise exception 'Join the community first / Gabung komunitas dulu';
  end if;
  perform private.check_event(title, description, place, ends_at, starts_at);
  if starts_at <= now() then
    raise exception 'Choose a time in the future / Pilih waktu yang akan datang';
  end if;
  perform private.consume('community_event', private.setting('max_community_events_per_day'), interval '1 day');
  insert into public.community_events(community_id, creator, title, description, place, starts_at, ends_at)
    values (community, u, btrim(title), nullif(btrim(coalesce(description, '')), ''), btrim(place), starts_at, ends_at)
    returning id into new_id;
  insert into public.community_event_answers(event_id, user_id, answer) values (new_id, u, 'going');
  insert into public.community_posts(community_id, author, body, event_id) values (community, u, btrim(title), new_id);
  return new_id;
end $$;

-- Creator only. A new time or place brings the invitation back to the bottom
-- of the chat, so people who already answered see it.
create or replace function public.update_community_event(
  event uuid, title text, place text, starts_at timestamptz,
  ends_at timestamptz default null, description text default null)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); e public.community_events; moved boolean; pin timestamptz;
begin
  e := private.visible_event(event, u);
  if e.creator <> u then raise exception 'Not allowed / Tidak diizinkan'; end if;
  if e.cancelled_at is not null or private.event_ended(e.starts_at, e.ends_at) then
    raise exception 'This meet-up is over or cancelled / Acara sudah selesai atau dibatalkan';
  end if;
  perform private.check_event(title, description, place, ends_at, starts_at);
  if starts_at <> e.starts_at and starts_at <= now() then
    raise exception 'Choose a time in the future / Pilih waktu yang akan datang';
  end if;
  perform private.consume('community_event_edit', private.setting('max_community_event_edits_per_day'), interval '1 day');
  moved := starts_at <> e.starts_at or ends_at is distinct from e.ends_at or btrim(place) <> e.place;
  update public.community_events x
     set title = btrim(title), description = nullif(btrim(coalesce(description, '')), ''), place = btrim(place),
         starts_at = starts_at, ends_at = ends_at,
         moved_at = case when moved then now() else x.moved_at end
   where x.id = event;
  if moved then
    select max(p.pinned_at) into pin from public.community_posts p where p.event_id = event;
    delete from public.community_posts p where p.event_id = event;
    insert into public.community_posts(community_id, author, body, event_id, hidden_at, pinned_at)
      values (e.community_id, u, btrim(title), event, e.hidden_at, pin);
  else
    update public.community_posts p set body = btrim(title) where p.event_id = event;
  end if;
end $$;

-- Creator, owner or admin. It stays visible as cancelled.
create or replace function public.cancel_community_event(event uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); e public.community_events;
begin
  e := private.visible_event(event, u);
  if e.creator <> u and not private.can_manage(e.community_id, u, e.creator) then
    raise exception 'Not allowed / Tidak diizinkan';
  end if;
  if private.event_ended(e.starts_at, e.ends_at) then
    raise exception 'This meet-up is over or cancelled / Acara sudah selesai atau dibatalkan';
  end if;
  update public.community_events x set cancelled_at = coalesce(x.cancelled_at, now()) where x.id = event;
  -- Tells open chats (Realtime) to load again.
  update public.community_posts p set body = p.body where p.event_id = event;
end $$;

create or replace function public.answer_community_event(event uuid, answer text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); e public.community_events;
begin
  e := private.visible_event(event, u);
  if answer is null or answer not in ('going', 'maybe', 'no') then
    raise exception 'Invalid value / Nilai tidak valid';
  end if;
  if e.cancelled_at is not null or private.event_ended(e.starts_at, e.ends_at) then
    raise exception 'This meet-up is over or cancelled / Acara sudah selesai atau dibatalkan';
  end if;
  perform private.consume('event_answer', private.setting('max_event_answers_per_hour'), interval '1 hour');
  insert into public.community_event_answers as x (event_id, user_id, answer) values (event, u, answer)
    on conflict (event_id, user_id) do update set answer = excluded.answer, answered_at = now();
end $$;

create or replace function public.community_event_list(community uuid, since timestamptz default null)
returns table(id uuid, creator uuid, creator_name text, title text, description text, place text,
              starts_at timestamptz, ends_at timestamptz, cancelled boolean, moved boolean, ended boolean,
              going bigint, maybe bigint, my_answer text, mine boolean, can_cancel boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.creator, a.display_name, e.title, e.description, e.place, e.starts_at, e.ends_at,
         e.cancelled_at is not null, e.moved_at is not null, private.event_ended(e.starts_at, e.ends_at),
         (select count(*) from public.community_event_answers x where x.event_id = e.id and x.answer = 'going'),
         (select count(*) from public.community_event_answers x where x.event_id = e.id and x.answer = 'maybe'),
         (select x.answer from public.community_event_answers x where x.event_id = e.id and x.user_id = auth.uid()),
         e.creator = auth.uid(),
         e.creator = auth.uid() or private.can_manage(e.community_id, auth.uid(), e.creator)
    from public.community_events e
    join public.profiles a on a.id = e.creator
   where e.community_id = community
     and private.is_member(community, auth.uid())
     and not private.are_blocked(auth.uid(), e.creator)
     and (e.hidden_at is null or e.creator = auth.uid())
     and e.starts_at >= coalesce(since, now() - interval '90 days')
   order by e.starts_at, e.id
   limit 300
$$;

create or replace function public.community_event_guests(event uuid)
returns table(user_id uuid, display_name text, answer text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  perform private.visible_event(event, u);
  return query
    select x.user_id, p.display_name, x.answer
      from public.community_event_answers x
      join public.profiles p on p.id = x.user_id
     where x.event_id = event and x.answer <> 'no' and not private.are_blocked(u, x.user_id)
     order by x.answer, x.answered_at
     limit 500;
end $$;

create or replace function public.report_community_event(event uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); e public.community_events; mark text; n int;
begin
  e := private.visible_event(event, u);
  if e.creator = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1800 then
    raise exception 'Reason required (max 1800 characters) / Alasan wajib (maks. 1800 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  mark := '[community ' || e.community_id::text || ' event ' || event::text || '] ';
  insert into public.reports(reporter, target, reason) values (u, e.creator, mark || btrim(reason));
  select count(distinct r.reporter) into n from public.reports r
   where r.target = e.creator and starts_with(r.reason, mark) and private.trusted_reporter(r.reporter);
  if n >= private.setting('community_content_hide_report_count') then
    update public.community_events x set hidden_at = now() where x.id = event;
    update public.community_posts p set hidden_at = now(), pinned_at = null where p.event_id = event;
  end if;
end $$;

------------------------------------------------------------------------------
-- 7. Polls
------------------------------------------------------------------------------
create or replace function public.create_community_poll(
  community uuid, question text, options text[], multiple boolean default false, closes_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid; clean text[];
begin
  if not private.is_member(community, u) then
    raise exception 'Join the community first / Gabung komunitas dulu';
  end if;
  if question is null or char_length(btrim(question)) not between 3 and 200 then
    raise exception 'Question 3-200 characters / Pertanyaan 3-200 karakter';
  end if;
  select coalesce(array_agg(btrim(o) order by n), '{}') into clean
    from unnest(options) with ordinality x(o, n) where btrim(coalesce(o, '')) <> '';
  if cardinality(clean) not between 2 and 10
     or exists (select 1 from unnest(clean) o where char_length(o) > 80)
     or (select count(distinct lower(o)) from unnest(clean) o) <> cardinality(clean) then
    raise exception 'Give 2-10 different choices, max 80 characters each / Isi 2-10 pilihan berbeda, maks. 80 karakter';
  end if;
  if closes_at is not null and (closes_at <= now() or closes_at > now() + interval '90 days') then
    raise exception 'Choose a closing time within 90 days / Pilih waktu tutup dalam 90 hari ke depan';
  end if;
  perform private.consume('community_poll', private.setting('max_community_polls_per_day'), interval '1 day');
  insert into public.community_polls(community_id, creator, question, multiple, closes_at)
    values (community, u, btrim(question), coalesce(multiple, false), closes_at) returning id into new_id;
  insert into public.community_poll_options(poll_id, position, label)
    select new_id, n, o from unnest(clean) with ordinality x(o, n);
  insert into public.community_posts(community_id, author, body, poll_id) values (community, u, btrim(question), new_id);
  return new_id;
end $$;

-- Replaces my earlier choice; an empty list takes my vote back.
create or replace function public.vote_community_poll(poll uuid, choices uuid[]) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); p public.community_polls; picked uuid[];
begin
  -- Locked, so two votes of one person at the same moment do not add up.
  select * into p from public.community_polls x where x.id = poll for update;
  if p.id is null or not private.is_member(p.community_id, u) or private.are_blocked(u, p.creator)
     or not exists (select 1 from public.community_posts c
                     where c.poll_id = poll and (c.hidden_at is null or c.author = u)) then
    raise exception 'Poll not found / Polling tidak ditemukan';
  end if;
  if p.closes_at is not null and p.closes_at <= now() then
    raise exception 'This poll is closed / Polling sudah ditutup';
  end if;
  select coalesce(array_agg(distinct c), '{}') into picked from unnest(choices) c;
  if (cardinality(picked) > 1 and not p.multiple)
     or exists (select 1 from unnest(picked) c
                 where not exists (select 1 from public.community_poll_options o where o.poll_id = poll and o.id = c)) then
    raise exception 'Invalid value / Nilai tidak valid';
  end if;
  perform private.consume('poll_vote', private.setting('max_poll_votes_per_hour'), interval '1 hour');
  delete from public.community_poll_votes v where v.poll_id = poll and v.user_id = u;
  insert into public.community_poll_votes(poll_id, option_id, user_id) select poll, c, u from unnest(picked) c;
end $$;

create or replace function public.close_community_poll(poll uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); p public.community_polls;
begin
  select * into p from public.community_polls x where x.id = poll;
  if p.id is null or not private.is_member(p.community_id, u)
     or (p.creator <> u and not private.can_manage(p.community_id, u, p.creator)) then
    raise exception 'Not allowed / Tidak diizinkan';
  end if;
  update public.community_polls x set closes_at = least(coalesce(x.closes_at, now()), now()) where x.id = poll;
  update public.community_posts c set body = c.body where c.poll_id = poll;  -- Realtime
end $$;

-- options: [{"id", "label", "votes", "mine"}] in order. Numbers only.
create or replace function public.community_poll_list(ids uuid[])
returns table(id uuid, question text, multiple boolean, closes_at timestamptz, closed boolean,
              voters bigint, can_close boolean, options jsonb)
language sql stable security definer set search_path = '' as $$
  select p.id, p.question, p.multiple, p.closes_at, coalesce(p.closes_at <= now(), false),
         (select count(distinct v.user_id) from public.community_poll_votes v where v.poll_id = p.id),
         p.creator = auth.uid() or private.can_manage(p.community_id, auth.uid(), p.creator),
         (select jsonb_agg(jsonb_build_object(
                   'id', o.id, 'label', o.label,
                   'votes', (select count(*) from public.community_poll_votes v where v.option_id = o.id),
                   'mine', exists (select 1 from public.community_poll_votes v
                                    where v.option_id = o.id and v.user_id = auth.uid())) order by o.position)
            from public.community_poll_options o where o.poll_id = p.id)
    from public.community_polls p
   where p.id = any(ids[1:200])
     and private.is_member(p.community_id, auth.uid())
     and not private.are_blocked(auth.uid(), p.creator)
     and exists (select 1 from public.community_posts c
                  where c.poll_id = p.id and (c.hidden_at is null or c.author = auth.uid()))
$$;

-- Who leaves (or is removed) no longer counts as coming, nor in open polls.
create or replace function private.forget_event_answers() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.community_event_answers x using public.community_events e
   where x.event_id = e.id and x.user_id = old.user_id and e.community_id = old.community_id
     and not private.event_ended(e.starts_at, e.ends_at);
  delete from public.community_poll_votes v using public.community_polls p
   where v.poll_id = p.id and v.user_id = old.user_id and p.community_id = old.community_id
     and (p.closes_at is null or p.closes_at > now());
  return old;
end $$;
drop trigger if exists community_members_forget_answers on public.community_members;
create trigger community_members_forget_answers after delete on public.community_members
  for each row execute function private.forget_event_answers();

------------------------------------------------------------------------------
-- 8. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_upload_community_media(text), public.can_read_community_media(text),
  public.admin_orphan_community_media(int),
  public.send_community_post(uuid, text, boolean, text, text, text, numeric),
  public.community_feed(uuid, int, text, timestamptz), public.community_messages(uuid, int),
  public.report_community_message(uuid, text),
  public.create_community_event(uuid, text, text, timestamptz, timestamptz, text),
  public.update_community_event(uuid, text, text, timestamptz, timestamptz, text),
  public.cancel_community_event(uuid), public.answer_community_event(uuid, text),
  public.community_event_list(uuid, timestamptz), public.community_event_guests(uuid),
  public.set_community_admin(uuid, uuid, boolean), public.set_community_rules(uuid, text),
  public.remove_community_member(uuid, uuid, boolean), public.community_member_list(uuid),
  public.list_communities(text), public.delete_community_message(uuid),
  public.pin_community_message(uuid, boolean),
  public.create_community_poll(uuid, text, text[], boolean, timestamptz),
  public.vote_community_poll(uuid, uuid[]), public.close_community_poll(uuid),
  public.community_poll_list(uuid[]),
  public.report_community_event(uuid, text)
from public, anon, authenticated;
grant execute on function
  public.can_upload_community_media(text), public.can_read_community_media(text),
  public.send_community_post(uuid, text, boolean, text, text, text, numeric),
  public.community_feed(uuid, int, text, timestamptz), public.community_messages(uuid, int),
  public.report_community_message(uuid, text),
  public.create_community_event(uuid, text, text, timestamptz, timestamptz, text),
  public.update_community_event(uuid, text, text, timestamptz, timestamptz, text),
  public.cancel_community_event(uuid), public.answer_community_event(uuid, text),
  public.community_event_list(uuid, timestamptz), public.community_event_guests(uuid),
  public.set_community_admin(uuid, uuid, boolean), public.set_community_rules(uuid, text),
  public.remove_community_member(uuid, uuid, boolean), public.community_member_list(uuid),
  public.list_communities(text), public.delete_community_message(uuid),
  public.pin_community_message(uuid, boolean),
  public.create_community_poll(uuid, text, text[], boolean, timestamptz),
  public.vote_community_poll(uuid, uuid[]), public.close_community_poll(uuid),
  public.community_poll_list(uuid[]),
  public.report_community_event(uuid, text)
to authenticated;
grant execute on function public.admin_orphan_community_media(int) to service_role;
revoke all on function
  private.community_role(uuid, uuid), private.is_manager(uuid, uuid), private.can_manage(uuid, uuid, uuid),
  private.community_media_bytes(uuid), private.community_media_attached(text),
  private.event_ended(timestamptz, timestamptz), private.visible_event(uuid, uuid),
  private.check_event(text, text, text, timestamptz, timestamptz), private.forget_event_answers()
from public, anon, authenticated;

commit;

-- ===== supabase/migrations/041_premium_store.sql =====
-- 041_premium_store.sql — Kumpaw Premium sold through the app stores
-- (Pak D 2026-12-28: "buat 29rb saja per bulan, kalau setahun gratis 2 bulan",
-- "ok boleh melalui toko resmi dulu"). Run once AFTER 006 and 037. Re-runnable.
--
--   * Sales are OFF per store until an administrator sets premium_sales_android
--     or premium_sales_ios to 1. Turning them off never ends a paid period.
--   * The app never grants Premium. The Edge Function premium-verify asks
--     Apple or Google and writes the answer with admin_apply_subscription.
--   * One store subscription belongs to one Kumpaw account.
begin;

insert into private.settings(key, value, note) values
  ('premium_sales_android',   0,      'Premium: 1 = can be bought in the Android app (Google Play).'),
  ('premium_sales_ios',       0,      'Premium: 1 = can be bought in the iPhone app (App Store).'),
  ('premium_price_month_idr', 29000,  'Premium: price shown before the store answers. The store price is what is charged.'),
  ('premium_price_year_idr',  290000, 'Premium: 12 months for the price of 10.'),
  -- "kasih harga coret, jadi 9rb per bulan selama masa perkenalan" (Pak D
  -- 2026-12-28). Shown until the store answers; the offer itself is set up in
  -- the stores and must have the same price and length.
  ('premium_intro_month_idr', 9000,   'Premium: monthly price in the introductory period; 0 = no introductory price.'),
  ('premium_intro_months',    3,      'Premium: first months of a new subscriber at the introductory price.'),
  -- 3 x 9,000 + 7 x 29,000, so that two months stay free (Pak D 2026-12-28).
  ('premium_intro_year_idr',  230000, 'Premium: price of the first year of a new subscriber; 0 = no introductory price.')
on conflict (key) do nothing;

alter table public.subscriptions
  add column if not exists product_id text,
  add column if not exists auto_renew boolean not null default false,
  add column if not exists is_test boolean not null default false,
  add column if not exists checked_at timestamptz not null default now();
create unique index if not exists subscriptions_store_ref
  on public.subscriptions(provider, provider_ref) where provider_ref is not null;

create or replace function public.my_premium() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); s public.subscriptions; live boolean;
begin
  select * into s from public.subscriptions where user_id = u;
  live := public.is_premium();
  return jsonb_build_object(
    'premium', live,
    'until', case when live then s.current_period_end end,
    'provider', s.provider,
    'product_id', s.product_id,
    'auto_renew', coalesce(s.auto_renew, false),
    'sales_android', private.setting('premium_sales_android') = 1,
    'sales_ios', private.setting('premium_sales_ios') = 1,
    'price_month_idr', private.setting('premium_price_month_idr'),
    'price_year_idr', private.setting('premium_price_year_idr'),
    'intro_month_idr', private.setting('premium_intro_month_idr'),
    'intro_months', private.setting('premium_intro_months'),
    'intro_year_idr', private.setting('premium_intro_year_idr'),
    -- Ask the store again: daily while running (cancelled, refunded), hourly
    -- after the end (renewed, or a failed payment that went through later).
    'refresh', coalesce(s.provider in ('app_store','play_store') and s.provider_ref is not null
      and case when live then s.checked_at < now() - interval '1 day'
               else s.checked_at < now() - interval '1 hour'
                    and s.current_period_end > now() - interval '60 days' end, false));
end $$;

-- Writes what the store answered. Only the Edge Function (service role).
-- p_account: the Kumpaw account the store recorded at the purchase, if any.
-- Returns applied, linked_elsewhere (belongs to another account) or
-- kept_other (this account already has a longer subscription elsewhere).
create or replace function public.admin_apply_subscription(
  p_user uuid, p_provider text, p_ref text, p_product text, p_until timestamptz,
  p_auto_renew boolean, p_test boolean, p_account uuid default null) returns text
language plpgsql security definer set search_path = '' as $$
declare other public.subscriptions; own public.subscriptions;
begin
  if p_provider not in ('app_store','play_store') or coalesce(p_ref, '') = '' or p_until is null then
    raise exception 'Invalid subscription';
  end if;
  -- Two devices verifying the same purchase at once.
  perform pg_advisory_xact_lock(hashtextextended(p_provider || ':' || p_ref, 41));
  -- An account that was deleted no longer holds its purchase.
  if p_account is distinct from p_user and exists (select 1 from public.profiles where id = p_account) then
    return 'linked_elsewhere';
  end if;
  select * into other from public.subscriptions
   where provider = p_provider and provider_ref = p_ref and user_id <> p_user for update;
  if found then
    if other.current_period_end > now() or p_account is null then return 'linked_elsewhere'; end if;
    -- Ended there and bought again from this account.
    update public.subscriptions set provider_ref = null where user_id = other.user_id;
  end if;
  select * into own from public.subscriptions where user_id = p_user for update;
  if found and own.status = 'active' and own.current_period_end > greatest(now(), p_until)
     and (own.provider, own.provider_ref) is distinct from (p_provider, p_ref) then
    return 'kept_other';
  end if;
  insert into public.subscriptions(user_id, plan, status, current_period_end, provider, provider_ref,
                                   product_id, auto_renew, is_test, checked_at, updated_at)
  values (p_user, 'premium', case when p_until > now() then 'active' else 'expired' end, p_until,
          p_provider, p_ref, p_product, coalesce(p_auto_renew, false), coalesce(p_test, false), now(), now())
  on conflict (user_id) do update set
    plan = excluded.plan, status = excluded.status, current_period_end = excluded.current_period_end,
    provider = excluded.provider, provider_ref = excluded.provider_ref, product_id = excluded.product_id,
    auto_renew = excluded.auto_renew, is_test = excluded.is_test,
    checked_at = excluded.checked_at, updated_at = excluded.updated_at;
  return 'applied';
end $$;

-- What to ask the store about for this user.
create or replace function public.admin_subscription_ref(p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('provider', s.provider, 'reference', s.provider_ref)
    from public.subscriptions s
   where s.user_id = p_user and s.provider in ('app_store','play_store') and s.provider_ref is not null
$$;

revoke all on function public.my_premium(),
  public.admin_apply_subscription(uuid, text, text, text, timestamptz, boolean, boolean, uuid),
  public.admin_subscription_ref(uuid) from public, anon, authenticated;
grant execute on function public.my_premium() to authenticated;
grant execute on function
  public.admin_apply_subscription(uuid, text, text, text, timestamptz, boolean, boolean, uuid),
  public.admin_subscription_ref(uuid) to service_role;

commit;

-- ===== supabase/migrations/042_notifications.sql =====
-- 042_notifications.sql — notifications in the app, on the phone and by email
-- (Pak D 2026-12-22 and 2026-12-28: "kalau ada postingan baru dari teman kamu,
-- komunitas atau announcement peliharaan hilang, kamu akan dapat notifikasi,
-- kamu bisa pilih notif di app saja, hp atau email"). Run once AFTER 001-038.
-- Written to be safely re-runnable. Works with and without 040.
--
-- What: a friend's new post, news in my communities (messages count as one
-- until read; announcements and meet-ups of 040 come one by one), lost pets of
-- friends or within lost_radius_km of my shared map area, sightings of my lost
-- pet, friend requests. Chat, Flash and comments have their own place in the
-- app, so for those only the phone can be switched.
--
-- Where (per user and category, table notification_preferences):
--   app    list public.notifications, kept 60 days
--   phone  private.push_outbox -> Edge Function send-push -> Firebase Cloud
--          Messaging (delivery only). Deleted once sent, after 6 hours at most.
--   email  Edge Function send-email -> Resend. Off until the user turns it on.
--          Lost pets at once, the rest in one daily summary (18.00 WIB), and
--          only what was not read in the app before.
-- After an event pg_net calls the function; a pg_cron job looks every 5 minutes.
--
-- Privacy: phone and email carry names (sender, community; by email also the
-- name and area of a lost pet) and the kind of event. Never message text,
-- captions, comments, sighting notes or photos.
--
-- The token between database and functions is created here in Vault
-- ("push_hook_token"). send-push needs the secret FCM_SERVICE_ACCOUNT. Email
-- starts when the Vault has resend_api_key and a sender is set:
--   update private.notify_config set email_from = 'Kumpaw <notifikasi@kumpaw.id>';
-- Stop all email: set email_from to null.
begin;

insert into private.settings(key, value, note) values
  ('push_max_devices',        10, 'Devices per account that receive notifications (oldest removed first).'),
  ('push_keep_hours',          6, 'Unsent notifications are dropped after this many hours.'),
  ('push_max_attempts',        5, 'Attempts per notification before it is dropped.'),
  ('push_device_stale_days', 270, 'Devices not seen for this many days are removed.'),
  ('max_push_register_per_hour', 60, 'Device registrations per account per hour.'),
  ('max_notify_changes_per_hour', 120, 'Changes of notification choices per account per hour.'),
  ('notify_keep_days',        60, 'Notifications in the app are removed after this many days.'),
  ('notify_community_gap_minutes', 30, 'At most one phone alert per community in this time while its messages are unread.'),
  ('notify_lost_max_people', 500, 'Most people told about one lost-pet announcement.'),
  ('notify_email_hour_utc',   11, 'Hour (UTC) of the daily email summary; 11 = 18.00 WIB.'),
  ('notify_email_per_hour',   50, 'Notification emails per hour, all users together.'),
  ('notify_email_per_day',    90, 'Notification emails per 24 h, all users together (Resend Free: 100 a day).'),
  ('notify_email_max_attempts', 4, 'Attempts per notification email.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables (no client access; RPCs only)
------------------------------------------------------------------------------
-- One row per app installation. device_id = Firebase installation ID.
create table if not exists public.push_devices(
  device_id text primary key check (device_id ~ '^[A-Za-z0-9_:-]+$' and char_length(device_id) between 10 and 300),
  user_id uuid not null references public.profiles(id) on delete cascade,
  platform text not null check (platform in ('android', 'ios')),
  locale text not null default 'id' check (locale in ('id', 'en')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists push_devices_user on public.push_devices(user_id, updated_at desc);

-- No row = app and phone on, email off.
create table if not exists public.notification_preferences(
  user_id uuid not null references public.profiles(id) on delete cascade,
  category text not null check (category in ('posts', 'community', 'lost', 'friends', 'chat', 'flash', 'activity')),
  app boolean not null default true,
  push boolean not null default true,
  email boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (user_id, category),
  check (app or not (push or email)),
  check (not email or category in ('posts', 'community', 'lost'))
);

-- Language and unsubscribe code for emails; made when email is first turned on.
create table if not exists public.notification_email(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  locale text not null default 'id' check (locale in ('id', 'en')),
  code uuid not null unique default gen_random_uuid()
);

-- The list in the app. ref: post, announcement, community or (friends) person.
create table if not exists public.notifications(
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('friend_post', 'community_post', 'community_announcement', 'community_event',
                                     'lost_pet', 'sighting', 'friend_request', 'friend_accepted')),
  actor_id uuid not null references public.profiles(id) on delete cascade,
  ref uuid not null,
  community_id uuid references public.communities(id) on delete cascade,
  events int not null default 1,
  created_at timestamptz not null default now(),
  alerted_at timestamptz not null default now(),
  read_at timestamptz,
  email_due timestamptz,
  emailed_at timestamptz,
  email_attempts int not null default 0,
  unique (user_id, kind, ref)
);
create index if not exists notifications_list on public.notifications(user_id, created_at desc);
create index if not exists notifications_email on public.notifications(email_due)
  where email_due is not null and emailed_at is null and read_at is null;

-- When emails went out (no addresses), for the hourly and daily limits.
create table if not exists private.email_sends(sent_at timestamptz not null default now());
create index if not exists email_sends_time on private.email_sends(sent_at);

alter table public.push_devices enable row level security;
alter table public.notification_preferences enable row level security;
alter table public.notification_email enable row level security;
alter table public.notifications enable row level security;
revoke all on public.push_devices, public.notification_preferences, public.notification_email, public.notifications
  from anon, authenticated;

create table if not exists private.push_outbox(
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('message', 'friend_request', 'friend_accepted', 'flash', 'comment', 'sighting',
                                     'friend_post', 'community_post', 'community_announcement', 'community_event', 'lost_pet')),
  actor_id uuid not null references public.profiles(id) on delete cascade,
  ref uuid,
  attempts int not null default 0,
  locked_until timestamptz not null default now(),
  created_at timestamptz not null default now()
);
-- Several messages from one friend while one is still waiting = one alert.
create unique index if not exists push_outbox_once on private.push_outbox
  (user_id, kind, actor_id, coalesce(ref, '00000000-0000-0000-0000-000000000000'::uuid));
create index if not exists push_outbox_due on private.push_outbox(locked_until);

create table if not exists private.notify_config(
  only_row boolean primary key default true check (only_row),
  functions_url text not null,
  email_from text,
  email_reply_to text,
  web_url text not null
);
insert into private.notify_config(functions_url, email_reply_to, web_url)
values ('https://betqztaxtkyzuxjurljy.supabase.co/functions/v1', 'goodsamaritanscompany@gmail.com', 'https://kumpaw.id')
on conflict (only_row) do nothing;

------------------------------------------------------------------------------
-- 2. Token and calls to the Edge Functions
------------------------------------------------------------------------------
do $$ begin
  if to_regprocedure('vault.create_secret(text,text,text,uuid)') is not null then
    execute $q$
      select vault.create_secret(
        replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
        'push_hook_token', 'Database to Edge Functions send-push and send-email')
       where not exists (select 1 from vault.secrets where name = 'push_hook_token')$q$;
  end if;
end $$;

create or replace function private.vault_value(p_name text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare t text;
begin
  if to_regclass('vault.decrypted_secrets') is null then return null; end if;
  execute 'select max(decrypted_secret) from vault.decrypted_secrets where name = $1' into t using p_name;
  return nullif(t, '');
end $$;

create or replace function private.check_hook(p_token text) returns void
language plpgsql stable security definer set search_path = '' as $$
declare t text := private.vault_value('push_hook_token');
begin
  if t is null or p_token is distinct from t then raise exception 'forbidden'; end if;
end $$;

-- fn: send-push or send-email
create or replace function private.notify_poke(fn text) returns void
language plpgsql security definer set search_path = '' as $$
declare t text := private.vault_value('push_hook_token'); u text;
begin
  if t is null or to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then return; end if;
  select c.functions_url into u from private.notify_config c;
  if u is null then return; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 20000)'
    using u || '/' || fn, '{}'::jsonb, jsonb_build_object('Content-Type', 'application/json', 'x-push-token', t);
end $$;

create or replace function private.email_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.notify_config c where c.email_from is not null)
     and private.vault_value('resend_api_key') is not null
$$;

create or replace function private.email_waiting() returns boolean
language sql stable security definer set search_path = '' as $$
  select private.email_on() and exists (
    select 1 from public.notifications n
     where n.email_due <= now() and n.emailed_at is null and n.read_at is null)
$$;

-- Every 5 minutes: drop what is too old, retry what is still waiting.
create or replace function private.notify_maintain() returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from private.push_outbox o
   where o.created_at < now() - make_interval(hours => private.setting('push_keep_hours')::int)
      or o.attempts >= private.setting('push_max_attempts');
  delete from public.push_devices d
   where d.updated_at < now() - make_interval(days => private.setting('push_device_stale_days')::int);
  if exists (select 1 from private.push_outbox o where o.locked_until <= now()) then
    perform private.notify_poke('send-push');
  end if;
  delete from public.notifications n
   where n.created_at < now() - make_interval(days => private.setting('notify_keep_days')::int);
  delete from private.email_sends e where e.sent_at < now() - interval '2 days';
  if private.email_waiting() then perform private.notify_poke('send-email'); end if;
end $$;

------------------------------------------------------------------------------
-- 3. Events
------------------------------------------------------------------------------
create or replace function private.notify_category(kind text) returns text
language sql immutable set search_path = '' as $$
  select case when kind = 'message' then 'chat'
              when kind in ('friend_request', 'friend_accepted') then 'friends'
              when kind = 'flash' then 'flash'
              when kind = 'friend_post' then 'posts'
              when kind in ('community_post', 'community_announcement', 'community_event') then 'community'
              when kind in ('lost_pet', 'sighting') then 'lost'
              else 'activity' end
$$;

-- target: app, push or email
create or replace function private.notify_wanted(p_user uuid, p_kind text, p_target text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case p_target when 'app' then p.app when 'push' then p.push else p.email end
      from public.notification_preferences p
     where p.user_id = p_user and p.category = private.notify_category(p_kind)), p_target <> 'email')
$$;

-- True when a row was added or refreshed.
create or replace function private.push_enqueue(p_user uuid, p_kind text, p_actor uuid, p_ref uuid default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_user is null or p_actor is null or p_user = p_actor
     or not exists (select 1 from public.push_devices d where d.user_id = p_user)
     or private.are_blocked(p_user, p_actor)
     or not private.notify_wanted(p_user, p_kind, 'push') then
    return false;
  end if;
  insert into private.push_outbox(user_id, kind, actor_id, ref) values (p_user, p_kind, p_actor, p_ref)
  on conflict (user_id, kind, actor_id, coalesce(ref, '00000000-0000-0000-0000-000000000000'::uuid))
    do update set created_at = now(), attempts = 0, locked_until = now();
  return true;
end $$;

-- In the list, and from there to the phone and email. True when the phone
-- gets an alert.
create or replace function private.notify(p_user uuid, p_kind text, p_actor uuid, p_ref uuid, p_community uuid default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare due timestamptz; alert boolean;
begin
  if p_user is null or p_actor is null or p_user = p_actor
     or private.are_blocked(p_user, p_actor)
     or not private.notify_wanted(p_user, p_kind, 'app') then
    return false;
  end if;
  if private.notify_wanted(p_user, p_kind, 'email') then
    due := now();
    if private.notify_category(p_kind) <> 'lost' then
      due := date_trunc('day', now(), 'UTC') + make_interval(hours => private.setting('notify_email_hour_utc')::int);
      if due <= now() then due := due + interval '1 day'; end if;
    end if;
  end if;
  insert into public.notifications as n (user_id, kind, actor_id, ref, community_id, email_due)
  values (p_user, p_kind, p_actor, p_ref, p_community, due)
  on conflict (user_id, kind, ref) do update
    set actor_id = excluded.actor_id,
        created_at = now(),
        read_at = null,
        events = case when n.read_at is null then n.events + 1 else 1 end,
        -- A community still unread since the last summary is not repeated.
        email_due = case when n.read_at is null and p_kind = 'community_post'
                         then coalesce(n.email_due, excluded.email_due) else excluded.email_due end,
        emailed_at = case when n.read_at is null and p_kind = 'community_post' then n.emailed_at end,
        email_attempts = 0,
        alerted_at = case when p_kind = 'community_post' and n.read_at is null
                           and n.alerted_at > now() - make_interval(mins => private.setting('notify_community_gap_minutes')::int)
                          then n.alerted_at else now() end
  returning n.alerted_at = now() into alert;
  return alert and private.push_enqueue(p_user, p_kind, p_actor, p_ref);
end $$;

create or replace function private.friends_of(u uuid) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select case when c.sender = u then c.receiver else c.sender end
    from public.connections c
   where c.status = 'accepted' and u in (c.sender, c.receiver)
$$;

-- A failed notification never blocks the message, post or announcement.
create or replace function private.notify_on_event() returns trigger
language plpgsql security definer set search_path = '' as $$
declare queued boolean := false; owner uuid; k text; animal text;
begin
  if tg_table_name = 'messages' then
    queued := private.push_enqueue(new.receiver, 'message', new.sender);
  elsif tg_table_name = 'connections' then
    if tg_op = 'INSERT' and new.status = 'pending' then
      queued := private.notify(new.receiver, 'friend_request', new.sender, new.sender);
    elsif tg_op = 'UPDATE' and old.status = 'pending' and new.status = 'accepted' then
      queued := private.notify(new.sender, 'friend_accepted', new.receiver, new.receiver);
    end if;
  elsif tg_table_name = 'flashes' then
    select coalesce(bool_or(private.push_enqueue(f, 'flash', new.owner_id)), false) into queued
      from private.friends_of(new.owner_id) f
     where not exists (select 1 from public.flash_mutes m
                        where m.user_id = f and m.muted = new.owner_id);
  elsif tg_table_name = 'pet_post_comments' then
    select p.owner_id into owner from public.pet_posts p where p.id = new.post_id;
    queued := private.push_enqueue(owner, 'comment', new.author_id, new.post_id);
  elsif tg_table_name = 'lost_pet_sightings' then
    select a.owner_id into owner from public.lost_pet_alerts a where a.id = new.alert_id;
    queued := private.notify(owner, 'sighting', new.reporter, new.alert_id);
  elsif tg_table_name = 'pet_posts' then
    -- A photo that waited for the animal check (028) counts when it passes;
    -- a post that an admin shows again does not.
    if new.hidden_at is not null
       or (tg_op = 'UPDATE' and old.hidden_reason is distinct from 'photo_check') then
      return null;
    end if;
    select x.species into animal from public.pets x where x.id = new.pet_id;
    select coalesce(bool_or(private.notify(f, 'friend_post', new.owner_id, new.id)), false) into queued
      from private.friends_of(new.owner_id) f
     where not exists (select 1 from public.feed_preferences w
                        where w.user_id = f and w.species = animal and w.preference = -1);
  elsif tg_table_name = 'community_posts' then
    -- 040 adds these columns.
    k := case when (to_jsonb(new) ->> 'announcement')::boolean then 'community_announcement'
              when to_jsonb(new) ->> 'event_id' is not null then 'community_event'
              else 'community_post' end;
    -- Always in the same order, so two messages at once cannot block each other.
    select coalesce(bool_or(private.notify(m.user_id, k, new.author,
             case when k = 'community_post' then new.community_id else new.id end, new.community_id)), false)
      into queued
      from (select x.user_id from public.community_members x
             where x.community_id = new.community_id and x.user_id <> new.author
             order by x.user_id) m;
  elsif tg_table_name = 'lost_pet_alerts' then
    select coalesce(bool_or(private.notify(w.person, 'lost_pet', new.owner_id, new.id)), false) into queued
      from (select v.person from (
              select f as person, 0 as rank from private.friends_of(new.owner_id) f
              union all
              select p.owner_id, 1 from private.discovery_positions p
               where extensions.st_dwithin(p.pos, new.area, private.setting('lost_radius_km') * 1000)
                 and private.my_position(p.owner_id) is not null) v
             group by v.person order by min(v.rank), v.person
             limit private.setting('notify_lost_max_people')::int) w;
  end if;
  if queued then perform private.notify_poke('send-push'); end if;
  if tg_table_name in ('lost_pet_alerts', 'lost_pet_sightings') and private.email_waiting() then
    perform private.notify_poke('send-email');
  end if;
  return null;
exception when others then
  raise warning 'notify_on_event failed: %', sqlerrm;
  return null;
end $$;

drop trigger if exists push_message on public.messages;
create trigger push_message after insert on public.messages
  for each row execute function private.notify_on_event();
drop trigger if exists push_connection on public.connections;
create trigger push_connection after insert or update of status on public.connections
  for each row execute function private.notify_on_event();
drop trigger if exists push_flash on public.flashes;
create trigger push_flash after insert on public.flashes
  for each row execute function private.notify_on_event();
drop trigger if exists push_comment on public.pet_post_comments;
create trigger push_comment after insert on public.pet_post_comments
  for each row execute function private.notify_on_event();
drop trigger if exists push_sighting on public.lost_pet_sightings;
create trigger push_sighting after insert on public.lost_pet_sightings
  for each row execute function private.notify_on_event();
drop trigger if exists notify_post on public.pet_posts;
create trigger notify_post after insert or update of hidden_at on public.pet_posts
  for each row execute function private.notify_on_event();
drop trigger if exists notify_community on public.community_posts;
create trigger notify_community after insert on public.community_posts
  for each row execute function private.notify_on_event();
drop trigger if exists notify_lost on public.lost_pet_alerts;
create trigger notify_lost after insert on public.lost_pet_alerts
  for each row execute function private.notify_on_event();

------------------------------------------------------------------------------
-- 4. For the Edge Functions (service role + token)
------------------------------------------------------------------------------
-- Still there, and still for this person?
create or replace function private.notification_valid(n public.notifications) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(n.user_id, n.actor_id)
     and case
       when n.kind = 'friend_post' then private.are_friends(n.user_id, n.actor_id) and private.can_see_post(n.user_id, n.ref)
       when n.kind = 'community_post' then private.is_member(n.community_id, n.user_id)
       when n.kind in ('community_announcement', 'community_event') then private.is_member(n.community_id, n.user_id)
              and exists (select 1 from public.community_posts p where p.id = n.ref and to_jsonb(p) ->> 'hidden_at' is null)
       when n.kind = 'lost_pet' then private.can_see_lost(n.user_id, n.ref)
       when n.kind = 'sighting' then exists (select 1 from public.lost_pet_alerts a
              where a.id = n.ref and a.owner_id = n.user_id)
       when n.kind = 'friend_request' then coalesce(private.connection_status(n.user_id, n.actor_id) = 'pending', false)
       else private.are_friends(n.user_id, n.actor_id) end
$$;

-- Still worth sending? (read, answered, unsent or blocked in the meantime)
create or replace function private.push_still_valid(o private.push_outbox) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(o.user_id, o.actor_id)
     and private.notify_wanted(o.user_id, o.kind, 'push')
     and case o.kind
       when 'message' then exists (select 1 from public.messages m
              where m.sender = o.actor_id and m.receiver = o.user_id and m.read_at is null)
       when 'flash' then exists (select 1 from public.flashes f
              where f.owner_id = o.actor_id and private.flash_open_for(o.user_id, f.owner_id, f.expires_at)
                and not exists (select 1 from public.flash_views v where v.flash_id = f.id and v.viewer = o.user_id))
       when 'comment' then true
       else exists (select 1 from public.notifications n
              where n.user_id = o.user_id and n.kind = o.kind and n.ref = o.ref
                and n.read_at is null and private.notification_valid(n)) end
$$;

create or replace function public.push_claim(token text, lim int default 200)
returns table(id bigint, device_id text, platform text, locale text, kind text,
              actor_id uuid, actor_name text, ref uuid, community_id uuid, community_name text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform private.check_hook(push_claim.token);
  delete from private.push_outbox o where o.locked_until <= now() and not private.push_still_valid(o);
  return query
  with due as (
    select o.id from private.push_outbox o
     where o.locked_until <= now() and o.attempts < private.setting('push_max_attempts')
     order by o.id
     limit least(greatest(coalesce(push_claim.lim, 200), 1), 500)
     for update skip locked),
  got as (
    update private.push_outbox o
       set attempts = o.attempts + 1, locked_until = now() + interval '2 minutes'
      from due where o.id = due.id
    returning o.id, o.user_id, o.kind, o.actor_id, o.ref)
  select g.id, d.device_id, d.platform, d.locale, g.kind, g.actor_id, a.display_name, g.ref, c.id, c.name
    from got g
    join public.push_devices d on d.user_id = g.user_id
    join public.profiles a on a.id = g.actor_id
    left join public.notifications n on n.user_id = g.user_id and n.kind = g.kind and n.ref = g.ref
    left join public.communities c on c.id = n.community_id
   order by g.id;
end $$;

-- done: rows to delete; dead: devices that no longer exist at Firebase.
create or replace function public.push_done(token text, done bigint[], dead text[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_hook(push_done.token);
  -- A newer event refreshed the row while it was being sent: keep it.
  delete from private.push_outbox o where o.id = any(push_done.done) and o.locked_until > now();
  delete from public.push_devices d where d.device_id = any(push_done.dead);
end $$;

-- Sender and key for send-email; no row while email is off.
create or replace function public.email_sender(token text)
returns table(api_key text, sender text, reply_to text, web_url text, functions_url text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.check_hook(email_sender.token);
  return query
  select private.vault_value('resend_api_key'), c.email_from, c.email_reply_to, c.web_url, c.functions_url
    from private.notify_config c where private.email_on();
end $$;

-- One row per person. Marked as sent here, so a crash never sends twice;
-- email_failed puts them back.
create or replace function public.email_claim(token text, lim int default 20)
returns table(email text, locale text, display_name text, code uuid, ids bigint[], items jsonb)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare budget int;
begin
  perform private.check_hook(email_claim.token);
  if not private.email_on() then return; end if;
  perform pg_advisory_xact_lock(hashtext('kumpaw-email-claim'));
  -- Turned off, blocked, deleted or left in the meantime.
  update public.notifications n set email_due = null
   where n.email_due <= now() and n.emailed_at is null and n.read_at is null
     and not (private.notify_wanted(n.user_id, n.kind, 'email') and private.notification_valid(n)
              and exists (select 1 from auth.users a join public.notification_email e on e.user_id = a.id
                           where a.id = n.user_id and a.email_confirmed_at is not null and coalesce(a.email, '') <> ''));
  budget := least(greatest(coalesce(email_claim.lim, 20), 1), 50,
    private.setting('notify_email_per_hour') - (select count(*) from private.email_sends s where s.sent_at > now() - interval '1 hour'),
    private.setting('notify_email_per_day') - (select count(*) from private.email_sends s where s.sent_at > now() - interval '1 day'));
  if budget <= 0 then return; end if;
  return query
  with people as (
    select n.user_id from public.notifications n
     where n.email_due <= now() and n.emailed_at is null and n.read_at is null
     group by n.user_id
     -- Lost pets first when the limit is near.
     order by bool_or(private.notify_category(n.kind) = 'lost') desc, min(n.email_due), n.user_id
     limit budget),
  taken as (
    update public.notifications n set emailed_at = now(), email_attempts = n.email_attempts + 1
      from people p
     where n.user_id = p.user_id and n.email_due <= now() and n.emailed_at is null and n.read_at is null
    returning n.id, n.user_id, n.kind, n.actor_id, n.ref, n.community_id, n.events, n.created_at),
  logged as (
    insert into private.email_sends(sent_at) select now() from people)
  select u.email::text, e.locale, me.display_name, e.code, array_agg(t.id order by t.id),
         jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'kind', t.kind, 'actor', a.display_name, 'community', c.name, 'events', t.events,
           'pet', x.name, 'area', case when t.kind = 'lost_pet' then l.area_text end))
           order by (private.notify_category(t.kind) = 'lost') desc, t.created_at desc)
    from taken t
    join auth.users u on u.id = t.user_id
    join public.notification_email e on e.user_id = t.user_id
    join public.profiles me on me.id = t.user_id
    join public.profiles a on a.id = t.actor_id
    left join public.communities c on c.id = t.community_id
    left join public.lost_pet_alerts l on t.kind in ('lost_pet', 'sighting') and l.id = t.ref
    left join public.pets x on x.id = l.pet_id
   group by t.user_id, u.email, e.locale, me.display_name, e.code;
end $$;

create or replace function public.email_failed(token text, ids bigint[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_hook(email_failed.token);
  update public.notifications n
     set emailed_at = null,
         email_due = case when n.email_attempts < private.setting('notify_email_max_attempts')
                          then now() + interval '10 minutes' * n.email_attempts end
   where n.id = any(email_failed.ids) and n.emailed_at is not null;
end $$;

-- "Berhenti menerima email" in an email: works without signing in.
create or replace function public.email_unsubscribe(code uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare u uuid;
begin
  select e.user_id into u from public.notification_email e where e.code = email_unsubscribe.code;
  if u is null then return false; end if;
  update public.notification_preferences p set email = false, updated_at = now() where p.user_id = u and p.email;
  return true;
end $$;

------------------------------------------------------------------------------
-- 5. For the app
------------------------------------------------------------------------------
create or replace function public.register_push_device(device_id text, platform text, locale text default 'id') returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user();
begin
  if device_id is null or device_id !~ '^[A-Za-z0-9_:-]+$'
     or char_length(device_id) not between 10 and 300 or platform is null or platform not in ('android', 'ios') then
    raise exception 'Invalid device / Perangkat tidak valid';
  end if;
  perform private.consume('push_register', private.setting('max_push_register_per_hour'), interval '1 hour');
  -- A phone belongs to the account that signed in last.
  insert into public.push_devices as d (device_id, user_id, platform, locale)
  values (device_id, u, platform, case when locale = 'en' then 'en' else 'id' end)
  on conflict on constraint push_devices_pkey do update
    set user_id = excluded.user_id, platform = excluded.platform,
        locale = excluded.locale, updated_at = now();
  delete from public.push_devices d
   where d.user_id = u and d.device_id in (
     select x.device_id from public.push_devices x where x.user_id = u
      order by x.updated_at desc, x.device_id
      offset private.setting('push_max_devices')::int);
end $$;

create or replace function public.unregister_push_device(device_id text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.push_devices d
   where d.device_id = unregister_push_device.device_id and d.user_id = u;
end $$;

-- email: the account's confirmed address, null without one.
-- email_ready: false while Kumpaw does not send notification emails yet.
create or replace function public.my_notification_settings() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return jsonb_build_object(
    'email', (select nullif(a.email, '') from auth.users a where a.id = u and a.email_confirmed_at is not null),
    'email_ready', private.email_on(),
    'phones', (select count(*) from public.push_devices d where d.user_id = u),
    'categories', (select jsonb_object_agg(k.c, jsonb_build_object(
        'app', coalesce(p.app, true), 'push', coalesce(p.push, true), 'email', coalesce(p.email, false)))
      from unnest(array['posts', 'community', 'lost', 'friends', 'chat', 'flash', 'activity']) k(c)
      left join public.notification_preferences p on p.user_id = u and p.category = k.c));
end $$;

create or replace function public.set_notification_choice(category text, app boolean, push boolean, email boolean,
                                                          locale text default 'id') returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  u uuid := private.require_user();
  a boolean := coalesce(app, true); lang text := case when locale = 'en' then 'en' else 'id' end;
begin
  if category is null or category not in ('posts', 'community', 'lost', 'friends', 'chat', 'flash', 'activity')
     or (coalesce(email, false) and category not in ('posts', 'community', 'lost')) then
    raise exception 'Invalid choice / Pilihan tidak valid';
  end if;
  perform private.consume('notify_choice', private.setting('max_notify_changes_per_hour'), interval '1 hour');
  if coalesce(email, false) and a then
    if not exists (select 1 from auth.users x where x.id = u and x.email_confirmed_at is not null and coalesce(x.email, '') <> '') then
      raise exception 'Your account has no confirmed email address / Akun Anda belum punya alamat email terkonfirmasi';
    end if;
    insert into public.notification_email as e (user_id, locale) values (u, lang)
    on conflict on constraint notification_email_pkey do update set locale = excluded.locale;
  end if;
  insert into public.notification_preferences as p (user_id, category, app, push, email)
  values (u, category, a, a and coalesce(push, true), a and coalesce(email, false))
  on conflict on constraint notification_preferences_pkey do update
    set app = excluded.app, push = excluded.push, email = excluded.email, updated_at = now();
end $$;

-- detail: caption, announcement or area; only shown in the app.
create or replace function public.my_notifications(before timestamptz default null, lim int default 40)
returns table(id bigint, kind text, actor_id uuid, actor_name text, actor_avatar text, ref uuid,
              community_id uuid, community_name text, pet_name text, detail text, events int,
              created_at timestamptz, is_new boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  return query
  select n.id, n.kind, n.actor_id, a.display_name, a.avatar_path, n.ref, n.community_id, c.name, x.name,
         left(case when n.kind = 'friend_post' then p.caption
                   when n.kind in ('community_announcement', 'community_event') then m.body
                   when n.kind = 'lost_pet' then l.area_text end, 140),
         n.events, n.created_at, n.read_at is null
    from public.notifications n
    join public.profiles a on a.id = n.actor_id
    left join public.communities c on c.id = n.community_id
    left join public.pet_posts p on n.kind = 'friend_post' and p.id = n.ref
    left join public.community_posts m on n.kind in ('community_announcement', 'community_event') and m.id = n.ref
    left join public.lost_pet_alerts l on n.kind in ('lost_pet', 'sighting') and l.id = n.ref
    left join public.pets x on x.id = coalesce(l.pet_id, p.pet_id)
   where n.user_id = u and (my_notifications.before is null or n.created_at < my_notifications.before)
     and private.notification_valid(n)
   order by n.created_at desc, n.id desc
   limit least(greatest(coalesce(my_notifications.lim, 40), 1), 100);
end $$;

create or replace function public.notifications_unread() returns int
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return (select count(*)::int from (
    select 1 from public.notifications n
     where n.user_id = u and n.read_at is null and private.notification_valid(n) limit 100) x);
end $$;

-- Everything up to "until" (what the list showed), or one community.
create or replace function public.mark_notifications_read(until timestamptz default null, community uuid default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.notifications n set read_at = now()
   where n.user_id = u and n.read_at is null
     and (mark_notifications_read.until is null or n.created_at <= mark_notifications_read.until)
     and (mark_notifications_read.community is null or n.community_id = mark_notifications_read.community);
end $$;

------------------------------------------------------------------------------
-- 6. Privileges and schedule
------------------------------------------------------------------------------
revoke all on function
  public.push_claim(text, int), public.push_done(text, bigint[], text[]),
  public.register_push_device(text, text, text), public.unregister_push_device(text),
  public.email_sender(text), public.email_claim(text, int), public.email_failed(text, bigint[]),
  public.email_unsubscribe(uuid),
  public.my_notification_settings(), public.set_notification_choice(text, boolean, boolean, boolean, text),
  public.my_notifications(timestamptz, int), public.notifications_unread(),
  public.mark_notifications_read(timestamptz, uuid)
from public, anon, authenticated;
grant execute on function
  public.register_push_device(text, text, text), public.unregister_push_device(text),
  public.my_notification_settings(), public.set_notification_choice(text, boolean, boolean, boolean, text),
  public.my_notifications(timestamptz, int), public.notifications_unread(),
  public.mark_notifications_read(timestamptz, uuid)
to authenticated;
grant execute on function public.push_claim(text, int), public.push_done(text, bigint[], text[]),
  public.email_sender(text), public.email_claim(text, int), public.email_failed(text, bigint[]),
  public.email_unsubscribe(uuid)
to service_role;
revoke all on all functions in schema private from public, anon, authenticated;
revoke all on all tables in schema private from anon, authenticated;

do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    execute $q$select cron.schedule('kumpaw-notify', '*/5 * * * *', 'select private.notify_maintain()')$q$;
  end if;
end $$;

commit;

-- ===== supabase/migrations/043_announcements_tab.sql =====
-- 043_announcements_tab.sql — "Pengumuman" tab: lost pets for everybody, and
-- the announcements of my communities. Run once AFTER 042. Safe to re-run.
--
-- Pak D (2026-12-28): a lost-dog announcement was not shown to other users;
-- "sebaiknya ditambahkan tab di halaman utama", "ketika masuk ada 2 pilihan
-- lost pet announcement sama communities announcement".
--
-- * Lost pets: every signed-in user now gets every live announcement, not
--   only friends and people within lost_radius_km. lost_radius_km no longer
--   hides anything: it decides which ones come first, and who is notified
--   (042, unchanged). Blocked users, hidden, found and expired announcements
--   stay out. The area is still a ~220 m cell. Older apps get this too.
-- * Community announcements: only from communities the caller has joined.
begin;

insert into private.settings(key, value, note) values
  ('lost_radius_km', 10, 'Lost pets within this distance (km) are listed first, and people there are notified.')
on conflict (key) do update set note = excluded.note;

-- Same signature as 016. Own first, then friends' and those within
-- lost_radius_km of the search point, then the rest; newest first in each.
create or replace function public.lost_pets_near(lat double precision default null, lng double precision default null)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  origin extensions.geography;
  r double precision := private.setting('lost_radius_km') * 1000;
  ids uuid[];
begin
  if (lat is null) <> (lng is null) or (lat is not null and not (lat between -90 and 90 and lng between -180 and 180)) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  perform private.consume('lost_search', private.setting('max_lost_search_per_hour'), interval '1 hour');
  perform private.purge_lost();
  origin := case when lat is not null
                 then private.point(private.snap(lat, 0.01, 90), private.snap(lng, 0.01, 180))
                 else private.my_position(u) end;
  ids := array(
    select a.id from public.lost_pet_alerts a
     where a.owner_id = u
        or (private.lost_live(a) and not private.are_blocked(u, a.owner_id))
     order by (a.owner_id = u) desc,
              (coalesce(private.connection_status(u, a.owner_id) = 'accepted', false)
               or coalesce(extensions.st_dwithin(origin, a.area, r), false)) desc,
              a.last_seen_at desc, a.id
     limit 60);
  return query
  select x.* from private.lost_rows(u, ids, origin) x order by array_position(ids, x.id);
end $$;

-- Newest first. The same rules as community_feed (040).
create or replace function public.my_community_announcements(max_rows int default 50)
returns table(community_id uuid, community_name text,
              id uuid, author uuid, author_name text, body text, created_at timestamptz, mine boolean,
              announcement boolean, media_kind text, media_path text, thumb_path text, duration_s numeric,
              event_id uuid, poll_id uuid, pinned boolean, hidden boolean, can_delete boolean)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, p.id, p.author, a.display_name, p.body, p.created_at, p.author = auth.uid(),
         p.announcement, p.media_kind, p.media_path, p.thumb_path, p.duration_s,
         p.event_id, p.poll_id, p.pinned_at is not null, p.hidden_at is not null,
         p.author = auth.uid() or private.can_manage(p.community_id, auth.uid(), p.author)
    from public.community_members m
    join public.communities c on c.id = m.community_id
    join public.community_posts p on p.community_id = m.community_id and p.announcement
    join public.profiles a on a.id = p.author
   where m.user_id = auth.uid()
     and not private.are_blocked(auth.uid(), p.author)
     and (p.hidden_at is null or p.author = auth.uid())
   order by p.created_at desc, p.id
   limit least(greatest(coalesce(max_rows, 50), 1), 200)
$$;

revoke all on function public.lost_pets_near(double precision, double precision),
  public.my_community_announcements(int) from public, anon, authenticated;
grant execute on function public.lost_pets_near(double precision, double precision),
  public.my_community_announcements(int) to authenticated;

commit;

-- ===== supabase/migrations/044_lost_pet_chat.sql =====
-- 044_lost_pet_chat.sql — a chat on every lost-pet announcement instead of a
-- phone number (Pak D, 2026-12-29: "untuk pilihan kontak jangan masukan nomor
-- telpon, tapi kolom chat di halaman announcement tersebut saja, setiap user
-- bisa upload foto dan sharing google loc").
-- Run once AFTER 001-043. Safe to re-run.
--
-- * Phone numbers: no longer accepted for announcements and sightings (what an
--   older app still sends is dropped), and numbers saved before are no longer
--   returned with an announcement. They stay in lost_pet_alerts.contact_phone
--   until the owner edits the announcement or it is deleted. Erase all now:
--     update public.lost_pet_alerts set contact_phone = null;
--   A number left with a sighting before 044 stays visible to the pet's owner:
--   it may be the only way to reach that person.
-- * Chat: whoever may open the announcement reads it, and writes while the
--   announcement is live. Text, a photo and/or a location, never seen by
--   blocked users. The author and the pet's owner can delete a message.
-- * A location is only stored when the user shares it: rounded to 4 decimals
--   (~11 m) and visible to everybody who can open the announcement.
-- * Photos: bucket lost-pets under <author>/m/..., with their own limits.
-- * After lost_hide_report_count different trusted reporters a message is
--   hidden. Show it again:
--     update public.lost_pet_messages set hidden_at = null where id = '...';
-- * The owner and everybody who wrote in the chat are notified (042, category
--   "lost"): one row per announcement until it is read.
begin;

insert into private.settings(key, value, note) values
  ('max_lost_chat_per_hour',         60, 'Messages in lost-pet chats per account per hour.'),
  ('max_lost_chat_photos_per_day',   20, 'Photos in lost-pet chats per account per 24 h.'),
  ('lost_chat_pending_max',           3, 'Chat photos in lost-pets not (yet) attached to a message, per account.'),
  ('max_lost_chat_storage_mb_user',  30, 'Lost-pet chat photos per account (MB).'),
  ('max_lost_chat_storage_mb_total', 100,'Lost-pet chat photos of all accounts (MB). Free plan = 1 GB for everything.'),
  ('notify_lost_chat_gap_minutes',    5, 'At most one phone alert per lost-pet chat in this time while its messages are unread.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. No phone numbers
------------------------------------------------------------------------------
create or replace function private.drop_lost_phone() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.contact_phone := null;
  return new;
end $$;
drop trigger if exists drop_phone on public.lost_pet_alerts;
create trigger drop_phone before insert or update of contact_phone on public.lost_pet_alerts
  for each row execute function private.drop_lost_phone();
drop trigger if exists drop_phone on public.lost_pet_sightings;
create trigger drop_phone before insert on public.lost_pet_sightings
  for each row execute function private.drop_lost_phone();

-- 016 without the number (the column stays for older apps).
create or replace function private.lost_rows(viewer uuid, ids uuid[], origin extensions.geography)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language sql stable security definer set search_path = '' as $$
  select a.id, a.owner_id, o.display_name, a.pet_id, x.name, x.species, x.breed, a.photo_path,
         extensions.st_y(a.area::extensions.geometry), extensions.st_x(a.area::extensions.geometry),
         a.area_text, a.last_seen_at, a.description, null::text, a.status, a.expires_at, a.created_at,
         case when origin is null then null
              else greatest(0.5, ceil(extensions.st_distance(origin, a.area) / 500.0) * 0.5) end,
         a.owner_id = viewer,
         coalesce(private.connection_status(viewer, a.owner_id) = 'accepted', false),
         case when a.owner_id = viewer
              then (select count(*) from public.lost_pet_sightings s where s.alert_id = a.id) else 0 end,
         a.hidden_at is not null
    from public.lost_pet_alerts a
    join public.profiles o on o.id = a.owner_id
    join public.pets x on x.id = a.pet_id
   where a.id = any(ids)
   order by (a.owner_id = viewer) desc, (a.status = 'active') desc, a.last_seen_at desc, a.id
$$;

------------------------------------------------------------------------------
-- 2. Messages
------------------------------------------------------------------------------
create table if not exists public.lost_pet_messages(
  id uuid primary key default gen_random_uuid(),
  alert_id uuid not null references public.lost_pet_alerts(id) on delete cascade,
  author uuid not null references public.profiles(id) on delete cascade,
  body text not null default '' check (char_length(body) <= 1000 and body !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]'),
  photo_path text unique check (photo_path is null or photo_path like author::text || '/m/%'),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  hidden_at timestamptz,
  created_at timestamptz not null default now(),
  check ((lat is null) = (lng is null)),
  check (body <> '' or photo_path is not null or lat is not null)
);
create index if not exists lost_pet_messages_alert on public.lost_pet_messages(alert_id, created_at desc);
create index if not exists lost_pet_messages_author on public.lost_pet_messages(author);
alter table public.lost_pet_messages enable row level security;
revoke all on public.lost_pet_messages from anon, authenticated;

drop trigger if exists tolak_kata_kasar on public.lost_pet_messages;
create trigger tolak_kata_kasar before insert or update on public.lost_pet_messages
  for each row execute function private.tolak_kata_kasar('body:teks');

------------------------------------------------------------------------------
-- 3. Photos (<uid>/l/ announcement, <uid>/m/ chat)
------------------------------------------------------------------------------
create or replace function private.lost_media_attached(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.lost_pet_alerts a where a.photo_path = p_name)
      or exists (select 1 from public.lost_pet_messages m where m.photo_path = p_name)
$$;

create or replace function private.lost_chat_bytes(p_owner uuid default null) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(coalesce((o.metadata ->> 'size')::bigint,
                                         (o.metadata ->> 'contentLength')::bigint, 0), 0)), 0)::bigint
    from storage.objects o
   where o.bucket_id = 'lost-pets' and (storage.foldername(o.name))[2] = 'm'
     and (p_owner is null or (storage.foldername(o.name))[1] = p_owner::text)
$$;

create or replace function public.can_read_lost_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and auth.uid() is not null
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (select 1 from public.lost_pet_alerts a
                      where a.photo_path = p_name and private.can_see_lost(auth.uid(), a.id))
          or exists (select 1 from public.lost_pet_messages m
                      where m.photo_path = p_name and m.hidden_at is null
                        and private.can_see_lost(auth.uid(), m.alert_id)
                        and not private.are_blocked(auth.uid(), m.author)))
$$;

create or replace function private.can_upload_lost_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); kind text := (storage.foldername(p_name))[2]; pending int; recent int; today int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text or coalesce(kind, '') not in ('l', 'm') then
    return false;
  end if;
  select count(*) filter (where not private.lost_media_attached(o.name)),
         count(*) filter (where o.created_at > now() - interval '1 hour'),
         count(*) filter (where o.created_at > now() - interval '1 day')
    into pending, recent, today
    from storage.objects o
   where o.bucket_id = 'lost-pets' and (storage.foldername(o.name))[1] = u::text
     and (storage.foldername(o.name))[2] = kind;
  if kind = 'l' then
    return pending < private.setting('lost_pending_max') and recent < private.setting('lost_uploads_per_hour');
  end if;
  return pending < private.setting('lost_chat_pending_max')
     and today < private.setting('max_lost_chat_photos_per_day')
     and private.lost_chat_bytes(u) < private.setting('max_lost_chat_storage_mb_user') * 1048576
     and private.lost_chat_bytes(null) < private.setting('max_lost_chat_storage_mb_total') * 1048576;
end $$;

create or replace function public.my_orphan_lost_media() returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name
    from storage.objects o
   where o.bucket_id = 'lost-pets'
     and (storage.foldername(o.name))[1] = auth.uid()::text
     and o.created_at < now() - interval '1 hour'
     and not private.lost_media_attached(o.name)
   order by o.created_at
   limit 50
$$;

create or replace view private.lost_pets_orphans as
  select o.name, o.created_at
    from storage.objects o
   where o.bucket_id = 'lost-pets'
     and o.created_at < now() - interval '1 day'
     and not private.lost_media_attached(o.name);

-- For the daily Edge Function cleanup-post-media: photos of others in a
-- deleted announcement cannot be removed by its owner.
create or replace function public.admin_orphan_lost_media(lim int default 500) returns setof text
language sql stable security definer set search_path = '' as $$
  select v.name from private.lost_pets_orphans v
   order by v.created_at
   limit least(greatest(coalesce(lim, 500), 1), 1000)
$$;

------------------------------------------------------------------------------
-- 4. Send, read, delete, report
------------------------------------------------------------------------------
create or replace function public.send_lost_pet_message(
  alert uuid, body text default null, photo_path text default null,
  lat double precision default null, lng double precision default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); txt text := btrim(coalesce(body, '')); sz bigint; mime text; new_id uuid;
begin
  if not private.can_see_lost(u, alert) then
    raise exception 'Announcement not found / Pengumuman tidak ditemukan';
  end if;
  if not exists (select 1 from public.lost_pet_alerts a where a.id = alert and private.lost_live(a)) then
    raise exception 'Announcement is closed / Pengumuman sudah ditutup';
  end if;
  if char_length(txt) > 1000 or (txt = '' and photo_path is null and lat is null) then
    raise exception 'Message must be 1-1000 characters / Pesan 1-1000 karakter';
  end if;
  if (lat is null) <> (lng is null) or (lat is not null and not (lat between -90 and 90 and lng between -180 and 180)) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  if photo_path is not null then
    if photo_path not like u::text || '/m/%' or private.lost_media_attached(photo_path) then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
    select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
           lower(coalesce(o.metadata ->> 'mimetype', ''))
      into sz, mime
      from storage.objects o where o.bucket_id = 'lost-pets' and o.name = photo_path;
    if sz is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
    if mime <> 'image/jpeg' or sz > private.setting('lost_photo_max_bytes') then
      raise exception 'Photo must be JPEG up to 3 MB / Foto harus JPEG maks. 3 MB';
    end if;
    perform private.consume('lost_chat_photo', private.setting('max_lost_chat_photos_per_day'), interval '1 day');
  end if;
  perform private.consume('lost_chat', private.setting('max_lost_chat_per_hour'), interval '1 hour');
  insert into public.lost_pet_messages(alert_id, author, body, photo_path, lat, lng)
  values (alert, u, txt, photo_path, round(lat::numeric, 4), round(lng::numeric, 4))
  returning id into new_id;
  return new_id;
end $$;

-- The newest max_rows (before a time), oldest first. Reading the newest also
-- marks the notification of this chat as read. Hidden ones only for their author.
create or replace function public.lost_pet_messages(
  alert uuid, max_rows int default 50, before timestamptz default null)
returns table(id uuid, author uuid, author_name text, body text, photo_path text,
              lat double precision, lng double precision, created_at timestamptz,
              mine boolean, by_owner boolean, hidden boolean, can_delete boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); owner uuid;
begin
  if not private.can_see_lost(u, lost_pet_messages.alert) then
    raise exception 'Announcement not found / Pengumuman tidak ditemukan';
  end if;
  select a.owner_id into owner from public.lost_pet_alerts a where a.id = lost_pet_messages.alert;
  if lost_pet_messages.before is null then
    update public.notifications n set read_at = now()
     where n.user_id = u and n.kind = 'lost_chat' and n.ref = lost_pet_messages.alert and n.read_at is null;
  end if;
  return query
  select * from (
    select m.id, m.author, p.display_name, m.body, m.photo_path, m.lat, m.lng, m.created_at,
           m.author = u, m.author = owner, m.hidden_at is not null, m.author = u or owner = u
      from public.lost_pet_messages m
      join public.profiles p on p.id = m.author
     where m.alert_id = lost_pet_messages.alert
       and not private.are_blocked(u, m.author)
       and (m.hidden_at is null or m.author = u)
       and (lost_pet_messages.before is null or m.created_at < lost_pet_messages.before)
     order by m.created_at desc
     limit least(greatest(coalesce(lost_pet_messages.max_rows, 50), 1), 200)
  ) x order by x.created_at;
end $$;

-- By the author or the pet's owner. Returns the caller's own photo for the
-- app to remove; a photo of somebody else goes with the daily cleanup.
create or replace function public.delete_lost_pet_message(message uuid) returns setof text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); who uuid; path text;
begin
  delete from public.lost_pet_messages m
   where m.id = message
     and (m.author = u or exists (select 1 from public.lost_pet_alerts a where a.id = m.alert_id and a.owner_id = u))
  returning m.author, m.photo_path into who, path;
  if who is null then raise exception 'Message not found / Pesan tidak ditemukan'; end if;
  if who = u and path is not null then return next path; end if;
end $$;

create or replace function public.report_lost_pet_message(message uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); m public.lost_pet_messages; mark text; n int;
begin
  select * into m from public.lost_pet_messages x where x.id = message and x.hidden_at is null;
  if m.id is null or not private.can_see_lost(u, m.alert_id) or private.are_blocked(u, m.author) then
    raise exception 'Message not found / Pesan tidak ditemukan';
  end if;
  if m.author = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1800 then
    raise exception 'Reason required (max 1800 characters) / Alasan wajib (maks. 1800 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  mark := '[lost pet ' || m.alert_id::text || ' message ' || message::text || '] ';
  insert into public.reports(reporter, target, reason) values (u, m.author, mark || btrim(reason));
  select count(distinct r.reporter) into n from public.reports r
   where r.target = m.author and starts_with(r.reason, mark) and private.trusted_reporter(r.reporter);
  if n >= private.setting('lost_hide_report_count') then
    update public.lost_pet_messages x set hidden_at = now() where x.id = message;
  end if;
end $$;

------------------------------------------------------------------------------
-- 5. Notifications (042 plus the kind lost_chat)
------------------------------------------------------------------------------
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('friend_post', 'community_post', 'community_announcement', 'community_event',
                  'lost_pet', 'sighting', 'lost_chat', 'friend_request', 'friend_accepted'));
alter table private.push_outbox drop constraint if exists push_outbox_kind_check;
alter table private.push_outbox add constraint push_outbox_kind_check
  check (kind in ('message', 'friend_request', 'friend_accepted', 'flash', 'comment', 'sighting', 'lost_chat',
                  'friend_post', 'community_post', 'community_announcement', 'community_event', 'lost_pet'));

create or replace function private.notify_category(kind text) returns text
language sql immutable set search_path = '' as $$
  select case when kind = 'message' then 'chat'
              when kind in ('friend_request', 'friend_accepted') then 'friends'
              when kind = 'flash' then 'flash'
              when kind = 'friend_post' then 'posts'
              when kind in ('community_post', 'community_announcement', 'community_event') then 'community'
              when kind in ('lost_pet', 'sighting', 'lost_chat') then 'lost'
              else 'activity' end
$$;

create or replace function private.notify(p_user uuid, p_kind text, p_actor uuid, p_ref uuid, p_community uuid default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare due timestamptz; alert boolean;
begin
  if p_user is null or p_actor is null or p_user = p_actor
     or private.are_blocked(p_user, p_actor)
     or not private.notify_wanted(p_user, p_kind, 'app') then
    return false;
  end if;
  if private.notify_wanted(p_user, p_kind, 'email') then
    due := now();
    if private.notify_category(p_kind) <> 'lost' then
      due := date_trunc('day', now(), 'UTC') + make_interval(hours => private.setting('notify_email_hour_utc')::int);
      if due <= now() then due := due + interval '1 day'; end if;
    end if;
  end if;
  insert into public.notifications as n (user_id, kind, actor_id, ref, community_id, email_due)
  values (p_user, p_kind, p_actor, p_ref, p_community, due)
  on conflict (user_id, kind, ref) do update
    set actor_id = excluded.actor_id,
        created_at = now(),
        read_at = null,
        events = case when n.read_at is null then n.events + 1 else 1 end,
        -- A chat still unread since the last email is not repeated.
        email_due = case when n.read_at is null and p_kind in ('community_post', 'lost_chat')
                         then coalesce(n.email_due, excluded.email_due) else excluded.email_due end,
        emailed_at = case when n.read_at is null and p_kind in ('community_post', 'lost_chat') then n.emailed_at end,
        email_attempts = 0,
        alerted_at = case when p_kind in ('community_post', 'lost_chat') and n.read_at is null
                           and n.alerted_at > now() - make_interval(mins => private.setting(
                                case p_kind when 'lost_chat' then 'notify_lost_chat_gap_minutes'
                                            else 'notify_community_gap_minutes' end)::int)
                          then n.alerted_at else now() end
  returning n.alerted_at = now() into alert;
  return alert and private.push_enqueue(p_user, p_kind, p_actor, p_ref);
end $$;

-- A failed notification never blocks the message, post or announcement.
create or replace function private.notify_on_event() returns trigger
language plpgsql security definer set search_path = '' as $$
declare queued boolean := false; owner uuid; k text; animal text;
begin
  if tg_table_name = 'messages' then
    queued := private.push_enqueue(new.receiver, 'message', new.sender);
  elsif tg_table_name = 'connections' then
    if tg_op = 'INSERT' and new.status = 'pending' then
      queued := private.notify(new.receiver, 'friend_request', new.sender, new.sender);
    elsif tg_op = 'UPDATE' and old.status = 'pending' and new.status = 'accepted' then
      queued := private.notify(new.sender, 'friend_accepted', new.receiver, new.receiver);
    end if;
  elsif tg_table_name = 'flashes' then
    select coalesce(bool_or(private.push_enqueue(f, 'flash', new.owner_id)), false) into queued
      from private.friends_of(new.owner_id) f
     where not exists (select 1 from public.flash_mutes m
                        where m.user_id = f and m.muted = new.owner_id);
  elsif tg_table_name = 'pet_post_comments' then
    select p.owner_id into owner from public.pet_posts p where p.id = new.post_id;
    queued := private.push_enqueue(owner, 'comment', new.author_id, new.post_id);
  elsif tg_table_name = 'lost_pet_sightings' then
    select a.owner_id into owner from public.lost_pet_alerts a where a.id = new.alert_id;
    queued := private.notify(owner, 'sighting', new.reporter, new.alert_id);
  elsif tg_table_name = 'lost_pet_messages' then
    -- The owner and everybody who wrote in this chat, always in one order.
    select coalesce(bool_or(private.notify(w.person, 'lost_chat', new.author, new.alert_id)), false) into queued
      from (select a.owner_id as person from public.lost_pet_alerts a where a.id = new.alert_id
            union
            select m.author from public.lost_pet_messages m where m.alert_id = new.alert_id and m.hidden_at is null
            order by 1) w
     where w.person <> new.author;
  elsif tg_table_name = 'pet_posts' then
    -- A photo that waited for the animal check (028) counts when it passes;
    -- a post that an admin shows again does not.
    if new.hidden_at is not null
       or (tg_op = 'UPDATE' and old.hidden_reason is distinct from 'photo_check') then
      return null;
    end if;
    select x.species into animal from public.pets x where x.id = new.pet_id;
    select coalesce(bool_or(private.notify(f, 'friend_post', new.owner_id, new.id)), false) into queued
      from private.friends_of(new.owner_id) f
     where not exists (select 1 from public.feed_preferences w
                        where w.user_id = f and w.species = animal and w.preference = -1);
  elsif tg_table_name = 'community_posts' then
    -- 040 adds these columns.
    k := case when (to_jsonb(new) ->> 'announcement')::boolean then 'community_announcement'
              when to_jsonb(new) ->> 'event_id' is not null then 'community_event'
              else 'community_post' end;
    -- Always in the same order, so two messages at once cannot block each other.
    select coalesce(bool_or(private.notify(m.user_id, k, new.author,
             case when k = 'community_post' then new.community_id else new.id end, new.community_id)), false)
      into queued
      from (select x.user_id from public.community_members x
             where x.community_id = new.community_id and x.user_id <> new.author
             order by x.user_id) m;
  elsif tg_table_name = 'lost_pet_alerts' then
    select coalesce(bool_or(private.notify(w.person, 'lost_pet', new.owner_id, new.id)), false) into queued
      from (select v.person from (
              select f as person, 0 as rank from private.friends_of(new.owner_id) f
              union all
              select p.owner_id, 1 from private.discovery_positions p
               where extensions.st_dwithin(p.pos, new.area, private.setting('lost_radius_km') * 1000)
                 and private.my_position(p.owner_id) is not null) v
             group by v.person order by min(v.rank), v.person
             limit private.setting('notify_lost_max_people')::int) w;
  end if;
  if queued then perform private.notify_poke('send-push'); end if;
  if tg_table_name in ('lost_pet_alerts', 'lost_pet_sightings', 'lost_pet_messages') and private.email_waiting() then
    perform private.notify_poke('send-email');
  end if;
  return null;
exception when others then
  raise warning 'notify_on_event failed: %', sqlerrm;
  return null;
end $$;

drop trigger if exists notify_lost_chat on public.lost_pet_messages;
create trigger notify_lost_chat after insert on public.lost_pet_messages
  for each row execute function private.notify_on_event();

create or replace function private.notification_valid(n public.notifications) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(n.user_id, n.actor_id)
     and case
       when n.kind = 'friend_post' then private.are_friends(n.user_id, n.actor_id) and private.can_see_post(n.user_id, n.ref)
       when n.kind = 'community_post' then private.is_member(n.community_id, n.user_id)
       when n.kind in ('community_announcement', 'community_event') then private.is_member(n.community_id, n.user_id)
              and exists (select 1 from public.community_posts p where p.id = n.ref and to_jsonb(p) ->> 'hidden_at' is null)
       when n.kind in ('lost_pet', 'lost_chat') then private.can_see_lost(n.user_id, n.ref)
       when n.kind = 'sighting' then exists (select 1 from public.lost_pet_alerts a
              where a.id = n.ref and a.owner_id = n.user_id)
       when n.kind = 'friend_request' then coalesce(private.connection_status(n.user_id, n.actor_id) = 'pending', false)
       else private.are_friends(n.user_id, n.actor_id) end
$$;

create or replace function public.my_notifications(before timestamptz default null, lim int default 40)
returns table(id bigint, kind text, actor_id uuid, actor_name text, actor_avatar text, ref uuid,
              community_id uuid, community_name text, pet_name text, detail text, events int,
              created_at timestamptz, is_new boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  return query
  select n.id, n.kind, n.actor_id, a.display_name, a.avatar_path, n.ref, n.community_id, c.name, x.name,
         left(case when n.kind = 'friend_post' then p.caption
                   when n.kind in ('community_announcement', 'community_event') then m.body
                   when n.kind = 'lost_pet' then l.area_text end, 140),
         n.events, n.created_at, n.read_at is null
    from public.notifications n
    join public.profiles a on a.id = n.actor_id
    left join public.communities c on c.id = n.community_id
    left join public.pet_posts p on n.kind = 'friend_post' and p.id = n.ref
    left join public.community_posts m on n.kind in ('community_announcement', 'community_event') and m.id = n.ref
    left join public.lost_pet_alerts l on n.kind in ('lost_pet', 'sighting', 'lost_chat') and l.id = n.ref
    left join public.pets x on x.id = coalesce(l.pet_id, p.pet_id)
   where n.user_id = u and (my_notifications.before is null or n.created_at < my_notifications.before)
     and private.notification_valid(n)
   order by n.created_at desc, n.id desc
   limit least(greatest(coalesce(my_notifications.lim, 40), 1), 100);
end $$;

create or replace function public.email_claim(token text, lim int default 20)
returns table(email text, locale text, display_name text, code uuid, ids bigint[], items jsonb)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare budget int;
begin
  perform private.check_hook(email_claim.token);
  if not private.email_on() then return; end if;
  perform pg_advisory_xact_lock(hashtext('kumpaw-email-claim'));
  -- Turned off, blocked, deleted or left in the meantime.
  update public.notifications n set email_due = null
   where n.email_due <= now() and n.emailed_at is null and n.read_at is null
     and not (private.notify_wanted(n.user_id, n.kind, 'email') and private.notification_valid(n)
              and exists (select 1 from auth.users a join public.notification_email e on e.user_id = a.id
                           where a.id = n.user_id and a.email_confirmed_at is not null and coalesce(a.email, '') <> ''));
  budget := least(greatest(coalesce(email_claim.lim, 20), 1), 50,
    private.setting('notify_email_per_hour') - (select count(*) from private.email_sends s where s.sent_at > now() - interval '1 hour'),
    private.setting('notify_email_per_day') - (select count(*) from private.email_sends s where s.sent_at > now() - interval '1 day'));
  if budget <= 0 then return; end if;
  return query
  with people as (
    select n.user_id from public.notifications n
     where n.email_due <= now() and n.emailed_at is null and n.read_at is null
     group by n.user_id
     -- Lost pets first when the limit is near.
     order by bool_or(private.notify_category(n.kind) = 'lost') desc, min(n.email_due), n.user_id
     limit budget),
  taken as (
    update public.notifications n set emailed_at = now(), email_attempts = n.email_attempts + 1
      from people p
     where n.user_id = p.user_id and n.email_due <= now() and n.emailed_at is null and n.read_at is null
    returning n.id, n.user_id, n.kind, n.actor_id, n.ref, n.community_id, n.events, n.created_at),
  logged as (
    insert into private.email_sends(sent_at) select now() from people)
  select u.email::text, e.locale, me.display_name, e.code, array_agg(t.id order by t.id),
         jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'kind', t.kind, 'actor', a.display_name, 'community', c.name, 'events', t.events,
           'pet', x.name, 'area', case when t.kind = 'lost_pet' then l.area_text end))
           order by (private.notify_category(t.kind) = 'lost') desc, t.created_at desc)
    from taken t
    join auth.users u on u.id = t.user_id
    join public.notification_email e on e.user_id = t.user_id
    join public.profiles me on me.id = t.user_id
    join public.profiles a on a.id = t.actor_id
    left join public.communities c on c.id = t.community_id
    left join public.lost_pet_alerts l on t.kind in ('lost_pet', 'sighting', 'lost_chat') and l.id = t.ref
    left join public.pets x on x.id = l.pet_id
   group by t.user_id, u.email, e.locale, me.display_name, e.code;
end $$;

------------------------------------------------------------------------------
-- 6. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.send_lost_pet_message(uuid, text, text, double precision, double precision),
  public.lost_pet_messages(uuid, int, timestamptz), public.delete_lost_pet_message(uuid),
  public.report_lost_pet_message(uuid, text), public.admin_orphan_lost_media(int)
from public, anon, authenticated;
grant execute on function
  public.send_lost_pet_message(uuid, text, text, double precision, double precision),
  public.lost_pet_messages(uuid, int, timestamptz), public.delete_lost_pet_message(uuid),
  public.report_lost_pet_message(uuid, text)
to authenticated;
grant execute on function public.admin_orphan_lost_media(int) to service_role;
revoke all on all functions in schema private from public, anon, authenticated;
revoke all on all tables in schema private from anon, authenticated;

commit;

-- ===== supabase/migrations/045_posts_without_pet.sql =====
-- 045_posts_without_pet.sql — everybody can post, also without a pet profile
-- (Pak D 2026-12-29: "hilangkan saja dulu restriction, semua user bisa upload
-- foto apa saja"). Run once AFTER 044. Re-runnable.
--
-- * The Publish button stayed grey for users who had not added a pet, because
--   every post had to be tagged with one. The tag is now optional.
-- * A post without a pet shows the owner's name where the pet's name was, so
--   older app versions keep working. It is never hidden by "Hewan kesukaan".
-- * Turns the animal check (028) off, as it already is in production.
begin;

update private.settings set value = 0 where key = 'post_photo_check';

alter table public.pet_posts alter column pet_id drop not null;

create or replace function public.create_pet_post(
  pet uuid, kind text, media_path text, thumb_path text default null,
  caption text default null, duration_s numeric default null, visibility text default 'friends')
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  m_size bigint; m_mime text; t_size bigint; t_mime text;
  new_id uuid; cap text := nullif(btrim(caption), '');
  verdict boolean; wait_check boolean := false;
begin
  if kind not in ('photo', 'video') then raise exception 'Invalid post type / Jenis unggahan tidak valid'; end if;
  if coalesce(visibility, 'friends') not in ('friends', 'public') then
    raise exception 'Invalid visibility / Pilihan tampilan tidak valid';
  end if;
  if pet is not null and not exists (select 1 from public.pets x where x.id = pet and x.owner_id = u) then
    raise exception 'Choose one of your pets / Pilih salah satu hewan peliharaan Anda';
  end if;
  if media_path is null or media_path not like u::text || '/p/%' then
    raise exception 'Invalid file / Berkas tidak valid';
  end if;
  if exists (select 1 from public.pet_posts p where p.media_path = create_pet_post.media_path) then
    raise exception 'File already posted / Berkas sudah diunggah';
  end if;
  if cap is not null and char_length(cap) > 500 then
    raise exception 'Caption max 500 characters / Keterangan maksimal 500 karakter';
  end if;

  select o.size_bytes, o.mime into m_size, m_mime from private.post_object(media_path) o;
  if m_size is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
  if kind = 'photo' then
    if m_mime <> 'image/jpeg' then raise exception 'Photo must be JPEG / Foto harus JPEG'; end if;
    if m_size > private.setting('post_photo_max_bytes') then raise exception 'Photo too large / Foto terlalu besar'; end if;
    if thumb_path is not null then raise exception 'Invalid file / Berkas tidak valid'; end if;
    if private.setting('post_photo_check') = 1 then
      verdict := private.post_photo_verdict(media_path);
      if verdict is false then
        raise exception 'No animal found in this photo. Choose a photo that clearly shows your pet / Tidak ada hewan yang terlihat di foto ini. Pilih foto yang memperlihatkan hewan Anda dengan jelas';
      end if;
      wait_check := verdict is null;
    end if;
  else
    if m_mime not in ('video/mp4', 'video/quicktime') then
      raise exception 'Video must be MP4/MOV / Video harus MP4/MOV';
    end if;
    if m_size > private.setting('post_video_max_bytes') then
      raise exception 'Video too large (max 20 MB) / Video terlalu besar (maks. 20 MB)';
    end if;
    if duration_s is not null and duration_s > private.setting('post_video_max_seconds') + 1 then
      raise exception 'Video too long (max 30 seconds) / Video terlalu panjang (maks. 30 detik)';
    end if;
    if thumb_path is not null then
      if thumb_path not like u::text || '/t/%' then raise exception 'Invalid file / Berkas tidak valid'; end if;
      select o.size_bytes, o.mime into t_size, t_mime from private.post_object(thumb_path) o;
      if t_size is null or t_mime <> 'image/jpeg' or t_size > private.setting('post_thumb_max_bytes') then
        raise exception 'Invalid video cover / Sampul video tidak valid';
      end if;
    end if;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('pet_posts_budget', 0));
  if private.post_bucket_bytes(u) > private.setting('max_post_storage_mb_user') * 1048576 then
    raise exception 'Your storage for posts is full; delete old posts first / Ruang unggahan Anda penuh; hapus unggahan lama dulu';
  end if;
  if private.post_bucket_bytes(null) > private.setting('max_post_storage_mb_total') * 1048576 then
    raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
  end if;
  perform private.consume('pet_post', private.setting('max_posts_per_day'), interval '1 day');
  if kind = 'video' then
    perform private.consume('pet_post_video', private.setting('max_video_posts_per_day'), interval '1 day');
  end if;
  insert into public.pet_posts(owner_id, pet_id, kind, media_path, thumb_path, size_bytes, duration_s, caption, visibility,
                               hidden_at, hidden_reason)
  values (u, pet, kind, media_path, thumb_path, m_size + coalesce(t_size, 0),
          case when kind = 'video' then duration_s end, cap, coalesce(visibility, 'friends'),
          case when wait_check then now() end, case when wait_check then 'photo_check' end)
  returning id into new_id;
  return new_id;
end $$;

create or replace function private.post_rows(viewer uuid, ids uuid[])
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, p.owner_id, o.display_name, o.avatar_path, p.pet_id, coalesce(x.name, o.display_name),
         coalesce(x.species, 'Other'), p.kind,
         p.media_path, p.thumb_path, p.duration_s, p.caption, p.visibility, p.created_at,
         (select count(*) from public.pet_post_likes l where l.post_id = p.id),
         (select count(*) from public.pet_post_comments c where c.post_id = p.id
             and not private.are_blocked(viewer, c.author_id)),
         exists (select 1 from public.pet_post_likes l where l.post_id = p.id and l.user_id = viewer),
         p.hidden_at is not null
    from public.pet_posts p
    join public.profiles o on o.id = p.owner_id
    left join public.pets x on x.id = p.pet_id
   where p.id = any(ids)
   order by p.created_at desc, p.id
$$;

create or replace function public.ranked_feed(scope text, seen uuid[] default '{}', lim int default 20)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  s uuid[] := coalesce(seen, '{}');
  explore boolean := scope = 'explore';
  like_h numeric; pop_h numeric := private.setting('feed_popular_hours');
  seen_h numeric := private.setting('feed_seen_hours');
  gap_h numeric := private.setting('feed_owner_gap_hours');
  ids uuid[];
begin
  if scope is null or scope not in ('friends', 'explore') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  if cardinality(s) > 2000 then return; end if;
  if explore then
    perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  end if;
  like_h := private.setting(case when explore then 'feed_like_hours' else 'feed_friend_like_hours' end);

  with interest as materialized (select * from private.species_interest(u)),
  people as materialized (select * from private.owner_interest(u)),
  friends as materialized (
    select case when c.sender = u then c.receiver else c.sender end as fid
      from public.connections c
     where not explore and c.status = 'accepted' and u in (c.sender, c.receiver)),
  candidates as (
    select p.id as pid, p.created_at as at, p.owner_id as oid, p.owner_id = u as mine, coalesce(i.weight, 0) as weight
      from public.pet_posts p
      left join public.pets x on x.id = p.pet_id
      left join interest i on i.species = x.species
     where (case when explore then p.visibility = 'public' and p.hidden_at is null
                 else p.owner_id = u or (p.hidden_at is null and p.owner_id in (select fid from friends)) end)
       and (not coalesce(i.hidden, false) or (not explore and p.owner_id = u))
       and not private.are_blocked(u, p.owner_id)
       and p.id <> all (s)
     order by p.created_at desc, p.id
     limit private.setting('feed_candidates')::int),
  scored as (
    select c.pid, c.at, c.oid,
           extract(epoch from c.at) / 3600
           + case when c.mine then 0 else (c.weight + coalesce(o.weight, 0)) * like_h end
           - case when v.post_id is null then 0 else seen_h end
           + case when explore then least(pop_h, 6 * ln(1
               + (select count(*) from public.pet_post_likes l where l.post_id = c.pid)
               + (select count(*) from public.pet_post_comments k where k.post_id = c.pid))) else 0 end as score
      from candidates c
      left join people o on o.owner_id = c.oid
      left join public.pet_post_views v on v.user_id = u and v.post_id = c.pid
           and v.viewed_at > now() - private.setting('feed_view_days') * interval '1 day'),
  varied as (
    select d.pid, d.at,
           d.score - gap_h * (row_number() over (partition by d.oid order by d.score desc, d.at desc, d.pid) - 1) as score
      from scored d),
  page as (
    select r.pid, r.score, r.at from varied r
     order by r.score desc, r.at desc, r.pid
     limit least(greatest(coalesce(lim, 20), 1), 50))
  select array_agg(g.pid order by g.score desc, g.at desc, g.pid) into ids from page g;

  return query
  select r.* from private.post_rows(u, coalesce(ids, '{}')) r
   order by array_position(ids, r.id);
end $$;

create or replace function public.search_posts(q text, before timestamptz default null, lim int default 30)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); words text[] := private.search_words(q);
begin
  perform private.consume('app_search', private.setting('max_app_search_per_hour'), interval '1 hour');
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p left join public.pets x on x.id = p.pet_id
     where (before is null or p.created_at < before)
       and private.words_match(words, concat_ws(' ', x.name, p.caption), coalesce(x.species, ''))
       and private.post_findable(u, p.owner_id, p.visibility, p.hidden_at)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 50)));
end $$;

commit;

-- ===== supabase/migrations/046_friend_suggestions.sql =====
-- 046_friend_suggestions.sql — add friends from Jelajah, and friend suggestions
-- (Pak D 2026-12-29: "kalau saya buka foto dari explorer, lalu saya klik user
-- nya, saya harusnya bisa add mereka sebagai friend, di kolom friend juga
-- tambahkan friend suggestion dengan meunjukan pet mereka atau pet favorit
-- mereka"). Run once AFTER 045. Re-runnable. Older app versions keep working.
--
-- * Anybody with a visible public post can be sent a friend request. As with
--   people found by name (033), the profile stays closed until it is accepted.
-- * Suggestions show only what the viewer could already see: the owner's name
--   and the pets tagged in public posts. Pets without a public post, the
--   profile photo and the favourite animals (private so far, 029) are added
--   only for people who switch that on (default OFF, in private.consent_log).
begin;

insert into private.settings(key, value, note) values
  ('max_friend_suggestions_per_hour', 120, 'Friend suggestion requests per account per hour.')
on conflict (key) do nothing;

alter table public.profiles add column if not exists suggest_pets boolean not null default false;

create or replace function public.my_suggest_pets() returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return coalesce((select p.suggest_pets from public.profiles p where p.id = u), false);
end $$;

create or replace function public.set_suggest_pets(enabled boolean, consent_version text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text := btrim(coalesce(consent_version, ''));
begin
  if enabled is null or char_length(v) not between 1 and 40 then
    raise exception 'Invalid choice / Pilihan tidak valid';
  end if;
  update public.profiles p set suggest_pets = enabled where p.id = u and p.suggest_pets <> enabled;
  if found then
    insert into private.consent_log(user_id, purpose, granted, consent_version)
      values (u, 'friend_suggestions', enabled, v);
  end if;
end $$;

-- The profile photo and pet photos in use (only those files) of a person who
-- switched it on.
create or replace function public.can_read_suggested_photo(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
     and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and exists (
    select 1 from public.profiles p
     where p.id::text = split_part(p_name, '/', 1) and p.suggest_pets
       and (p.avatar_path = p_name
            or exists (select 1 from public.pets x where x.owner_id = p.id and x.photo_path = p_name))
       and not private.are_blocked(auth.uid(), p.id))
$$;
drop policy if exists pet_media_suggested on storage.objects;
create policy pet_media_suggested on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_read_suggested_photo(name));

-- May a person whose profile is closed to the viewer be sent a request?
create or replace function private.open_to_requests(viewer uuid, target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(viewer, target)
     and (exists (select 1 from public.profiles p where p.id = target and (p.name_searchable or p.suggest_pets))
          or exists (select 1 from public.pet_posts t
                      where t.owner_id = target and t.visibility = 'public' and t.hidden_at is null))
$$;

-- As in 033, with open_to_requests instead of only name_searchable.
create or replace function public.request_connection(target uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); st text; known boolean;
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  known := private.can_view(u, target)
           or exists (select 1 from private.contact_matches m
                       where m.user_id = u and m.target = target and m.expires_at > now());
  if private.are_blocked(u, target) or not (known or private.open_to_requests(u, target)) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  perform private.consume('connect', private.setting('max_connection_requests_per_day'), interval '1 day');
  update public.connections set status = 'accepted'
   where sender = target and receiver = u and status = 'pending';
  if found then return 'accepted'; end if;
  st := private.connection_status(u, target);
  if st is not null then
    if st = 'declined' then return 'pending'; end if;  -- do not reveal a decline
    return st;
  end if;
  insert into public.connections(sender, receiver, status, via_search) values (u, target, 'pending', not known)
    on conflict do nothing;
  return 'pending';
end $$;

-- Head of a closed profile: name and my request, no bio, pets or photo.
-- No row when a request is not possible.
create or replace function public.closed_profile(target uuid)
returns table(owner_id uuid, display_name text, connection text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  return query
  select p.id, p.display_name,
         case when c.status = 'accepted' then 'accepted'
              when c.status = 'pending' and c.receiver = u then 'pending_received'
              when c.status is not null then 'pending_sent'  -- also declined: not revealed
              else 'none' end
    from public.profiles p
    left join lateral (select x.status, x.receiver from public.connections x
                        where (x.sender = u and x.receiver = p.id) or (x.sender = p.id and x.receiver = u)
                        order by x.status = 'accepted' desc limit 1) c on true
   where p.id = target and p.id <> u and private.open_to_requests(u, p.id);
end $$;

-- People I am not connected with, best match first: animals I like or keep,
-- then the newest public post. "shared" compares with my own likes and pets.
create or replace function public.friend_suggestions(lim int default 12)
returns table(user_id uuid, display_name text, avatar_path text, pets jsonb, likes text[], shared text[])
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  perform private.consume('friend_suggest', private.setting('max_friend_suggestions_per_hour'), interval '1 hour');
  return query
  with interest as materialized (select * from private.species_interest(u)),
  mine as materialized (
    select f.species from public.feed_preferences f where f.user_id = u and f.preference = 1
    union
    select x.species from public.pets x where x.owner_id = u
      and not exists (select 1 from public.feed_preferences f
                       where f.user_id = u and f.species = x.species and f.preference = -1)),
  posters as materialized (
    select t.owner_id as oid, max(t.created_at) as at from public.pet_posts t
     where t.visibility = 'public' and t.hidden_at is null
     group by t.owner_id),
  people as materialized (
    select p.id, p.display_name, p.suggest_pets as open, s.at,
           case when p.suggest_pets then p.avatar_path end as avatar
      from public.profiles p left join posters s on s.oid = p.id
     where (s.oid is not null or p.suggest_pets)
       and p.id <> u
       and not private.are_blocked(u, p.id)
       and not exists (select 1 from public.connections c
                        where (c.sender = u and c.receiver = p.id) or (c.sender = p.id and c.receiver = u))),
  shown as (
    select h.id as oid, x.name, x.species, i.weight, l.at,
           case when h.open then x.photo_path end as photo,
           case when l.kind = 'video' then l.thumb_path else l.media_path end as cover
      from people h
      join public.pets x on x.owner_id = h.id
      join interest i on i.species = x.species and not i.hidden
      left join lateral (
        select t.kind, t.media_path, t.thumb_path, t.created_at as at from public.pet_posts t
         where t.pet_id = x.id and t.visibility = 'public' and t.hidden_at is null
         order by t.created_at desc, t.id limit 1) l on true
     where h.open or l.at is not null),
  pet_rows as (
    select s.oid, max(s.weight) as weight, array_agg(distinct s.species) as species,
           jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'name', s.name, 'species', s.species, 'photo_path', s.photo, 'cover_path', s.cover))
             order by s.weight desc, s.at desc nulls last, s.name) as list
      from shown s group by s.oid),
  like_rows as (
    select f.user_id as oid, max(i.weight) as weight, array_agg(f.species order by i.weight desc, f.species) as species
      from people h
      join public.feed_preferences f on f.user_id = h.id and f.preference = 1
      join interest i on i.species = f.species and not i.hidden
     where h.open
     group by f.user_id)
  select h.id, h.display_name, h.avatar,
         coalesce(jsonb_path_query_array(r.list, '$[0 to 2]'), '[]'::jsonb),
         coalesce(k.species, '{}'),
         array(select m.species from mine m
                where m.species = any(coalesce(r.species, '{}') || coalesce(k.species, '{}')) order by 1)
    from people h
    left join pet_rows r on r.oid = h.id
    left join like_rows k on k.oid = h.id
   where r.oid is not null or k.oid is not null
   order by greatest(coalesce(r.weight, 0), coalesce(k.weight, 0)) desc, h.at desc nulls last, h.id
   limit least(greatest(coalesce(lim, 12), 1), 30);
end $$;

revoke all on function private.open_to_requests(uuid, uuid) from public, anon, authenticated;
revoke all on function
  public.my_suggest_pets(), public.set_suggest_pets(boolean, text), public.can_read_suggested_photo(text),
  public.request_connection(uuid), public.closed_profile(uuid), public.friend_suggestions(int)
from public, anon;
grant execute on function
  public.my_suggest_pets(), public.set_suggest_pets(boolean, text), public.can_read_suggested_photo(text),
  public.request_connection(uuid), public.closed_profile(uuid), public.friend_suggestions(int)
to authenticated;

commit;

-- 047: free phone verification. The user sends a WhatsApp message with a
-- one-time code to Kumpaw; the Edge Function whatsapp-inbound passes the
-- sender's number on. Kumpaw sends nothing, so there is no cost per message.
-- Replaces the paid codes of 026 in the app; those are refused from now on
-- unless phone_paid_codes_enabled = 1.
--
-- Hidden until whatsapp_receiver_number is set, and then still limited by
-- phone_verification_enabled (026). See docs/PHONE_VERIFICATION.md.
begin;

insert into private.settings(key, value, note) values
  ('whatsapp_receiver_number', 0, 'Kumpaw WhatsApp number that receives verification messages, digits with country code. 0 = not set, feature hidden.'),
  ('phone_paid_codes_enabled', 0, '1 = codes sent by Kumpaw (send-otp, paid per message) are allowed again.'),
  ('phone_claim_minutes', 15, 'How long a verification code is valid.'),
  ('max_phone_claims_per_day', 20, 'Verification codes one account may create per 24 h.')
on conflict (key) do nothing;

-- One open verification per account. Holds no phone number.
create table if not exists private.phone_claims(
  user_id uuid primary key references auth.users(id) on delete cascade,
  code text not null unique,
  state text not null default 'waiting'
    check (state in ('waiting', 'done', 'hidden', 'edited', 'foreign', 'limit')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
alter table private.phone_claims enable row level security;

-- The exact message. The warning is part of what must arrive, so nobody can
-- trick another person into verifying a number with a harmless looking text.
create or replace function private.phone_claim_text(p_code text, p_lang text) returns text
language sql immutable set search_path = '' as $$
  select case when p_lang = 'en'
    then 'I am verifying this WhatsApp number for MY OWN Kumpaw account. Code: ' || p_code
         || '. Do not send this message if someone else gave it to you.'
    else 'Saya memverifikasi nomor WhatsApp ini untuk akun Kumpaw SAYA SENDIRI. Kode: ' || p_code
         || '. Jangan kirim pesan ini jika Anda menerimanya dari orang lain.' end
$$;

create or replace function private.plain_text(v text) returns text
language sql immutable set search_path = '' as $$
  select lower(btrim(regexp_replace(coalesce(v, ''), '\s+', ' ', 'g')))
$$;

-- Starts a verification, or returns the open one while it is still fresh.
create or replace function public.start_phone_claim(p_lang text default 'id')
returns table(receiver text, message text, expires_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  u uuid := private.require_user();
  r numeric := coalesce(private.setting('whatsapp_receiver_number'), 0);
  c private.phone_claims;
  h text;
begin
  if r = 0 or not private.phone_verification_on(u) then
    raise exception 'Phone verification is not available yet / Verifikasi nomor HP belum tersedia';
  end if;
  if not exists (
    select 1 from auth.users a
     where a.id = u and not coalesce(a.is_anonymous, false)
       and (a.email_confirmed_at is not null
            or exists (select 1 from auth.identities i
                        where i.user_id = a.id and i.provider not in ('phone', 'email')))) then
    raise exception 'Account not eligible / Akun belum memenuhi syarat';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('phone_claim:' || u::text, 0));
  delete from private.phone_claims x where x.created_at < now() - interval '48 hours';
  select * into c from private.phone_claims x
   where x.user_id = u and x.state = 'waiting' and x.expires_at > now() + interval '5 minutes';
  if not found then
    perform private.consume('phone_claim', private.setting('max_phone_claims_per_day'), interval '24 hours');
    -- The first 12 hex digits of a v4 uuid are random; 10 are used (40 bits).
    h := upper(left(replace(gen_random_uuid()::text, '-', ''), 10));
    insert into private.phone_claims as x (user_id, code, expires_at)
    values (u, left(h, 5) || '-' || right(h, 5),
            now() + make_interval(mins => private.setting('phone_claim_minutes')::int))
    on conflict (user_id) do update
      set code = excluded.code, expires_at = excluded.expires_at, state = 'waiting', created_at = now()
    returning * into c;
  end if;
  return query select r::bigint::text, private.phone_claim_text(c.code, p_lang), c.expires_at;
end $$;

-- What the app polls while the user is in WhatsApp.
create or replace function public.my_phone_state()
returns table(available boolean, masked text, claim text)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
    select private.phone_verification_on(u) and coalesce(private.setting('whatsapp_receiver_number'), 0) > 0,
           case when a.phone_confirmed_at is not null and coalesce(a.phone, '') <> ''
                then '+' || left(a.phone, 5) || '••••' || right(a.phone, 3) end,
           (select case when c.state = 'waiting' and c.expires_at <= now() then 'expired' else c.state end
              from private.phone_claims c where c.user_id = u)
      from auth.users a where a.id = u;
end $$;

-- Called by whatsapp-inbound for every text message, after it has checked
-- Meta's signature. p_from is null when WhatsApp hides the sender's number.
-- Messages without a valid code are ignored and stored nowhere.
create or replace function public.receive_phone_claim(p_to text, p_from text, p_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  c private.phone_claims;
  found_code text := substring(upper(left(p_text, 1000)) from '[0-9A-F]{5}-[0-9A-F]{5}');
  h text;
  result text;
begin
  if found_code is null or coalesce(private.setting('whatsapp_receiver_number'), 0) = 0
     or p_to is distinct from private.setting('whatsapp_receiver_number')::bigint::text then
    return;
  end if;
  select * into c from private.phone_claims x
   where x.code = found_code and x.state <> 'done' and x.expires_at > now() for update;
  if not found or not private.phone_verification_on(c.user_id) then return; end if;

  if private.plain_text(p_text) not in (
       private.plain_text(private.phone_claim_text(c.code, 'id')),
       private.plain_text(private.phone_claim_text(c.code, 'en'))) then
    result := 'edited';
  elsif coalesce(p_from, '') = '' then
    result := 'hidden';
  elsif p_from !~ '^628[0-9]{7,11}$' then
    result := 'foreign';
  else
    h := private.contact_hash(p_from);
    -- One number at a time.
    perform pg_advisory_xact_lock(hashtextextended('phone_number:' || h, 0));
    delete from private.phone_code_sends s where s.at < now() - interval '48 hours';
    if (select count(*) from private.phone_code_sends s
         where s.phone_hash = h and s.at > now() - interval '24 hours')
       >= private.setting('max_phone_codes_per_number_per_day') then
      result := 'limit';
    else
      insert into private.phone_code_sends(user_id, phone_hash) values (c.user_id, h);
      -- The newest proof wins: the number leaves any other account. The real
      -- owner can thus always take a number back.
      delete from auth.identities i using auth.users a
       where i.user_id = a.id and i.provider = 'phone' and a.phone = p_from and a.id <> c.user_id;
      update auth.users set phone = null, phone_confirmed_at = null
       where phone = p_from and id <> c.user_id;
      -- An identity left from a paid code would still carry the old number.
      delete from auth.identities where user_id = c.user_id and provider = 'phone';
      update auth.users set phone = p_from, phone_confirmed_at = now(),
             phone_change = '', phone_change_token = '', phone_change_sent_at = null
       where id = c.user_id;
      result := 'done';
    end if;
  end if;
  update private.phone_claims set state = result where user_id = c.user_id;
end $$;

-- Paid codes: off. Apps older than this migration still ask for them.
do $$ begin
  if to_regprocedure('private.paid_phone_code_permit(uuid, text)') is null then
    alter function public.phone_code_permit(uuid, text) rename to paid_phone_code_permit;
    alter function public.paid_phone_code_permit(uuid, text) set schema private;
  end if;
end $$;
create or replace function public.phone_code_permit(p_user uuid, p_phone text) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(private.setting('phone_paid_codes_enabled'), 0) <> 1 then
    return 'Update Kumpaw to verify your number / Perbarui aplikasi Kumpaw untuk memverifikasi nomor Anda';
  end if;
  return private.paid_phone_code_permit(p_user, p_phone);
end $$;

-- Removing the number also cancels an open verification.
create or replace function public.remove_my_phone() returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update auth.users set phone = null, phone_confirmed_at = null,
         phone_change = '', phone_change_token = '', phone_change_sent_at = null
   where id = u;
  delete from auth.identities where user_id = u and provider = 'phone';
  delete from private.phone_claims where user_id = u;
end $$;

revoke all on private.phone_claims from public, anon, authenticated;
revoke all on function private.phone_claim_text(text, text), private.plain_text(text),
  private.paid_phone_code_permit(uuid, text) from public, anon, authenticated;
revoke all on function public.start_phone_claim(text), public.my_phone_state(),
  public.receive_phone_claim(text, text, text), public.phone_code_permit(uuid, text), public.remove_my_phone()
  from public, anon, authenticated;
grant execute on function public.receive_phone_claim(text, text, text), public.phone_code_permit(uuid, text) to service_role;
grant execute on function public.start_phone_claim(text), public.my_phone_state(), public.remove_my_phone() to authenticated;

commit;

-- ===== supabase/migrations/048_profile_links.sql =====
-- 048_profile_links.sql — every user has a unique profile link
-- (Pak D 2026-12-29: "masing2 profile user, mempunyai link yang unik, agar
-- setiap user lain yang mau add bisa langsung klik dan langsung menuju halaman
-- profile user tersebut"). Run once AFTER 046 (047 is separate and not
-- needed). Re-runnable. Older app versions keep working.
--
-- * https://kumpaw.id/u/<code>. The code is random, so links can not be
--   guessed or listed; it is made when the owner first asks for it, and the
--   owner can replace it, which also ends what the old link opened.
-- * A signed-in user who opens the link sees the name and profile photo and
--   can send a friend request. As in 033 and 046, the profile itself stays
--   closed until the request is accepted. Blocked users see nothing.
begin;

insert into private.settings(key, value, note) values
  ('max_profile_link_opens_per_hour', 60, 'Profile links an account may open per hour.'),
  ('max_profile_link_renewals_per_day', 10, 'Times per day an account may replace its profile link.'),
  ('profile_link_visit_days', 7, 'Days an opened profile link keeps showing name, photo and the request button.')
on conflict (key) do nothing;

create table if not exists private.profile_links(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  code text not null unique check (code ~ '^[0-9a-f]{12}$'),
  created_at timestamptz not null default now()
);
-- Who opened whose link (deleted when it expires; the owner is not told).
create table if not exists private.profile_link_visits(
  user_id uuid not null references auth.users(id) on delete cascade,
  target uuid not null references public.profiles(id) on delete cascade,
  expires_at timestamptz not null,
  primary key (user_id, target)
);
create index if not exists profile_link_visits_target on private.profile_link_visits(target);
revoke all on private.profile_links, private.profile_link_visits from public, anon, authenticated;

-- My code; made on first use, replaced with renew.
create or replace function public.my_profile_link(renew boolean default false) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); c text;
begin
  if coalesce(renew, false) then
    perform private.consume('profile_link_renew', private.setting('max_profile_link_renewals_per_day'), interval '1 day');
    delete from private.profile_links l where l.user_id = u;
    delete from private.profile_link_visits v where v.target = u;
  end if;
  -- The first 12 hex digits of a v4 UUID are all random (48 bits).
  insert into private.profile_links(user_id, code)
    values (u, left(replace(gen_random_uuid()::text, '-', ''), 12))
    on conflict (user_id) do nothing;
  select l.code into c from private.profile_links l where l.user_id = u;
  return c;
end $$;

-- Whose link is this? Null when it is wrong, replaced or of a blocked user:
-- an exception would undo the count of the hourly limit.
create or replace function public.open_profile_link(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); t uuid;
begin
  perform private.consume('profile_link_open', private.setting('max_profile_link_opens_per_hour'), interval '1 hour');
  delete from private.profile_link_visits v where v.expires_at < now();
  select l.user_id into t from private.profile_links l
   where l.code = lower(btrim(open_profile_link.code));
  if t is null or private.are_blocked(u, t) then return null; end if;
  if t <> u then
    insert into private.profile_link_visits(user_id, target, expires_at)
      values (u, t, now() + make_interval(days => private.setting('profile_link_visit_days')::int))
      on conflict (user_id, target) do update set expires_at = excluded.expires_at;
  end if;
  return t;
end $$;

create or replace function private.opened_link(viewer uuid, target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.profile_link_visits v
                  where v.user_id = viewer and v.target = opened_link.target and v.expires_at > now())
$$;

-- As in 046, and also after opening the person's link.
create or replace function private.open_to_requests(viewer uuid, target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(viewer, target)
     and (exists (select 1 from public.profiles p where p.id = target and (p.name_searchable or p.suggest_pets))
          or exists (select 1 from public.pet_posts t
                      where t.owner_id = target and t.visibility = 'public' and t.hidden_at is null)
          or private.opened_link(viewer, target))
$$;

-- As in 046, with the profile photo where the viewer may see it. The result
-- has a new column, so the function has to be made again.
drop function if exists public.closed_profile(uuid);
create function public.closed_profile(target uuid)
returns table(owner_id uuid, display_name text, connection text, avatar_path text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  return query
  select p.id, p.display_name,
         case when c.status = 'accepted' then 'accepted'
              when c.status = 'pending' and c.receiver = u then 'pending_received'
              when c.status is not null then 'pending_sent'  -- also declined: not revealed
              else 'none' end,
         case when p.name_searchable or p.suggest_pets or private.opened_link(u, p.id) then p.avatar_path end
    from public.profiles p
    left join lateral (select x.status, x.receiver from public.connections x
                        where (x.sender = u and x.receiver = p.id) or (x.sender = p.id and x.receiver = u)
                        order by x.status = 'accepted' desc limit 1) c on true
   where p.id = target and p.id <> u and private.open_to_requests(u, p.id);
end $$;

-- The profile photo in use (only that file) after opening the link.
create or replace function public.can_read_linked_avatar(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.profiles p
     where p.avatar_path = p_name and p_name like p.id::text || '/%'
       and private.opened_link(auth.uid(), p.id)
       and not private.are_blocked(auth.uid(), p.id))
$$;
drop policy if exists pet_media_linked_avatar on storage.objects;
create policy pet_media_linked_avatar on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_read_linked_avatar(name));

revoke all on function private.open_to_requests(uuid, uuid), private.opened_link(uuid, uuid)
  from public, anon, authenticated;
revoke all on function
  public.my_profile_link(boolean), public.open_profile_link(text), public.closed_profile(uuid),
  public.can_read_linked_avatar(text)
from public, anon;
grant execute on function
  public.my_profile_link(boolean), public.open_profile_link(text), public.closed_profile(uuid),
  public.can_read_linked_avatar(text)
to authenticated;

commit;

-- ===== supabase/migrations/049_doku_payments.sql =====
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
