-- Kumpaw update 0.5.5 (map: strangers within 100 m, friends & merchants at any distance, map search).
-- Run once in Supabase SQL Editor (project Kumpaw-dev) BEFORE deploying web 0.5.5. Safe to re-run.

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
