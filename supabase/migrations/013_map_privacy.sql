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
