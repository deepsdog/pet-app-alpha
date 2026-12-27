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
