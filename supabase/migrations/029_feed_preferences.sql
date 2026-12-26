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
